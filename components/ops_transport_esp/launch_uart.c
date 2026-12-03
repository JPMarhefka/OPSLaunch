/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "launch_uart.h"

#include <string.h>

#ifndef ESP_PLATFORM
#include <stdlib.h>
#endif

static const uint32_t launch_uart_bauds[] = {
    LAUNCH_UART_BAUD_230400,
    LAUNCH_UART_BAUD_19200,
    LAUNCH_UART_BAUD_115200,
    LAUNCH_UART_BAUD_57600,
    LAUNCH_UART_BAUD_9600,
    LAUNCH_UART_BAUD_460800,
    LAUNCH_UART_BAUD_2M,
};

static bool json_is_space(uint8_t byte) {
    return byte == ' ' || byte == '\t' || byte == '\r' || byte == '\n';
}

static bool json_parse_string(const uint8_t *data,
                              size_t length,
                              size_t *position,
                              bool *is_version_key) {
    size_t pos = *position;
    size_t key_start = 0;
    size_t key_length = 0;
    bool simple_key = true;

    if (pos >= length || data[pos] != '"')
        return false;

    pos++;
    key_start = pos;
    while (pos < length) {
        uint8_t byte = data[pos++];
        if (byte == '"') {
            key_length = pos - key_start - 1;
            if (is_version_key != NULL)
                *is_version_key = simple_key && key_length == 7 &&
                                  memcmp(data + key_start, "Version", 7) == 0;
            *position = pos;
            return true;
        }
        if (byte < 0x20u)
            return false;
        if (byte != '\\')
            continue;

        simple_key = false;
        if (pos >= length)
            return false;
        byte = data[pos++];
        if (byte == 'u') {
            if (pos + 4 > length)
                return false;
            for (size_t digit = 0; digit < 4; digit++) {
                uint8_t hex = data[pos++];
                if (!((hex >= '0' && hex <= '9') ||
                      (hex >= 'a' && hex <= 'f') ||
                      (hex >= 'A' && hex <= 'F')))
                    return false;
            }
        } else if (byte != '"' && byte != '\\' && byte != '/' &&
                   byte != 'b' && byte != 'f' && byte != 'n' &&
                   byte != 'r' && byte != 't') {
            return false;
        }
    }

    return false;
}

static bool json_parse_number(const uint8_t *data, size_t length, size_t *position) {
    size_t pos = *position;

    if (pos < length && data[pos] == '-')
        pos++;

    if (pos >= length)
        return false;
    if (data[pos] == '0') {
        pos++;
    } else {
        if (data[pos] < '1' || data[pos] > '9')
            return false;
        while (pos < length && data[pos] >= '0' && data[pos] <= '9')
            pos++;
    }

    if (pos < length && data[pos] == '.') {
        pos++;
        if (pos >= length || data[pos] < '0' || data[pos] > '9')
            return false;
        while (pos < length && data[pos] >= '0' && data[pos] <= '9')
            pos++;
    }

    if (pos < length && (data[pos] == 'e' || data[pos] == 'E')) {
        pos++;
        if (pos < length && (data[pos] == '+' || data[pos] == '-'))
            pos++;
        if (pos >= length || data[pos] < '0' || data[pos] > '9')
            return false;
        while (pos < length && data[pos] >= '0' && data[pos] <= '9')
            pos++;
    }

    *position = pos;
    return true;
}

static bool json_parse_value(const uint8_t *data,
                             size_t length,
                             size_t *position,
                             unsigned depth,
                             bool *value_is_string_or_number);

static bool json_parse_array(const uint8_t *data,
                             size_t length,
                             size_t *position,
                             unsigned depth) {
    size_t pos = *position;

    if (depth > 8u || pos >= length || data[pos] != '[')
        return false;
    pos++;
    while (pos < length && json_is_space(data[pos]))
        pos++;
    if (pos < length && data[pos] == ']') {
        *position = pos + 1;
        return true;
    }

    for (;;) {
        bool ignored = false;
        *position = pos;
        if (!json_parse_value(data, length, position, depth + 1u, &ignored))
            return false;
        pos = *position;
        while (pos < length && json_is_space(data[pos]))
            pos++;
        if (pos >= length)
            return false;
        if (data[pos] == ']') {
            *position = pos + 1;
            return true;
        }
        if (data[pos] != ',')
            return false;
        pos++;
        while (pos < length && json_is_space(data[pos]))
            pos++;
    }
}

static bool json_parse_object(const uint8_t *data,
                              size_t length,
                              size_t *position,
                              unsigned depth,
                              bool *version_found) {
    size_t pos = *position;

    if (depth > 8u || pos >= length || data[pos] != '{')
        return false;
    pos++;
    while (pos < length && json_is_space(data[pos]))
        pos++;
    if (pos < length && data[pos] == '}') {
        *position = pos + 1;
        return true;
    }

    for (;;) {
        bool is_version_key = false;
        bool value_is_string_or_number = false;
        *position = pos;
        if (!json_parse_string(data, length, position, &is_version_key))
            return false;
        pos = *position;
        while (pos < length && json_is_space(data[pos]))
            pos++;
        if (pos >= length || data[pos] != ':')
            return false;
        pos++;
        while (pos < length && json_is_space(data[pos]))
            pos++;
        *position = pos;
        if (!json_parse_value(data, length, position, depth + 1u,
                              &value_is_string_or_number))
            return false;
        if (depth == 0u && is_version_key && value_is_string_or_number)
            *version_found = true;
        pos = *position;
        while (pos < length && json_is_space(data[pos]))
            pos++;
        if (pos >= length)
            return false;
        if (data[pos] == '}') {
            *position = pos + 1;
            return true;
        }
        if (data[pos] != ',')
            return false;
        pos++;
        while (pos < length && json_is_space(data[pos]))
            pos++;
    }
}

static bool json_parse_literal(const uint8_t *data,
                               size_t length,
                               size_t *position,
                               const char *literal) {
    size_t literal_length = strlen(literal);
    if (*position + literal_length > length ||
        memcmp(data + *position, literal, literal_length) != 0)
        return false;
    *position += literal_length;
    return true;
}

static bool json_parse_value(const uint8_t *data,
                             size_t length,
                             size_t *position,
                             unsigned depth,
                             bool *value_is_string_or_number) {
    size_t pos = *position;

    while (pos < length && json_is_space(data[pos]))
        pos++;
    if (pos >= length)
        return false;

    if (data[pos] == '"') {
        *position = pos;
        if (!json_parse_string(data, length, position, NULL))
            return false;
        *value_is_string_or_number = true;
        return true;
    }
    if (data[pos] == '{') {
        *position = pos;
        *value_is_string_or_number = false;
        return json_parse_object(data, length, position, depth, &(bool){false});
    }
    if (data[pos] == '[') {
        *position = pos;
        *value_is_string_or_number = false;
        return json_parse_array(data, length, position, depth);
    }
    if (data[pos] == '-' || (data[pos] >= '0' && data[pos] <= '9')) {
        *position = pos;
        *value_is_string_or_number = true;
        return json_parse_number(data, length, position);
    }
    *value_is_string_or_number = false;
    *position = pos;
    return json_parse_literal(data, length, position, "true") ||
           json_parse_literal(data, length, position, "false") ||
           json_parse_literal(data, length, position, "null");
}

static bool json_version_record_is_valid(const uint8_t *data, size_t length) {
    size_t position = 0;
    bool version_found = false;

    if (data == NULL || length == 0)
        return false;
    while (position < length && json_is_space(data[position]))
        position++;
    if (position >= length || data[position] != '{')
        return false;

    if (!json_parse_object(data, length, &position, 0u, &version_found))
        return false;
    while (position < length && json_is_space(data[position]))
        position++;
    return position == length && version_found;
}

static bool launch_uart_version_records_are_valid(const uint8_t *data,
                                                  size_t length,
                                                  bool final_record_complete) {
    size_t record_start = 0u;

    if (data == NULL || length == 0u)
        return false;
    while (record_start < length) {
        size_t record_end = record_start;

        while (record_start < length &&
               (data[record_start] == '\r' || data[record_start] == '\n'))
            record_start++;
        if (record_start >= length)
            break;
        record_end = record_start;
        while (record_end < length &&
               data[record_end] != '\r' && data[record_end] != '\n')
            record_end++;
        if (json_version_record_is_valid(data + record_start,
                                         record_end - record_start) &&
            (record_end < length || final_record_complete))
            return true;
        record_start = record_end;
    }
    return false;
}

bool launch_uart_version_is_valid(const uint8_t *data, size_t length) {
    return launch_uart_version_records_are_valid(data, length, true);
}

static int json_hex_digit(uint8_t byte) {
    if (byte >= '0' && byte <= '9')
        return (int)(byte - '0');
    if (byte >= 'a' && byte <= 'f')
        return (int)(byte - 'a' + 10u);
    if (byte >= 'A' && byte <= 'F')
        return (int)(byte - 'A' + 10u);
    return -1;
}

static bool json_read_unicode_escape(const uint8_t *data, size_t length,
                                     size_t *position, uint32_t *codepoint) {
    uint32_t value = 0u;
    if (*position + 4u > length)
        return false;
    for (size_t digit = 0u; digit < 4u; ++digit) {
        int nibble = json_hex_digit(data[*position + digit]);
        if (nibble < 0)
            return false;
        value = (value << 4u) | (uint32_t)nibble;
    }
    *position += 4u;
    *codepoint = value;
    return true;
}

static bool json_append_codepoint(char *out, size_t capacity, size_t *used,
                                  uint32_t codepoint) {
    size_t needed = codepoint <= 0x7fu ? 1u :
                    codepoint <= 0x7ffu ? 2u :
                    codepoint <= 0xffffu ? 3u : 4u;
    if (codepoint < 0x20u || codepoint > 0x10ffffu ||
        (codepoint >= 0xd800u && codepoint <= 0xdfffu) ||
        *used > capacity - 1u || needed > capacity - 1u - *used)
        return false;
    if (needed == 1u) {
        out[(*used)++] = (char)codepoint;
    } else if (needed == 2u) {
        out[(*used)++] = (char)(0xc0u | (codepoint >> 6u));
        out[(*used)++] = (char)(0x80u | (codepoint & 0x3fu));
    } else if (needed == 3u) {
        out[(*used)++] = (char)(0xe0u | (codepoint >> 12u));
        out[(*used)++] = (char)(0x80u | ((codepoint >> 6u) & 0x3fu));
        out[(*used)++] = (char)(0x80u | (codepoint & 0x3fu));
    } else {
        out[(*used)++] = (char)(0xf0u | (codepoint >> 18u));
        out[(*used)++] = (char)(0x80u | ((codepoint >> 12u) & 0x3fu));
        out[(*used)++] = (char)(0x80u | ((codepoint >> 6u) & 0x3fu));
        out[(*used)++] = (char)(0x80u | (codepoint & 0x3fu));
    }
    return true;
}

static bool xmc_version_is_utf8_safe(const char *value) {
    const uint8_t *data = (const uint8_t *)value;
    size_t length;
    if (value == NULL)
        return false;
    length = strlen(value);
    for (size_t position = 0u; position < length;) {
        uint8_t lead = data[position++];
        size_t continuation_count;
        uint32_t codepoint;
        if (lead < 0x20u)
            return false;
        if (lead <= 0x7fu)
            continue;
        if (lead >= 0xc2u && lead <= 0xdfu) {
            continuation_count = 1u;
            codepoint = lead & 0x1fu;
        } else if (lead >= 0xe0u && lead <= 0xefu) {
            continuation_count = 2u;
            codepoint = lead & 0x0fu;
        } else if (lead >= 0xf0u && lead <= 0xf4u) {
            continuation_count = 3u;
            codepoint = lead & 0x07u;
        } else {
            return false;
        }
        if (position + continuation_count > length)
            return false;
        for (size_t index = 0u; index < continuation_count; ++index) {
            uint8_t continuation = data[position++];
            if ((continuation & 0xc0u) != 0x80u)
                return false;
            codepoint = (codepoint << 6u) | (continuation & 0x3fu);
        }
        if ((continuation_count == 2u && codepoint < 0x800u) ||
            (continuation_count == 3u && codepoint < 0x10000u) ||
            (codepoint >= 0xd800u && codepoint <= 0xdfffu) ||
            codepoint > 0x10ffffu || codepoint < 0x20u)
            return false;
    }
    return length != 0u;
}

