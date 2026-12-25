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
