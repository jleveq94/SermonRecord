#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Receives frames on the capture SDK's own threads. Times are in seconds on the device's clock.
NS_SWIFT_NAME(CaptureSink)
@protocol SRCaptureSink <NSObject>
- (void)didReceiveVideo:(CVPixelBufferRef)pixelBuffer time:(double)time frameRate:(double)frameRate;
/// Interleaved stereo samples in the range -1…1.
- (void)didReceiveAudio:(const float *)samples frames:(NSInteger)frames sampleRate:(double)sampleRate time:(double)time;
/// The device's clock restarted, for example after a change of video format.
- (void)clockDidRestart;
@end

NS_SWIFT_NAME(CaptureSource)
@protocol SRCaptureSource <NSObject>
- (BOOL)startWithSink:(id<SRCaptureSink>)sink error:(NSError **)error;
/// Returns once no more frames will be delivered.
- (void)stop;
@end

/// A Blackmagic video format, for the few devices that can't detect the incoming format themselves.
NS_SWIFT_NAME(DeckLinkMode)
@interface SRDeckLinkMode : NSObject
@property (nonatomic, readonly) uint32_t identifier;
@property (nonatomic, readonly, copy) NSString *name;
@end

NS_SWIFT_NAME(DeckLinkSource)
@interface SRDeckLinkSource : NSObject <SRCaptureSource>
@property (class, nonatomic, readonly) BOOL isDriverInstalled;
+ (NSArray<NSString *> *)deviceNames;
+ (NSArray<SRDeckLinkMode *> *)modesForDevice:(NSString *)name;
/// How many channels of sound can be received along with the video, at most 16.
+ (NSInteger)audioChannelsForDevice:(NSString *)name;
/// `mode` 0 means automatic. Sound channels are numbered from 1.
- (instancetype)initWithDeviceName:(NSString *)name mode:(uint32_t)mode leftChannel:(NSInteger)left rightChannel:(NSInteger)right;
@end

NS_SWIFT_NAME(NDISource)
@interface SRNDISource : NSObject <SRCaptureSource>
@property (class, nonatomic, readonly) BOOL isRuntimeInstalled;
/// Sources found on the network so far. The first call starts looking, so results appear after a few seconds.
+ (NSArray<NSString *> *)sourceNames;
- (instancetype)initWithSourceName:(NSString *)name;
@end

NS_ASSUME_NONNULL_END