static bool json_decode_string_value(const uint8_t *data, size_t length,
                                     char *out, size_t capacity) {
    size_t position = 0u;
    size_t used = 0u;
    if (data == NULL || out == NULL || capacity == 0u || length < 2u ||
        data[0] != '"')
        return false;
    position = 1u;
    while (position < length) {
        uint8_t byte = data[position++];
        if (byte == '"') {
            if (position != length || used >= capacity)
                return false;
            out[used] = '\0';
            return used != 0u;
        }
        if (byte < 0x20u)
            return false;
        if (byte != '\\') {
            if (used + 1u >= capacity)
                return false;
            out[used++] = (char)byte;
            continue;
        }
        if (position >= length)
            return false;
        byte = data[position++];
        if (byte == 'u') {
            uint32_t codepoint;
            if (!json_read_unicode_escape(data, length, &position, &codepoint))
                return false;
            if (codepoint >= 0xd800u && codepoint <= 0xdbffu) {
                uint32_t low;
                if (position + 6u > length || data[position] != '\\' ||
                    data[position + 1u] != 'u')
                    return false;
                position += 2u;
                if (!json_read_unicode_escape(data, length, &position, &low) ||
                    low < 0xdc00u || low > 0xdfffu)
                    return false;
                codepoint = 0x10000u + ((codepoint - 0xd800u) << 10u) +
                            (low - 0xdc00u);
            } else if (codepoint >= 0xdc00u && codepoint <= 0xdfffu) {
                return false;
            }
            if (!json_append_codepoint(out, capacity, &used, codepoint))
                return false;
            continue;
        }
        switch (byte) {
        case '"': case '\\': case '/':
            if (used + 1u >= capacity) return false;
            out[used++] = (char)byte;
            break;
        case 'b': case 'f': case 'n': case 'r': case 't': {
            char decoded;
            switch (byte) {
            case 'b': decoded = '\b'; break;
            case 'f': decoded = '\f'; break;
            case 'n': decoded = '\n'; break;
            case 'r': decoded = '\r'; break;
            default: decoded = '\t'; break;
            }
            if (used + 1u >= capacity) return false;
            out[used++] = decoded;
            break;
        }
        default:
            return false;
        }
    }
    return false;
}

static bool json_extract_version_record(const uint8_t *data, size_t length,
                                        char *out, size_t capacity) {
    size_t position = 0u;
    bool extracted = false;
    if (data == NULL || out == NULL || capacity == 0u)
        return false;
    while (position < length && json_is_space(data[position])) position++;
    if (position >= length || data[position] != '{') return false;
    position++;
    while (position < length && json_is_space(data[position])) position++;
    if (position < length && data[position] == '}') return false;
    for (;;) {
        bool is_version_key = false;
        bool value_is_string_or_number = false;
        size_t value_start;
        size_t value_end;
        if (!json_parse_string(data, length, &position, &is_version_key)) return false;
        while (position < length && json_is_space(data[position])) position++;
        if (position >= length || data[position++] != ':') return false;
        while (position < length && json_is_space(data[position])) position++;
        value_start = position;
        if (!json_parse_value(data, length, &position, 1u,
                              &value_is_string_or_number)) return false;
        value_end = position;
        if (is_version_key && value_is_string_or_number && !extracted) {
            if (data[value_start] == '"') {
                if (!json_decode_string_value(data + value_start,
                                              value_end - value_start,
                                              out, capacity))
                    return false;
            } else {
                size_t value_length = value_end - value_start;
                if (value_length == 0u || value_length >= capacity)
                    return false;
                memcpy(out, data + value_start, value_length);
                out[value_length] = '\0';
            }
            extracted = true;
        }
        while (position < length && json_is_space(data[position])) position++;
        if (position >= length) return false;
        if (data[position] == '}') {
            position++;
            break;
        }
        if (data[position++] != ',') return false;
        while (position < length && json_is_space(data[position])) position++;
    }
    while (position < length && json_is_space(data[position])) position++;
    return extracted && position == length;
}

static bool transport_retain_version(launch_uart_t *transport,
                                     const uint8_t *data, size_t length) {
    size_t record_start = 0u;
    if (transport == NULL || data == NULL || length == 0u)
        return false;
    while (record_start < length) {
        size_t record_end = record_start;
        while (record_start < length &&
               (data[record_start] == '\r' || data[record_start] == '\n'))
            record_start++;
        if (record_start >= length) break;
        record_end = record_start;
        while (record_end < length && data[record_end] != '\r' &&
               data[record_end] != '\n') record_end++;
        if (json_version_record_is_valid(data + record_start,
                                         record_end - record_start) &&
            json_extract_version_record(data + record_start,
                                        record_end - record_start,
                                        transport->xmc_version,
                                        sizeof(transport->xmc_version)) &&
            xmc_version_is_utf8_safe(transport->xmc_version)) {
            transport->xmc_version_valid = true;
            return true;
        }
        record_start = record_end;
    }
    return false;
}

bool launch_uart_copy_xmc_version(const launch_uart_t *transport,
                                  char *out, size_t capacity) {
    if (out == NULL || capacity == 0u) return false;
    out[0] = '\0';
    if (transport == NULL || !transport->xmc_version_valid ||
        strlen(transport->xmc_version) >= capacity)
        return false;
    memcpy(out, transport->xmc_version, strlen(transport->xmc_version) + 1u);
    return true;
}

static unsigned failure_rank(launch_uart_failure_t failure) {
    switch (failure) {
    case LAUNCH_UART_FAILURE_TRANSITION_VERIFY:
        return 110u;
    case LAUNCH_UART_FAILURE_TRANSITION_BAUD_SET:
        return 108u;
    case LAUNCH_UART_FAILURE_TRANSITION_FLUSH:
        return 106u;
    case LAUNCH_UART_FAILURE_TRANSITION_WRITE:
        return 104u;
    case LAUNCH_UART_FAILURE_BAD_ADAPTER:
        return 95u;
    case LAUNCH_UART_FAILURE_GPIO_UNAVAILABLE:
        return 0u;
    case LAUNCH_UART_FAILURE_GPIO_RESET:
    case LAUNCH_UART_FAILURE_XMC_RESET:
        return 90u;
    case LAUNCH_UART_FAILURE_BAUD_SET:
    case LAUNCH_UART_FAILURE_TX_TIMEOUT:
    case LAUNCH_UART_FAILURE_WRITE:
        return 80u;
    case LAUNCH_UART_FAILURE_WAKE_UNSUPPORTED:
        return 70u;
    case LAUNCH_UART_FAILURE_INVALID_VERSION:
        return 50u;
    case LAUNCH_UART_FAILURE_PROBE_READ:
        return 45u;
    case LAUNCH_UART_FAILURE_PROBE_TIMEOUT:
        return 40u;
    case LAUNCH_UART_FAILURE_NO_VALID_VERSION:
        return 1u;
    case LAUNCH_UART_FAILURE_NONE:
    default:
        return 0u;
    }
}

static void transport_set_failure(launch_uart_t *transport,
                                  launch_uart_failure_t failure) {
    transport->failure = failure;
    if (failure_rank(failure) > failure_rank(transport->best_failure))
        transport->best_failure = failure;
}

static void rx_lock(launch_uart_t *transport) {
#ifdef ESP_PLATFORM
    (void)xSemaphoreTake(transport->rx_mutex, portMAX_DELAY);
#else
    (void)pthread_mutex_lock(transport->rx_mutex);
#endif
}

static void rx_unlock(launch_uart_t *transport) {
#ifdef ESP_PLATFORM
    (void)xSemaphoreGive(transport->rx_mutex);
#else
    (void)pthread_mutex_unlock(transport->rx_mutex);
#endif
}

/* The address of a one-byte thread-local token is a bounded identity on both
 * supported ESP/FreeRTOS and POSIX execution contexts.  It avoids depending
 * on the representation of pthread_t or recursively acquiring the mutex. */
static uintptr_t launch_uart_current_owner(void) {
    static _Thread_local uint8_t owner_token;
    return (uintptr_t)(const void *)&owner_token;
}

launch_uart_init_status_t launch_uart_init(launch_uart_t *transport,
                                           const launch_uart_hal_t *hal,
                                           uint32_t configured_baud,
                                           launch_uart_parser_t parser,
                                           void *parser_context) {
    if (transport == NULL)
        return LAUNCH_UART_INIT_BAD_ADAPTER;

    if (hal == NULL || hal->write == NULL || hal->flush_tx == NULL ||
        hal->set_baud == NULL || hal->read == NULL || hal->now_ms == NULL ||
        hal->sleep_ms == NULL)
        return LAUNCH_UART_INIT_BAD_ADAPTER;
    /* Callers must zero-initialize a transport before its first init and call
       launch_uart_deinit before reinitializing it.  This prevents init from
       overwriting a live mutex handle. */
    if (transport->rx_mutex != NULL)
        return LAUNCH_UART_INIT_BAD_ADAPTER;
    memset(transport, 0, sizeof(*transport));
    transport->hal = *hal;
    transport->configured_baud = configured_baud != 0u ? configured_baud : LAUNCH_UART_BAUD_2M;
    transport->current_baud = transport->configured_baud;
    transport->parser = parser;
    transport->parser_context = parser_context;
    transport->xmc_version_valid = false;
    transport->xmc_version[0] = '\0';
#ifdef ESP_PLATFORM
    transport->rx_mutex = xSemaphoreCreateMutexStatic(&transport->rx_mutex_storage);
    if (transport->rx_mutex == NULL)
        return LAUNCH_UART_INIT_BAD_ADAPTER;
#else
    pthread_mutexattr_t mutex_attributes;
    int mutex_status = pthread_mutexattr_init(&mutex_attributes);
    transport->rx_mutex = malloc(sizeof(*transport->rx_mutex));
    if (mutex_status == 0 && transport->rx_mutex != NULL) {
#ifdef PTHREAD_PRIO_INHERIT
        (void)pthread_mutexattr_setprotocol(&mutex_attributes,
                                            PTHREAD_PRIO_INHERIT);
#endif
        mutex_status = pthread_mutex_init(transport->rx_mutex,
                                          &mutex_attributes);
        (void)pthread_mutexattr_destroy(&mutex_attributes);
    }
    if (transport->rx_mutex == NULL || mutex_status != 0) {
        free(transport->rx_mutex);
        transport->rx_mutex = NULL;
        return LAUNCH_UART_INIT_BAD_ADAPTER;
    }
#endif
    atomic_store_explicit(&transport->rx_boundary_active, false, memory_order_relaxed);
    atomic_store_explicit(&transport->rx_boundary_owner, (uintptr_t)0u,
                          memory_order_relaxed);
    return LAUNCH_UART_INIT_OK;
}

bool launch_uart_deinit(launch_uart_t *transport) {
    if (transport == NULL)
        return false;
    if (transport->rx_mutex == NULL)
        return true;
    if (atomic_load_explicit(&transport->rx_boundary_active, memory_order_acquire))
        return false;
    atomic_store_explicit(&transport->rx_boundary_owner, (uintptr_t)0u,
                          memory_order_release);
#ifdef ESP_PLATFORM
    transport->rx_mutex = NULL;
#else
    (void)pthread_mutex_destroy(transport->rx_mutex);
    free(transport->rx_mutex);
    transport->rx_mutex = NULL;
#endif
    atomic_store_explicit(&transport->rx_boundary_active, false, memory_order_release);
    return true;
}

void launch_uart_set_fallback(launch_uart_t *transport,
                              launch_uart_fallback_t fallback,
                              void *fallback_context) {
    if (transport == NULL)
        return;
    transport->fallback = fallback;
    transport->fallback_context = fallback_context;
}

void launch_uart_set_input_reset(launch_uart_t *transport,
                                 launch_uart_input_reset_t input_reset,
                                 void *input_reset_context) {
    if (transport == NULL)
        return;
    transport->input_reset = input_reset;
    transport->input_reset_context = input_reset_context;
}

