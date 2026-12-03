// SPDX-License-Identifier: BSD-3-Clause
// Copyright Contributors to the OpenEXR Project for vendored Core sources.

#include "ops_openexr_decoder.h"
#include "openexr.h"

#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    const uint8_t* bytes;
    size_t length;
    char* error_message;
    size_t error_capacity;
} ops_exr_reader_t;

static void
ops_set_error(ops_exr_reader_t* reader, const char* message)
{
    if (reader == NULL || reader->error_message == NULL || reader->error_capacity == 0)
        return;
    if (message == NULL) message = "OpenEXR decode failed";
    snprintf(reader->error_message, reader->error_capacity, "%s", message);
}

static void
ops_error_handler(exr_const_context_t context, int code, const char* message)
{
    ops_exr_reader_t* reader = NULL;
    if (context != NULL) (void) exr_get_user_data(context, (void**) &reader);
    if (reader == NULL) return;
    if (message == NULL) {
        char fallback[64];
        snprintf(fallback, sizeof(fallback), "OpenEXR error %d", code);
        ops_set_error(reader, fallback);
    } else {
        ops_set_error(reader, message);
    }
}

static int64_t
ops_read_callback(exr_const_context_t context, void* userdata, void* buffer,
                  uint64_t size, uint64_t offset,
                  exr_stream_error_func_ptr_t error_callback)
{
    (void) context;
    ops_exr_reader_t* reader = (ops_exr_reader_t*) userdata;
    if (reader == NULL || buffer == NULL || offset > reader->length ||
        size > (uint64_t) (reader->length - (size_t) offset)) {
        if (error_callback != NULL) error_callback(context, EXR_ERR_READ_IO, "immutable EXR read outside authenticated bytes");
        ops_set_error(reader, "immutable EXR read outside authenticated bytes");
        return -1;
    }
    memcpy(buffer, reader->bytes + (size_t) offset, (size_t) size);
    return (int64_t) size;
}

static int64_t
ops_size_callback(exr_const_context_t context, void* userdata)
{
    (void) context;
    const ops_exr_reader_t* reader = (const ops_exr_reader_t*) userdata;
    return reader == NULL ? -1 : (int64_t) reader->length;
}

static int
ops_equals(const exr_attr_string_t* value, const char* expected)
{
    const size_t expected_length = strlen(expected);
    return value != NULL && value->str != NULL && value->length == (int32_t) expected_length &&
        memcmp(value->str, expected, expected_length) == 0;
}

static int
ops_mul_size(size_t a, size_t b, size_t* result)
{
    if (a != 0 && b > SIZE_MAX / a) return 0;
    *result = a * b;
    return 1;
}

static int
ops_channel_index(const exr_decode_pipeline_t* decoder, const char* name)
{
    for (int index = 0; index < decoder->channel_count; ++index) {
        if (decoder->channels[index].channel_name != NULL &&
            strcmp(decoder->channels[index].channel_name, name) == 0)
            return index;
    }
    return -1;
}

static void
ops_copy_sample(uint8_t* destination, const uint8_t* source, int bytes_per_element)
{
    memcpy(destination, source, (size_t) bytes_per_element);
}

