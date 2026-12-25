#import "CaptureBridge.h"
#import "FramePool.h"
#include <atomic>
#include <dlfcn.h>
#include <mach/mach_time.h>
#include <vector>
#import "Processing.NDI.Lib.h"

namespace {

/// The NDI functions used here, found at run time so the app also opens on Macs without NDI.
struct NDI {
    decltype(&NDIlib_initialize) initialize = nullptr;
    decltype(&NDIlib_find_create_v2) findCreate = nullptr;
    decltype(&NDIlib_find_get_current_sources) findSources = nullptr;
    decltype(&NDIlib_recv_create_v3) recvCreate = nullptr;
    decltype(&NDIlib_recv_destroy) recvDestroy = nullptr;
    decltype(&NDIlib_recv_capture_v2) recvCapture = nullptr;
    decltype(&NDIlib_recv_free_video_v2) freeVideo = nullptr;
    decltype(&NDIlib_recv_free_audio_v2) freeAudio = nullptr;

    bool load(const char *path) {
        void *handle = dlopen(path, RTLD_NOW | RTLD_LOCAL);
        if (!handle) return false;
        bool ok = find(handle, "NDIlib_initialize", initialize) && find(handle, "NDIlib_find_create_v2", findCreate) &&
                  find(handle, "NDIlib_find_get_current_sources", findSources) && find(handle, "NDIlib_recv_create_v3", recvCreate) &&
                  find(handle, "NDIlib_recv_destroy", recvDestroy) && find(handle, "NDIlib_recv_capture_v2", recvCapture) &&
                  find(handle, "NDIlib_recv_free_video_v2", freeVideo) && find(handle, "NDIlib_recv_free_audio_v2", freeAudio);
        return ok && initialize();
    }

private:
    template <typename F> static bool find(void *handle, const char *name, F &out) {
        out = reinterpret_cast<F>(dlsym(handle, name));
        return out != nullptr;
    }
};

/// Returns null when no NDI runtime is installed. Looks again on later calls, so installing it doesn't need a relaunch.
const NDI *ndi() {
    static NDI library;
    static bool loaded = false;
    @synchronized([SRNDISource class]) {
        if (loaded) return &library;
        NSMutableArray<NSString *> *folders = [NSMutableArray array];
        if (NSString *own = NSBundle.mainBundle.privateFrameworksPath) [folders addObject:own];
        NSDictionary *environment = NSProcessInfo.processInfo.environment;
        for (NSString *key in @[ @"NDI_RUNTIME_DIR_V6", @"NDI_RUNTIME_DIR_V5" ])
            if (environment[key]) [folders addObject:environment[key]];
        [folders addObjectsFromArray:@[
            @"/usr/local/lib", @"/opt/homebrew/lib", @"/Library/NDI SDK for Apple/lib/macOS",
            @"/Applications/NDI Video Monitor.app/Contents/Frameworks", @"/Applications/NDI Scan Converter.app/Contents/Frameworks"
        ]];
        for (NSString *folder in folders) {
            for (NSString *file in @[ @"libndi.dylib", @"libndi.6.dylib", @"libndi.5.dylib", @"libndi.4.dylib", @"libndi_advanced.dylib" ]) {
                NSString *path = [folder stringByAppendingPathComponent:file];
                if ([NSFileManager.defaultManager fileExistsAtPath:path] && library.load(path.fileSystemRepresentation)) {
                    loaded = true;
                    return &library;
                }
            }
        }
        return nullptr;
    }
}

double seconds(int64_t timestamp) {
    if (timestamp != NDIlib_recv_timestamp_undefined && timestamp > 0) return double(timestamp) / 1e7;
    return double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9;
}

} // namespace

@implementation SRNDISource {
    NSString *_name;
    std::atomic<bool> _running;
    dispatch_group_t _group;
}

+ (BOOL)isRuntimeInstalled {
    return ndi() != nullptr;
}