void launch_uart_reset_input(launch_uart_t *transport) {
    if (transport == NULL)
        return;
    transport->ring_occupancy = 0;
    transport->query_prefix_length = 0u;
    if (transport->input_reset != NULL)
        transport->input_reset(transport->input_reset_context);
}

bool launch_uart_flush_rx_begin(launch_uart_t *transport) {
    bool result;
    uintptr_t owner;

    if (transport == NULL ||
        atomic_load_explicit(&transport->rx_boundary_active, memory_order_acquire))
        return false;
    owner = launch_uart_current_owner();
    rx_lock(transport);
    if (atomic_load_explicit(&transport->rx_boundary_active, memory_order_acquire)) {
        rx_unlock(transport);
        return false;
    }
    atomic_store_explicit(&transport->rx_boundary_owner, owner,
                          memory_order_release);
    atomic_store_explicit(&transport->rx_boundary_active, true,
                          memory_order_release);
    launch_uart_reset_input(transport);
    result = transport->hal.flush_rx != NULL &&
             transport->hal.flush_rx(transport->hal.context);
    if (!result)
        launch_uart_flush_rx_abort(transport);
    return result;
}

void launch_uart_flush_rx_commit(launch_uart_t *transport) {
    uintptr_t owner;

    if (transport == NULL)
        return;
    if (!atomic_load_explicit(&transport->rx_boundary_active,
                              memory_order_acquire))
        return;
    owner = launch_uart_current_owner();
    if (atomic_load_explicit(&transport->rx_boundary_owner,
                             memory_order_acquire) != owner)
        return;
    if (atomic_exchange_explicit(&transport->rx_boundary_active, false,
                                 memory_order_acq_rel)) {
        atomic_store_explicit(&transport->rx_boundary_owner, (uintptr_t)0u,
                              memory_order_release);
        rx_unlock(transport);
    }
}

void launch_uart_flush_rx_abort(launch_uart_t *transport) {
    launch_uart_flush_rx_commit(transport);
}

bool launch_uart_flush_rx(launch_uart_t *transport) {
    if (!launch_uart_flush_rx_begin(transport))
        return false;
    launch_uart_flush_rx_commit(transport);
    return true;
}

static const uint8_t launch_uart_query_commands[LAUNCH_UART_QUERY_COUNT][2] = {
    {'?', 'V'},
    {'U', '?'},
    {'R', '?'},
    {'?', '?'},
    {'P', '?'},
};

typedef enum {
    LAUNCH_UART_QUERY_VALUE_NONE = 0,
    LAUNCH_UART_QUERY_VALUE_IQ_ARRAY,
    LAUNCH_UART_QUERY_VALUE_SZ_SPEED_ARRAY,
    LAUNCH_UART_QUERY_VALUE_SZ_MAGNITUDE_ARRAY,
    LAUNCH_UART_QUERY_VALUE_NUMBER,
    LAUNCH_UART_QUERY_VALUE_NUMBER_OR_BOOL,
} launch_uart_query_value_kind_t;

typedef struct {
    bool in_string;
    bool escape;
    bool candidate_key;
    bool pending_key;
    bool pending_value;
    bool key_overflow;
    uint8_t depth;
    size_t key_length;
    char key[32];
    bool sz_speed_array;
    bool sz_magnitude_array;
    launch_uart_query_value_kind_t value_kind;
} launch_uart_query_detector_t;

static bool launch_uart_query_json_space(uint8_t byte) {
    return byte == ' ' || byte == '\t' || byte == '\r' || byte == '\n';
}

static launch_uart_query_value_kind_t
launch_uart_query_value_kind(const launch_uart_query_detector_t *detector) {
    if (detector->key_overflow)
        return LAUNCH_UART_QUERY_VALUE_NONE;
    if (detector->key_length == 1u &&
        (detector->key[0] == 'I' || detector->key[0] == 'Q'))
        return LAUNCH_UART_QUERY_VALUE_IQ_ARRAY;
    if (detector->key_length == 5u &&
        memcmp(detector->key, "speed", 5u) == 0)
        return LAUNCH_UART_QUERY_VALUE_SZ_SPEED_ARRAY;
    if (detector->key_length == 9u &&
        memcmp(detector->key, "magnitude", 9u) == 0)
        return LAUNCH_UART_QUERY_VALUE_SZ_MAGNITUDE_ARRAY;
    if ((detector->key_length == 11u &&
         memcmp(detector->key, "sample_time", 11u) == 0) ||
        (detector->key_length == 12u &&
         memcmp(detector->key, "trigger_time", 12u) == 0))
        return LAUNCH_UART_QUERY_VALUE_NUMBER;
    if (detector->key_length == 25u &&
        memcmp(detector->key, "trigger_velocity_detected", 25u) == 0)
        return LAUNCH_UART_QUERY_VALUE_NUMBER_OR_BOOL;
    return LAUNCH_UART_QUERY_VALUE_NONE;
}

static bool launch_uart_query_value_starts_capture(
    launch_uart_query_value_kind_t value_kind, uint8_t byte) {
    if (value_kind == LAUNCH_UART_QUERY_VALUE_IQ_ARRAY ||
        value_kind == LAUNCH_UART_QUERY_VALUE_SZ_SPEED_ARRAY ||
        value_kind == LAUNCH_UART_QUERY_VALUE_SZ_MAGNITUDE_ARRAY)
        return byte == '[';
    if (value_kind == LAUNCH_UART_QUERY_VALUE_NUMBER)
        return (byte >= '0' && byte <= '9') || byte == '-';
    if (value_kind == LAUNCH_UART_QUERY_VALUE_NUMBER_OR_BOOL)
        return (byte >= '0' && byte <= '9') || byte == '-' ||
               byte == 't' || byte == 'f';
    return false;
}

static bool launch_uart_query_scan_byte(
    launch_uart_query_detector_t *detector, uint8_t byte) {
    if (detector->in_string) {
        if (detector->escape) {
            detector->escape = false;
            if (detector->candidate_key)
                detector->key_overflow = true;
            return false;
        }
        if (byte == '\\') {
            detector->escape = true;
            return false;
        }
        if (byte == '"') {
            detector->in_string = false;
            if (detector->candidate_key) {
                detector->candidate_key = false;
                detector->pending_key = true;
            }
            return false;
        }
        if (detector->candidate_key) {
            if (detector->key_length + 1u >= sizeof(detector->key))
                detector->key_overflow = true;
            else
                detector->key[detector->key_length++] = (char)byte;
        }
        return false;
    }

    if (detector->pending_key) {
        if (launch_uart_query_json_space(byte))
            return false;
        detector->pending_key = false;
        if (byte == ':') {
            detector->pending_value = true;
            detector->value_kind =
                launch_uart_query_value_kind(detector);
            return false;
        }
    }
    if (detector->pending_value) {
        if (launch_uart_query_json_space(byte))
            return false;
        detector->pending_value = false;
        if (launch_uart_query_value_starts_capture(detector->value_kind,
                                                   byte)) {
            if (detector->value_kind == LAUNCH_UART_QUERY_VALUE_IQ_ARRAY) {
                return true;
            } else if (detector->value_kind ==
                       LAUNCH_UART_QUERY_VALUE_SZ_SPEED_ARRAY) {
                detector->sz_speed_array = true;
            } else if (detector->value_kind ==
                       LAUNCH_UART_QUERY_VALUE_SZ_MAGNITUDE_ARRAY) {
                detector->sz_magnitude_array = true;
            } else {
                return true;
            }
        }
        if (detector->sz_speed_array && detector->sz_magnitude_array)
            return true;
        detector->value_kind = LAUNCH_UART_QUERY_VALUE_NONE;
    }

    if (byte == '"') {
        detector->in_string = true;
        detector->candidate_key = detector->depth == 1u;
        if (detector->candidate_key) {
            detector->key_overflow = false;
            detector->key_length = 0u;
        }
        return false;
    }
    if (byte == '{' || byte == '[') {
        if (byte == '{' && detector->depth == 0u) {
            detector->sz_speed_array = false;
            detector->sz_magnitude_array = false;
        }
        if (detector->depth != UINT8_MAX)
            detector->depth++;
    } else if (byte == '}' && detector->depth == 1u &&
               detector->sz_speed_array && detector->sz_magnitude_array) {
        return true;
    } else if ((byte == '}' || byte == ']') && detector->depth != 0u) {
        detector->depth--;
    }
    return false;
}

static uint32_t launch_uart_query_elapsed(const launch_uart_t *transport,
                                          uint32_t start_ms) {
    uint32_t now_ms = transport->hal.now_ms(transport->hal.context);
    return now_ms >= start_ms ? now_ms - start_ms : UINT32_MAX;
}

static launch_uart_query_status_t launch_uart_poll_bench_events_bounded(
    launch_uart_t *transport) {
    if (transport == NULL || transport->hal.poll_event == NULL)
        return LAUNCH_UART_QUERY_STATUS_BAD_ADAPTER;
    for (size_t poll = 0u; poll < LAUNCH_UART_QUERY_MAX_EVENT_POLLS; ++poll) {
        ops_uart_poll_status_t event =
            transport->hal.poll_event(transport->hal.context);
        if (event == OPS_UART_POLL_NONE)
            return LAUNCH_UART_QUERY_STATUS_OK;
        if (event == OPS_UART_POLL_FAULT)
            return LAUNCH_UART_QUERY_STATUS_READ_ERROR;
        if (event != OPS_UART_POLL_DATA)
            return LAUNCH_UART_QUERY_STATUS_READ_ERROR;
    }
    return LAUNCH_UART_QUERY_STATUS_LIMIT;
}

static void launch_uart_query_init_result(launch_uart_query_result_t *result,
                                          launch_uart_query_t query) {
    memset(result, 0, sizeof(*result));
    result->query = query;
    result->status = LAUNCH_UART_QUERY_STATUS_BAD_ADAPTER;
    result->semantic_status = LAUNCH_UART_QUERY_SEMANTIC_STATUS_UNVERIFIED;
}

