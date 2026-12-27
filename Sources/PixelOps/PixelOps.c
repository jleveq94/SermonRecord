#include "PixelOps.h"
#include <string.h>

enum { COMB_THRESHOLD = 10 };

void sr_deinterlace(uint8_t *pixels, size_t bytes_per_row, size_t row_length, size_t height) {
    for (size_t y = 1; y < height; y += 2) {
        uint8_t *restrict cur = pixels + y * bytes_per_row;
        const uint8_t *above = cur - bytes_per_row;
        const uint8_t *below = (y + 1 < height) ? cur + bytes_per_row : above;
        for (size_t x = 0; x < row_length; x++) {
            int a = above[x], b = below[x], c = cur[x];
            int lo = (a < b ? a : b) - COMB_THRESHOLD;
            int hi = (a > b ? a : b) + COMB_THRESHOLD;
            cur[x] = (uint8_t)((c < lo || c > hi) ? (a + b + 1) >> 1 : c);
        }
    }
}

void sr_copy_rows(uint8_t *dst, size_t dst_stride, const uint8_t *src, size_t src_stride, size_t row_length, size_t height) {
    if (dst_stride == src_stride && row_length == src_stride) {
        memcpy(dst, src, row_length * height);
        return;
    }
    for (size_t y = 0; y < height; y++) memcpy(dst + y * dst_stride, src + y * src_stride, row_length);
}

void sr_fill_uyvy(uint8_t *dst, size_t dst_stride, size_t x, size_t y, size_t width, size_t height, uint8_t luma) {
    if (!width || !height) return;
    uint8_t *first = dst + y * dst_stride + x * 2;
    for (size_t i = 0; i < width; i++) {
        first[i * 2] = 128;
        first[i * 2 + 1] = luma;
    }
    for (size_t row = 1; row < height; row++) memcpy(first + row * dst_stride, first, width * 2);
}

void sr_place_uyvy(uint8_t *dst, size_t dst_stride, size_t x, size_t y, const uint8_t *src, size_t src_stride, size_t width, size_t height) {
    sr_copy_rows(dst + y * dst_stride + x * 2, dst_stride, src, src_stride, width * 2, height);
}

void sr_pick_channels(float *dst, const int32_t *src, size_t channels, size_t left, size_t right, size_t frames) {
    for (size_t i = 0; i < frames; i++) {
        dst[i * 2] = (float)src[i * channels + left - 1] / 2147483648.0f;
        dst[i * 2 + 1] = (float)src[i * channels + right - 1] / 2147483648.0f;
    }
}
