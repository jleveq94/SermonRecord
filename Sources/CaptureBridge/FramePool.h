#pragma once
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>

NSError *SRMakeError(NSString *message);

/// Recycles pixel buffers so that 4K capture doesn't allocate a new frame each time.
class FramePool {
public:
    ~FramePool() { CVPixelBufferPoolRelease(pool_); }
    /// Copies an image into a recycled buffer tagged with its colour space. The caller releases the result.
    CVPixelBufferRef copyFrame(const uint8_t *src, size_t srcStride, size_t width, size_t height, OSType format, bool interlaced);

private:
    CVPixelBufferPoolRef pool_ = nullptr;
    size_t width_ = 0, height_ = 0;
    OSType format_ = 0;
};