static launch_uart_query_status_t launch_uart_read_bounded_response(
    launch_uart_t *transport,
    launch_uart_query_result_t *result,
    bool empty_is_success,
    uint32_t start_ms,
    size_t max_reads,
    size_t max_response) {
    uint8_t chunk[LAUNCH_UART_QUERY_READ_CHUNK];
    launch_uart_query_detector_t detector = {0};
    size_t received_total = 0u;
    size_t prefix_length = 0u;
    size_t reads = 0u;
    launch_uart_query_status_t status = LAUNCH_UART_QUERY_STATUS_BAD_ADAPTER;

    if (transport == NULL || result == NULL || transport->hal.read == NULL ||
        transport->hal.now_ms == NULL)
        return status;
    transport->query_prefix_length = 0u;
    status = launch_uart_poll_bench_events_bounded(transport);
    if (status != LAUNCH_UART_QUERY_STATUS_OK)
        goto done;
    if (launch_uart_query_elapsed(transport, start_ms) >=
        LAUNCH_UART_QUERY_TRANSACTION_LIMIT_MS) {
        status = LAUNCH_UART_QUERY_STATUS_LIMIT;
        goto done;
    }

    for (;;) {
        uint32_t elapsed = launch_uart_query_elapsed(transport, start_ms);
        uint32_t remaining;
        if (elapsed >= LAUNCH_UART_QUERY_TRANSACTION_LIMIT_MS) {
            status = received_total == 0u ? LAUNCH_UART_QUERY_STATUS_TIMEOUT
                                          : LAUNCH_UART_QUERY_STATUS_LIMIT;
            goto done;
        }
        if (reads >= max_reads) {
            status = LAUNCH_UART_QUERY_STATUS_LIMIT;
            goto done;
        }

        uint32_t wait_ms = received_total == 0u
                         ? LAUNCH_UART_QUERY_FIRST_BYTE_WAIT_MS
                         : LAUNCH_UART_QUERY_QUIET_WAIT_MS;
        remaining = LAUNCH_UART_QUERY_TRANSACTION_LIMIT_MS - elapsed;
        if (wait_ms > remaining)
            wait_ms = remaining;
        bool response_limit_reached = received_total >= max_response;
        size_t capacity = response_limit_reached ? 1u
                              : max_response - received_total;
        if (capacity > sizeof(chunk))
            capacity = sizeof(chunk);
        int read_count = transport->hal.read(transport->hal.context,
                                             chunk, capacity, wait_ms);
        reads++;
        status = launch_uart_poll_bench_events_bounded(transport);
        if (status != LAUNCH_UART_QUERY_STATUS_OK)
            goto done;
        if (read_count < 0) {
            status = LAUNCH_UART_QUERY_STATUS_READ_ERROR;
            goto done;
        }
        if (read_count == 0) {
            bool quiet_window_complete =
                wait_ms >= LAUNCH_UART_QUERY_QUIET_WAIT_MS;
            if (!quiet_window_complete && (empty_is_success || received_total != 0u))
                status = LAUNCH_UART_QUERY_STATUS_LIMIT;
            else
                status = received_total == 0u && !empty_is_success
                       ? LAUNCH_UART_QUERY_STATUS_TIMEOUT
                       : LAUNCH_UART_QUERY_STATUS_OK;
            if (status == LAUNCH_UART_QUERY_STATUS_OK)
                result->quiet_complete = true;
            goto done;
        }
        if ((size_t)read_count > capacity) {
            status = LAUNCH_UART_QUERY_STATUS_LIMIT;
            goto done;
        }
        if (response_limit_reached) {
            /* A response exactly at the byte bound still gets one bounded
               quiet observation.  Any further byte exceeds the drain budget;
               scan that one byte only so a capture marker cannot be reported
               as an ordinary successful tail. */
            if (read_count != 0) {
                if (launch_uart_query_scan_byte(&detector, chunk[0]))
                    result->capture_detected = true;
                status = result->capture_detected
                       ? LAUNCH_UART_QUERY_STATUS_CAPTURE
                       : LAUNCH_UART_QUERY_STATUS_LIMIT;
                goto done;
            }
        }
        for (size_t index = 0u; index < (size_t)read_count; ++index) {
            if (launch_uart_query_scan_byte(&detector, chunk[index]))
                result->capture_detected = true;
        }
        received_total += (size_t)read_count;
        if (prefix_length < LAUNCH_UART_QUERY_PREFIX_MAX) {
            size_t retained = LAUNCH_UART_QUERY_PREFIX_MAX - prefix_length;
            if (retained > (size_t)read_count)
                retained = (size_t)read_count;
            memcpy(transport->probe_buffer + prefix_length, chunk, retained);
            prefix_length += retained;
        }
        if (result->capture_detected) {
            status = LAUNCH_UART_QUERY_STATUS_CAPTURE;
            goto done;
        }
        elapsed = launch_uart_query_elapsed(transport, start_ms);
        if (received_total > max_response ||
            reads >= max_reads ||
            elapsed >= LAUNCH_UART_QUERY_TRANSACTION_LIMIT_MS) {
            status = LAUNCH_UART_QUERY_STATUS_LIMIT;
            goto done;
        }
    }

done:
    transport->query_prefix_length = prefix_length;
    transport->ring_occupancy = 0u;
    result->status = status;
    result->bytes_received = received_total;
    result->prefix_length = prefix_length;
    result->omitted_bytes = received_total > prefix_length
                           ? received_total - prefix_length
                           : 0u;
    result->reads = reads;
    result->elapsed_ms = launch_uart_query_elapsed(transport, start_ms);
    return status;
}

static launch_uart_query_status_t launch_uart_query_check_boundary(
    launch_uart_t *transport, launch_uart_query_result_t *result) {
    uintptr_t owner;

    if (transport == NULL || result == NULL)
        return LAUNCH_UART_QUERY_STATUS_BAD_ADAPTER;
    if (!atomic_load_explicit(&transport->rx_boundary_active,
                              memory_order_acquire)) {
        result->status = LAUNCH_UART_QUERY_STATUS_NO_BOUNDARY;
        return result->status;
    }
    owner = launch_uart_current_owner();
    if (atomic_load_explicit(&transport->rx_boundary_owner,
                             memory_order_acquire) != owner) {
        result->status = LAUNCH_UART_QUERY_STATUS_WRONG_OWNER;
        return result->status;
    }
    if (transport->recovery_active) {
        result->status = LAUNCH_UART_QUERY_STATUS_RECOVERY_ACTIVE;
        return result->status;
    }
    return LAUNCH_UART_QUERY_STATUS_OK;
}

launch_uart_query_status_t launch_uart_query(launch_uart_t *transport,
                                             launch_uart_query_t query,
                                             launch_uart_query_result_t *result) {
    launch_uart_query_status_t status;

    if (result != NULL)
        launch_uart_query_init_result(result, query);
    if (transport == NULL || result == NULL)
        return LAUNCH_UART_QUERY_STATUS_BAD_ADAPTER;
    if ((unsigned)query >= (unsigned)LAUNCH_UART_QUERY_COUNT) {
        result->status = LAUNCH_UART_QUERY_STATUS_UNSUPPORTED;
        return result->status;
    }
    status = launch_uart_query_check_boundary(transport, result);
    if (status != LAUNCH_UART_QUERY_STATUS_OK)
        return status;
    if (transport->hal.write == NULL || transport->hal.flush_tx == NULL ||
        transport->hal.read == NULL || transport->hal.now_ms == NULL ||
        transport->hal.poll_event == NULL) {
        result->status = LAUNCH_UART_QUERY_STATUS_BAD_ADAPTER;
        return result->status;
    }

    uint32_t start_ms = transport->hal.now_ms(transport->hal.context);
    status = launch_uart_poll_bench_events_bounded(transport);
    if (status != LAUNCH_UART_QUERY_STATUS_OK) {
        result->status = status;
        result->elapsed_ms = launch_uart_query_elapsed(transport, start_ms);
        return status;
    }
    if (launch_uart_query_elapsed(transport, start_ms) >=
        LAUNCH_UART_QUERY_TRANSACTION_LIMIT_MS) {
        result->status = LAUNCH_UART_QUERY_STATUS_LIMIT;
        result->elapsed_ms = launch_uart_query_elapsed(transport, start_ms);
        return result->status;
    }
    int written = transport->hal.write(transport->hal.context,
                                       launch_uart_query_commands[query], 2u);
    if (written > 0)
        result->write_bytes = (size_t)written;
    if (written < 0 || written != 2) {
        result->status = LAUNCH_UART_QUERY_STATUS_WRITE_ERROR;
        result->elapsed_ms = launch_uart_query_elapsed(transport, start_ms);
        return result->status;
    }
    status = launch_uart_poll_bench_events_bounded(transport);
    if (status != LAUNCH_UART_QUERY_STATUS_OK) {
        result->status = status;
        result->elapsed_ms = launch_uart_query_elapsed(transport, start_ms);
        return status;
    }
    uint32_t elapsed = launch_uart_query_elapsed(transport, start_ms);
    if (elapsed >= LAUNCH_UART_QUERY_TRANSACTION_LIMIT_MS) {
        result->status = LAUNCH_UART_QUERY_STATUS_LIMIT;
        result->elapsed_ms = elapsed;
        return result->status;
    }
    uint32_t remaining = LAUNCH_UART_QUERY_TRANSACTION_LIMIT_MS - elapsed;
    if (!transport->hal.flush_tx(transport->hal.context, remaining)) {
        result->status = LAUNCH_UART_QUERY_STATUS_FLUSH_ERROR;
        result->elapsed_ms = launch_uart_query_elapsed(transport, start_ms);
        return result->status;
    }
    status = launch_uart_poll_bench_events_bounded(transport);
    if (status != LAUNCH_UART_QUERY_STATUS_OK) {
        result->status = status;
        result->elapsed_ms = launch_uart_query_elapsed(transport, start_ms);
        return status;
    }
    return launch_uart_read_bounded_response(
        transport, result, false, start_ms,
        LAUNCH_UART_QUERY_MAX_READS, LAUNCH_UART_QUERY_MAX_RESPONSE);
}

launch_uart_query_status_t launch_uart_drain_tail(
    launch_uart_t *transport, launch_uart_query_result_t *result) {
    launch_uart_query_status_t status;

    if (result != NULL)
        launch_uart_query_init_result(result, LAUNCH_UART_QUERY_COUNT);
    if (transport == NULL || result == NULL)
        return LAUNCH_UART_QUERY_STATUS_BAD_ADAPTER;
    status = launch_uart_query_check_boundary(transport, result);
    if (status != LAUNCH_UART_QUERY_STATUS_OK)
        return status;
    if (transport->hal.read == NULL || transport->hal.now_ms == NULL ||
        transport->hal.poll_event == NULL) {
        result->status = LAUNCH_UART_QUERY_STATUS_BAD_ADAPTER;
        return result->status;
    }
    uint32_t start_ms = transport->hal.now_ms(transport->hal.context);
    return launch_uart_read_bounded_response(
        transport, result, true, start_ms,
        LAUNCH_UART_TAIL_DRAIN_MAX_READS,
        LAUNCH_UART_TAIL_DRAIN_MAX_RESPONSE);
}

size_t launch_uart_query_copy_prefix(const launch_uart_t *transport,
                                     uint8_t *out,
                                     size_t capacity) {
    size_t length;

    if (transport == NULL || out == NULL || capacity == 0u)
        return 0u;
    length = transport->query_prefix_length;
    if (length > capacity)
        length = capacity;
    memcpy(out, transport->probe_buffer, length);
    return length;
}

const uint8_t *launch_uart_query_prefix(const launch_uart_t *transport,
                                        size_t *length) {
    if (length != NULL)
        *length = 0u;
    if (transport == NULL)
        return NULL;
    if (length != NULL)
        *length = transport->query_prefix_length;
    return transport->probe_buffer;
}

launch_uart_query_status_t launch_uart_poll_bench_events(
    launch_uart_t *transport) {
    launch_uart_query_result_t result = {0};
    launch_uart_query_status_t status = launch_uart_query_check_boundary(
        transport, &result);
    if (status != LAUNCH_UART_QUERY_STATUS_OK)
        return status;
    return launch_uart_poll_bench_events_bounded(transport);
}

launch_uart_status_t launch_uart_write(launch_uart_t *transport,
                                       const uint8_t *data,
                                       size_t length) {
    int written;

    if (transport == NULL || transport->hal.write == NULL ||
        (length != 0u && data == NULL)) {
        if (transport != NULL)
            transport_set_failure(transport, LAUNCH_UART_FAILURE_BAD_ADAPTER);
        return LAUNCH_UART_FAILED;
    }

    written = transport->hal.write(transport->hal.context, data, length);
    if (written > 0)
        transport->metrics.bytes += (size_t)written;
    if (written < 0 || (size_t)written != length) {
        transport_set_failure(transport, LAUNCH_UART_FAILURE_WRITE);
        return LAUNCH_UART_FAILED;
    }
    return LAUNCH_UART_OK;
}

const uint32_t *launch_uart_supported_bauds(size_t *count) {
    if (count != NULL)
        *count = sizeof(launch_uart_bauds) / sizeof(launch_uart_bauds[0]);
    return launch_uart_bauds;
}

static bool baud_seen(const uint32_t *order, size_t count, uint32_t baud) {
    for (size_t index = 0; index < count; index++) {
        if (order[index] == baud)
            return true;
    }
    return false;
}

size_t launch_uart_build_probe_order(uint32_t configured_baud,
                                     uint32_t *order,
                                     size_t capacity) {
    size_t count = 0;

    if (order == NULL || capacity == 0u)
        return 0;
    if (configured_baud != 0u && count < capacity)
        order[count++] = configured_baud;
    for (size_t index = 0; index < sizeof(launch_uart_bauds) / sizeof(launch_uart_bauds[0]); index++) {
        if (count == capacity)
            break;
        if (!baud_seen(order, count, launch_uart_bauds[index]))
            order[count++] = launch_uart_bauds[index];
    }
    return count;
}

static bool transport_flush_rx(launch_uart_t *transport) {
    return transport->hal.flush_rx == NULL ||
           transport->hal.flush_rx(transport->hal.context);
}

