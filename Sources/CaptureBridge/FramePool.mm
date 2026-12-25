#import "FramePool.h"
#import "PixelOps.h"

NSError *SRMakeError(NSString *message) {
    return [NSError errorWithDomain:@"SermonRecord.Capture" code:1 userInfo:@{NSLocalizedDescriptionKey : message}];
}

CVPixelBufferRef FramePool::copyFrame(const uint8_t *src, size_t srcStride, size_t width, size_t height, OSType format, bool interlaced) {
    if (!src || !width || !height) return nullptr;
    if (!pool_ || width != width_ || height != height_ || format != format_) {
        CVPixelBufferPoolRelease(pool_);
        pool_ = nullptr;
        NSDictionary *attributes = @{
            (id)kCVPixelBufferPixelFormatTypeKey : @(format),
            (id)kCVPixelBufferWidthKey : @(width),
            (id)kCVPixelBufferHeightKey : @(height),
            (id)kCVPixelBufferIOSurfacePropertiesKey : @{},
        };
        if (CVPixelBufferPoolCreate(kCFAllocatorDefault, nullptr, (__bridge CFDictionaryRef)attributes, &pool_) != kCVReturnSuccess) return nullptr;
        width_ = width;
        height_ = height;
        format_ = format;
    }
    // If the encoder falls behind, drop frames rather than use up all of the Mac's memory.
    NSDictionary *limit = @{(id)kCVPixelBufferPoolAllocationThresholdKey : @60};
    CVPixelBufferRef buffer = nullptr;
    if (CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(kCFAllocatorDefault, pool_, (__bridge CFDictionaryRef)limit, &buffer) != kCVReturnSuccess) return nullptr;

    CVPixelBufferLockBaseAddress(buffer, 0);
    uint8_t *dst = (uint8_t *)CVPixelBufferGetBaseAddress(buffer);
    size_t dstStride = CVPixelBufferGetBytesPerRow(buffer);
    size_t rowLength = width * (format == kCVPixelFormatType_32BGRA ? 4 : 2);
    sr_copy_rows(dst, dstStride, src, srcStride, rowLength, height);
    if (interlaced) sr_deinterlace(dst, dstStride, rowLength, height);
    CVPixelBufferUnlockBaseAddress(buffer, 0);

    bool hd = height >= 720;
    CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, hd ? kCVImageBufferColorPrimaries_ITU_R_709_2 : kCVImageBufferColorPrimaries_SMPTE_C, kCVAttachmentMode_ShouldPropagate);
    CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, kCVAttachmentMode_ShouldPropagate);
    CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, hd ? kCVImageBufferYCbCrMatrix_ITU_R_709_2 : kCVImageBufferYCbCrMatrix_ITU_R_601_4, kCVAttachmentMode_ShouldPropagate);
    return buffer;
}
