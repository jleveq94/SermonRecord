#import "CaptureBridge.h"
#import "DeckLinkAPI.h"
#import "FramePool.h"
#import "PixelOps.h"
#include <atomic>
#include <vector>

namespace {

constexpr BMDTimeScale kTimeScale = 1'000'000;
constexpr NSInteger kMostChannels = 16;

template <typename T> void releaseAndClear(T *&p) {
    if (p) p->Release();
    p = nullptr;
}

NSString *deviceName(IDeckLink *device) {
    CFStringRef name = nullptr;
    if (device->GetDisplayName(&name) != S_OK || !name) return @"Blackmagic device";
    return CFBridgingRelease(name);
}

bool boolAttribute(IDeckLink *device, BMDDeckLinkAttributeID id, bool fallback) {
    IDeckLinkAttributes *attributes = nullptr;
    bool value = fallback;
    if (device->QueryInterface(IID_IDeckLinkAttributes, (void **)&attributes) == S_OK) {
        if (attributes->GetFlag(id, &value) != S_OK) value = fallback;
        attributes->Release();
    }
    return value;
}

int64_t numberAttribute(IDeckLink *device, BMDDeckLinkAttributeID id, int64_t fallback) {
    IDeckLinkAttributes *attributes = nullptr;
    int64_t value = fallback;
    if (device->QueryInterface(IID_IDeckLinkAttributes, (void **)&attributes) == S_OK) {
        if (attributes->GetInt(id, &value) != S_OK) value = fallback;
        attributes->Release();
    }
    return value;
}

/// Calls `body` with each device that can capture. Return false from it to stop.
void forEachInput(bool (^body)(IDeckLink *, IDeckLinkInput *)) {
    IDeckLinkIterator *iterator = CreateDeckLinkIteratorInstance();
    if (!iterator) return;
    IDeckLink *device = nullptr;
    bool more = true;
    while (more && iterator->Next(&device) == S_OK) {
        IDeckLinkInput *input = nullptr;
        // Playback-only devices don't offer this interface.
        if (device->QueryInterface(IID_IDeckLinkInput, (void **)&input) == S_OK) {
            more = body(device, input);
            input->Release();
        }
        device->Release();
    }
    iterator->Release();
}

bool isInterlaced(IDeckLinkDisplayMode *mode) {
    BMDFieldDominance field = mode->GetFieldDominance();
    return field == bmdLowerFieldFirst || field == bmdUpperFieldFirst;
}

class InputCallback : public IDeckLinkInputCallback {
public:
    InputCallback(IDeckLinkInput *input, id<SRCaptureSink> sink, bool detects, uint32_t channels, uint32_t left, uint32_t right)
        : input_(input), sink_(sink), detects_(detects), channels_(channels), left_(left), right_(right) {}

    void setMode(IDeckLinkDisplayMode *mode) {
        BMDTimeValue duration = 0;
        BMDTimeScale scale = 0;
        if (mode->GetFrameRate(&duration, &scale) == S_OK && duration > 0) frameRate_ = double(scale) / double(duration);
        interlaced_ = isInterlaced(mode);
    }

    HRESULT QueryInterface(REFIID iid, LPVOID *out) override {
        CFUUIDBytes unknown = CFUUIDGetUUIDBytes(IUnknownUUID);
        if (memcmp(&iid, &unknown, sizeof(REFIID)) == 0 || memcmp(&iid, &IID_IDeckLinkInputCallback, sizeof(REFIID)) == 0) {
            *out = static_cast<IDeckLinkInputCallback *>(this);
            AddRef();
            return S_OK;
        }
        *out = nullptr;
        return E_NOINTERFACE;
    }
    ULONG AddRef() override { return ++references_; }
    ULONG Release() override {
        ULONG left = --references_;
        if (left == 0) delete this;
        return left;
    }

    HRESULT VideoInputFormatChanged(BMDVideoInputFormatChangedEvents, IDeckLinkDisplayMode *mode, BMDDetectedVideoInputFormatFlags flags) override {
        if (!detects_ || !mode) return S_OK;
        @autoreleasepool {
            // Computers and some HDMI cameras send RGB, which has to be captured as such.
            BMDPixelFormat format = (flags & bmdDetectedVideoInputRGB444) ? bmdFormat8BitBGRA : bmdFormat8BitYUV;
            input_->PauseStreams();
            HRESULT result = input_->EnableVideoInput(mode->GetDisplayMode(), format, bmdVideoInputEnableFormatDetection);
            if (result == S_OK) setMode(mode);
            input_->FlushStreams();
            input_->StartStreams();
            [sink_ clockDidRestart];
        }
        return S_OK;
    }