static bool transport_set_baud(launch_uart_t *transport, uint32_t baud) {
    if (transport->hal.set_baud == NULL ||
        !transport->hal.set_baud(transport->hal.context, baud)) {
        transport_set_failure(transport, LAUNCH_UART_FAILURE_BAUD_SET);
        return false;
    }
    transport->current_baud = baud;
    return true;
}

static uint32_t transport_now(launch_uart_t *transport, uint32_t fallback) {
    if (transport->hal.now_ms != NULL)
        return transport->hal.now_ms(transport->hal.context);
    return fallback;
}

static void transport_sleep(launch_uart_t *transport, uint32_t duration_ms) {
    if (transport->hal.sleep_ms != NULL)
        transport->hal.sleep_ms(transport->hal.context, duration_ms);
}

static void transport_record_occupancy(launch_uart_t *transport, size_t length) {
    size_t occupancy = transport->ring_occupancy;
    if (length > LAUNCH_UART_RX_RING_SIZE - occupancy)
        occupancy = LAUNCH_UART_RX_RING_SIZE;
    else
        occupancy += length;
    transport->ring_occupancy = occupancy;
    if (occupancy > transport->metrics.max_ring_occupancy)
        transport->metrics.max_ring_occupancy = occupancy;
}

#ifdef ESP_PLATFORM
static void transport_log_probe_valid(uint32_t baud, size_t response_length);
static void transport_log_probe_timeout(uint32_t baud);
static void transport_log_probe_read_error(uint32_t baud,
                                           size_t response_length);
static void transport_log_probe_setup_failure(uint32_t baud,
                                               const char *stage);
static void transport_log_probe_invalid(uint32_t baud,
                                        const uint8_t *response,
                                        size_t response_length);
static void transport_log_probe_event_summary(uint32_t baud,
                                               uint32_t event_count,
                                               uint32_t event_mask);
static void transport_log_transition_tx(uint32_t baud);
static void transport_log_transition_pre_probe(const uint8_t *response,
                                               int response_length);
#endif

static void transport_record_probe_failure(launch_uart_t *transport,
                                            size_t response_length) {
    if (response_length == 0u)
        transport->recovery_timeout_count++;
    else
        transport->recovery_invalid_response_count++;
    transport_set_failure(transport,
                           response_length == 0u
                           ? LAUNCH_UART_FAILURE_PROBE_TIMEOUT
                           : LAUNCH_UART_FAILURE_INVALID_VERSION);
}

static void transport_record_probe_event(launch_uart_t *transport,
                                         ops_uart_poll_status_t event) {
    if (transport == NULL || event == OPS_UART_POLL_NONE ||
        event == OPS_UART_POLL_DATA)
        return;

    transport->recovery_probe_event_faults++;
    transport->metrics.probe_event_faults++;
    switch (event) {
    case OPS_UART_POLL_FIFO_OVERFLOW:
        transport->metrics.uart_errors++;
        transport->metrics.fifo_overflows++;
        break;
    case OPS_UART_POLL_BUFFER_FULL:
        transport->metrics.uart_errors++;
        transport->metrics.buffer_full_events++;
        break;
    case OPS_UART_POLL_PARITY_ERROR:
        transport->metrics.uart_errors++;
        transport->metrics.parity_errors++;
        break;
    case OPS_UART_POLL_FRAME_ERROR:
        transport->metrics.uart_errors++;
        transport->metrics.frame_errors++;
        break;
    case OPS_UART_POLL_BREAK:
        transport->metrics.breaks++;
        break;
    case OPS_UART_POLL_FAULT:
    default:
        transport->metrics.uart_errors++;
        break;
    }
}

static uint32_t transport_probe_event_mask(ops_uart_poll_status_t event) {
    switch (event) {
    case OPS_UART_POLL_FIFO_OVERFLOW:
        return 1u << 0;
    case OPS_UART_POLL_BUFFER_FULL:
        return 1u << 1;
    case OPS_UART_POLL_PARITY_ERROR:
        return 1u << 2;
    case OPS_UART_POLL_FRAME_ERROR:
        return 1u << 3;
    case OPS_UART_POLL_BREAK:
        return 1u << 4;
    case OPS_UART_POLL_FAULT:
    default:
        return 1u << 5;
    }
}

static void transport_poll_probe_events(launch_uart_t *transport,
                                        uint32_t baud) {
    uint32_t event_count = 0u;
    uint32_t event_mask = 0u;
#ifndef ESP_PLATFORM
    (void)baud;
#endif
    if (transport == NULL || transport->hal.poll_event == NULL)
        return;
    for (size_t poll = 0u; poll < LAUNCH_UART_PROBE_MAX_EVENT_POLLS; ++poll) {
        ops_uart_poll_status_t event =
            transport->hal.poll_event(transport->hal.context);
        if (event == OPS_UART_POLL_NONE)
            break;
        if (event != OPS_UART_POLL_DATA) {
            transport_record_probe_event(transport, event);
            event_count++;
            event_mask |= transport_probe_event_mask(event);
        }
    }
#ifdef ESP_PLATFORM
    if (event_count != 0u)
        transport_log_probe_event_summary(baud, event_count, event_mask);
#else
    (void)event_count;
    (void)event_mask;
#endif
}

static void transport_record_probe_read_error(launch_uart_t *transport,
                                              uint32_t baud,
                                              size_t response_length) {
    transport->recovery_read_error_count++;
    transport->metrics.probe_read_errors++;
    transport_set_failure(transport, LAUNCH_UART_FAILURE_PROBE_READ);
#ifdef ESP_PLATFORM
    transport_log_probe_read_error(baud, response_length);
#else
    (void)baud;
    (void)response_length;
#endif
}

typedef enum {
    LAUNCH_UART_PROBE_NOT_ATTEMPTED = 0,
    LAUNCH_UART_PROBE_SETUP_FAILED,
    LAUNCH_UART_PROBE_RESPONSE_FAILED,
    LAUNCH_UART_PROBE_READ_FAILED,
    LAUNCH_UART_PROBE_SUCCEEDED,
} launch_uart_probe_result_t;

static launch_uart_probe_result_t transport_probe_version(launch_uart_t *transport,
                                                           uint32_t baud) {
    static const uint8_t probe[] = {'?', 'V'};
    uint32_t previous_baud = transport->current_baud;
    uint32_t start;
    size_t response_length = 0;
    bool quiet = false;

    /* Events queued before the baud transition belong to the previous
     * candidate.  Capture them before changing the label and before the RX
     * flush discards the queue state. */
    transport_poll_probe_events(transport, previous_baud);
    if (!transport_set_baud(transport, baud)) {
#ifdef ESP_PLATFORM
        transport_log_probe_setup_failure(baud, "set_baud");
#endif
        return LAUNCH_UART_PROBE_SETUP_FAILED;
    }
    /* Capture events that arrived while the adapter was being configured at
     * this candidate baud before the RX flush below erases them. */
    transport_poll_probe_events(transport, baud);
    if (!transport_flush_rx(transport)) {
#ifdef ESP_PLATFORM
        transport_log_probe_setup_failure(baud, "flush_rx");
#endif
        transport_set_failure(transport, LAUNCH_UART_FAILURE_PROBE_TIMEOUT);
        return LAUNCH_UART_PROBE_SETUP_FAILED;
    }
    if (transport->recovery_probe_attempts >= LAUNCH_UART_MAX_TOTAL_PROBES) {
        transport_set_failure(transport, LAUNCH_UART_FAILURE_NO_VALID_VERSION);
        return LAUNCH_UART_PROBE_NOT_ATTEMPTED;
    }
    if (launch_uart_write(transport, probe, sizeof(probe)) != LAUNCH_UART_OK) {
#ifdef ESP_PLATFORM
        transport_log_probe_setup_failure(baud, "write");
#endif
        return LAUNCH_UART_PROBE_SETUP_FAILED;
    }
    transport->recovery_probe_attempts++;
    transport->metrics.probe_attempts++;
    if (transport->hal.flush_tx != NULL &&
        !transport->hal.flush_tx(transport->hal.context, LAUNCH_UART_ATTEMPT_TIMEOUT_MS)) {
#ifdef ESP_PLATFORM
        transport_log_probe_setup_failure(baud, "flush_tx");
#endif
        transport_set_failure(transport, LAUNCH_UART_FAILURE_TX_TIMEOUT);
        return LAUNCH_UART_PROBE_SETUP_FAILED;
    }

    start = transport_now(transport, 0u);
    for (size_t iteration = 0; iteration < LAUNCH_UART_MAX_PROBE_READS; iteration++) {
        uint32_t elapsed = (uint32_t)(transport_now(transport, start) - start);
        uint32_t remaining = elapsed < LAUNCH_UART_ATTEMPT_TIMEOUT_MS
                           ? LAUNCH_UART_ATTEMPT_TIMEOUT_MS - elapsed
                           : 0u;
        int received;

        if (remaining == 0u)
            break;
        if (transport->hal.read == NULL) {
#ifdef ESP_PLATFORM
            transport_log_probe_setup_failure(baud, "read");
#endif
            transport_set_failure(transport, LAUNCH_UART_FAILURE_BAD_ADAPTER);
            return LAUNCH_UART_PROBE_SETUP_FAILED;
        }
        received = transport->hal.read(transport->hal.context,
                                       transport->probe_buffer + response_length,
                                       LAUNCH_UART_PROBE_BUFFER_SIZE - response_length,
                                       remaining);
        if (received < 0) {
            transport_poll_probe_events(transport, baud);
            transport_record_probe_read_error(transport, baud, response_length);
            return LAUNCH_UART_PROBE_READ_FAILED;
        }
        if (received == 0) {
            quiet = true;
            break;
        }
        transport->recovery_response_bytes += (uint32_t)received;
        if ((size_t)received > LAUNCH_UART_PROBE_BUFFER_SIZE - response_length) {
            transport_poll_probe_events(transport, baud);
#ifdef ESP_PLATFORM
            transport_log_probe_invalid(baud,
                                         transport->probe_buffer,
                                         response_length);
#endif
            transport->recovery_invalid_response_count++;
            transport_set_failure(transport, LAUNCH_UART_FAILURE_INVALID_VERSION);
            return LAUNCH_UART_PROBE_RESPONSE_FAILED;
        }
        response_length += (size_t)received;
        transport->metrics.bytes += (size_t)received;
        transport_record_occupancy(transport, (size_t)received);
        if (launch_uart_version_records_are_valid(transport->probe_buffer,
                                                  response_length,
                                                  false)) {
            transport_poll_probe_events(transport, baud);
            (void)transport_retain_version(transport, transport->probe_buffer,
                                            response_length);
#ifdef ESP_PLATFORM
            transport_log_probe_valid(baud, response_length);
#endif
            transport->ring_occupancy = 0;
            return LAUNCH_UART_PROBE_SUCCEEDED;
        }
    }

    transport_poll_probe_events(transport, baud);
    transport->ring_occupancy = 0;
    if (quiet &&
        launch_uart_version_records_are_valid(transport->probe_buffer,
                                              response_length,
                                              true)) {
        (void)transport_retain_version(transport, transport->probe_buffer,
                                        response_length);
#ifdef ESP_PLATFORM
        transport_log_probe_valid(baud, response_length);
#endif
        return LAUNCH_UART_PROBE_SUCCEEDED;
    }
#ifdef ESP_PLATFORM
    if (response_length == 0u)
        transport_log_probe_timeout(baud);
    else
        transport_log_probe_invalid(baud, transport->probe_buffer, response_length);
#endif
    transport_record_probe_failure(transport, response_length);
    return LAUNCH_UART_PROBE_RESPONSE_FAILED;
}