int
ops_openexr_decode_rgba(const uint8_t* bytes, size_t length, void** output_bytes,
                        size_t* output_length, int32_t* width, int32_t* height,
                        int32_t* data_window_min_x, int32_t* data_window_min_y,
                        int32_t* pixel_bytes, int32_t* channel_kind,
                        int32_t* compression, char* error_message,
                        size_t error_capacity)
{
    if (output_bytes != NULL) *output_bytes = NULL;
    if (output_length != NULL) *output_length = 0;
    if (error_message != NULL && error_capacity > 0) error_message[0] = '\0';
    if (bytes == NULL || length == 0 || output_bytes == NULL || output_length == NULL ||
        width == NULL || height == NULL || data_window_min_x == NULL || data_window_min_y == NULL ||
        pixel_bytes == NULL || channel_kind == NULL || compression == NULL) {
        if (error_message != NULL && error_capacity > 0)
            snprintf(error_message, error_capacity, "%s", "invalid OpenEXR decoder arguments");
        return 0;
    }

    ops_exr_reader_t reader = { bytes, length, error_message, error_capacity };
    exr_context_initializer_t initializer = EXR_DEFAULT_CONTEXT_INITIALIZER;
    initializer.error_handler_fn = &ops_error_handler;
    initializer.user_data = &reader;
    initializer.read_fn = &ops_read_callback;
    initializer.size_fn = &ops_size_callback;
    initializer.max_image_width = 8192;
    initializer.max_image_height = 8192;
    initializer.max_tile_width = 8192;
    initializer.max_tile_height = 8192;

    exr_context_t context = NULL;
    const exr_result_t start_result = exr_start_read(&context, "OPSLaunch authenticated EXR", &initializer);
    if (start_result != EXR_ERR_SUCCESS) {
        char message[128];
        snprintf(message, sizeof(message), "OpenEXR Core could not start read (%d)", start_result);
        ops_set_error(&reader, message);
        goto failure;
    }

    int part_count = 0;
    exr_storage_t storage = EXR_STORAGE_UNKNOWN;
    exr_lineorder_t line_order = EXR_LINEORDER_LAST_TYPE;
    exr_compression_t file_compression = EXR_COMPRESSION_LAST_TYPE;
    exr_attr_box2i_t data_window;
    const exr_attr_chlist_t* channels = NULL;
    int32_t chunk_count = 0;
    int32_t scanlines_per_chunk = 0;
    if (exr_get_count(context, &part_count) != EXR_ERR_SUCCESS || part_count != 1 ||
        exr_get_storage(context, 0, &storage) != EXR_ERR_SUCCESS || storage != EXR_STORAGE_SCANLINE ||
        exr_get_lineorder(context, 0, &line_order) != EXR_ERR_SUCCESS || line_order == EXR_LINEORDER_RANDOM_Y ||
        exr_get_compression(context, 0, &file_compression) != EXR_ERR_SUCCESS ||
        file_compression >= EXR_COMPRESSION_LAST_TYPE ||
        exr_get_data_window(context, 0, &data_window) != EXR_ERR_SUCCESS ||
        exr_get_channels(context, 0, &channels) != EXR_ERR_SUCCESS || channels == NULL ||
        exr_get_chunk_count(context, 0, &chunk_count) != EXR_ERR_SUCCESS || chunk_count <= 0 ||
        exr_get_scanlines_per_chunk(context, 0, &scanlines_per_chunk) != EXR_ERR_SUCCESS || scanlines_per_chunk <= 0)
        { ops_set_error(&reader, "unsupported EXR metadata: expected one scanline part and supported chunking"); goto failure_context; }

    const int64_t width64 = (int64_t) data_window.max.x - data_window.min.x + 1;
    const int64_t height64 = (int64_t) data_window.max.y - data_window.min.y + 1;
    if (width64 <= 0 || height64 <= 0 || width64 > 8192 || height64 > 8192 ||
        channels->num_channels < 1 || channels->num_channels > 4)
        { ops_set_error(&reader, "unsupported EXR dimensions or channel count"); goto failure_context; }

    int source_pixel_bytes = 0;
    int source_kind = OPS_OPENEXR_CHANNEL_Y;
    int red_channel = -1;
    int green_channel = -1;
    int blue_channel = -1;
    int alpha_channel = -1;
    int luminance_channel = -1;
    for (int index = 0; index < channels->num_channels; ++index) {
        const exr_attr_chlist_entry_t* entry = channels->entries + index;
        if (entry->x_sampling != 1 || entry->y_sampling != 1 ||
            (entry->pixel_type != EXR_PIXEL_HALF && entry->pixel_type != EXR_PIXEL_FLOAT))
            { ops_set_error(&reader, "unsupported EXR channel type or sampling"); goto failure_context; }
        const int entry_bytes = entry->pixel_type == EXR_PIXEL_HALF ? 2 : 4;
        if (source_pixel_bytes == 0) source_pixel_bytes = entry_bytes;
        if (entry_bytes != source_pixel_bytes) { ops_set_error(&reader, "mixed EXR channel element sizes"); goto failure_context; }
        if (ops_equals(&entry->name, "R")) red_channel = index;
        else if (ops_equals(&entry->name, "G")) green_channel = index;
        else if (ops_equals(&entry->name, "B")) blue_channel = index;
        else if (ops_equals(&entry->name, "A")) alpha_channel = index;
        else if (ops_equals(&entry->name, "Y")) luminance_channel = index;
        else { ops_set_error(&reader, "unsupported EXR channel name"); goto failure_context; }
    }
    if (luminance_channel >= 0) {
        if (channels->num_channels != 1 || red_channel >= 0 || green_channel >= 0 || blue_channel >= 0 || alpha_channel >= 0)
            { ops_set_error(&reader, "unsupported EXR Y channel layout"); goto failure_context; }
        source_kind = OPS_OPENEXR_CHANNEL_Y;
    } else if (red_channel >= 0 && green_channel >= 0 && blue_channel >= 0) {
        if (channels->num_channels != (alpha_channel >= 0 ? 4 : 3)) { ops_set_error(&reader, "unsupported EXR RGB channel layout"); goto failure_context; }
        source_kind = alpha_channel >= 0 ? OPS_OPENEXR_CHANNEL_RGBA : OPS_OPENEXR_CHANNEL_RGB;
    } else {
        { ops_set_error(&reader, "EXR is missing a complete RGB or Y channel set"); goto failure_context; }
    }

    size_t pixel_count = 0;
    size_t output_pixels_bytes = 0;
    size_t output_size = 0;
    if (!ops_mul_size((size_t) width64, (size_t) height64, &pixel_count) ||
        !ops_mul_size(pixel_count, 4u, &output_pixels_bytes) ||
        !ops_mul_size(output_pixels_bytes, (size_t) source_pixel_bytes, &output_size) ||
        output_size > (size_t) 512 * 1024 * 1024)
        { ops_set_error(&reader, "EXR output allocation size overflow or limit exceeded"); goto failure_context; }
    uint8_t* output = (uint8_t*) calloc(1, output_size);
    if (output == NULL) goto failure_context;

    // OpenEXR Core's chunk table is addressed by logical ascending data-window
    // Y for both file line orders.  The decoder likewise writes each chunk's
    // scanlines at start_y + local_y; line_order controls file ordering inside
    // the codec, not the public output row orientation.
    const int64_t data_window_end_y = (int64_t) data_window.max.y + 1;
    int64_t expected_chunk_y = data_window.min.y;
    int32_t query_y = data_window.min.y;
    for (int32_t chunk_index = 0; chunk_index < chunk_count; ++chunk_index) {
        exr_chunk_info_t chunk;
        const exr_result_t chunk_result = exr_read_scanline_chunk_info(context, 0, query_y, &chunk);
        if (chunk_result != EXR_ERR_SUCCESS) {
            char message[128];
            snprintf(message, sizeof(message), "EXR scanline chunk query failed (%d)", chunk_result);
            ops_set_error(&reader, message);
            free(output);
            goto failure_context;
        }
        if (chunk.type != EXR_STORAGE_SCANLINE) {
            ops_set_error(&reader, "EXR chunk is not a scanline chunk");
            free(output);
            goto failure_context;
        }
        if (chunk.width != width64 || chunk.height <= 0) {
            char message[128];
            snprintf(message, sizeof(message), "EXR chunk geometry unsupported (%d x %d)", chunk.width, chunk.height);
            ops_set_error(&reader, message);
            free(output);
            goto failure_context;
        }
        if (chunk.start_x != data_window.min.x) {
            ops_set_error(&reader, "EXR chunk has unsupported data-window X origin");
            free(output);
            goto failure_context;
        }
        const int64_t chunk_end_y = (int64_t) chunk.start_y + (int64_t) chunk.height;
        if ((int64_t) chunk.start_y != expected_chunk_y ||
            chunk_end_y <= (int64_t) chunk.start_y || chunk_end_y > data_window_end_y) {
            ops_set_error(&reader, "EXR chunk has unsupported data-window Y range");
            free(output);
            goto failure_context;
        }

        size_t chunk_pixels = 0;
        size_t plane_bytes = 0;
        if (!ops_mul_size((size_t) chunk.width, (size_t) chunk.height, &chunk_pixels) ||
            !ops_mul_size(chunk_pixels, (size_t) source_pixel_bytes, &plane_bytes)) {
            free(output);
            { ops_set_error(&reader, "EXR scanline chunk allocation overflow"); goto failure_context; }
        }
        uint8_t* planes[4] = { NULL, NULL, NULL, NULL };
        int plane_count = 0;
        for (; plane_count < channels->num_channels; ++plane_count) {
            planes[plane_count] = (uint8_t*) malloc(plane_bytes);
            if (planes[plane_count] == NULL) break;
        }
        if (plane_count != channels->num_channels) {
            for (int index = 0; index < plane_count; ++index) free(planes[index]);
            free(output);
            { ops_set_error(&reader, "EXR scanline chunk allocation failed"); goto failure_context; }
        }

        exr_decode_pipeline_t decoder = EXR_DECODE_PIPELINE_INITIALIZER;
        const exr_result_t initialize_result = exr_decoding_initialize(context, 0, &chunk, &decoder);
        if (initialize_result != EXR_ERR_SUCCESS) {
            for (int index = 0; index < channels->num_channels; ++index) free(planes[index]);
            free(output);
            { ops_set_error(&reader, "OpenEXR Core rejected scanline decoder initialization"); goto failure_context; }
        }
        if (decoder.channel_count != channels->num_channels) {
            exr_decoding_destroy(context, &decoder);
            for (int index = 0; index < channels->num_channels; ++index) free(planes[index]);
            free(output);
            { ops_set_error(&reader, "OpenEXR Core returned an unexpected channel count"); goto failure_context; }
        }
        for (int index = 0; index < decoder.channel_count; ++index) {
            if (decoder.channels[index].width != chunk.width || decoder.channels[index].height != chunk.height ||
                decoder.channels[index].bytes_per_element != source_pixel_bytes ||
                decoder.channels[index].x_samples != 1 || decoder.channels[index].y_samples != 1) {
                exr_decoding_destroy(context, &decoder);
                for (int plane = 0; plane < channels->num_channels; ++plane) free(planes[plane]);
                free(output);
                { ops_set_error(&reader, "OpenEXR Core returned unsupported decoded channel geometry"); goto failure_context; }
            }
            int source_index = -1;
            if (strcmp(decoder.channels[index].channel_name, "R") == 0) source_index = red_channel;
            else if (strcmp(decoder.channels[index].channel_name, "G") == 0) source_index = green_channel;
            else if (strcmp(decoder.channels[index].channel_name, "B") == 0) source_index = blue_channel;
            else if (strcmp(decoder.channels[index].channel_name, "A") == 0) source_index = alpha_channel;
            else if (strcmp(decoder.channels[index].channel_name, "Y") == 0) source_index = luminance_channel;
            if (source_index < 0 || source_index >= channels->num_channels) {
                exr_decoding_destroy(context, &decoder);
                for (int plane = 0; plane < channels->num_channels; ++plane) free(planes[plane]);
                free(output);
                { ops_set_error(&reader, "OpenEXR Core returned an unknown decoded channel"); goto failure_context; }
            }
            decoder.channels[index].decode_to_ptr = planes[source_index];
            decoder.channels[index].user_pixel_stride = source_pixel_bytes;
            decoder.channels[index].user_line_stride = chunk.width * source_pixel_bytes;
            decoder.channels[index].user_bytes_per_element = source_pixel_bytes;
            decoder.channels[index].user_data_type = source_pixel_bytes == 2 ? EXR_PIXEL_HALF : EXR_PIXEL_FLOAT;
        }
        const exr_result_t choose_result = exr_decoding_choose_default_routines(context, 0, &decoder);
        const exr_result_t run_result = choose_result == EXR_ERR_SUCCESS
            ? exr_decoding_run(context, 0, &decoder) : choose_result;
        const exr_result_t destroy_result = exr_decoding_destroy(context, &decoder);
        if (choose_result != EXR_ERR_SUCCESS || run_result != EXR_ERR_SUCCESS || destroy_result != EXR_ERR_SUCCESS) {
            for (int plane = 0; plane < channels->num_channels; ++plane) free(planes[plane]);
            free(output);
            { ops_set_error(&reader, "OpenEXR Core scanline decode failed"); goto failure_context; }
        }

        for (int32_t local_y = 0; local_y < chunk.height; ++local_y) {
            const int32_t source_y = chunk.start_y + local_y;
            const size_t destination_row = (size_t) (source_y - data_window.min.y);
            for (int32_t local_x = 0; local_x < chunk.width; ++local_x) {
                const size_t destination_pixel = (destination_row * (size_t) width64 + (size_t) local_x) * 4u;
                const size_t source_pixel = ((size_t) local_y * (size_t) chunk.width + (size_t) local_x) * (size_t) source_pixel_bytes;
                uint8_t* destination = output + destination_pixel * (size_t) source_pixel_bytes;
                if (source_kind == OPS_OPENEXR_CHANNEL_Y) {
                    const uint8_t* luminance = planes[luminance_channel] + source_pixel;
                    ops_copy_sample(destination, luminance, source_pixel_bytes);
                    ops_copy_sample(destination + source_pixel_bytes, luminance, source_pixel_bytes);
                    ops_copy_sample(destination + source_pixel_bytes * 2u, luminance, source_pixel_bytes);
                    if (source_pixel_bytes == 2) {
                        const uint16_t one = 0x3c00;
                        memcpy(destination + source_pixel_bytes * 3u, &one, sizeof(one));
                    } else {
                        const float one = 1.0f;
                        memcpy(destination + source_pixel_bytes * 3u, &one, sizeof(one));
                    }
                } else {
                    ops_copy_sample(destination, planes[red_channel] + source_pixel, source_pixel_bytes);
                    ops_copy_sample(destination + source_pixel_bytes, planes[green_channel] + source_pixel, source_pixel_bytes);
                    ops_copy_sample(destination + source_pixel_bytes * 2u, planes[blue_channel] + source_pixel, source_pixel_bytes);
                    if (alpha_channel >= 0) {
                        ops_copy_sample(destination + source_pixel_bytes * 3u, planes[alpha_channel] + source_pixel, source_pixel_bytes);
                    } else if (source_pixel_bytes == 2) {
                        const uint16_t one = 0x3c00;
                        memcpy(destination + source_pixel_bytes * 3u, &one, sizeof(one));
                    } else {
                        const float one = 1.0f;
                        memcpy(destination + source_pixel_bytes * 3u, &one, sizeof(one));
                    }
                }
            }
        }
        for (int plane = 0; plane < channels->num_channels; ++plane) free(planes[plane]);
        expected_chunk_y = chunk_end_y;
        if (chunk_index + 1 < chunk_count) {
            if (expected_chunk_y < (int64_t) data_window.min.y || expected_chunk_y >= data_window_end_y ||
                expected_chunk_y > INT32_MAX || expected_chunk_y < INT32_MIN) {
                free(output);
                ops_set_error(&reader, "EXR chunk coverage is incomplete or out of range");
                goto failure_context;
            }
            query_y = (int32_t) expected_chunk_y;
        }
    }

    if (expected_chunk_y != data_window_end_y) {
        free(output);
        ops_set_error(&reader, "EXR chunk coverage is incomplete");
        goto failure_context;
    }

    *output_bytes = output;
    *output_length = output_size;
    *width = (int32_t) width64;
    *height = (int32_t) height64;
    *data_window_min_x = data_window.min.x;
    *data_window_min_y = data_window.min.y;
    *pixel_bytes = source_pixel_bytes;
    *channel_kind = source_kind;
    *compression = file_compression;
    exr_finish(&context);
    return 1;

failure_context:
    exr_finish(&context);
failure:
    if (error_message != NULL && error_capacity > 0 && error_message[0] == '\0')
        snprintf(error_message, error_capacity, "%s", "unsupported or invalid EXR layout");
    return 0;
}

