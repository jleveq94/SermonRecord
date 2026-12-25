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

#ifdef __cplusplus
}
#endif
#endif