static bool transport_transition_to_runtime(launch_uart_t *transport) {
    static const uint8_t command[] = {'D', 'I', 'I', '5'};

    transport->metrics.transition_attempts++;
    if (launch_uart_write(transport, command, sizeof(command)) != LAUNCH_UART_OK) {
        transport_set_failure(transport, LAUNCH_UART_FAILURE_TRANSITION_WRITE);
        return false;
    }
#ifdef ESP_PLATFORM
    transport_log_transition_tx(transport->current_baud);
#endif
    if (transport->hal.flush_tx == NULL ||
        !transport->hal.flush_tx(transport->hal.context, LAUNCH_UART_ATTEMPT_TIMEOUT_MS)) {
        transport_set_failure(transport, LAUNCH_UART_FAILURE_TRANSITION_FLUSH);
        return false;
    }
    if (!transport_set_baud(transport, LAUNCH_UART_RUNTIME_BAUD)) {
        transport_set_failure(transport, LAUNCH_UART_FAILURE_TRANSITION_BAUD_SET);
        return false;
    }
    transport_sleep(transport, LAUNCH_UART_SETTLE_MS);
    int transition_response = transport->hal.read(transport->hal.context,
                                                   transport->probe_buffer,
                                                   LAUNCH_UART_PROBE_BUFFER_SIZE,
                                                   0u);
#ifdef ESP_PLATFORM
    transport_log_transition_pre_probe(transport->probe_buffer,
                                       transition_response);
#else
    (void)transition_response;
#endif
    if (transport_probe_version(transport, LAUNCH_UART_RUNTIME_BAUD) !=
        LAUNCH_UART_PROBE_SUCCEEDED) {
        transport_set_failure(transport, LAUNCH_UART_FAILURE_TRANSITION_VERIFY);
        return false;
    }
    return true;
}

static bool transport_ready_at(launch_uart_t *transport, uint32_t baud) {
    if (transport_probe_version(transport, baud) != LAUNCH_UART_PROBE_SUCCEEDED)
        return false;
    if (baud == LAUNCH_UART_RUNTIME_BAUD)
        return true;
    return transport_transition_to_runtime(transport);
}

static bool try_esp_rolling_mode_exit(launch_uart_t *transport,
                                      uint32_t baud) {
    static const uint8_t command[] = {'G', 'S'};

    if (transport->current_baud != baud && !transport_set_baud(transport, baud))
        return false;
    if (launch_uart_write(transport, command, sizeof(command)) != LAUNCH_UART_OK)
        return false;
    if (transport->hal.flush_tx == NULL ||
        !transport->hal.flush_tx(transport->hal.context,
                                 LAUNCH_UART_ATTEMPT_TIMEOUT_MS)) {
        transport_set_failure(transport, LAUNCH_UART_FAILURE_TX_TIMEOUT);
        return false;
    }
    transport_sleep(transport, LAUNCH_UART_GENTLE_RESET_WAIT_MS);
    launch_uart_reset_input(transport);
    if (!transport_flush_rx(transport)) {
        transport_set_failure(transport, LAUNCH_UART_FAILURE_PROBE_TIMEOUT);
        return false;
    }
    return transport_ready_at(transport, baud);
}

static void phase_failed(launch_uart_t *transport,
                         launch_uart_phase_t phase,
                         launch_uart_failure_t failure) {
    transport->phases[phase].failure = failure;
    transport->phases[phase].succeeded = false;
    transport_set_failure(transport, failure);
}

static bool try_esp_resync(launch_uart_t *transport) {
    launch_uart_phase_result_t *result = &transport->phases[LAUNCH_UART_PHASE_ESP_RESYNC];
    result->attempted = true;
    if (transport->hal.resync != NULL &&
        !transport->hal.resync(transport->hal.context, LAUNCH_UART_ATTEMPT_TIMEOUT_MS)) {
        phase_failed(transport, LAUNCH_UART_PHASE_ESP_RESYNC, LAUNCH_UART_FAILURE_PROBE_TIMEOUT);
        return false;
    }
    if (!transport_flush_rx(transport)) {
        phase_failed(transport, LAUNCH_UART_PHASE_ESP_RESYNC, LAUNCH_UART_FAILURE_PROBE_TIMEOUT);
        return false;
    }
    if (transport->configured_baud != LAUNCH_UART_BAUD_19200 &&
        transport_ready_at(transport, LAUNCH_UART_BAUD_19200)) {
        result->succeeded = true;
        result->failure = LAUNCH_UART_FAILURE_NONE;
        return true;
    }
    launch_uart_probe_result_t probe_result =
        transport_probe_version(transport, transport->configured_baud);
    bool ready = probe_result == LAUNCH_UART_PROBE_SUCCEEDED &&
                 (transport->configured_baud == LAUNCH_UART_RUNTIME_BAUD ||
                  transport_transition_to_runtime(transport));
    if (ready) {
        result->succeeded = true;
        result->failure = LAUNCH_UART_FAILURE_NONE;
        return true;
    }
    if (transport->configured_baud == LAUNCH_UART_BAUD_2M &&
        probe_result == LAUNCH_UART_PROBE_RESPONSE_FAILED &&
        try_esp_rolling_mode_exit(transport, LAUNCH_UART_BAUD_2M)) {
        result->succeeded = true;
        result->failure = LAUNCH_UART_FAILURE_NONE;
        return true;
    }

    /* A configured runtime candidate already performed the one allowed
     * runtime ?V above.  Reuse that response classification to authorize at
     * most one matching-baud GS without issuing a duplicate probe. */
    if (transport->configured_baud == LAUNCH_UART_RUNTIME_BAUD &&
        probe_result == LAUNCH_UART_PROBE_RESPONSE_FAILED &&
        try_esp_rolling_mode_exit(transport, LAUNCH_UART_RUNTIME_BAUD)) {
        result->succeeded = true;
        result->failure = LAUNCH_UART_FAILURE_NONE;
        return true;
    }

    /* Probe the established runtime candidate after the factory/configured
     * paths, even when the configured candidate failed in setup or adapter
     * read.  A runtime GS is authorized only by this candidate's own quiet
     * or malformed response; setup/read failures remain non-command errors. */
    if (transport->configured_baud != LAUNCH_UART_RUNTIME_BAUD) {
        launch_uart_probe_result_t runtime_probe =
            transport_probe_version(transport, LAUNCH_UART_RUNTIME_BAUD);
        if (runtime_probe == LAUNCH_UART_PROBE_SUCCEEDED) {
            result->succeeded = true;
            result->failure = LAUNCH_UART_FAILURE_NONE;
            return true;
        }
        if (runtime_probe == LAUNCH_UART_PROBE_RESPONSE_FAILED &&
            try_esp_rolling_mode_exit(transport, LAUNCH_UART_RUNTIME_BAUD)) {
            result->succeeded = true;
            result->failure = LAUNCH_UART_FAILURE_NONE;
            return true;
        }
    }
    phase_failed(transport, LAUNCH_UART_PHASE_ESP_RESYNC, transport->failure);
    return false;
}

static bool try_gpio_recovery(launch_uart_t *transport) {
    launch_uart_phase_result_t *result = &transport->phases[LAUNCH_UART_PHASE_GPIO_RECOVERY];
    bool wake_ok = false;
    bool reset_ok = false;

    result->attempted = true;
    if (transport->hal.wake != NULL)
        wake_ok = transport->hal.wake(transport->hal.context, LAUNCH_UART_ATTEMPT_TIMEOUT_MS);
    if (!wake_ok)
        result->failure = LAUNCH_UART_FAILURE_WAKE_UNSUPPORTED;

    if (transport->hal.gpio_reset == NULL) {
        phase_failed(transport, LAUNCH_UART_PHASE_GPIO_RECOVERY,
                     LAUNCH_UART_FAILURE_GPIO_UNAVAILABLE);
        return false;
    }
    reset_ok = transport->hal.gpio_reset(transport->hal.context,
                                         LAUNCH_UART_ATTEMPT_TIMEOUT_MS);
    if (!reset_ok) {
        phase_failed(transport, LAUNCH_UART_PHASE_GPIO_RECOVERY,
                     LAUNCH_UART_FAILURE_GPIO_RESET);
        return false;
    }
    transport->metrics.resets++;
    if (transport_ready_at(transport, transport->configured_baud)) {
        result->succeeded = true;
        result->failure = LAUNCH_UART_FAILURE_NONE;
        return true;
    }
    phase_failed(transport, LAUNCH_UART_PHASE_GPIO_RECOVERY, transport->failure);
    return false;
}

static bool try_xmc_reset_cycle(launch_uart_t *transport) {
    launch_uart_phase_result_t *result = &transport->phases[LAUNCH_UART_PHASE_XMC_RESET_CYCLE];
    uint32_t order[LAUNCH_UART_MAX_BAUD_CANDIDATES] = {0};
    size_t order_count;
    static const uint8_t command_reset[] = {0x03u, 0x03u};

    result->attempted = true;
    transport_sleep(transport, LAUNCH_UART_GENTLE_RESET_WAIT_MS);
    if (!transport_set_baud(transport, LAUNCH_UART_BAUD_4800)) {
        phase_failed(transport, LAUNCH_UART_PHASE_XMC_RESET_CYCLE,
                     LAUNCH_UART_FAILURE_XMC_RESET);
        return false;
    }
    transport_sleep(transport, LAUNCH_UART_GENTLE_RESET_WAIT_MS);
    if (transport->hal.write_with_break == NULL ||
        !transport->hal.write_with_break(transport->hal.context,
                                         command_reset,
                                         sizeof(command_reset),
                                         12u)) {
        phase_failed(transport, LAUNCH_UART_PHASE_XMC_RESET_CYCLE,
                     LAUNCH_UART_FAILURE_XMC_RESET);
        return false;
    }
    if (transport->hal.flush_tx == NULL ||
        !transport->hal.flush_tx(transport->hal.context,
                                 LAUNCH_UART_ATTEMPT_TIMEOUT_MS)) {
        phase_failed(transport, LAUNCH_UART_PHASE_XMC_RESET_CYCLE,
                     LAUNCH_UART_FAILURE_XMC_RESET);
        return false;
    }
    transport_sleep(transport, LAUNCH_UART_GENTLE_RESET_WAIT_MS);
    if (!transport_set_baud(transport, LAUNCH_UART_BAUD_19200)) {
        phase_failed(transport, LAUNCH_UART_PHASE_XMC_RESET_CYCLE,
                     LAUNCH_UART_FAILURE_XMC_RESET);
        return false;
    }
    transport_sleep(transport, LAUNCH_UART_GENTLE_RESET_WAIT_MS);
    if (launch_uart_write(transport, command_reset, sizeof(command_reset)) !=
        LAUNCH_UART_OK) {
        phase_failed(transport, LAUNCH_UART_PHASE_XMC_RESET_CYCLE,
                     LAUNCH_UART_FAILURE_XMC_RESET);
        return false;
    }
    if (transport->hal.flush_tx == NULL ||
        !transport->hal.flush_tx(transport->hal.context,
                                 LAUNCH_UART_ATTEMPT_TIMEOUT_MS)) {
        phase_failed(transport, LAUNCH_UART_PHASE_XMC_RESET_CYCLE,
                     LAUNCH_UART_FAILURE_XMC_RESET);
        return false;
    }
    transport_sleep(transport, LAUNCH_UART_GENTLE_RESET_WAIT_MS);
    if (!transport_flush_rx(transport)) {
        phase_failed(transport, LAUNCH_UART_PHASE_XMC_RESET_CYCLE,
                     LAUNCH_UART_FAILURE_XMC_RESET);
        return false;
    }
    transport->metrics.resets++;
    order_count = launch_uart_build_probe_order(LAUNCH_UART_BAUD_19200,
                                                order,
                                                LAUNCH_UART_MAX_BAUD_CANDIDATES);
    for (size_t index = 0; index < order_count; index++) {
        if (transport_ready_at(transport, order[index])) {
            result->succeeded = true;
            result->failure = LAUNCH_UART_FAILURE_NONE;
            return true;
        }
    }
    phase_failed(transport, LAUNCH_UART_PHASE_XMC_RESET_CYCLE, transport->failure);
    return false;
}

