#ifndef PIXEL_OPS_H
#define PIXEL_OPS_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

/// Removes interlacing "combing" in place from an 8-bit packed image. Still areas keep full detail; in moving
/// areas, lines of the second field that disagree with their neighbours are rebuilt from the first field.
void sr_deinterlace(uint8_t *pixels, size_t bytes_per_row, size_t row_length, size_t height);

/// Copies an image whose rows may be padded differently in source and destination.
void sr_copy_rows(uint8_t *dst, size_t dst_stride, const uint8_t *src, size_t src_stride, size_t row_length, size_t height);

/// Fills a rectangle of an 8-bit UYVY image. `x` and `width` must be even.
void sr_fill_uyvy(uint8_t *dst, size_t dst_stride, size_t x, size_t y, size_t width, size_t height, uint8_t luma);

/// Copies a UYVY image into another at the given position. `x` and `width` must be even.
void sr_place_uyvy(uint8_t *dst, size_t dst_stride, size_t x, size_t y, const uint8_t *src, size_t src_stride, size_t width, size_t height);

/// Takes two channels, numbered from 1, out of interleaved 32-bit sound with `channels` channels, as left and right in the range -1…1.
void sr_pick_channels(float *dst, const int32_t *src, size_t channels, size_t left, size_t right, size_t frames);

#ifdef __cplusplus
}
#endif
#endif