    HRESULT VideoInputFrameArrived(IDeckLinkVideoInputFrame *frame, IDeckLinkAudioInputPacket *audio) override {
        @autoreleasepool {
            // With no cable signal the card sends blank frames. Ignore them so the app can warn about it.
            if (frame && (frame->GetFlags() & bmdFrameHasNoInputSource)) return S_OK;
            if (audio) deliver(audio);
            if (frame) deliver(frame);
        }
        return S_OK;
    }

private:
    virtual ~InputCallback() = default;

    void deliver(IDeckLinkVideoInputFrame *frame) {
        BMDTimeValue time = 0, duration = 0;
        void *bytes = nullptr;
        if (frame->GetStreamTime(&time, &duration, kTimeScale) != S_OK || frame->GetBytes(&bytes) != S_OK) return;
        OSType format;
        switch (frame->GetPixelFormat()) {
            case bmdFormat8BitYUV: format = kCVPixelFormatType_422YpCbCr8; break;
            case bmdFormat8BitBGRA: format = kCVPixelFormatType_32BGRA; break;
            default: return;
        }
        CVPixelBufferRef buffer = pool_.copyFrame((const uint8_t *)bytes, frame->GetRowBytes(), frame->GetWidth(), frame->GetHeight(), format, interlaced_);
        if (!buffer) return;
        [sink_ didReceiveVideo:buffer time:double(time) / kTimeScale frameRate:frameRate_];
        CVPixelBufferRelease(buffer);
    }

    void deliver(IDeckLinkAudioInputPacket *packet) {
        BMDTimeValue time = 0;
        void *bytes = nullptr;
        long frames = packet->GetSampleFrameCount();
        if (frames <= 0 || packet->GetPacketTime(&time, kTimeScale) != S_OK || packet->GetBytes(&bytes) != S_OK) return;
        samples_.resize(frames * 2);
        sr_pick_channels(samples_.data(), (const int32_t *)bytes, channels_, left_, right_, frames);
        [sink_ didReceiveAudio:samples_.data() frames:frames sampleRate:48000 time:double(time) / kTimeScale];
    }

    std::atomic<ULONG> references_{1};
    IDeckLinkInput *input_; // kept alive by SRDeckLinkSource, which stops the streams first
    id<SRCaptureSink> sink_;
    bool detects_;
    uint32_t channels_, left_, right_;
    std::atomic<bool> interlaced_{false};
    std::atomic<double> frameRate_{30};
    FramePool pool_;
    std::vector<float> samples_;
};

} // namespace

@implementation SRDeckLinkMode
- (instancetype)initWithIdentifier:(uint32_t)identifier name:(NSString *)name {
    if ((self = [super init])) {
        _identifier = identifier;
        _name = [name copy];
    }
    return self;
}
@end

@implementation SRDeckLinkSource {
    NSString *_name;
    uint32_t _mode;
    uint32_t _left, _right;
    IDeckLinkInput *_input;
    InputCallback *_callback;
}

+ (BOOL)isDriverInstalled {
    // Creating an iterator first makes the SDK look for the driver.
    IDeckLinkIterator *iterator = CreateDeckLinkIteratorInstance();
    if (iterator) iterator->Release();
    return iterator != nullptr;
}

+ (NSArray<NSString *> *)deviceNames {
    NSMutableArray *names = [NSMutableArray array];
    forEachInput(^bool(IDeckLink *device, IDeckLinkInput *) {
        [names addObject:deviceName(device)];
        return true;
    });
    return names;
}

+ (NSArray<SRDeckLinkMode *> *)modesForDevice:(NSString *)name {
    NSMutableArray *modes = [NSMutableArray array];
    forEachInput(^bool(IDeckLink *device, IDeckLinkInput *input) {
        if (![deviceName(device) isEqualToString:name]) return true;
        IDeckLinkDisplayModeIterator *iterator = nullptr;
        if (input->GetDisplayModeIterator(&iterator) != S_OK) return false;
        IDeckLinkDisplayMode *mode = nullptr;
        while (iterator->Next(&mode) == S_OK) {
            CFStringRef title = nullptr;
            if (mode->GetName(&title) == S_OK && title)
                [modes addObject:[[SRDeckLinkMode alloc] initWithIdentifier:mode->GetDisplayMode() name:CFBridgingRelease(title)]];
            mode->Release();
        }
        iterator->Release();
        return false;
    });
    return modes;
}