static launch_uart_status_t launch_uart_handle_event_locked(
    launch_uart_t *transport,
    const ops_uart_event_t *event,
    const uint8_t *data,
    size_t length) {
    if (transport == NULL || event == NULL) {
        if (transport != NULL)
            transport_set_failure(transport, LAUNCH_UART_FAILURE_BAD_ADAPTER);
        return LAUNCH_UART_FAILED;
    }

    switch (event->type) {
    case OPS_UART_EVENT_DATA:
        if (length != 0u && data == NULL) {
            transport_set_failure(transport, LAUNCH_UART_FAILURE_BAD_ADAPTER);
            return LAUNCH_UART_FAILED;
        }
        transport->metrics.bytes += length;
        transport_record_occupancy(transport, length);
        bool owned = transport->parser != NULL &&
                     transport->parser(transport->parser_context, data, length);
        if (!owned && transport->fallback != NULL)
            (void)transport->fallback(transport->fallback_context, data, length);
        transport->ring_occupancy = 0;
        return LAUNCH_UART_OK;
    case OPS_UART_EVENT_FIFO_OVERFLOW:
        transport->metrics.uart_errors++;
        transport->metrics.fifo_overflows++;
        break;
    case OPS_UART_EVENT_BUFFER_FULL:
        transport->metrics.uart_errors++;
        transport->metrics.buffer_full_events++;
        break;
    case OPS_UART_EVENT_PARITY_ERROR:
        transport->metrics.uart_errors++;
        transport->metrics.parity_errors++;
        break;
    case OPS_UART_EVENT_FRAME_ERROR:
        transport->metrics.uart_errors++;
        transport->metrics.frame_errors++;
        break;
    case OPS_UART_EVENT_BREAK:
        transport->metrics.breaks++;
        break;
    case OPS_UART_EVENT_UNKNOWN:
    default:
        transport->metrics.uart_errors++;
        break;
    }

    launch_uart_reset_input(transport);
    if (transport->hal.flush_rx != NULL)
        (void)transport->hal.flush_rx(transport->hal.context);
    return LAUNCH_UART_OK;
}

launch_uart_status_t launch_uart_handle_event(launch_uart_t *transport,
                                              const ops_uart_event_t *event,
                                              const uint8_t *data,
                                              size_t length) {
    launch_uart_status_t status;

    if (transport == NULL)
        return launch_uart_handle_event_locked(transport, event, data, length);
    rx_lock(transport);
    status = launch_uart_handle_event_locked(transport, event, data, length);
    rx_unlock(transport);
    return status;
}

launch_uart_status_t launch_uart_handle_direct_fault(
    launch_uart_t *transport, const ops_uart_event_t *event) {
    launch_uart_status_t status;

    if (transport == NULL || event == NULL ||
        event->type == OPS_UART_EVENT_DATA)
        return LAUNCH_UART_FAILED;
    rx_lock(transport);
    status = launch_uart_handle_event_locked(transport, event, NULL, 0u);
    /* The adapter event queue is the runtime owner's first fault boundary.
     * Keep the typed metrics/reset side effects above, then make any later
     * drain fail closed even when the caller supplied no input-reset hook. */
    transport_set_failure(transport, LAUNCH_UART_FAILURE_BAD_ADAPTER);
    rx_unlock(transport);
    (void)status;
    return LAUNCH_UART_FAILED;
}

/* UART_DATA queue entries are notifications, not a byte-accounting contract.
 * A guarded diagnostic may consume a DATA hint while leaving the bytes in the
 * adapter ring.  Keep the normal reader bounded and use the same parser path
 * as event delivery so a later notification is never required to release
 * already-buffered bytes. */
static __attribute__((noinline)) launch_uart_status_t
launch_uart_drain_available_locked(launch_uart_t *transport) {
    uint8_t chunk[LAUNCH_UART_NORMAL_DRAIN_READ_CHUNK];
    size_t total = 0u;
    size_t reads = 0u;

    if (transport == NULL || transport->hal.read == NULL) {
        if (transport != NULL)
            transport_set_failure(transport, LAUNCH_UART_FAILURE_BAD_ADAPTER);
        return LAUNCH_UART_FAILED;
    }
    /* DATA notifications are only hints.  Before reading the ring, consume
     * any queued hints and resolve a queued adapter fault.  This keeps a
     * parity/FIFO/frame/break fault ahead of catch-up bytes instead of
     * feeding those bytes into the parser first.  Ordinary host adapters may
     * omit poll_event; guarded query/tail paths still reject that omission. */
    if (transport->hal.poll_event != NULL) {
        bool queue_empty = false;
        for (size_t poll = 0u;
             poll < LAUNCH_UART_NORMAL_DRAIN_MAX_EVENT_POLLS;
             ++poll) {
            ops_uart_poll_status_t queued =
                transport->hal.poll_event(transport->hal.context);
            if (queued == OPS_UART_POLL_NONE) {
                queue_empty = true;
                break;
            }
            if (queued == OPS_UART_POLL_DATA)
                continue;
            ops_uart_event_t fault = {
                .type = OPS_UART_EVENT_UNKNOWN,
                .size = 0u,
                .error_flags = 0u,
            };
            switch (queued) {
            case OPS_UART_POLL_FIFO_OVERFLOW:
                fault.type = OPS_UART_EVENT_FIFO_OVERFLOW;
                fault.error_flags = OPS_UART_ERROR_FIFO_OVERFLOW;
                break;
            case OPS_UART_POLL_BUFFER_FULL:
                fault.type = OPS_UART_EVENT_BUFFER_FULL;
                fault.error_flags = OPS_UART_ERROR_BUFFER_FULL;
                break;
            case OPS_UART_POLL_PARITY_ERROR:
                fault.type = OPS_UART_EVENT_PARITY_ERROR;
                fault.error_flags = OPS_UART_ERROR_PARITY;
                break;
            case OPS_UART_POLL_FRAME_ERROR:
                fault.type = OPS_UART_EVENT_FRAME_ERROR;
                fault.error_flags = OPS_UART_ERROR_FRAME;
                break;
            case OPS_UART_POLL_BREAK:
                fault.type = OPS_UART_EVENT_BREAK;
                break;
            case OPS_UART_POLL_FAULT:
            default:
                break;
            }
            (void)launch_uart_handle_event_locked(transport, &fault, NULL, 0u);
            transport_set_failure(transport, LAUNCH_UART_FAILURE_BAD_ADAPTER);
            return LAUNCH_UART_FAILED;
        }
        /* A permanently busy event source is not safe to read around. */
        if (!queue_empty) {
            transport_set_failure(transport, LAUNCH_UART_FAILURE_BAD_ADAPTER);
            return LAUNCH_UART_FAILED;
        }
    }
    while (reads < LAUNCH_UART_NORMAL_DRAIN_MAX_READS &&
           total < LAUNCH_UART_NORMAL_DRAIN_MAX_RESPONSE) {
        size_t capacity = LAUNCH_UART_NORMAL_DRAIN_MAX_RESPONSE - total;
        if (capacity > sizeof(chunk))
            capacity = sizeof(chunk);
        int received = transport->hal.read(transport->hal.context,
                                           chunk, capacity, 0u);
        reads++;
        if (received < 0 || (size_t)received > capacity) {
            transport_set_failure(transport, LAUNCH_UART_FAILURE_BAD_ADAPTER);
            return LAUNCH_UART_FAILED;
        }
        if (received == 0)
            break;
        ops_uart_event_t event = {
            .type = OPS_UART_EVENT_DATA,
            .size = (size_t)received,
            .error_flags = 0u,
        };
        if (launch_uart_handle_event_locked(transport, &event, chunk,
                                            (size_t)received) != LAUNCH_UART_OK)
            return LAUNCH_UART_FAILED;
        total += (size_t)received;
    }
    return LAUNCH_UART_OK;
}

launch_uart_status_t launch_uart_drain_available(launch_uart_t *transport) {
    launch_uart_status_t status;

    if (transport == NULL || transport->rx_mutex == NULL)
        return LAUNCH_UART_FAILED;
    if (transport->failure != LAUNCH_UART_FAILURE_NONE)
        return LAUNCH_UART_FAILED;
    if (atomic_load_explicit(&transport->rx_boundary_active,
                             memory_order_acquire) ||
        transport->recovery_active)
        return LAUNCH_UART_BUSY;
    rx_lock(transport);
    if (transport->failure != LAUNCH_UART_FAILURE_NONE)
        status = LAUNCH_UART_FAILED;
    else if (atomic_load_explicit(&transport->rx_boundary_active,
                                  memory_order_acquire) ||
             transport->recovery_active)
        status = LAUNCH_UART_BUSY;
    else
        status = launch_uart_drain_available_locked(transport);
    rx_unlock(transport);
    return status;
}

launch_uart_status_t launch_uart_recover(launch_uart_t *transport) {
    if (transport == NULL) {
        return LAUNCH_UART_FAILED;
    }
    launch_uart_reset_input(transport);
    transport->failure = LAUNCH_UART_FAILURE_NONE;
    transport->best_failure = LAUNCH_UART_FAILURE_NONE;
    memset(transport->phases, 0, sizeof(transport->phases));
    transport->metrics.recovery_outcomes++;
    transport->recovery_probe_attempts = 0;
    transport->recovery_response_bytes = 0;
    transport->recovery_timeout_count = 0;
    transport->recovery_read_error_count = 0;
    transport->recovery_invalid_response_count = 0;
    transport->recovery_probe_event_faults = 0;
    transport->xmc_version_valid = false;
    transport->xmc_version[0] = '\0';
    if (transport->hal.write == NULL || transport->hal.flush_tx == NULL ||
        transport->hal.set_baud == NULL || transport->hal.read == NULL ||
        transport->hal.now_ms == NULL || transport->hal.sleep_ms == NULL) {
        transport_set_failure(transport, LAUNCH_UART_FAILURE_BAD_ADAPTER);
        return LAUNCH_UART_FAILED;
    }
    transport->recovery_active = true;

    if (try_esp_resync(transport) ||
        try_gpio_recovery(transport) ||
        try_xmc_reset_cycle(transport)) {
        transport->recovery_active = false;
        transport->failure = LAUNCH_UART_FAILURE_NONE;
        return LAUNCH_UART_READY;
    }

    transport->recovery_active = false;
    transport->failure = transport->best_failure != LAUNCH_UART_FAILURE_NONE
                       ? transport->best_failure
                       : LAUNCH_UART_FAILURE_NO_VALID_VERSION;
    return LAUNCH_UART_FAILED;
}

#ifdef ESP_PLATFORM

#include <hal/uart_hal.h>
#include <esp_log.h>
#include <esp_timer.h>
#include <freertos/FreeRTOS.h>
#include <freertos/queue.h>
#include <freertos/task.h>

static const char *LAUNCH_UART_TAG = "launch_uart";

static void transport_log_probe_valid(uint32_t baud, size_t response_length) {
    ESP_LOGI(LAUNCH_UART_TAG,
             "probe baud=%u valid response bytes=%zu",
             baud,
             response_length);
}

static void transport_log_probe_timeout(uint32_t baud) {
    ESP_LOGW(LAUNCH_UART_TAG, "probe baud=%u timeout", baud);
}

static void transport_log_probe_read_error(uint32_t baud,
                                           size_t response_length) {
    ESP_LOGW(LAUNCH_UART_TAG,
             "probe baud=%u read error after bytes=%zu",
             baud,
             response_length);
}

static void transport_log_probe_setup_failure(uint32_t baud,
                                              const char *stage) {
    ESP_LOGW(LAUNCH_UART_TAG,
             "probe baud=%u setup failure=%s",
             baud,
             stage);
}

static void transport_log_probe_invalid(uint32_t baud,
                                        const uint8_t *response,
                                        size_t response_length) {
    size_t shown_length = response_length < 64u ? response_length : 64u;

    ESP_LOGW(LAUNCH_UART_TAG,
             "probe baud=%u invalid response bytes=%zu sample=%zu",
             baud,
             response_length,
             shown_length);
    if (shown_length != 0u)
        ESP_LOG_BUFFER_HEX_LEVEL(LAUNCH_UART_TAG,
                                 response,
                                 shown_length,
                                 ESP_LOG_WARN);
}

static void transport_log_probe_event_summary(uint32_t baud,
                                               uint32_t event_count,
                                               uint32_t event_mask) {
    ESP_LOGW(LAUNCH_UART_TAG,
             "probe baud=%u uart events=%u mask=0x%02x",
             baud,
             (unsigned)event_count,
             (unsigned)event_mask);
}

static void transport_log_transition_tx(uint32_t baud) {
    ESP_LOGI(LAUNCH_UART_TAG,
             "transition tx baud=%u bytes=4 hex=44 49 49 35",
             baud);
}

