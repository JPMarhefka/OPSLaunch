// SPDX-License-Identifier: BSD-3-Clause
// OPSLaunch bridge for the pinned OpenEXR 3.5.3 Core C API.

#ifndef OPS_OPENEXR_DECODER_H
#define OPS_OPENEXR_DECODER_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum {
    OPS_OPENEXR_PIXEL_HALF = 2,
    OPS_OPENEXR_PIXEL_FLOAT = 4
};

enum {
    OPS_OPENEXR_CHANNEL_RGB = 3,
    OPS_OPENEXR_CHANNEL_RGBA = 4,
    OPS_OPENEXR_CHANNEL_Y = 1
};

/// Header/layout facts read from the same authenticated immutable EXR bytes
/// that are later passed to `ops_openexr_decode_rgba`.  The interop ID is
/// copied as a bounded UTF-8 byte string; an absent ID is represented by a
/// zero length. Unknown IDs are retained for the Swift policy layer to reject
/// or explicitly handle rather than being guessed as sRGB.
typedef struct {
    int32_t width;
    int32_t height;
    int32_t data_window_min_x;
    int32_t data_window_min_y;
    int32_t pixel_bytes;
    int32_t channel_kind;
    int32_t compression;
    int32_t color_interop_id_length;
    char color_interop_id[64];
} ops_openexr_metadata_t;

int ops_openexr_inspect_metadata(
    const uint8_t* bytes,
    size_t length,
    ops_openexr_metadata_t* metadata,
    char* error_message,
    size_t error_capacity);

/// Decodes one authenticated immutable EXR byte sequence into tightly packed
/// R,G,B,A scanlines. The output element type is exactly the source HALF or
/// FLOAT type; no color transfer, clamp, premultiply, or mip generation is
/// performed here.
int ops_openexr_decode_rgba(
    const uint8_t* bytes,
    size_t length,
    void** output_bytes,
    size_t* output_length,
    int32_t* width,
    int32_t* height,
    int32_t* data_window_min_x,
    int32_t* data_window_min_y,
    int32_t* pixel_bytes,
    int32_t* channel_kind,
    int32_t* compression,
    char* error_message,
    size_t error_capacity);

void ops_openexr_free(void* bytes);

#ifdef __cplusplus
}
#endif

#endif