+ (NSInteger)audioChannelsForDevice:(NSString *)name {
    __block NSInteger count = 2;
    forEachInput(^bool(IDeckLink *device, IDeckLinkInput *) {
        if (![deviceName(device) isEqualToString:name]) return true;
        count = MIN(MAX((NSInteger)numberAttribute(device, BMDDeckLinkMaximumAudioChannels, 2), 2), kMostChannels);
        return false;
    });
    return count;
}

- (instancetype)initWithDeviceName:(NSString *)name mode:(uint32_t)mode leftChannel:(NSInteger)left rightChannel:(NSInteger)right {
    if ((self = [super init])) {
        _name = [name copy];
        _mode = mode;
        _left = (uint32_t)MIN(MAX(left, 1), kMostChannels);
        _right = (uint32_t)MIN(MAX(right, 1), kMostChannels);
    }
    return self;
}

- (void)dealloc {
    [self stop];
}

- (BOOL)startWithSink:(id<SRCaptureSink>)sink error:(NSError **)error {
    [self stop];
    if (!SRDeckLinkSource.isDriverInstalled) {
        if (error) *error = SRMakeError(@"Blackmagic Desktop Video isn't installed on this Mac.");
        return NO;
    }
    __block IDeckLinkInput *found = nullptr;
    __block bool detects = false;
    NSString *wanted = _name;
    forEachInput(^bool(IDeckLink *device, IDeckLinkInput *input) {
        if (![deviceName(device) isEqualToString:wanted]) return true;
        input->AddRef();
        found = input;
        detects = boolAttribute(device, BMDDeckLinkSupportsInputFormatDetection, false);
        return false;
    });
    if (!found) {
        if (error) *error = SRMakeError([NSString stringWithFormat:@"“%@” isn't connected. Check its cable and power.", _name]);
        return NO;
    }
    if (!detects && _mode == 0) {
        found->Release();
        if (error) *error = SRMakeError(@"This device can't detect the video format by itself. Choose the format in Settings.");
        return NO;
    }
    _input = found;
    bool automatic = detects && _mode == 0;
    BMDDisplayMode startMode = _mode ? _mode : bmdModeHD1080p2997;
    // The card offers only these numbers of channels.
    uint32_t last = MAX(_left, _right), channels = last <= 2 ? 2 : last <= 8 ? 8 : 16;
    _callback = new InputCallback(_input, sink, automatic, channels, _left, _right);

    IDeckLinkDisplayModeIterator *iterator = nullptr;
    if (_input->GetDisplayModeIterator(&iterator) == S_OK) {
        IDeckLinkDisplayMode *mode = nullptr;
        while (iterator->Next(&mode) == S_OK) {
            if (mode->GetDisplayMode() == startMode) _callback->setMode(mode);
            mode->Release();
        }
        iterator->Release();
    }

    _input->SetCallback(_callback);
    HRESULT result = _input->EnableVideoInput(startMode, bmdFormat8BitYUV, automatic ? bmdVideoInputEnableFormatDetection : bmdVideoInputFlagDefault);
    if (result == S_OK && _input->EnableAudioInput(bmdAudioSampleRate48kHz, bmdAudioSampleType32bitInteger, channels) != S_OK) {
        [self stop];
        if (error) *error = SRMakeError(channels == 2
            ? [NSString stringWithFormat:@"“%@” wouldn't start its sound. Another app may be using it.", _name]
            : [NSString stringWithFormat:@"“%@” doesn't offer sound channel %u. Choose the channels again in Settings > Sound.", _name, last]);
        return NO;
    }
    if (result == S_OK) result = _input->StartStreams();
    if (result != S_OK) {
        [self stop];
        if (error) *error = SRMakeError([NSString stringWithFormat:@"“%@” wouldn't start. Another app may be using it.", _name]);
        return NO;
    }
    return YES;
}

- (void)stop {
    if (_input) {
        _input->StopStreams();
        _input->SetCallback(nullptr);
        _input->DisableAudioInput();
        _input->DisableVideoInput();
    }
    releaseAndClear(_input);
    releaseAndClear(_callback);
}
@end