static void transport_log_transition_pre_probe(const uint8_t *response,
                                               int response_length) {
    size_t length = response_length > 0 ? (size_t)response_length : 0u;
    size_t shown_length = length < 64u ? length : 64u;

    ESP_LOGI(LAUNCH_UART_TAG,
             "transition pre-probe baud=230400 response bytes=%zu sample=%zu",
             length,
             shown_length);
    if (shown_length != 0u)
        ESP_LOG_BUFFER_HEX_LEVEL(LAUNCH_UART_TAG,
                                 response,
                                 shown_length,
                                 ESP_LOG_INFO);
}

static int esp_write(void *context, const uint8_t *data, size_t length) {
    launch_uart_esp_backend_t *backend = context;
    return uart_write_bytes(backend->port, (const char *)data, length);
}

static bool esp_flush_tx(void *context, uint32_t timeout_ms) {
    launch_uart_esp_backend_t *backend = context;
    return uart_wait_tx_done(backend->port, timeout_ms / portTICK_PERIOD_MS) == ESP_OK;
}

static bool esp_set_baud(void *context, uint32_t baud) {
    launch_uart_esp_backend_t *backend = context;
    return uart_set_baudrate(backend->port, baud) == ESP_OK;
}

static int esp_read(void *context, uint8_t *data, size_t capacity, uint32_t timeout_ms) {
    launch_uart_esp_backend_t *backend = context;
    return uart_read_bytes(backend->port,
                           data,
                           capacity,
                           timeout_ms / portTICK_PERIOD_MS);
}

static ops_uart_poll_status_t esp_poll_event(void *context) {
    launch_uart_esp_backend_t *backend = context;
    uart_event_t event;
    if (backend == NULL || backend->event_queue == NULL)
        return OPS_UART_POLL_FAULT;
    if (xQueueReceive(backend->event_queue, &event, 0) != pdTRUE)
        return OPS_UART_POLL_NONE;
    switch (event.type) {
    case UART_DATA:
        /* The bounded query reader owns the bytes.  Do not dispatch this
         * event through the normal parser while the RX boundary is held. */
        return OPS_UART_POLL_DATA;
    case UART_FIFO_OVF:
        return OPS_UART_POLL_FIFO_OVERFLOW;
    case UART_BUFFER_FULL:
        return OPS_UART_POLL_BUFFER_FULL;
    case UART_PARITY_ERR:
        return OPS_UART_POLL_PARITY_ERROR;
    case UART_FRAME_ERR:
        return OPS_UART_POLL_FRAME_ERROR;
    case UART_BREAK:
        return OPS_UART_POLL_BREAK;
    default:
        /* Break/unknown events during a guarded read are ambiguous. */
        return OPS_UART_POLL_FAULT;
    }
}

static uint32_t esp_now_ms(void *context) {
    (void)context;
    return (uint32_t)(esp_timer_get_time() / 1000LL);
}

static void esp_sleep_ms(void *context, uint32_t duration_ms) {
    (void)context;
    vTaskDelay(duration_ms / portTICK_PERIOD_MS);
}

static bool esp_flush_rx(void *context) {
    launch_uart_esp_backend_t *backend = context;
    esp_err_t status = uart_flush_input(backend->port);
    size_t buffered = 0u;

    if (status != ESP_OK)
        return false;
    if (backend->event_queue == NULL)
        return true;
    if (xQueueReset(backend->event_queue) != pdPASS ||
        uart_get_buffered_data_len(backend->port, &buffered) != ESP_OK)
        return false;
    /* A byte can arrive after uart_flush_input() releases the driver ring but
     * before xQueueReset() completes.  That byte remains in the ring while
     * its original UART_DATA event is discarded.  Re-queue a synthetic event
     * for any bytes still buffered so the serialized drain task delivers
     * them after the boundary owner releases rx_mutex.  Failure is explicit:
     * reporting success here would strand the buffered bytes. */
    if (buffered != 0u) {
        uart_event_t event = {
            .type = UART_DATA,
            .size = buffered,
        };
        if (xQueueSend(backend->event_queue, &event, 0) != pdTRUE)
            return false;
    }
    return true;
}

static bool esp_resync(void *context, uint32_t timeout_ms) {
    (void)timeout_ms;
    return esp_flush_rx(context);
}

/* GPIO26 polarity/timing is intentionally not guessed from the wiring. */
static bool esp_wake(void *context, uint32_t timeout_ms) {
    (void)context;
    (void)timeout_ms;
    ESP_LOGW(LAUNCH_UART_TAG, "wake GPIO is hardware-pending; no GPIO26 drive");
    return false;
}

static bool esp_gpio_reset(void *context, uint32_t timeout_ms) {
    launch_uart_esp_backend_t *backend = context;
    if (backend->reset_gpio == GPIO_NUM_NC || timeout_ms < LAUNCH_UART_RESET_LOW_MS)
        return false;
    if (gpio_set_level(backend->reset_gpio, 0) != ESP_OK)
        return false;
    vTaskDelay(LAUNCH_UART_RESET_LOW_MS / portTICK_PERIOD_MS);
    return gpio_set_level(backend->reset_gpio, 1) == ESP_OK;
}

static bool esp_write_with_break(void *context,
                                 const uint8_t *data,
                                 size_t length,
                                 uint32_t break_bits) {
    launch_uart_esp_backend_t *backend = context;
    int written = uart_write_bytes_with_break(backend->port,
                                              (const char *)data,
                                              length,
                                              break_bits);
    return written == (int)length;
}

static launch_uart_hal_t esp_hal(void) {
    launch_uart_hal_t hal = {
        .write = esp_write,
        .flush_tx = esp_flush_tx,
        .set_baud = esp_set_baud,
        .read = esp_read,
        .poll_event = esp_poll_event,
        .now_ms = esp_now_ms,
        .sleep_ms = esp_sleep_ms,
        .flush_rx = esp_flush_rx,
        .resync = esp_resync,
        .wake = esp_wake,
        .gpio_reset = esp_gpio_reset,
        .write_with_break = esp_write_with_break,
    };
    return hal;
}

esp_err_t launch_uart_esp_configure(launch_uart_esp_backend_t *backend,
                                    uart_port_t port,
                                    gpio_num_t reset_gpio,
                                    gpio_num_t wake_gpio,
                                    QueueHandle_t *event_queue) {
    const uart_config_t uart_config = {
        .baud_rate = LAUNCH_UART_BAUD_19200,
        .data_bits = UART_DATA_8_BITS,
        .parity = UART_PARITY_DISABLE,
        .stop_bits = UART_STOP_BITS_1,
        .flow_ctrl = UART_HW_FLOWCTRL_DISABLE,
    };
    const uart_intr_config_t uart_intr = {
        .intr_enable_mask = UART_INTR_RXFIFO_FULL |
                            UART_INTR_RXFIFO_TOUT |
                            UART_INTR_PARITY_ERR |
                            UART_INTR_RXFIFO_OVF |
                            UART_INTR_BRK_DET |
                            UART_INTR_FRAM_ERR |
                            UART_INTR_GLITCH_DET,
        .rxfifo_full_thresh = 64,
        .rx_timeout_thresh = 64,
    };
    esp_err_t status;

    if (backend == NULL || event_queue == NULL)
        return ESP_ERR_INVALID_ARG;
    backend->port = port;
    backend->reset_gpio = reset_gpio;
    backend->wake_gpio = wake_gpio;
    backend->event_queue = NULL;
    status = uart_param_config(port, &uart_config);
    if (status != ESP_OK)
        return status;
    status = uart_set_pin(port,
                          OPS_UART_TX_GPIO,
                          OPS_UART_RX_GPIO,
                          UART_PIN_NO_CHANGE,
                          UART_PIN_NO_CHANGE);
    if (status != ESP_OK)
        return status;
    status = uart_driver_install(port,
                                 LAUNCH_UART_RX_RING_SIZE,
                                 0,
                                 LAUNCH_UART_EVENT_QUEUE_LENGTH,
                                 &backend->event_queue,
                                 0);
    if (status != ESP_OK)
        return status;
    *event_queue = backend->event_queue;
    status = uart_intr_config(port, &uart_intr);
    if (status != ESP_OK)
        return status;
    if (reset_gpio != GPIO_NUM_NC) {
        status = gpio_set_level(reset_gpio, 1);
        if (status != ESP_OK)
            return status;
        status = gpio_set_direction(reset_gpio, GPIO_MODE_OUTPUT_OD);
        if (status != ESP_OK)
            return status;
    }
    /* Deliberately do not configure or drive wake_gpio until hardware rules it. */
    ESP_LOGI(LAUNCH_UART_TAG,
             "UART1 TX=%d RX=%d baud=%u RX ring=%u wake GPIO%d pending",
             OPS_UART_TX_GPIO,
             OPS_UART_RX_GPIO,
             LAUNCH_UART_BAUD_19200,
             LAUNCH_UART_RX_RING_SIZE,
             wake_gpio);
    return ESP_OK;
}

launch_uart_init_status_t launch_uart_esp_bind(launch_uart_t *transport,
                                               launch_uart_esp_backend_t *backend,
                                               uint32_t configured_baud,
                                               launch_uart_parser_t parser,
                                               void *parser_context) {
    if (transport == NULL || backend == NULL)
        return LAUNCH_UART_INIT_BAD_ADAPTER;
    launch_uart_hal_t hal = esp_hal();
    if (backend->reset_gpio == GPIO_NUM_NC)
        hal.gpio_reset = NULL;
    hal.context = backend;
    return launch_uart_init(transport, &hal, configured_baud, parser, parser_context);
}

void launch_uart_esp_handle_event(launch_uart_t *transport,
                                  const uart_event_t *event) {
    launch_uart_esp_backend_t *backend;
    ops_uart_event_t translated = {0};

    if (transport == NULL || event == NULL)
        return;
    backend = transport->hal.context;
    if (backend == NULL)
        return;
    switch (event->type) {
    case UART_DATA: {
        /* DATA is a notification only.  The owner task performs one bounded
         * available-byte drain after dispatching this hint; reading here too
         * would permit two budgets in one task turn. */
        break;
    }
    case UART_FIFO_OVF:
        translated.type = OPS_UART_EVENT_FIFO_OVERFLOW;
        translated.error_flags = OPS_UART_ERROR_FIFO_OVERFLOW;
        (void)launch_uart_handle_direct_fault(transport, &translated);
        break;
    case UART_BUFFER_FULL:
        translated.type = OPS_UART_EVENT_BUFFER_FULL;
        translated.error_flags = OPS_UART_ERROR_BUFFER_FULL;
        (void)launch_uart_handle_direct_fault(transport, &translated);
        break;
    case UART_PARITY_ERR:
        translated.type = OPS_UART_EVENT_PARITY_ERROR;
        translated.error_flags = OPS_UART_ERROR_PARITY;
        (void)launch_uart_handle_direct_fault(transport, &translated);
        break;
    case UART_FRAME_ERR:
        translated.type = OPS_UART_EVENT_FRAME_ERROR;
        translated.error_flags = OPS_UART_ERROR_FRAME;
        (void)launch_uart_handle_direct_fault(transport, &translated);
        break;
    case UART_BREAK:
        translated.type = OPS_UART_EVENT_BREAK;
        (void)launch_uart_handle_direct_fault(transport, &translated);
        break;
    default:
        translated.type = OPS_UART_EVENT_UNKNOWN;
        (void)launch_uart_handle_direct_fault(transport, &translated);
        break;
    }
}

bool launch_uart_esp_buffered_data_len(
    const launch_uart_esp_backend_t *backend, size_t *length) {
    size_t buffered = 0u;

    if (length != NULL)
        *length = 0u;
    if (backend == NULL || backend->event_queue == NULL || length == NULL)
        return false;
    if (uart_get_buffered_data_len(backend->port, &buffered) != ESP_OK)
        return false;
    *length = buffered;
    return true;
}

void launch_uart_esp_stop(launch_uart_t *transport,
                          launch_uart_esp_backend_t *backend) {
    if (backend == NULL)
        return;
    (void)uart_driver_delete(backend->port);
    backend->event_queue = NULL;
    (void)launch_uart_deinit(transport);
}

#endif /* ESP_PLATFORM */