+ (NSArray<NSString *> *)sourceNames {
    const NDI *lib = ndi();
    if (!lib) return @[];
    static NDIlib_find_instance_t finder = nullptr;
    NSMutableArray *names = [NSMutableArray array];
    @synchronized(self) {
        if (!finder) {
            NDIlib_find_create_t settings; // includes sources on this Mac
            finder = lib->findCreate(&settings);
        }
        if (!finder) return @[];
        uint32_t count = 0;
        const NDIlib_source_t *sources = lib->findSources(finder, &count);
        for (uint32_t i = 0; i < count; i++) {
            NSString *name = sources[i].p_ndi_name ? @(sources[i].p_ndi_name) : nil;
            if (name) [names addObject:name];
        }
    }
    return [names sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
}

- (instancetype)initWithSourceName:(NSString *)name {
    if ((self = [super init])) {
        _name = [name copy];
        _running = false;
        _group = dispatch_group_create();
    }
    return self;
}

- (BOOL)startWithSink:(id<SRCaptureSink>)sink error:(NSError **)error {
    [self stop];
    const NDI *lib = ndi();
    if (!lib) {
        if (error) *error = SRMakeError(@"The NDI software isn't installed on this Mac.");
        return NO;
    }
    NDIlib_recv_create_v3_t settings;
    settings.source_to_connect_to.p_ndi_name = _name.UTF8String;
    settings.color_format = NDIlib_recv_color_format_UYVY_BGRA;
    settings.bandwidth = NDIlib_recv_bandwidth_highest;
    settings.allow_video_fields = false; // NDI removes interlacing for us
    settings.p_ndi_name = "SermonRecord";
    NDIlib_recv_instance_t receiver = lib->recvCreate(&settings);
    if (!receiver) {
        if (error) *error = SRMakeError(@"NDI couldn't start receiving.");
        return NO;
    }
    // The receiver reconnects by itself if the source goes away and returns.
    _running = true;
    dispatch_group_enter(_group);
    dispatch_group_t group = _group;
    NSThread *thread = [[NSThread alloc] initWithBlock:^{
        [self receiveFrom:receiver library:lib sink:sink];
        lib->recvDestroy(receiver);
        dispatch_group_leave(group);
    }];
    thread.name = @"NDI receive";
    thread.qualityOfService = NSQualityOfServiceUserInteractive;
    [thread start];
    return YES;
}

- (void)stop {
    _running = false;
    dispatch_group_wait(_group, DISPATCH_TIME_FOREVER);
}

- (void)receiveFrom:(NDIlib_recv_instance_t)receiver library:(const NDI *)lib sink:(id<SRCaptureSink>)sink {
    FramePool pool;
    std::vector<float> samples;
    while (_running) {
        @autoreleasepool {
            NDIlib_video_frame_v2_t video;
            NDIlib_audio_frame_v2_t audio;
            switch (lib->recvCapture(receiver, &video, &audio, nullptr, 100)) {
                case NDIlib_frame_type_video: {
                    bool bgra = video.FourCC == NDIlib_FourCC_type_BGRA || video.FourCC == NDIlib_FourCC_type_BGRX;
                    if (bgra || video.FourCC == NDIlib_FourCC_type_UYVY || video.FourCC == NDIlib_FourCC_type_UYVA) {
                        size_t stride = video.line_stride_in_bytes ? video.line_stride_in_bytes : video.xres * (bgra ? 4 : 2);
                        CVPixelBufferRef buffer = pool.copyFrame(video.p_data, stride, video.xres, video.yres,
                                                                 bgra ? kCVPixelFormatType_32BGRA : kCVPixelFormatType_422YpCbCr8, false);
                        if (buffer) {
                            double rate = video.frame_rate_D > 0 ? double(video.frame_rate_N) / video.frame_rate_D : 30;
                            [sink didReceiveVideo:buffer time:seconds(video.timestamp) frameRate:rate];
                            CVPixelBufferRelease(buffer);
                        }
                    }
                    lib->freeVideo(receiver, &video);
                    break;
                }
                case NDIlib_frame_type_audio: {
                    if (audio.no_channels > 0 && audio.no_samples > 0 && audio.p_data) {
                        const float *left = audio.p_data;
                        const float *right = audio.no_channels > 1
                            ? (const float *)((const uint8_t *)audio.p_data + audio.channel_stride_in_bytes) : left;
                        samples.resize(audio.no_samples * 2);
                        for (int i = 0; i < audio.no_samples; i++) {
                            samples[i * 2] = left[i];
                            samples[i * 2 + 1] = right[i];
                        }
                        [sink didReceiveAudio:samples.data() frames:audio.no_samples sampleRate:audio.sample_rate time:seconds(audio.timestamp)];
                    }
                    lib->freeAudio(receiver, &audio);
                    break;
                }
                default: break;
            }
        }
    }
}
@end