void
ops_openexr_free(void* bytes)
{
    free(bytes);
}

int
ops_openexr_inspect_metadata(const uint8_t* bytes, size_t length,
                             ops_openexr_metadata_t* metadata,
                             char* error_message, size_t error_capacity)
{
    if (metadata != NULL) memset(metadata, 0, sizeof(*metadata));
    if (error_message != NULL && error_capacity > 0) error_message[0] = '\0';
    if (bytes == NULL || length == 0 || metadata == NULL) {
        if (error_message != NULL && error_capacity > 0)
            snprintf(error_message, error_capacity, "%s", "invalid OpenEXR metadata arguments");
        return 0;
    }

    ops_exr_reader_t reader = { bytes, length, error_message, error_capacity };
    exr_context_initializer_t initializer = EXR_DEFAULT_CONTEXT_INITIALIZER;
    initializer.error_handler_fn = &ops_error_handler;
    initializer.user_data = &reader;
    initializer.read_fn = &ops_read_callback;
    initializer.size_fn = &ops_size_callback;
    initializer.max_image_width = 8192;
    initializer.max_image_height = 8192;
    initializer.max_tile_width = 8192;
    initializer.max_tile_height = 8192;

    exr_context_t context = NULL;
    const exr_result_t start_result = exr_start_read(&context, "OPSLaunch authenticated EXR metadata", &initializer);
    if (start_result != EXR_ERR_SUCCESS) {
        char message[128];
        snprintf(message, sizeof(message), "OpenEXR Core could not start metadata read (%d)", start_result);
        ops_set_error(&reader, message);
        return 0;
    }

    int part_count = 0;
    exr_storage_t storage = EXR_STORAGE_UNKNOWN;
    exr_lineorder_t line_order = EXR_LINEORDER_LAST_TYPE;
    exr_compression_t file_compression = EXR_COMPRESSION_LAST_TYPE;
    exr_attr_box2i_t data_window;
    const exr_attr_chlist_t* channels = NULL;
    int32_t chunk_count = 0;
    int32_t scanlines_per_chunk = 0;
    if (exr_get_count(context, &part_count) != EXR_ERR_SUCCESS || part_count != 1 ||
        exr_get_storage(context, 0, &storage) != EXR_ERR_SUCCESS || storage != EXR_STORAGE_SCANLINE ||
        exr_get_lineorder(context, 0, &line_order) != EXR_ERR_SUCCESS || line_order == EXR_LINEORDER_RANDOM_Y ||
        exr_get_compression(context, 0, &file_compression) != EXR_ERR_SUCCESS ||
        file_compression >= EXR_COMPRESSION_LAST_TYPE ||
        exr_get_data_window(context, 0, &data_window) != EXR_ERR_SUCCESS ||
        exr_get_channels(context, 0, &channels) != EXR_ERR_SUCCESS || channels == NULL ||
        exr_get_chunk_count(context, 0, &chunk_count) != EXR_ERR_SUCCESS || chunk_count <= 0 ||
        exr_get_scanlines_per_chunk(context, 0, &scanlines_per_chunk) != EXR_ERR_SUCCESS || scanlines_per_chunk <= 0) {
        ops_set_error(&reader, "unsupported EXR metadata: expected one scanline part and supported chunking");
        goto metadata_failure;
    }

    const int64_t width64 = (int64_t) data_window.max.x - data_window.min.x + 1;
    const int64_t height64 = (int64_t) data_window.max.y - data_window.min.y + 1;
    if (width64 <= 0 || height64 <= 0 || width64 > 8192 || height64 > 8192 ||
        channels->num_channels < 1 || channels->num_channels > 4) {
        ops_set_error(&reader, "unsupported EXR dimensions or channel count");
        goto metadata_failure;
    }

    int source_pixel_bytes = 0;
    int source_kind = OPS_OPENEXR_CHANNEL_Y;
    int red_channel = -1;
    int green_channel = -1;
    int blue_channel = -1;
    int alpha_channel = -1;
    int luminance_channel = -1;
    for (int index = 0; index < channels->num_channels; ++index) {
        const exr_attr_chlist_entry_t* entry = channels->entries + index;
        if (entry->x_sampling != 1 || entry->y_sampling != 1 ||
            (entry->pixel_type != EXR_PIXEL_HALF && entry->pixel_type != EXR_PIXEL_FLOAT)) {
            ops_set_error(&reader, "unsupported EXR channel type or sampling");
            goto metadata_failure;
        }
        const int entry_bytes = entry->pixel_type == EXR_PIXEL_HALF ? 2 : 4;
        if (source_pixel_bytes == 0) source_pixel_bytes = entry_bytes;
        if (entry_bytes != source_pixel_bytes) {
            ops_set_error(&reader, "mixed EXR channel element sizes");
            goto metadata_failure;
        }
        if (ops_equals(&entry->name, "R")) red_channel = index;
        else if (ops_equals(&entry->name, "G")) green_channel = index;
        else if (ops_equals(&entry->name, "B")) blue_channel = index;
        else if (ops_equals(&entry->name, "A")) alpha_channel = index;
        else if (ops_equals(&entry->name, "Y")) luminance_channel = index;
        else {
            ops_set_error(&reader, "unsupported EXR channel name");
            goto metadata_failure;
        }
    }
    if (luminance_channel >= 0) {
        if (channels->num_channels != 1 || red_channel >= 0 || green_channel >= 0 ||
            blue_channel >= 0 || alpha_channel >= 0) {
            ops_set_error(&reader, "unsupported EXR Y channel layout");
            goto metadata_failure;
        }
        source_kind = OPS_OPENEXR_CHANNEL_Y;
    } else if (red_channel >= 0 && green_channel >= 0 && blue_channel >= 0) {
        if (channels->num_channels != (alpha_channel >= 0 ? 4 : 3)) {
            ops_set_error(&reader, "unsupported EXR RGB channel layout");
            goto metadata_failure;
        }
        source_kind = alpha_channel >= 0 ? OPS_OPENEXR_CHANNEL_RGBA : OPS_OPENEXR_CHANNEL_RGB;
    } else {
        ops_set_error(&reader, "EXR is missing a complete RGB or Y channel set");
        goto metadata_failure;
    }

    metadata->width = (int32_t) width64;
    metadata->height = (int32_t) height64;
    metadata->data_window_min_x = data_window.min.x;
    metadata->data_window_min_y = data_window.min.y;
    metadata->pixel_bytes = source_pixel_bytes;
    metadata->channel_kind = source_kind;
    metadata->compression = file_compression;

    const exr_attribute_t* interop = NULL;
    if (exr_get_attribute_by_name(context, 0, "colorInteropID", &interop) == EXR_ERR_SUCCESS &&
        interop != NULL && interop->type == EXR_ATTR_STRING && interop->string != NULL &&
        interop->string->str != NULL && interop->string->length > 0) {
        const size_t source_length = (size_t) interop->string->length;
        const size_t copy_length = source_length < sizeof(metadata->color_interop_id) - 1
            ? source_length : sizeof(metadata->color_interop_id) - 1;
        memcpy(metadata->color_interop_id, interop->string->str, copy_length);
        metadata->color_interop_id[copy_length] = '\0';
        metadata->color_interop_id_length = (int32_t) copy_length;
    }

    exr_finish(&context);
    return 1;

metadata_failure:
    exr_finish(&context);
    if (error_message != NULL && error_capacity > 0 && error_message[0] == '\0')
        snprintf(error_message, error_capacity, "%s", "unsupported or invalid EXR metadata");
    return 0;
}
