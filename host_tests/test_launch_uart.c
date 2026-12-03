/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include <assert.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdatomic.h>
#include <pthread.h>
#include <sched.h>
#include <stdio.h>
#include <string.h>

#include "launch_uart.h"
#include "ops_stream_parser.h"


_Static_assert(LAUNCH_UART_STARTUP_SUPERVISION_BOUND_MS == 51400u,
               "current recovery constants must yield a 51,400-ms startup bound");

typedef struct {
    uint32_t baud;
    uint32_t radar_baud;
    bool radar_responsive;
    bool rolling_mode;
    bool transition_responsive;
    bool silent_responses;
    bool wake_supported;
    bool gpio_reset_ok;
    bool break_ok;
    bool fail_set_baud;
    bool fail_flush_rx;
    bool fail_probe_write;
    bool fail_query_write;
    bool fail_query_read;
    bool fail_query_read_once;
    uint32_t fail_query_read_once_baud;
    bool fail_flush_tx;
    uint32_t flush_advance_ms;
    bool queue_transition_response;
    bool transition_response_read;
    uint32_t now_ms;
    uint8_t writes[256][32];
    size_t write_lengths[256];
    size_t write_count;
    size_t gs_count;
    uint32_t gs_bauds[4];
    uint32_t set_bauds[64];
    size_t set_baud_count;
    size_t flush_count;
    size_t wake_count;
    size_t gpio_reset_count;
    size_t break_count;
    uint8_t break_payload[32];
    size_t break_length;
    uint32_t break_bits;
    size_t sleep_calls;
    uint32_t sleep_durations[64];
    uint32_t slept_ms;
    uint32_t max_read_timeout;
    uint8_t response[2048];
    const uint8_t *response_data;
    size_t response_length;
    size_t response_offset;
    size_t read_count;
    const uint8_t *version_response;
    size_t version_response_length;
    uint8_t transition_response[64];
    size_t transition_response_length;
    size_t transition_response_offset;
    bool split_response;
    size_t response_chunk_lengths[128];
    size_t response_chunk_count;
    size_t response_chunk_index;
    size_t response_chunk_offset;
    const uint8_t *query_response;
    size_t query_response_length;
    const uint8_t *drain_response;
    size_t drain_response_length;
    uint32_t query_read_advance_ms;
    ops_uart_poll_status_t poll_events[128];
    size_t poll_event_count;
    size_t poll_event_index;
    bool parser_called;
    size_t parser_received_bytes;
    size_t fallback_calls;
    size_t reset_calls;
    char legacy_line[64];
    size_t legacy_line_length;
    char delivered_lines[8][64];
    size_t delivered_line_count;
    size_t flush_rx_count;
    char events[256];
    size_t event_count;
    launch_uart_t *boundary_transport;
    bool interleave_boundary;
    pthread_t boundary_thread;
    _Atomic bool boundary_event_started;
    _Atomic size_t boundary_parser_calls;
    _Atomic bool boundary_parser_early;
    ops_parser_t *stream_parser;
    ops_capture_t *stream_capture;
    uint64_t stream_parser_time_us;
    ops_parser_status_t stream_parser_status;
} mock_link_t;

static void mock_event(mock_link_t *mock, char event) {
    assert(mock->event_count < sizeof(mock->events));
    mock->events[mock->event_count++] = event;
}

static int mock_write(void *context, const uint8_t *data, size_t length) {
    mock_link_t *mock = context;
    mock_event(mock, 'W');
    assert(mock->write_count < 256);
    assert(length <= sizeof(mock->writes[0]));
    memcpy(mock->writes[mock->write_count], data, length);
    mock->write_lengths[mock->write_count] = length;
    mock->write_count++;

    bool version_probe = length == 2u && data[0] == '?' && data[1] == 'V';

    if (length == 2u && mock->query_response != NULL) {
        if (mock->query_response_length <= sizeof(mock->response)) {
            memcpy(mock->response, mock->query_response,
                   mock->query_response_length);
            mock->response_data = NULL;
        } else {
            mock->response_data = mock->query_response;
        }
        mock->response_length = mock->query_response_length;
        mock->response_offset = 0u;
        mock->response_chunk_index = 0u;
        mock->response_chunk_offset = 0u;
        if (mock->fail_query_write)
            return (int)length - 1;
    } else if (version_probe) {
        mock->response_data = NULL;
        bool answer = mock->radar_responsive && !mock->rolling_mode &&
                      mock->baud == mock->radar_baud;
        mock->response_offset = 0;
        if (mock->silent_responses ||
            (mock->rolling_mode && mock->baud == mock->radar_baud)) {
            mock->response_length = 0u;
        } else if (answer) {
            static const uint8_t valid[] = "{\"Version\":\"host\"}\r\n";
            static const uint8_t valid_unterminated[] =
                "{\"Version\":\"host\"}";
            if (mock->version_response != NULL) {
                assert(mock->version_response_length <= sizeof(mock->response));
                memcpy(mock->response, mock->version_response,
                       mock->version_response_length);
                mock->response_length = mock->version_response_length;
            } else if (mock->split_response) {
                static const uint8_t suffix[] = "framing-garbage";
                memcpy(mock->response,
                       valid_unterminated,
                       sizeof(valid_unterminated) - 1u);
                memcpy(mock->response + sizeof(valid_unterminated) - 1u,
                       suffix,
                       sizeof(suffix) - 1u);
                mock->response_length = sizeof(valid_unterminated) - 1u +
                                         sizeof(suffix) - 1u;
            } else {
                memcpy(mock->response, valid, sizeof(valid) - 1u);
                mock->response_length = sizeof(valid) - 1u;
            }
            mock->response_chunk_index = 0u;
            mock->response_chunk_offset = 0u;
        } else {
            static const uint8_t garbage[] = "framing-garbage\r\n";
            memcpy(mock->response, garbage, sizeof(garbage) - 1);
            mock->response_length = sizeof(garbage) - 1;
            mock->response_chunk_count = 0u;
            mock->response_chunk_index = 0u;
            mock->response_chunk_offset = 0u;
        }
        if (mock->fail_probe_write)
            return -1;
    } else if (length == 2 && data[0] == 'G' && data[1] == 'S') {
        if (mock->gs_count < sizeof(mock->gs_bauds) / sizeof(mock->gs_bauds[0]))
            mock->gs_bauds[mock->gs_count] = mock->baud;
        mock->gs_count++;
        if (mock->baud == mock->radar_baud)
            mock->rolling_mode = false;
    } else if (length == 4 && memcmp(data, "DII5", 4) == 0) {
        mock->radar_baud = LAUNCH_UART_BAUD_230400;
        if (!mock->transition_responsive)
            mock->radar_responsive = false;
        if (mock->queue_transition_response) {
            static const uint8_t baud_ack[] =
                "{\"UartBaudRate\":230400}\r\n";
            memcpy(mock->transition_response,
                   baud_ack,
                   sizeof(baud_ack) - 1u);
            mock->transition_response_length = sizeof(baud_ack) - 1u;
            mock->transition_response_offset = 0u;
        }
    }

    return (int)length;
}

static bool mock_flush(void *context, uint32_t timeout_ms) {
    mock_link_t *mock = context;
    mock_event(mock, 'F');
    assert(timeout_ms == LAUNCH_UART_ATTEMPT_TIMEOUT_MS);
    mock->flush_count++;
    mock->now_ms += mock->flush_advance_ms;
    return !mock->fail_flush_tx;
}

static bool mock_set_baud(void *context, uint32_t baud) {
    mock_link_t *mock = context;
    mock_event(mock, 'B');
    mock->baud = baud;
    assert(mock->set_baud_count < 64);
    mock->set_bauds[mock->set_baud_count++] = baud;
    return !mock->fail_set_baud;
}

static int mock_read(void *context, uint8_t *data, size_t capacity, uint32_t timeout_ms) {
    mock_link_t *mock = context;
    const uint8_t *response_data = mock->response_data != NULL
                                  ? mock->response_data
                                  : mock->response;
    bool fail_read_once = mock->fail_query_read_once &&
                          (mock->fail_query_read_once_baud == 0u ||
                           mock->baud == mock->fail_query_read_once_baud);
    mock->read_count++;
    assert(timeout_ms <= LAUNCH_UART_ATTEMPT_TIMEOUT_MS);
    if (timeout_ms > mock->max_read_timeout)
        mock->max_read_timeout = timeout_ms;
    if (mock->transition_response_offset < mock->transition_response_length) {
        if (mock->fail_query_read || fail_read_once) {
            mock->fail_query_read_once = false;
            return -1;
        }
        size_t remaining = mock->transition_response_length -
                           mock->transition_response_offset;
        if (remaining > capacity)
            remaining = capacity;
        memcpy(data,
               mock->transition_response + mock->transition_response_offset,
               remaining);
        mock->transition_response_offset += remaining;
        if (remaining != 0u)
            mock->transition_response_read = true;
        return (int)remaining;
    }
    if (mock->response_offset == mock->response_length) {
        mock->now_ms += timeout_ms;
        return 0;
    }
    if (mock->fail_query_read || fail_read_once) {
        mock->fail_query_read_once = false;
        return -1;
    }
    size_t remaining = mock->response_length - mock->response_offset;
    if (mock->response_chunk_count != 0u) {
        assert(mock->response_chunk_index < mock->response_chunk_count);
        size_t chunk_remaining = mock->response_chunk_lengths[
            mock->response_chunk_index] - mock->response_chunk_offset;
        if (remaining > chunk_remaining)
            remaining = chunk_remaining;
    }
    if (remaining > capacity)
        remaining = capacity;
    memcpy(data, response_data + mock->response_offset, remaining);
    mock->response_offset += remaining;
    mock->now_ms += mock->query_read_advance_ms;
    if (mock->response_chunk_count != 0u) {
        mock->response_chunk_offset += remaining;
        if (mock->response_chunk_offset ==
            mock->response_chunk_lengths[mock->response_chunk_index]) {
            mock->response_chunk_index++;
            mock->response_chunk_offset = 0u;
        }
    }
    return (int)remaining;
}

static uint32_t mock_now(void *context) {
    return ((mock_link_t *)context)->now_ms;
}

static ops_uart_poll_status_t mock_poll_event(void *context) {
    mock_link_t *mock = context;
    if (mock->poll_event_index == mock->poll_event_count)
        return OPS_UART_POLL_NONE;
    return mock->poll_events[mock->poll_event_index++];
}

static void mock_sleep(void *context, uint32_t duration_ms) {
    mock_link_t *mock = context;
    mock_event(mock, 'S');
    mock->sleep_calls++;
    assert(mock->sleep_calls <= sizeof(mock->sleep_durations) /
                                sizeof(mock->sleep_durations[0]));
    mock->sleep_durations[mock->sleep_calls - 1u] = duration_ms;
    mock->slept_ms += duration_ms;
    mock->now_ms += duration_ms;
}

static void *boundary_event_thread(void *context) {
    mock_link_t *mock = context;
    static const ops_uart_event_t data = {
        .type = OPS_UART_EVENT_DATA,
        .size = 3u,
        .error_flags = 0u,
    };
    static const uint8_t bytes[] = "abc";
    atomic_store_explicit(&mock->boundary_event_started, true,
                          memory_order_release);
    (void)launch_uart_handle_event(mock->boundary_transport,
                                   &data, bytes, sizeof(bytes) - 1u);
    return NULL;
}

static bool mock_flush_rx(void *context) {
    mock_link_t *mock = context;
    size_t parser_calls_before;
    mock_event(mock, 'R');
    mock->flush_rx_count++;
    mock->response_offset = mock->response_length;
    mock->transition_response_offset = mock->transition_response_length;
    mock->response_data = NULL;
    if (mock->drain_response != NULL) {
        if (mock->drain_response_length <= sizeof(mock->response)) {
            memcpy(mock->response, mock->drain_response,
                   mock->drain_response_length);
        } else {
            mock->response_data = mock->drain_response;
        }
        mock->response_length = mock->drain_response_length;
        mock->response_offset = 0u;
        mock->response_chunk_index = 0u;
        mock->response_chunk_offset = 0u;
    }
    if (!mock->interleave_boundary)
        return !mock->fail_flush_rx;

    parser_calls_before = atomic_load_explicit(&mock->boundary_parser_calls,
                                               memory_order_acquire);
    assert(pthread_create(&mock->boundary_thread, NULL,
                          boundary_event_thread, mock) == 0);
    for (size_t attempt = 0u; attempt < 100000u; ++attempt) {
        if (atomic_load_explicit(&mock->boundary_event_started,
                                 memory_order_acquire))
            break;
        sched_yield();
    }
    for (size_t attempt = 0u; attempt < 100000u; ++attempt) {
        if (atomic_load_explicit(&mock->boundary_parser_calls,
                                 memory_order_acquire) != parser_calls_before)
            break;
        sched_yield();
    }
    return !mock->fail_flush_rx;
}

static bool mock_wake(void *context, uint32_t timeout_ms) {
    mock_link_t *mock = context;
    (void)timeout_ms;
    mock->wake_count++;
    return mock->wake_supported;
}

static bool mock_gpio_reset(void *context, uint32_t timeout_ms) {
    mock_link_t *mock = context;
    assert(timeout_ms == LAUNCH_UART_ATTEMPT_TIMEOUT_MS);
    mock->gpio_reset_count++;
    return mock->gpio_reset_ok;
}

static bool mock_write_with_break(void *context,
                                  const uint8_t *data,
                                  size_t length,
                                  uint32_t break_bits) {
    mock_link_t *mock = context;
    mock_event(mock, 'K');
    assert(length == 2u);
    assert(data[0] == 0x03u && data[1] == 0x03u);
    memcpy(mock->break_payload, data, length);
    mock->break_length = length;
    mock->break_bits = break_bits;
    mock->break_count++;
    return mock->break_ok;
}

static bool mock_parser(void *context, const uint8_t *data, size_t length) {
    mock_link_t *mock = context;
    mock->parser_called = true;
    mock->parser_received_bytes += length;
    if (mock->stream_parser != NULL) {
        assert(mock->stream_capture != NULL);
        mock->stream_parser_status = ops_parser_feed(
            mock->stream_parser, data, length, mock->stream_parser_time_us++);
    }
    atomic_fetch_add_explicit(&mock->boundary_parser_calls, 1u,
                              memory_order_release);
    if (mock->boundary_transport != NULL &&
        atomic_load_explicit(&mock->boundary_transport->rx_boundary_active,
                             memory_order_acquire))
        atomic_store_explicit(&mock->boundary_parser_early, true,
                              memory_order_release);
    if (length == 3 && memcmp(data, "abc", 3) == 0)
        return true;
    return false;
}

static bool mock_fallback(void *context, const uint8_t *data, size_t length) {
    mock_link_t *mock = context;
    mock->fallback_calls++;
    for (size_t index = 0; index < length; index++) {
        if (data[index] == '\n') {
            if (mock->legacy_line_length != 0u &&
                mock->delivered_line_count < sizeof(mock->delivered_lines) /
                                                sizeof(mock->delivered_lines[0])) {
                memcpy(mock->delivered_lines[mock->delivered_line_count],
                       mock->legacy_line,
                       mock->legacy_line_length);
                mock->delivered_lines[mock->delivered_line_count][mock->legacy_line_length] = '\0';
                mock->delivered_line_count++;
            }
            mock->legacy_line_length = 0u;
        } else if (mock->legacy_line_length + 1u < sizeof(mock->legacy_line)) {
            mock->legacy_line[mock->legacy_line_length++] = (char)data[index];
        }
    }
    return true;
}

static void mock_reset_fallback(void *context) {
    mock_link_t *mock = context;
    mock->reset_calls++;
    mock->legacy_line_length = 0u;
}

static void signal_stream_parser_uart_error(void *context) {
    ops_parser_t *parser = context;
    assert(parser != NULL);
    assert(ops_parser_signal(parser,
                             OPS_PARSER_INPUT_UART_ERROR,
                             OPS_PARSER_QUIET_WINDOW_US + 1u) ==
           OPS_PARSER_STATUS_UART_ERROR);
}

static launch_uart_t make_transport(mock_link_t *mock, uint32_t configured_baud) {
    launch_uart_hal_t hal = {
        .context = mock,
        .write = mock_write,
        .flush_tx = mock_flush,
        .set_baud = mock_set_baud,
        .read = mock_read,
        .poll_event = mock_poll_event,
        .now_ms = mock_now,
        .sleep_ms = mock_sleep,
        .flush_rx = mock_flush_rx,
        .wake = mock_wake,
        .gpio_reset = mock_gpio_reset,
        .write_with_break = mock_write_with_break,
    };
    launch_uart_t transport = {0};
    assert(launch_uart_init(&transport,
                            &hal,
                            configured_baud,
                            mock_parser,
                            mock) == LAUNCH_UART_INIT_OK);
    launch_uart_set_fallback(&transport, mock_fallback, mock);
    launch_uart_set_input_reset(&transport, mock_reset_fallback, mock);
    return transport;
}

static void assert_version_probe(const mock_link_t *mock, size_t index) {
    static const uint8_t expected_probe[] = {'?', 'V'};

    assert(index < mock->write_count);
    assert(mock->write_lengths[index] == sizeof(expected_probe));
    assert(memcmp(mock->writes[index], expected_probe,
                  sizeof(expected_probe)) == 0);
}

static void test_byte_exact_write(void) {
    mock_link_t mock = {0};
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_2M);
    static const uint8_t payload[] = {0x00, 0x03, '\n', 0xff};

    assert(launch_uart_write(&transport, payload, sizeof(payload)) == LAUNCH_UART_OK);
    assert(mock.write_count == 1);
    assert(mock.write_lengths[0] == sizeof(payload));
    assert(memcmp(mock.writes[0], payload, sizeof(payload)) == 0);
}

typedef struct {
    launch_uart_t *transport;
    launch_uart_query_status_t status;
} query_thread_context_t;

static void *query_wrong_owner_thread(void *context) {
    query_thread_context_t *query = context;
    launch_uart_query_result_t result = {0};
    query->status = launch_uart_query(query->transport,
                                      LAUNCH_UART_QUERY_VERSION, &result);
    launch_uart_flush_rx_commit(query->transport);
    return NULL;
}

static void test_bench_query_commands_are_exact_and_unverified(void) {
    static const uint8_t response[] = "reply\r\n";
    static const struct {
        launch_uart_query_t query;
        uint8_t first;
        uint8_t second;
    } queries[] = {
        {LAUNCH_UART_QUERY_VERSION, '?', 'V'},
        {LAUNCH_UART_QUERY_UNITS, 'U', '?'},
        {LAUNCH_UART_QUERY_RANGE, 'R', '?'},
        {LAUNCH_UART_QUERY_MODULE, '?', '?'},
        {LAUNCH_UART_QUERY_POWER, 'P', '?'},
    };

    for (size_t index = 0u; index < sizeof(queries) / sizeof(queries[0]); ++index) {
        mock_link_t mock = {0};
        mock.query_response = response;
        mock.query_response_length = sizeof(response) - 1u;
        launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_230400);
        assert(launch_uart_flush_rx_begin(&transport));
        launch_uart_query_result_t result = {0};
        assert(launch_uart_query(&transport, queries[index].query, &result) ==
               LAUNCH_UART_QUERY_STATUS_OK);
        assert(result.query == queries[index].query);
        assert(result.semantic_status != NULL);
        assert(strcmp(result.semantic_status, "unverified") == 0);
        assert(result.bytes_received == sizeof(response) - 1u);
        assert(result.prefix_length == sizeof(response) - 1u);
        assert(result.omitted_bytes == 0u);
        assert(result.quiet_complete);
        assert(mock.write_count == 1u);
        assert(mock.write_lengths[0] == 2u);
        assert(mock.writes[0][0] == queries[index].first);
        assert(mock.writes[0][1] == queries[index].second);
        assert(mock.writes[0][1] != '\r');
        uint8_t prefix[16] = {0};
        assert(launch_uart_query_copy_prefix(&transport, prefix, sizeof(prefix)) ==
               sizeof(response) - 1u);
        assert(memcmp(prefix, response, sizeof(response) - 1u) == 0);
        size_t retained_length = 0u;
        const uint8_t *retained = launch_uart_query_prefix(&transport,
                                                           &retained_length);
        assert(retained == transport.probe_buffer);
        assert(retained_length == sizeof(response) - 1u);
        assert(memcmp(retained, response, retained_length) == 0);
        assert(!mock.parser_called);
        launch_uart_flush_rx_commit(&transport);
    }
}

static void test_bench_query_capture_detection_spans_reads(void) {
    static const uint8_t response[] =
        "{\"nested\":{\"note\":\"} ] { \\\"quoted\\\"\","
        "\"text\":\"braces } and ]\"},\"I\"\n : \t [1,2]}";
    mock_link_t mock = {0};
    mock.query_response = response;
    mock.query_response_length = sizeof(response) - 1u;
    const char *key = strstr((const char *)response, "\"I\"");
    assert(key != NULL);
    size_t key_offset = (size_t)(key - (const char *)response);
    mock.response_chunk_count = 3u;
    mock.response_chunk_lengths[0] = key_offset + 2u;
    mock.response_chunk_lengths[1] = 4u;
    mock.response_chunk_lengths[2] = mock.query_response_length -
                                      mock.response_chunk_lengths[0] -
                                      mock.response_chunk_lengths[1];
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_230400);
    assert(launch_uart_flush_rx_begin(&transport));
    launch_uart_query_result_t result = {0};
    assert(launch_uart_query(&transport, LAUNCH_UART_QUERY_MODULE, &result) ==
           LAUNCH_UART_QUERY_STATUS_CAPTURE);
    assert(result.capture_detected);
    assert(!result.quiet_complete);
    assert(result.prefix_length == sizeof(response) - 1u);
    launch_uart_flush_rx_abort(&transport);

    static const uint8_t trigger_response[] =
        "{\"nested\":{\"note\":\"} ] { \\\"trigger\\\"\"},"
        "\"trigger_velocity_detected\"\n:\tfalse}";
    mock_link_t trigger_mock = {0};
    trigger_mock.query_response = trigger_response;
    trigger_mock.query_response_length = sizeof(trigger_response) - 1u;
    trigger_mock.response_chunk_count = 2u;
    trigger_mock.response_chunk_lengths[0] = 1u;
    trigger_mock.response_chunk_lengths[1] = sizeof(trigger_response) - 2u;
    launch_uart_t trigger_transport = make_transport(&trigger_mock,
                                                     LAUNCH_UART_BAUD_230400);
    assert(launch_uart_flush_rx_begin(&trigger_transport));
    launch_uart_query_result_t trigger_result = {0};
    assert(launch_uart_query(&trigger_transport, LAUNCH_UART_QUERY_MODULE,
                             &trigger_result) ==
           LAUNCH_UART_QUERY_STATUS_CAPTURE);
    assert(trigger_result.capture_detected);
    launch_uart_flush_rx_abort(&trigger_transport);

    static const uint8_t q_response[] =
        "{\"nested\":{\"note\":\"quoted \\\"Q\\\" and } ]\"},"
        "\"Q\" : [3,4]}";
    mock_link_t q_mock = {0};
    q_mock.query_response = q_response;
    q_mock.query_response_length = sizeof(q_response) - 1u;
    q_mock.response_chunk_count = 3u;
    q_mock.response_chunk_lengths[0] = 7u;
    q_mock.response_chunk_lengths[1] = 9u;
    q_mock.response_chunk_lengths[2] = q_mock.query_response_length - 16u;
    launch_uart_t q_transport = make_transport(&q_mock, LAUNCH_UART_BAUD_230400);
    assert(launch_uart_flush_rx_begin(&q_transport));
    launch_uart_query_result_t q_result = {0};
    assert(launch_uart_query(&q_transport, LAUNCH_UART_QUERY_MODULE, &q_result) ==
           LAUNCH_UART_QUERY_STATUS_CAPTURE);
    assert(q_result.capture_detected);
    launch_uart_flush_rx_abort(&q_transport);

    static const uint8_t sz_response[] =
        "{\"time\":1.0,\"unit\":\"mph\",\"speed\":[1.0],"
        "\"magnitude\":[2.0]}";
    mock_link_t sz_mock = {0};
    sz_mock.query_response = sz_response;
    sz_mock.query_response_length = sizeof(sz_response) - 1u;
    launch_uart_t sz_transport = make_transport(&sz_mock,
                                                LAUNCH_UART_BAUD_230400);
    assert(launch_uart_flush_rx_begin(&sz_transport));
    launch_uart_query_result_t sz_result = {0};
    assert(launch_uart_query(&sz_transport, LAUNCH_UART_QUERY_MODULE,
                             &sz_result) == LAUNCH_UART_QUERY_STATUS_CAPTURE);
    assert(sz_result.capture_detected);
    launch_uart_flush_rx_abort(&sz_transport);

    static const uint8_t metadata_response[] =
        "{\"nested\":{\"note\":\"} ] { \\\"I\\\": ["
        "\"},\"metadata\":\"trigger velocity dump overflow\","
        "\"text\":\"I Q\"}";
    mock_link_t metadata_mock = {0};
    metadata_mock.query_response = metadata_response;
    metadata_mock.query_response_length = sizeof(metadata_response) - 1u;
    launch_uart_t metadata_transport = make_transport(&metadata_mock,
                                                      LAUNCH_UART_BAUD_230400);
    assert(launch_uart_flush_rx_begin(&metadata_transport));
    launch_uart_query_result_t metadata_result = {0};
    assert(launch_uart_query(&metadata_transport, LAUNCH_UART_QUERY_MODULE,
                             &metadata_result) == LAUNCH_UART_QUERY_STATUS_OK);
    assert(!metadata_result.capture_detected);
    launch_uart_flush_rx_abort(&metadata_transport);
}

static void test_bench_tail_drain_is_bounded_and_no_command(void) {
    mock_link_t empty_mock = {0};
    launch_uart_t empty_transport = make_transport(&empty_mock,
                                                    LAUNCH_UART_BAUD_230400);
    assert(launch_uart_flush_rx_begin(&empty_transport));
    launch_uart_query_result_t empty_result = {0};
    assert(launch_uart_drain_tail(&empty_transport, &empty_result) ==
           LAUNCH_UART_QUERY_STATUS_OK);
    assert(empty_result.query == LAUNCH_UART_QUERY_COUNT);
    assert(empty_result.quiet_complete);
    assert(empty_result.bytes_received == 0u);
    assert(empty_mock.write_count == 0u);
    launch_uart_flush_rx_abort(&empty_transport);

    static const uint8_t capture_response[] = "{\"I\":[1,2]}";
    mock_link_t capture_mock = {0};
    capture_mock.drain_response = capture_response;
    capture_mock.drain_response_length = sizeof(capture_response) - 1u;
    launch_uart_t capture_transport = make_transport(&capture_mock,
                                                     LAUNCH_UART_BAUD_230400);
    assert(launch_uart_flush_rx_begin(&capture_transport));
    launch_uart_query_result_t capture_result = {0};
    assert(launch_uart_drain_tail(&capture_transport, &capture_result) ==
           LAUNCH_UART_QUERY_STATUS_CAPTURE);
    assert(capture_result.capture_detected);
    assert(capture_mock.write_count == 0u);
    launch_uart_flush_rx_abort(&capture_transport);

    mock_link_t read_error_mock = {0};
    read_error_mock.drain_response = (const uint8_t *)"tail";
    read_error_mock.drain_response_length = 4u;
    read_error_mock.fail_query_read = true;
    launch_uart_t read_error_transport = make_transport(&read_error_mock,
                                                        LAUNCH_UART_BAUD_230400);
    assert(launch_uart_flush_rx_begin(&read_error_transport));
    launch_uart_query_result_t read_error_result = {0};
    assert(launch_uart_drain_tail(&read_error_transport, &read_error_result) ==
           LAUNCH_UART_QUERY_STATUS_READ_ERROR);
    assert(read_error_mock.write_count == 0u);
    launch_uart_flush_rx_abort(&read_error_transport);

    static uint8_t limit_response[LAUNCH_UART_TAIL_DRAIN_MAX_READS][4];
    for (size_t index = 0u; index < LAUNCH_UART_TAIL_DRAIN_MAX_READS; ++index)
        memset(limit_response[index], (int)('a' + (index % 26u)),
               sizeof(limit_response[index]));
    mock_link_t limit_mock = {0};
    limit_mock.drain_response = &limit_response[0][0];
    limit_mock.drain_response_length = sizeof(limit_response);
    limit_mock.response_chunk_count = LAUNCH_UART_TAIL_DRAIN_MAX_READS;
    for (size_t index = 0u;
         index < LAUNCH_UART_TAIL_DRAIN_MAX_READS;
         ++index)
        limit_mock.response_chunk_lengths[index] = 4u;
    launch_uart_t limit_transport = make_transport(&limit_mock,
                                                   LAUNCH_UART_BAUD_230400);
    assert(launch_uart_flush_rx_begin(&limit_transport));
    launch_uart_query_result_t limit_result = {0};
    assert(launch_uart_drain_tail(&limit_transport, &limit_result) ==
           LAUNCH_UART_QUERY_STATUS_LIMIT);
    assert(limit_result.reads == LAUNCH_UART_TAIL_DRAIN_MAX_READS);
    assert(limit_mock.write_count == 0u);
    launch_uart_flush_rx_abort(&limit_transport);
}

static void test_bench_query_bounds_and_typed_failures(void) {
    static const uint8_t empty[] = "";
    mock_link_t timeout_mock = {0};
    timeout_mock.query_response = empty;
    launch_uart_t timeout_transport = make_transport(&timeout_mock, LAUNCH_UART_BAUD_230400);
    assert(launch_uart_flush_rx_begin(&timeout_transport));
    launch_uart_query_result_t timeout_result = {0};
    assert(launch_uart_query(&timeout_transport, LAUNCH_UART_QUERY_VERSION,
                             &timeout_result) == LAUNCH_UART_QUERY_STATUS_TIMEOUT);
    assert(timeout_result.bytes_received == 0u);
    launch_uart_flush_rx_abort(&timeout_transport);

    mock_link_t read_error_mock = {0};
    read_error_mock.query_response = (const uint8_t *)"reply";
    read_error_mock.query_response_length = 5u;
    read_error_mock.fail_query_read = true;
    launch_uart_t read_error_transport = make_transport(&read_error_mock, LAUNCH_UART_BAUD_230400);
    assert(launch_uart_flush_rx_begin(&read_error_transport));
    launch_uart_query_result_t read_error_result = {0};
    assert(launch_uart_query(&read_error_transport, LAUNCH_UART_QUERY_VERSION,
                             &read_error_result) == LAUNCH_UART_QUERY_STATUS_READ_ERROR);
    launch_uart_flush_rx_abort(&read_error_transport);

    mock_link_t flush_error_mock = {0};
    flush_error_mock.query_response = (const uint8_t *)"reply";
    flush_error_mock.query_response_length = 5u;
    flush_error_mock.fail_flush_tx = true;
    launch_uart_t flush_error_transport = make_transport(&flush_error_mock, LAUNCH_UART_BAUD_230400);
    assert(launch_uart_flush_rx_begin(&flush_error_transport));
    launch_uart_query_result_t flush_error_result = {0};
    assert(launch_uart_query(&flush_error_transport, LAUNCH_UART_QUERY_VERSION,
                             &flush_error_result) == LAUNCH_UART_QUERY_STATUS_FLUSH_ERROR);
    launch_uart_flush_rx_abort(&flush_error_transport);

    mock_link_t write_error_mock = {0};
    write_error_mock.query_response = (const uint8_t *)"reply";
    write_error_mock.query_response_length = 5u;
    write_error_mock.fail_query_write = true;
    launch_uart_t write_error_transport = make_transport(&write_error_mock, LAUNCH_UART_BAUD_230400);
    assert(launch_uart_flush_rx_begin(&write_error_transport));
    launch_uart_query_result_t write_error_result = {0};
    assert(launch_uart_query(&write_error_transport, LAUNCH_UART_QUERY_VERSION,
                             &write_error_result) == LAUNCH_UART_QUERY_STATUS_WRITE_ERROR);
    launch_uart_flush_rx_abort(&write_error_transport);

    mock_link_t prefix_mock = {0};
    static uint8_t long_response[300];
    for (size_t index = 0u; index < sizeof(long_response); ++index)
        long_response[index] = (uint8_t)('a' + (index % 20u));
    prefix_mock.query_response = long_response;
    prefix_mock.query_response_length = sizeof(long_response);
    launch_uart_t prefix_transport = make_transport(&prefix_mock, LAUNCH_UART_BAUD_230400);
    assert(launch_uart_flush_rx_begin(&prefix_transport));
    launch_uart_query_result_t prefix_result = {0};
    assert(launch_uart_query(&prefix_transport, LAUNCH_UART_QUERY_VERSION,
                             &prefix_result) == LAUNCH_UART_QUERY_STATUS_OK);
    assert(prefix_result.bytes_received == sizeof(long_response));
    assert(prefix_result.prefix_length == LAUNCH_UART_PROBE_BUFFER_SIZE);
    assert(prefix_result.omitted_bytes == sizeof(long_response) - LAUNCH_UART_PROBE_BUFFER_SIZE);
    launch_uart_flush_rx_commit(&prefix_transport);

    mock_link_t read_limit_mock = {0};
    static const uint8_t eight_chunks[8][4] = {
        {'a', 'a', 'a', 'a'}, {'b', 'b', 'b', 'b'}, {'c', 'c', 'c', 'c'},
        {'d', 'd', 'd', 'd'}, {'e', 'e', 'e', 'e'}, {'f', 'f', 'f', 'f'},
        {'g', 'g', 'g', 'g'}, {'h', 'h', 'h', 'h'},
    };
    read_limit_mock.query_response = &eight_chunks[0][0];
    read_limit_mock.query_response_length = sizeof(eight_chunks);
    memcpy(read_limit_mock.response, eight_chunks, sizeof(eight_chunks));
    read_limit_mock.response_chunk_count = 8u;
    for (size_t index = 0u; index < 8u; ++index)
        read_limit_mock.response_chunk_lengths[index] = 4u;
    launch_uart_t read_limit_transport = make_transport(&read_limit_mock, LAUNCH_UART_BAUD_230400);
    assert(launch_uart_flush_rx_begin(&read_limit_transport));
    launch_uart_query_result_t read_limit_result = {0};
    assert(launch_uart_query(&read_limit_transport, LAUNCH_UART_QUERY_VERSION,
                             &read_limit_result) == LAUNCH_UART_QUERY_STATUS_LIMIT);
    assert(read_limit_result.bytes_received == sizeof(eight_chunks));
    launch_uart_flush_rx_abort(&read_limit_transport);

    /* A queued adapter fault after TX aborts before the bounded reader can
       turn the response into a successful query. */
    mock_link_t fault_mock = {0};
    fault_mock.query_response = (const uint8_t *)"reply";
    fault_mock.query_response_length = 5u;
    fault_mock.poll_events[0] = OPS_UART_POLL_NONE;
    fault_mock.poll_events[1] = OPS_UART_POLL_FAULT;
    fault_mock.poll_event_count = 2u;
    launch_uart_t fault_transport = make_transport(&fault_mock,
                                                    LAUNCH_UART_BAUD_230400);
    assert(launch_uart_flush_rx_begin(&fault_transport));
    launch_uart_query_result_t fault_result = {0};
    assert(launch_uart_query(&fault_transport, LAUNCH_UART_QUERY_VERSION,
                             &fault_result) == LAUNCH_UART_QUERY_STATUS_READ_ERROR);
    assert(fault_mock.write_count == 1u);
    assert(!fault_result.quiet_complete);
    launch_uart_flush_rx_abort(&fault_transport);

    /* A FIFO fault already queued during the no-command tail is typed and
       aborts the owner boundary without dispatching the normal parser. */
    mock_link_t tail_fault_mock = {0};
    tail_fault_mock.poll_events[0] = OPS_UART_POLL_FAULT;
    tail_fault_mock.poll_event_count = 1u;
    launch_uart_t tail_fault_transport = make_transport(&tail_fault_mock,
                                                         LAUNCH_UART_BAUD_230400);
    assert(launch_uart_flush_rx_begin(&tail_fault_transport));
    launch_uart_query_result_t tail_fault_result = {0};
    assert(launch_uart_drain_tail(&tail_fault_transport, &tail_fault_result) ==
           LAUNCH_UART_QUERY_STATUS_READ_ERROR);
    assert(!tail_fault_mock.parser_called);
    launch_uart_flush_rx_abort(&tail_fault_transport);

    mock_link_t absolute_mock = {0};
    absolute_mock.query_response = (const uint8_t *)"12345678";
    absolute_mock.query_response_length = 8u;
    absolute_mock.response_chunk_count = 8u;
    for (size_t index = 0u; index < 8u; ++index)
        absolute_mock.response_chunk_lengths[index] = 1u;
    absolute_mock.query_read_advance_ms = 125u;
    launch_uart_t absolute_transport = make_transport(&absolute_mock, LAUNCH_UART_BAUD_230400);
    assert(launch_uart_flush_rx_begin(&absolute_transport));
    launch_uart_query_result_t absolute_result = {0};
    assert(launch_uart_query(&absolute_transport, LAUNCH_UART_QUERY_VERSION,
                             &absolute_result) == LAUNCH_UART_QUERY_STATUS_LIMIT);
    assert(absolute_result.elapsed_ms >= 1000u);
    assert(absolute_result.elapsed_ms <= LAUNCH_UART_QUERY_TRANSACTION_LIMIT_MS);
    assert(!absolute_result.quiet_complete);
    launch_uart_flush_rx_abort(&absolute_transport);

    /* TX time is part of the same one-second transaction.  A nearly full
       flush leaves only one millisecond for the response quiet window, so a
       partial reply must remain bounded and incomplete. */
    mock_link_t combined_mock = {0};
    combined_mock.query_response = (const uint8_t *)"reply";
    combined_mock.query_response_length = 5u;
    combined_mock.flush_advance_ms = 999u;
    launch_uart_t combined_transport = make_transport(&combined_mock,
                                                       LAUNCH_UART_BAUD_230400);
    assert(launch_uart_flush_rx_begin(&combined_transport));
    launch_uart_query_result_t combined_result = {0};
    assert(launch_uart_query(&combined_transport, LAUNCH_UART_QUERY_VERSION,
                             &combined_result) == LAUNCH_UART_QUERY_STATUS_LIMIT);
    assert(combined_result.bytes_received == 5u);
    assert(combined_result.elapsed_ms <= LAUNCH_UART_QUERY_TRANSACTION_LIMIT_MS);
    assert(!combined_result.quiet_complete);
    launch_uart_flush_rx_abort(&combined_transport);

    /* The no-command tail drain has the same absolute deadline. */
    mock_link_t tail_mock = {0};
    tail_mock.drain_response = (const uint8_t *)"tail";
    tail_mock.drain_response_length = 4u;
    tail_mock.query_read_advance_ms = 999u;
    launch_uart_t tail_transport = make_transport(&tail_mock,
                                                   LAUNCH_UART_BAUD_230400);
    assert(launch_uart_flush_rx_begin(&tail_transport));
    launch_uart_query_result_t tail_result = {0};
    assert(launch_uart_drain_tail(&tail_transport, &tail_result) ==
           LAUNCH_UART_QUERY_STATUS_LIMIT);
    assert(tail_result.bytes_received == 4u);
    assert(tail_result.elapsed_ms <= LAUNCH_UART_QUERY_TRANSACTION_LIMIT_MS);
    assert(!tail_result.quiet_complete);
    launch_uart_flush_rx_abort(&tail_transport);
}

static void test_bench_tail_drain_has_independent_config_budget(void) {
    static uint8_t config_ack[1500];
    memset(config_ack, 'x', sizeof(config_ack));
    memcpy(config_ack, "PowerMode=0\r\ntrigger_velocity=0\r\n",
           sizeof("PowerMode=0\r\ntrigger_velocity=0\r\n") - 1u);

    mock_link_t large_mock = {0};
    large_mock.drain_response = config_ack;
    large_mock.drain_response_length = sizeof(config_ack);
    launch_uart_t large_transport = make_transport(&large_mock,
                                                    LAUNCH_UART_BAUD_230400);
    assert(launch_uart_flush_rx_begin(&large_transport));
    launch_uart_query_result_t large_result = {0};
    assert(launch_uart_drain_tail(&large_transport, &large_result) ==
           LAUNCH_UART_QUERY_STATUS_OK);
    assert(large_result.bytes_received == sizeof(config_ack));
    assert(large_result.reads == 13u);
    assert(large_mock.read_count == 13u);
    assert(large_result.quiet_complete);
    assert(!large_result.capture_detected);
    launch_uart_flush_rx_abort(&large_transport);

    static uint8_t observed_ack[931];
    memset(observed_ack, 'y', sizeof(observed_ack));
    mock_link_t observed_mock = {0};
    observed_mock.drain_response = observed_ack;
    observed_mock.drain_response_length = sizeof(observed_ack);
    observed_mock.response_chunk_count = 8u;
    for (size_t index = 0u; index < observed_mock.response_chunk_count; ++index)
        observed_mock.response_chunk_lengths[index] = 128u;
    observed_mock.response_chunk_lengths[7] = 35u;
    launch_uart_t observed_transport = make_transport(&observed_mock,
                                                       LAUNCH_UART_BAUD_230400);
    assert(launch_uart_flush_rx_begin(&observed_transport));
    launch_uart_query_result_t observed_result = {0};
    assert(launch_uart_drain_tail(&observed_transport, &observed_result) ==
           LAUNCH_UART_QUERY_STATUS_OK);
    assert(observed_result.bytes_received == sizeof(observed_ack));
    assert(observed_result.reads == 9u);
    assert(observed_result.quiet_complete);
    launch_uart_flush_rx_abort(&observed_transport);

    static uint8_t capture_after_limit[1400];
    memset(capture_after_limit, 'z', sizeof(capture_after_limit));
    static const uint8_t capture_marker[] = "{\"I\":[1]}";
    memcpy(capture_after_limit + 1278u, capture_marker,
           sizeof(capture_marker) - 1u);
    mock_link_t capture_mock = {0};
    capture_mock.drain_response = capture_after_limit;
    capture_mock.drain_response_length = sizeof(capture_after_limit);
    launch_uart_t capture_transport = make_transport(&capture_mock,
                                                      LAUNCH_UART_BAUD_230400);
    assert(launch_uart_flush_rx_begin(&capture_transport));
    launch_uart_query_result_t capture_result = {0};
    assert(launch_uart_drain_tail(&capture_transport, &capture_result) ==
           LAUNCH_UART_QUERY_STATUS_CAPTURE);
    assert(capture_result.capture_detected);
    assert(capture_result.bytes_received > LAUNCH_UART_QUERY_MAX_RESPONSE);
    launch_uart_flush_rx_abort(&capture_transport);

    static uint8_t byte_saturation[LAUNCH_UART_TAIL_DRAIN_MAX_RESPONSE + 1u];
    memset(byte_saturation, 'q', sizeof(byte_saturation));
    mock_link_t byte_mock = {0};
    byte_mock.drain_response = byte_saturation;
    byte_mock.drain_response_length = sizeof(byte_saturation);
    launch_uart_t byte_transport = make_transport(&byte_mock,
                                                   LAUNCH_UART_BAUD_230400);
    assert(launch_uart_flush_rx_begin(&byte_transport));
    launch_uart_query_result_t byte_result = {0};
    assert(launch_uart_drain_tail(&byte_transport, &byte_result) ==
           LAUNCH_UART_QUERY_STATUS_LIMIT);
    assert(byte_result.bytes_received == LAUNCH_UART_TAIL_DRAIN_MAX_RESPONSE);
    assert(byte_result.reads <= LAUNCH_UART_TAIL_DRAIN_MAX_READS);
    assert(!byte_result.quiet_complete);
    launch_uart_flush_rx_abort(&byte_transport);

    mock_link_t fault_mock = {0};
    fault_mock.drain_response = config_ack;
    fault_mock.drain_response_length = sizeof(config_ack);
    for (size_t index = 0u; index < 11u; ++index)
        fault_mock.poll_events[index] = OPS_UART_POLL_NONE;
    fault_mock.poll_events[11] = OPS_UART_POLL_FAULT;
    fault_mock.poll_event_count = 12u;
    launch_uart_t fault_transport = make_transport(&fault_mock,
                                                    LAUNCH_UART_BAUD_230400);
    assert(launch_uart_flush_rx_begin(&fault_transport));
    launch_uart_query_result_t fault_result = {0};
    assert(launch_uart_drain_tail(&fault_transport, &fault_result) ==
           LAUNCH_UART_QUERY_STATUS_READ_ERROR);
    assert(fault_result.bytes_received > LAUNCH_UART_QUERY_MAX_RESPONSE);
    assert(!fault_result.quiet_complete);
    launch_uart_flush_rx_abort(&fault_transport);
}

static void test_bench_query_rejects_unsupported_or_unowned_transactions(void) {
    mock_link_t mock = {0};
    mock.query_response = (const uint8_t *)"reply";
    mock.query_response_length = 5u;
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_230400);
    launch_uart_query_result_t result = {0};
    assert(launch_uart_query(&transport, (launch_uart_query_t)99u, &result) ==
           LAUNCH_UART_QUERY_STATUS_UNSUPPORTED);
    assert(launch_uart_query(&transport, LAUNCH_UART_QUERY_VERSION, &result) ==
           LAUNCH_UART_QUERY_STATUS_NO_BOUNDARY);

    assert(launch_uart_flush_rx_begin(&transport));
    query_thread_context_t other = {.transport = &transport};
    pthread_t thread;
    assert(pthread_create(&thread, NULL, query_wrong_owner_thread, &other) == 0);
    assert(pthread_join(thread, NULL) == 0);
    assert(other.status == LAUNCH_UART_QUERY_STATUS_WRONG_OWNER);
    assert(atomic_load_explicit(&transport.rx_boundary_active,
                                memory_order_acquire));
    transport.recovery_active = true;
    assert(launch_uart_query(&transport, LAUNCH_UART_QUERY_VERSION, &result) ==
           LAUNCH_UART_QUERY_STATUS_RECOVERY_ACTIVE);
    transport.recovery_active = false;
    transport.hal.read = NULL;
    assert(launch_uart_query(&transport, LAUNCH_UART_QUERY_VERSION, &result) ==
           LAUNCH_UART_QUERY_STATUS_BAD_ADAPTER);
    transport.hal.read = mock_read;
    launch_uart_flush_rx_commit(&transport);
}

static void test_bench_query_and_tail_reject_missing_event_poll(void) {
    static const uint8_t response[] = "reply";
    mock_link_t query_mock = {0};
    query_mock.query_response = response;
    query_mock.query_response_length = sizeof(response) - 1u;
    launch_uart_t query_transport = make_transport(&query_mock,
                                                    LAUNCH_UART_BAUD_230400);
    query_transport.hal.poll_event = NULL;
    assert(launch_uart_flush_rx_begin(&query_transport));
    launch_uart_query_result_t query_result = {0};
    assert(launch_uart_query(&query_transport, LAUNCH_UART_QUERY_VERSION,
                             &query_result) ==
           LAUNCH_UART_QUERY_STATUS_BAD_ADAPTER);
    assert(query_result.status == LAUNCH_UART_QUERY_STATUS_BAD_ADAPTER);
    assert(query_mock.write_count == 0u);
    assert(query_mock.flush_count == 0u);
    assert(query_mock.response_offset == 0u);
    assert(query_mock.now_ms == 0u);
    launch_uart_flush_rx_abort(&query_transport);

    mock_link_t tail_mock = {0};
    tail_mock.drain_response = response;
    tail_mock.drain_response_length = sizeof(response) - 1u;
    launch_uart_t tail_transport = make_transport(&tail_mock,
                                                   LAUNCH_UART_BAUD_230400);
    tail_transport.hal.poll_event = NULL;
    assert(launch_uart_flush_rx_begin(&tail_transport));
    launch_uart_query_result_t tail_result = {0};
    assert(launch_uart_drain_tail(&tail_transport, &tail_result) ==
           LAUNCH_UART_QUERY_STATUS_BAD_ADAPTER);
    assert(tail_result.status == LAUNCH_UART_QUERY_STATUS_BAD_ADAPTER);
    assert(tail_mock.write_count == 0u);
    assert(tail_mock.flush_count == 0u);
    assert(tail_mock.response_offset == 0u);
    assert(tail_mock.now_ms == 0u);
    launch_uart_flush_rx_abort(&tail_transport);
}

static void append_fixture_text(uint8_t *wire,
                                size_t capacity,
                                size_t *length,
                                const char *text) {
    size_t text_length = strlen(text);
    assert(*length <= capacity);
    assert(text_length <= capacity - *length);
    memcpy(wire + *length, text, text_length);
    *length += text_length;
}

static void append_fixture_number(uint8_t *wire,
                                  size_t capacity,
                                  size_t *length,
                                  unsigned value) {
    int written = snprintf((char *)wire + *length,
                           capacity - *length,
                           "%u",
                           value);
    assert(written > 0);
    assert((size_t)written < capacity - *length);
    *length += (size_t)written;
}

static size_t build_split_hint_capture(uint8_t *wire, size_t capacity) {
    size_t length = 0u;
    static const char orphan_metadata[] = "{\"trigger_magnitude\":40}\r\n";
    append_fixture_text(wire, capacity, &length,
                        orphan_metadata);
    append_fixture_text(wire, capacity, &length,
                        "{\"sample_time\":1,\"trigger_time\":2,"
                        "\"trigger_velocity_detected\":-1,\"I\":[");
    for (size_t index = 0u; index < OPS_IQ_SAMPLE_COUNT; ++index) {
        if (index != 0u)
            append_fixture_text(wire, capacity, &length, ",");
        append_fixture_number(wire, capacity, &length, 1u);
    }
    append_fixture_text(wire, capacity, &length, "],\"Q\":[");
    for (size_t index = 0u; index < OPS_IQ_SAMPLE_COUNT; ++index) {
        if (index != 0u)
            append_fixture_text(wire, capacity, &length, ",");
        append_fixture_number(wire, capacity, &length, 2u);
    }
    append_fixture_text(wire, capacity, &length, "]}\r\n");
    for (size_t index = 0u; index < 71u; ++index)
        append_fixture_text(wire, capacity, &length,
                            "{\"time\":2,\"unit\":\"mph\","
                            "\"speed\":[1],\"magnitude\":[2]}\r\n");
    /* Keep a complete 74-byte metadata line after the 71 SZ records.  The
     * old event-size reader strands 26 bytes, leaving a 48-byte partial
     * object while preserving all required I/Q/SZ counts. */
    append_fixture_text(wire, capacity, &length,
                        "{\"trigger_magnitude\":40,\"metadata\":"
                        "\"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\"}\r\n");
    return length;
}

/* Model the pre-v25 ESP reader faithfully: a guarded DATA poll has consumed
 * the metadata notification, while the adapter ring still contains that
 * metadata followed by the complete capture.  Subsequent DATA events report
 * only capture-byte chunks, so the old reader consumes exactly the reported
 * capture length from the ring and strands the original metadata length at
 * EOF. */
static ops_parser_status_t feed_old_event_size_reader_model(
    const uint8_t *wire,
    size_t wire_length,
    size_t orphan_length,
    ops_capture_t *capture,
    ops_parser_progress_t *progress,
    size_t *fed_bytes,
    size_t *stranded_bytes) {
    ops_parser_t parser;
    size_t event_offset = 0u;
    size_t ring_offset = 0u;
    const size_t capture_length = wire_length - orphan_length;

    assert(wire != NULL);
    assert(orphan_length < wire_length);
    assert(capture != NULL);
    assert(progress != NULL);
    assert(fed_bytes != NULL);
    assert(stranded_bytes != NULL);
    ops_parser_init(&parser, capture);
    while (event_offset < capture_length) {
        /* This is the UART event->size reported for one post-hint capture
         * notification.  The exact event topology is immaterial to the
         * failure; preserving each bounded chunk makes the old accounting
         * contract explicit. */
        size_t event_size = capture_length - event_offset;
        if (event_size > LAUNCH_UART_NORMAL_DRAIN_READ_CHUNK)
            event_size = LAUNCH_UART_NORMAL_DRAIN_READ_CHUNK;
        assert(ring_offset + event_size <= wire_length);
        assert(ops_parser_feed(&parser, wire + ring_offset, event_size,
                               (uint64_t)event_offset * 1000u) !=
               OPS_PARSER_STATUS_FAILED);
        ring_offset += event_size;
        event_offset += event_size;
    }
    *fed_bytes = ring_offset;
    *stranded_bytes = wire_length - ring_offset;
    *progress = (ops_parser_progress_t){0};
    ops_parser_progress_read(&parser, progress);
    return ops_parser_poll(
        &parser,
        (uint64_t)capture_length * 1000u + OPS_PARSER_QUIET_WINDOW_US + 1000u);
}

static void test_old_event_size_reader_strands_consumed_hint(void) {
    static uint8_t wire[50000];
    static ops_capture_t old_capture;
    static ops_parser_progress_t old_progress;
    static const size_t orphan_length = sizeof("{\"trigger_magnitude\":40}\r\n") - 1u;
    size_t wire_length = build_split_hint_capture(wire, sizeof(wire));
    size_t fed_bytes = 0u;
    size_t stranded_bytes = 0u;
    ops_parser_status_t status = feed_old_event_size_reader_model(
        wire, wire_length, orphan_length, &old_capture, &old_progress,
        &fed_bytes, &stranded_bytes);

    assert(status == OPS_PARSER_STATUS_INCOMPLETE_CAPTURE);
    assert(fed_bytes == wire_length - orphan_length);
    assert(stranded_bytes == orphan_length);
    assert(old_capture.i_valid && old_capture.q_valid);
    assert(old_capture.i_count == OPS_IQ_SAMPLE_COUNT);
    assert(old_capture.q_count == OPS_IQ_SAMPLE_COUNT);
    assert(old_capture.sz_count == 71u);
    assert(old_progress.depth == 1u);
    assert(!old_progress.root_done);
    assert(old_progress.line_bytes == 48u);
    assert(!old_capture.valid);
}

static void test_direct_fault_blocks_pending_capture_quiet_completion(void) {
    static uint8_t wire[50000];
    static ops_capture_t capture;
    static ops_parser_t parser;
    mock_link_t mock = {0};
    size_t wire_length = build_split_hint_capture(wire, sizeof(wire));
    ops_uart_event_t fault = {
        .type = OPS_UART_EVENT_FIFO_OVERFLOW,
        .size = 0u,
        .error_flags = OPS_UART_ERROR_FIFO_OVERFLOW,
    };
    ops_uart_event_t data = {
        .type = OPS_UART_EVENT_DATA,
        .size = wire_length,
        .error_flags = 0u,
    };

    mock.stream_parser = &parser;
    mock.stream_capture = &capture;
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_230400);
    launch_uart_set_input_reset(&transport,
                                signal_stream_parser_uart_error,
                                &parser);
    ops_parser_init(&parser, &capture);

    /* The complete JSON stream is pending the parser quiet window.  A direct
     * adapter fault must terminate that pending capture before the runtime
     * can poll quietly and mark it accepted. */
    assert(launch_uart_handle_event(&transport, &data, wire, wire_length) ==
           LAUNCH_UART_OK);
    assert(capture.i_valid && capture.q_valid);
    assert(capture.i_count == OPS_IQ_SAMPLE_COUNT);
    assert(capture.q_count == OPS_IQ_SAMPLE_COUNT);
    assert(capture.sz_count == 71u);
    assert(ops_parser_status(&parser) == OPS_PARSER_STATUS_IN_PROGRESS);
    assert(launch_uart_handle_direct_fault(&transport, &fault) ==
           LAUNCH_UART_FAILED);
    assert(transport.failure == LAUNCH_UART_FAILURE_BAD_ADAPTER);
    assert(ops_parser_poll(&parser,
                           OPS_PARSER_QUIET_WINDOW_US + 1000u) ==
           OPS_PARSER_STATUS_UART_ERROR);
    assert(!capture.valid);
}

static void test_normal_drain_metadata_only_and_truncated_capture(void) {
    static const uint8_t metadata_only[] =
        "{\"trigger_magnitude\":40}\r\n";
    static ops_capture_t metadata_capture;
    static ops_parser_t metadata_parser;
    mock_link_t metadata_mock = {0};
    metadata_mock.drain_response = metadata_only;
    metadata_mock.drain_response_length = sizeof(metadata_only) - 1u;
    metadata_mock.stream_parser = &metadata_parser;
    metadata_mock.stream_capture = &metadata_capture;
    metadata_mock.stream_parser_time_us = 1u;
    launch_uart_t metadata_transport = make_transport(&metadata_mock,
                                                       LAUNCH_UART_BAUD_230400);
    ops_parser_init(&metadata_parser, &metadata_capture);
    assert(launch_uart_flush_rx_begin(&metadata_transport));
    launch_uart_flush_rx_commit(&metadata_transport);
    assert(launch_uart_drain_available(&metadata_transport) == LAUNCH_UART_OK);
    ops_parser_status_t metadata_status = ops_parser_poll(
        &metadata_parser, OPS_PARSER_QUIET_WINDOW_US + 1000u);
    assert(metadata_status == OPS_PARSER_STATUS_IN_PROGRESS);
    assert(!metadata_capture.valid);
    assert(!metadata_capture.i_valid && !metadata_capture.q_valid);
    assert(metadata_capture.sz_count == 0u);

    static uint8_t truncated_wire[50000];
    static ops_capture_t truncated_capture;
    static ops_parser_t truncated_parser;
    size_t wire_length = build_split_hint_capture(truncated_wire,
                                                  sizeof(truncated_wire));
    mock_link_t truncated_mock = {0};
    truncated_mock.drain_response = truncated_wire;
    truncated_mock.drain_response_length = wire_length - 1u;
    truncated_mock.stream_parser = &truncated_parser;
    truncated_mock.stream_capture = &truncated_capture;
    truncated_mock.stream_parser_time_us = 1u;
    launch_uart_t truncated_transport = make_transport(&truncated_mock,
                                                        LAUNCH_UART_BAUD_230400);
    ops_parser_init(&truncated_parser, &truncated_capture);
    assert(launch_uart_flush_rx_begin(&truncated_transport));
    launch_uart_flush_rx_commit(&truncated_transport);
    for (size_t turn = 0u; turn < 8u; ++turn)
        assert(launch_uart_drain_available(&truncated_transport) ==
               LAUNCH_UART_OK);
    assert(ops_parser_poll(&truncated_parser,
                           OPS_PARSER_QUIET_WINDOW_US + 1000u) ==
           OPS_PARSER_STATUS_INCOMPLETE_CAPTURE);
    assert(!truncated_capture.valid);
}

static void test_normal_drain_read_error_is_fail_closed(void) {
    static const uint8_t response[] = "buffered bytes";
    mock_link_t mock = {0};
    mock.drain_response = response;
    mock.drain_response_length = sizeof(response) - 1u;
    mock.fail_query_read = true;
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_230400);
    assert(launch_uart_flush_rx_begin(&transport));
    launch_uart_flush_rx_commit(&transport);

    assert(launch_uart_drain_available(&transport) == LAUNCH_UART_FAILED);
    assert(mock.read_count == 1u);
    assert(mock.parser_received_bytes == 0u);
    assert(transport.failure == LAUNCH_UART_FAILURE_BAD_ADAPTER);
    mock.fail_query_read = false;
    assert(launch_uart_drain_available(&transport) == LAUNCH_UART_FAILED);
    assert(mock.read_count == 1u);
    assert(mock.parser_received_bytes == 0u);
}

static void test_normal_drain_recovers_dropped_data_hint_and_is_bounded(void) {
    static const uint8_t complete_capture[] =
        "{\"sample_time\":1,\"trigger_time\":2,\"I\":[1,2],"
        "\"Q\":[3,4],\"speed\":[1.0],\"magnitude\":[2.0]}";
    mock_link_t mock = {0};
    mock.drain_response = complete_capture;
    mock.drain_response_length = sizeof(complete_capture) - 1u;
    mock.poll_events[0] = OPS_UART_POLL_DATA;
    mock.poll_event_count = 1u;
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_230400);

    assert(launch_uart_flush_rx_begin(&transport));
    assert(launch_uart_poll_bench_events(&transport) ==
           LAUNCH_UART_QUERY_STATUS_OK);
    assert(mock.read_count == 0u);
    launch_uart_flush_rx_commit(&transport);

    assert(launch_uart_drain_available(&transport) == LAUNCH_UART_OK);
    assert(mock.parser_called);
    assert(mock.parser_received_bytes == sizeof(complete_capture) - 1u);

    static uint8_t overlong[LAUNCH_UART_NORMAL_DRAIN_MAX_RESPONSE + 808u];
    memset(overlong, 'x', sizeof(overlong));
    mock_link_t bounded_mock = {0};
    bounded_mock.drain_response = overlong;
    bounded_mock.drain_response_length = sizeof(overlong);
    launch_uart_t bounded_transport = make_transport(&bounded_mock,
                                                       LAUNCH_UART_BAUD_230400);
    assert(launch_uart_flush_rx_begin(&bounded_transport));
    launch_uart_flush_rx_commit(&bounded_transport);
    assert(launch_uart_drain_available(&bounded_transport) == LAUNCH_UART_OK);
    assert(bounded_mock.parser_received_bytes ==
           LAUNCH_UART_NORMAL_DRAIN_MAX_RESPONSE);
    assert(bounded_mock.read_count == LAUNCH_UART_NORMAL_DRAIN_MAX_READS);
    assert(launch_uart_drain_available(&bounded_transport) == LAUNCH_UART_OK);
    assert(bounded_mock.parser_received_bytes == sizeof(overlong));
    assert(bounded_mock.read_count == LAUNCH_UART_NORMAL_DRAIN_MAX_READS + 8u);
}

static void test_normal_drain_delivers_full_capture_after_dropped_hint(void) {
    static uint8_t wire[50000];
    static ops_capture_t capture;
    static ops_parser_t parser;
    size_t wire_length = build_split_hint_capture(wire, sizeof(wire));
    mock_link_t mock = {0};
    mock.drain_response = wire;
    mock.drain_response_length = wire_length;
    mock.stream_parser = &parser;
    mock.stream_capture = &capture;
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_230400);
    ops_parser_init(&parser, &capture);

    /* The bench event poll consumed the DATA notification.  The response
     * remains in the shared adapter and therefore must be found by the
     * normal available-byte reader over multiple bounded turns. */
    mock.poll_events[0] = OPS_UART_POLL_DATA;
    mock.poll_event_count = 1u;
    assert(launch_uart_flush_rx_begin(&transport));
    assert(launch_uart_poll_bench_events(&transport) ==
           LAUNCH_UART_QUERY_STATUS_OK);
    launch_uart_flush_rx_commit(&transport);
    for (size_t turn = 0u; turn < 8u; ++turn)
        assert(launch_uart_drain_available(&transport) == LAUNCH_UART_OK);

    assert(mock.parser_received_bytes == wire_length);
    assert(capture.i_valid && capture.q_valid);
    assert(capture.i_count == OPS_IQ_SAMPLE_COUNT);
    assert(capture.q_count == OPS_IQ_SAMPLE_COUNT);
    assert(capture.sz_count == 71u);
    assert(ops_parser_poll(&parser, OPS_PARSER_QUIET_WINDOW_US + 1000u) ==
           OPS_PARSER_STATUS_COMPLETE);
    assert(capture.valid);
}

static void test_normal_drain_rejects_boundary_and_recovery_ownership(void) {
    static const uint8_t response[] = "buffered";
    mock_link_t mock = {0};
    mock.drain_response = response;
    mock.drain_response_length = sizeof(response) - 1u;
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_230400);
    assert(launch_uart_flush_rx_begin(&transport));
    assert(launch_uart_drain_available(&transport) == LAUNCH_UART_BUSY);
    assert(mock.read_count == 0u);
    launch_uart_flush_rx_commit(&transport);
    transport.recovery_active = true;
    assert(launch_uart_drain_available(&transport) == LAUNCH_UART_BUSY);
    assert(mock.read_count == 0u);
}

static void test_normal_drain_resolves_queued_fault_before_read(void) {
    static const uint8_t response[] = "bytes-following-fault";
    const ops_uart_poll_status_t faults[] = {
        OPS_UART_POLL_FAULT,
        OPS_UART_POLL_FIFO_OVERFLOW,
        OPS_UART_POLL_BUFFER_FULL,
        OPS_UART_POLL_PARITY_ERROR,
        OPS_UART_POLL_FRAME_ERROR,
        OPS_UART_POLL_BREAK,
    };
    for (size_t index = 0u; index < sizeof(faults) / sizeof(faults[0]); ++index) {
        mock_link_t mock = {0};
        mock.drain_response = response;
        mock.drain_response_length = sizeof(response) - 1u;
        /* A consumed DATA hint followed by a fault must never expose the
         * buffered bytes to the parser. */
        mock.poll_events[0] = OPS_UART_POLL_DATA;
        mock.poll_events[1] = faults[index];
        mock.poll_event_count = 2u;
        launch_uart_t transport = make_transport(&mock,
                                                  LAUNCH_UART_BAUD_230400);

        assert(launch_uart_drain_available(&transport) == LAUNCH_UART_FAILED);
        assert(mock.read_count == 0u);
        assert(mock.parser_received_bytes == 0u);
        assert(mock.flush_rx_count == 1u);
        assert(transport.failure == LAUNCH_UART_FAILURE_BAD_ADAPTER);
        if (faults[index] == OPS_UART_POLL_FIFO_OVERFLOW)
            assert(transport.metrics.fifo_overflows == 1u);
        else if (faults[index] == OPS_UART_POLL_BUFFER_FULL)
            assert(transport.metrics.buffer_full_events == 1u);
        else if (faults[index] == OPS_UART_POLL_PARITY_ERROR)
            assert(transport.metrics.parity_errors == 1u);
        else if (faults[index] == OPS_UART_POLL_FRAME_ERROR)
            assert(transport.metrics.frame_errors == 1u);
        else if (faults[index] == OPS_UART_POLL_BREAK)
            assert(transport.metrics.breaks == 1u);
        else
            assert(transport.metrics.uart_errors == 1u);
    }
}

static void test_baud_order_is_frozen_and_deduplicated(void) {
    size_t supported_count = 0;
    const uint32_t *supported = launch_uart_supported_bauds(&supported_count);
    static const uint32_t expected[] = {
        LAUNCH_UART_BAUD_230400,
        LAUNCH_UART_BAUD_19200,
        LAUNCH_UART_BAUD_115200,
        LAUNCH_UART_BAUD_57600,
        LAUNCH_UART_BAUD_9600,
        LAUNCH_UART_BAUD_460800,
        LAUNCH_UART_BAUD_2M,
    };
    assert(supported_count == sizeof(expected) / sizeof(expected[0]));
    assert(memcmp(supported, expected, sizeof(expected)) == 0);

    uint32_t order[LAUNCH_UART_MAX_BAUD_CANDIDATES] = {0};
    size_t count = launch_uart_build_probe_order(LAUNCH_UART_BAUD_230400,
                                                  order,
                                                  LAUNCH_UART_MAX_BAUD_CANDIDATES);
    assert(count == sizeof(expected) / sizeof(expected[0]));
    assert(memcmp(order, expected, sizeof(expected)) == 0);

    count = launch_uart_build_probe_order(LAUNCH_UART_BAUD_19200,
                                          order,
                                          LAUNCH_UART_MAX_BAUD_CANDIDATES);
    assert(count == sizeof(expected) / sizeof(expected[0]));
    assert(order[0] == LAUNCH_UART_BAUD_19200);
    assert(order[1] == LAUNCH_UART_BAUD_230400);
    assert(order[2] == LAUNCH_UART_BAUD_115200);
    assert(order[3] == LAUNCH_UART_BAUD_57600);
    assert(order[4] == LAUNCH_UART_BAUD_9600);
    assert(order[5] == LAUNCH_UART_BAUD_460800);
    assert(order[6] == LAUNCH_UART_BAUD_2M);
    assert(count <= LAUNCH_UART_MAX_BAUD_CANDIDATES);

    count = launch_uart_build_probe_order(LAUNCH_UART_BAUD_19200, order, 2u);
    assert(count == 2u);
    assert(order[0] == LAUNCH_UART_BAUD_19200);
    assert(order[1] == LAUNCH_UART_BAUD_230400);
}

static void test_version_parser_rejects_framing_garbage(void) {
    static const uint8_t valid[] = "{\"Version\":\"1.0\"}\r\n";
    static const uint8_t garbage[] = "noise{\"Version\":\"1.0\"}\r\n";
    static const uint8_t wrong_key[] = "{\"Build\":\"1.0\"}\r\n";
    static const uint8_t multi_record[] =
        "{\"Speed\":42}\r\n"
        "{\"Version\":\"1.2.4\"}\r\n"
        "{\"Units\":\"mph\"}\r\n";
    static const uint8_t noise_line_then_version[] =
        "framing-garbage\r\n{\"Version\":1.24}\r\n";
    static const uint8_t same_line_garbage[] =
        "framing-garbage{\"Version\":\"1.2.4\"}\r\n";
    static const uint8_t nested_version[] =
        "{\"Device\":{\"Version\":\"1.2.4\"}}\r\n";
    static const uint8_t unterminated_version[] =
        "{\"Version\":\"1.2.4\"}";
    assert(launch_uart_version_is_valid(valid, sizeof(valid) - 1));
    assert(!launch_uart_version_is_valid(garbage, sizeof(garbage) - 1));
    assert(!launch_uart_version_is_valid(wrong_key, sizeof(wrong_key) - 1));
    assert(launch_uart_version_is_valid(multi_record,
                                        sizeof(multi_record) - 1u));
    assert(launch_uart_version_is_valid(noise_line_then_version,
                                        sizeof(noise_line_then_version) - 1u));
    assert(!launch_uart_version_is_valid(same_line_garbage,
                                         sizeof(same_line_garbage) - 1u));
    assert(!launch_uart_version_is_valid(nested_version,
                                         sizeof(nested_version) - 1u));
    assert(launch_uart_version_is_valid(unterminated_version,
                                        sizeof(unterminated_version) - 1u));
}

static void test_version_probe_retains_validated_xmc_version(void) {
    mock_link_t mock = {0};
    static const uint8_t version[] = "{\"Version\":\"1.3.1\"}\r\n";

    mock.version_response = version;
    mock.version_response_length = sizeof(version) - 1u;
    mock.radar_responsive = true;
    mock.transition_responsive = true;
    mock.radar_baud = LAUNCH_UART_BAUD_2M;
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_2M);
    assert(launch_uart_recover(&transport) == LAUNCH_UART_READY);
    char retained[32];
    assert(launch_uart_copy_xmc_version(&transport, retained, sizeof(retained)));
    assert(strcmp(retained, "1.3.1") == 0);
}

static void test_version_probe_retention_bounds_and_reset(void) {
    static const uint8_t numeric[] = "{\"Version\":1.24}\r\n";
    static const uint8_t noise[] = "noise\r\n{\"Speed\":42}\r\n{\"Version\":\"1\\u002e3.1\"}\r\n";
    static const uint8_t malformed[] = "{\"Version\":\"1\\q\"}\r\n";
    static const uint8_t too_long[] =
        "{\"Version\":\"123456789012345678901234567890123\"}\r\n";
    const uint8_t *responses[] = {numeric, noise, malformed, too_long};
    const size_t response_lengths[] = {
        sizeof(numeric) - 1u, sizeof(noise) - 1u,
        sizeof(malformed) - 1u, sizeof(too_long) - 1u,
    };
    for (size_t index = 0u; index < sizeof(responses) / sizeof(responses[0]); ++index) {
        mock_link_t mock = {0};
        mock.version_response = responses[index];
        mock.version_response_length = response_lengths[index];
        mock.radar_responsive = true;
        mock.transition_responsive = true;
        mock.radar_baud = LAUNCH_UART_BAUD_2M;
        launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_2M);
        launch_uart_status_t status = launch_uart_recover(&transport);
        char retained[LAUNCH_UART_XMC_VERSION_MAX_LENGTH + 1u];
        bool copied = launch_uart_copy_xmc_version(&transport, retained,
                                                    sizeof(retained));
        if (index == 0u) {
            assert(status == LAUNCH_UART_READY && copied);
            assert(strcmp(retained, "1.24") == 0);
        } else if (index == 1u) {
            assert(status == LAUNCH_UART_READY && copied);
            assert(strcmp(retained, "1.3.1") == 0);
        } else if (index == 2u) {
            assert(status == LAUNCH_UART_FAILED && !copied);
        } else {
            assert(status == LAUNCH_UART_READY && !copied);
        }
    }
    mock_link_t mock = {0};
    mock.version_response = (const uint8_t *)"{\"Version\":\"fresh\"}\r\n";
    mock.version_response_length = strlen((const char *)mock.version_response);
    mock.radar_responsive = true;
    mock.transition_responsive = true;
    mock.radar_baud = LAUNCH_UART_BAUD_2M;
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_2M);
    assert(launch_uart_recover(&transport) == LAUNCH_UART_READY);
    mock.version_response = malformed;
    mock.version_response_length = sizeof(malformed) - 1u;
    assert(launch_uart_recover(&transport) == LAUNCH_UART_FAILED);
    assert(!launch_uart_copy_xmc_version(&transport, (char[8]){0}, 8u));
}

static void test_version_probe_rejects_unsafe_decoded_strings(void) {
    static const uint8_t escaped_nul[] = "{\"Version\":\"1\\u0000.3.1\"}\r\n";
    static const uint8_t escaped_control[] = "{\"Version\":\"1\\n3.1\"}\r\n";
    static const uint8_t invalid_utf8[] = {
        '{', '"', 'V', 'e', 'r', 's', 'i', 'o', 'n', '"', ':', '"',
        '1', (uint8_t)0xc3, (uint8_t)0x28, '"', '}', '\r', '\n'
    };
    const uint8_t *responses[] = {escaped_nul, escaped_control, invalid_utf8};
    const size_t response_lengths[] = {
        sizeof(escaped_nul) - 1u, sizeof(escaped_control) - 1u,
        sizeof(invalid_utf8),
    };
    for (size_t index = 0u; index < sizeof(responses) / sizeof(responses[0]); ++index) {
        mock_link_t mock = {0};
        mock.version_response = responses[index];
        mock.version_response_length = response_lengths[index];
        mock.radar_responsive = true;
        mock.transition_responsive = true;
        mock.radar_baud = LAUNCH_UART_BAUD_2M;
        launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_2M);
        assert(launch_uart_recover(&transport) == LAUNCH_UART_READY);
        assert(!launch_uart_copy_xmc_version(&transport, (char[32]){0}, 32u));
    }
}

static void test_probe_waits_for_quiet_before_accepting_unterminated_record(void) {
    mock_link_t mock = {
        .baud = LAUNCH_UART_BAUD_2M,
        .radar_baud = LAUNCH_UART_BAUD_2M,
        .radar_responsive = true,
        .transition_responsive = true,
        .wake_supported = false,
        .gpio_reset_ok = true,
        .break_ok = true,
        .split_response = true,
        .response_chunk_count = 2u,
        .response_chunk_lengths = {
            sizeof("{\"Version\":\"host\"}") - 1u,
            sizeof("framing-garbage") - 1u,
        },
    };
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_2M);

    assert(launch_uart_recover(&transport) == LAUNCH_UART_FAILED);
    assert(transport.recovery_probe_attempts <= LAUNCH_UART_MAX_TOTAL_PROBES);
    assert(transport.recovery_invalid_response_count != 0u);
}

static void test_transition_drains_switches_settles_and_verifies(void) {
    mock_link_t mock = {
        .baud = LAUNCH_UART_BAUD_19200,
        .radar_baud = LAUNCH_UART_BAUD_19200,
        .radar_responsive = true,
        .transition_responsive = true,
        .wake_supported = false,
        .gpio_reset_ok = true,
        .break_ok = true,
    };
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_19200);

    assert(launch_uart_recover(&transport) == LAUNCH_UART_READY);
    assert(transport.current_baud == LAUNCH_UART_BAUD_230400);
    assert(transport.metrics.transition_attempts == 1);
    assert(mock.write_count >= 2);
    assert_version_probe(&mock, 0u);
    assert(mock.write_lengths[1] == 4 && memcmp(mock.writes[1], "DII5", 4) == 0);
    assert(mock.write_count >= 3);
    assert_version_probe(&mock, 2u);
    assert(mock.set_baud_count >= 2);
    assert(mock.set_bauds[0] == LAUNCH_UART_BAUD_19200);
    assert(mock.set_bauds[1] == LAUNCH_UART_BAUD_230400);
    assert(mock.now_ms >= LAUNCH_UART_SETTLE_MS);
    assert(mock.slept_ms >= LAUNCH_UART_SETTLE_MS);
    assert(mock.max_read_timeout == LAUNCH_UART_ATTEMPT_TIMEOUT_MS);
}

static void test_transition_observes_queued_response_before_probe_flush(void) {
    mock_link_t mock = {
        .baud = LAUNCH_UART_BAUD_19200,
        .radar_baud = LAUNCH_UART_BAUD_19200,
        .radar_responsive = true,
        .transition_responsive = true,
        .queue_transition_response = true,
        .wake_supported = false,
        .gpio_reset_ok = true,
        .break_ok = true,
    };
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_19200);

    assert(launch_uart_recover(&transport) == LAUNCH_UART_READY);
    assert(mock.transition_response_read);
    assert(mock.write_lengths[1] == 4u);
    assert(memcmp(mock.writes[1], "DII5", 4u) == 0);
    assert_version_probe(&mock, 2u);
}

static void test_factory_baud_is_probed_before_configured_baud(void) {
    mock_link_t mock = {
        .baud = LAUNCH_UART_BAUD_2M,
        .radar_baud = LAUNCH_UART_BAUD_19200,
        .radar_responsive = true,
        .transition_responsive = true,
        .wake_supported = false,
        .gpio_reset_ok = true,
        .break_ok = true,
    };
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_2M);

    assert(launch_uart_recover(&transport) == LAUNCH_UART_READY);
    assert(mock.set_baud_count >= 2u);
    assert(mock.set_bauds[0] == LAUNCH_UART_BAUD_19200);
    assert_version_probe(&mock, 0u);
    assert(mock.write_lengths[1] == 4u);
    assert(memcmp(mock.writes[1], "DII5", 4u) == 0);
    assert_version_probe(&mock, 2u);
    for (size_t index = 0u; index < mock.write_count; ++index) {
        assert(mock.write_lengths[index] != 2u ||
               memcmp(mock.writes[index], "GS", 2u) != 0);
    }
}

static void test_rolling_mode_recovery_uses_exact_gs_at_live_baud(void) {
    mock_link_t mock = {
        .baud = LAUNCH_UART_BAUD_2M,
        .radar_baud = LAUNCH_UART_BAUD_2M,
        .radar_responsive = true,
        .rolling_mode = true,
        .transition_responsive = true,
        .wake_supported = false,
        .gpio_reset_ok = true,
        .break_ok = true,
    };
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_2M);

    assert(launch_uart_recover(&transport) == LAUNCH_UART_READY);
    assert(mock.write_count >= 6u);
    assert_version_probe(&mock, 0u);
    assert_version_probe(&mock, 1u);
    assert(mock.write_lengths[2] == 2u);
    assert(memcmp(mock.writes[2], "GS", 2u) == 0);
    assert(mock.gs_count == 1u);
    assert(mock.gs_bauds[0] == LAUNCH_UART_BAUD_2M);
    assert_version_probe(&mock, 3u);
    assert(mock.write_lengths[4] == 4u);
    assert(memcmp(mock.writes[4], "DII5", 4u) == 0);
    assert_version_probe(&mock, 5u);
    assert(transport.current_baud == LAUNCH_UART_BAUD_230400);
    assert(transport.metrics.probe_attempts == 4u);
    assert(transport.metrics.transition_attempts == 1u);
    assert(transport.recovery_timeout_count == 1u);
    assert(!transport.phases[LAUNCH_UART_PHASE_GPIO_RECOVERY].attempted);
    assert(!transport.phases[LAUNCH_UART_PHASE_XMC_RESET_CYCLE].attempted);
    assert(mock.gpio_reset_count == 0u);
    assert(mock.break_count == 0u);
    assert(mock.set_baud_count >= 4u);
    assert(mock.set_bauds[0] == LAUNCH_UART_BAUD_19200);
    assert(mock.set_bauds[1] == LAUNCH_UART_BAUD_2M);
    assert(mock.set_bauds[2] == LAUNCH_UART_BAUD_2M);
    assert(mock.set_bauds[3] == LAUNCH_UART_BAUD_230400);
    for (size_t index = 0u; index < mock.write_count; ++index) {
        assert(mock.write_lengths[index] != 2u ||
               memcmp(mock.writes[index], "P!", 2u) != 0);
    }
}

static void test_runtime_rolling_mode_uses_exact_runtime_gs_baud(void) {
    mock_link_t mock = {
        .baud = LAUNCH_UART_BAUD_2M,
        .radar_baud = LAUNCH_UART_BAUD_230400,
        .radar_responsive = true,
        .rolling_mode = true,
        .transition_responsive = true,
        .wake_supported = false,
        .gpio_reset_ok = false,
        .break_ok = false,
    };
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_2M);

    assert(launch_uart_recover(&transport) == LAUNCH_UART_READY);
    assert(mock.gs_count == 2u);
    assert(mock.gs_bauds[0] == LAUNCH_UART_BAUD_2M);
    assert(mock.gs_bauds[1] == LAUNCH_UART_BAUD_230400);
    assert(transport.current_baud == LAUNCH_UART_BAUD_230400);
    assert(mock.gpio_reset_count == 0u);
    assert(mock.break_count == 0u);
}

static void test_normal_runtime_probe_does_not_send_gs(void) {
    mock_link_t mock = {
        .baud = LAUNCH_UART_BAUD_230400,
        .radar_baud = LAUNCH_UART_BAUD_230400,
        .radar_responsive = true,
        .transition_responsive = true,
        .wake_supported = false,
        .gpio_reset_ok = false,
        .break_ok = false,
    };
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_230400);

    assert(launch_uart_recover(&transport) == LAUNCH_UART_READY);
    assert(mock.gs_count == 0u);
    assert(transport.current_baud == LAUNCH_UART_BAUD_230400);
    assert(transport.metrics.transition_attempts == 0u);
}

static void test_configured_runtime_rolling_mode_reuses_failed_probe_for_gs(void) {
    mock_link_t mock = {
        .baud = LAUNCH_UART_BAUD_230400,
        .radar_baud = LAUNCH_UART_BAUD_230400,
        .radar_responsive = true,
        .rolling_mode = true,
        .transition_responsive = true,
        .wake_supported = false,
        .gpio_reset_ok = false,
        .break_ok = false,
    };
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_230400);

    assert(launch_uart_recover(&transport) == LAUNCH_UART_READY);
    assert(mock.gs_count == 1u);
    assert(mock.gs_bauds[0] == LAUNCH_UART_BAUD_230400);
    assert(transport.current_baud == LAUNCH_UART_BAUD_230400);
    assert(transport.metrics.transition_attempts == 0u);
}

static void test_negative_probe_read_does_not_authorize_gs(void) {
    mock_link_t mock = {
        .baud = LAUNCH_UART_BAUD_2M,
        .radar_baud = LAUNCH_UART_BAUD_2M,
        .radar_responsive = true,
        .transition_responsive = true,
        .wake_supported = false,
        .gpio_reset_ok = false,
        .break_ok = false,
        .fail_query_read = true,
    };
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_2M);

    assert(launch_uart_recover(&transport) == LAUNCH_UART_FAILED);
    assert(mock.gs_count == 0u);
    assert(transport.recovery_read_error_count != 0u);
    assert(transport.recovery_timeout_count == 0u);
    assert(transport.recovery_invalid_response_count == 0u);
    assert(transport.failure != LAUNCH_UART_FAILURE_PROBE_TIMEOUT);

    mock.fail_query_read = false;
    assert(launch_uart_recover(&transport) == LAUNCH_UART_READY);
    assert(transport.recovery_read_error_count == 0u);
    assert(transport.recovery_probe_event_faults == 0u);
}

static void test_configured_read_failure_still_reaches_valid_runtime_probe(void) {
    mock_link_t mock = {
        .baud = LAUNCH_UART_BAUD_2M,
        .radar_baud = LAUNCH_UART_BAUD_230400,
        .radar_responsive = true,
        .transition_responsive = true,
        .wake_supported = false,
        .gpio_reset_ok = false,
        .break_ok = false,
        .fail_query_read_once = true,
        .fail_query_read_once_baud = LAUNCH_UART_BAUD_2M,
    };
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_2M);

    assert(launch_uart_recover(&transport) == LAUNCH_UART_READY);
    assert(mock.gs_count == 0u);
    assert(transport.current_baud == LAUNCH_UART_BAUD_230400);
    assert(transport.metrics.probe_read_errors == 1u);
    assert(transport.recovery_read_error_count == 1u);
    assert(transport.metrics.transition_attempts == 0u);
}

static void test_probe_event_faults_are_retained_without_relaxing_validation(void) {
    mock_link_t mock = {
        .baud = LAUNCH_UART_BAUD_2M,
        .radar_baud = LAUNCH_UART_BAUD_2M,
        .radar_responsive = false,
        .transition_responsive = false,
        .wake_supported = false,
        .gpio_reset_ok = false,
        .break_ok = false,
        .silent_responses = true,
        .poll_events = {
            OPS_UART_POLL_FRAME_ERROR,
            OPS_UART_POLL_PARITY_ERROR,
            OPS_UART_POLL_FIFO_OVERFLOW,
        },
        .poll_event_count = 3u,
    };
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_2M);

    assert(launch_uart_recover(&transport) == LAUNCH_UART_FAILED);
    assert(transport.recovery_probe_event_faults == 3u);
    assert(transport.metrics.probe_event_faults == 3u);
    assert(transport.metrics.frame_errors == 1u);
    assert(transport.metrics.parity_errors == 1u);
    assert(transport.metrics.fifo_overflows == 1u);
    assert(transport.recovery_timeout_count != 0u);
    assert(transport.failure != LAUNCH_UART_FAILURE_NONE);
}

static bool mock_has_write(const mock_link_t *mock,
                           const uint8_t *data, size_t length) {
    for (size_t index = 0u; index < mock->write_count; ++index) {
        if (mock->write_lengths[index] == length &&
            memcmp(mock->writes[index], data, length) == 0)
            return true;
    }
    return false;
}

static void test_rolling_gs_requires_failed_version_probe(void) {
    struct failure_case {
        bool fail_set_baud;
        bool fail_flush_rx;
        bool fail_probe_write;
        bool fail_flush_tx;
        uint32_t expected_probe_count;
    } cases[] = {
        {true, false, false, false, 0u},
        {false, true, false, false, 0u},
        {false, false, true, false, 0u},
        {false, false, false, true, 3u},
    };
    static const uint8_t gs[] = {'G', 'S'};

    for (size_t index = 0u; index < sizeof(cases) / sizeof(cases[0]); ++index) {
        mock_link_t mock = {
            .baud = LAUNCH_UART_BAUD_2M,
            .radar_baud = LAUNCH_UART_BAUD_2M,
            .radar_responsive = true,
            .transition_responsive = true,
            .wake_supported = false,
            .gpio_reset_ok = false,
            .break_ok = false,
            .fail_set_baud = cases[index].fail_set_baud,
            .fail_flush_rx = cases[index].fail_flush_rx,
            .fail_probe_write = cases[index].fail_probe_write,
            .fail_flush_tx = cases[index].fail_flush_tx,
        };
        launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_2M);

        (void)launch_uart_recover(&transport);
        assert(!mock_has_write(&mock, gs, sizeof(gs)));
        assert(transport.recovery_probe_attempts == cases[index].expected_probe_count);
        assert(transport.metrics.probe_attempts == cases[index].expected_probe_count);
    }
}

static void test_init_rejects_missing_monotonic_and_delay_callbacks(void) {
    mock_link_t mock = {0};
    launch_uart_hal_t hal = {
        .context = &mock,
        .write = mock_write,
        .flush_tx = mock_flush,
        .set_baud = mock_set_baud,
        .read = mock_read,
        .flush_rx = mock_flush_rx,
        .wake = mock_wake,
        .gpio_reset = mock_gpio_reset,
        .write_with_break = mock_write_with_break,
    };
    launch_uart_t transport = {0};

    assert(launch_uart_init(&transport,
                            &hal,
                            LAUNCH_UART_BAUD_2M,
                            mock_parser,
                            &mock) == LAUNCH_UART_INIT_BAD_ADAPTER);
}

static void test_each_known_start_baud_reaches_runtime(void) {
    const uint32_t known_bauds[] = {
        LAUNCH_UART_BAUD_230400,
        LAUNCH_UART_BAUD_19200,
        LAUNCH_UART_BAUD_115200,
        LAUNCH_UART_BAUD_57600,
        LAUNCH_UART_BAUD_9600,
        LAUNCH_UART_BAUD_460800,
        LAUNCH_UART_BAUD_2M,
    };
    for (size_t index = 0; index < sizeof(known_bauds) / sizeof(known_bauds[0]); index++) {
        mock_link_t mock = {
            .baud = known_bauds[index],
            .radar_baud = known_bauds[index],
            .radar_responsive = true,
            .transition_responsive = true,
            .gpio_reset_ok = true,
            .break_ok = true,
        };
        launch_uart_t transport = make_transport(&mock, known_bauds[index]);
        assert(launch_uart_recover(&transport) == LAUNCH_UART_READY);
        assert(transport.current_baud == LAUNCH_UART_BAUD_230400);
        assert(transport.metrics.probe_attempts <= LAUNCH_UART_MAX_TOTAL_PROBES);
        if (known_bauds[index] == LAUNCH_UART_BAUD_230400)
            assert(transport.metrics.transition_attempts == 0);
        else
            assert(transport.metrics.transition_attempts == 1);
    }
}

static void test_gentle_command_reset_is_exact_and_precedes_19200_probe(void) {
    mock_link_t mock = {
        .baud = LAUNCH_UART_BAUD_2M,
        .radar_baud = LAUNCH_UART_BAUD_2M,
        .radar_responsive = false,
        .transition_responsive = false,
        .wake_supported = false,
        .break_ok = true,
    };
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_2M);
    transport.hal.gpio_reset = NULL;

    assert(launch_uart_recover(&transport) == LAUNCH_UART_FAILED);
    assert(mock.break_count == 1u);
    assert(mock.break_length == 2u);
    assert(memcmp(mock.break_payload, "\x03\x03", 2u) == 0);
    assert(mock.break_bits == 12u);
    assert(mock.sleep_calls >= 5u);
    assert(mock.sleep_durations[0] == 100u);
    assert(mock.sleep_durations[1] == 100u);
    assert(mock.sleep_durations[2] == 100u);
    assert(mock.sleep_durations[3] == 100u);
    assert(mock.sleep_durations[4] == 100u);
    assert(mock.set_baud_count >= 8u);
    assert(mock.set_bauds[0] == LAUNCH_UART_BAUD_19200);
    assert(mock.set_bauds[1] == LAUNCH_UART_BAUD_2M);
    assert(mock.set_bauds[2] == LAUNCH_UART_BAUD_2M);
    assert(mock.set_bauds[3] == LAUNCH_UART_BAUD_230400);
    assert(mock.set_bauds[4] == LAUNCH_UART_BAUD_230400);
    assert(mock.set_bauds[5] == LAUNCH_UART_BAUD_4800);
    assert(mock.set_bauds[6] == LAUNCH_UART_BAUD_19200);
    assert(mock.set_bauds[7] == LAUNCH_UART_BAUD_19200);
    size_t break_event = 0u;
    while (break_event < mock.event_count && mock.events[break_event] != 'K')
        break_event++;
    assert(break_event >= 3u);
    assert(memcmp(mock.events + break_event - 3u,
                  "SBSKFSBSWFSRBRWFB",
                  sizeof("SBSKFSBSWFSRBRWFB") - 1u) == 0);
    assert(mock.write_count >= 9u);
    assert(mock.write_lengths[7] == 2u);
    assert(memcmp(mock.writes[7], "\x03\x03", 2u) == 0);
    assert_version_probe(&mock, 8u);
    assert(mock.flush_count >= 3u);
    assert(mock.flush_rx_count >= 3u);
}

static void test_recovery_diagnostics_separate_timeout_and_malformed_responses(void) {
    mock_link_t timeout_mock = {
        .baud = LAUNCH_UART_BAUD_2M,
        .radar_baud = LAUNCH_UART_BAUD_2M,
        .radar_responsive = false,
        .transition_responsive = false,
        .wake_supported = false,
        .break_ok = true,
        .silent_responses = true,
    };
    launch_uart_t timeout_transport = make_transport(&timeout_mock,
                                                      LAUNCH_UART_BAUD_2M);
    timeout_transport.hal.gpio_reset = NULL;
    assert(launch_uart_recover(&timeout_transport) == LAUNCH_UART_FAILED);
    assert(timeout_transport.recovery_probe_attempts == 12u);
    assert(timeout_transport.recovery_response_bytes == 0u);
    assert(timeout_transport.recovery_timeout_count == 12u);
    assert(timeout_transport.recovery_invalid_response_count == 0u);
    assert(timeout_mock.now_ms == 12700u);
    assert(timeout_mock.slept_ms == 700u);
    assert(launch_uart_recover(&timeout_transport) == LAUNCH_UART_FAILED);
    assert(timeout_transport.recovery_probe_attempts == 12u);
    assert(timeout_transport.recovery_response_bytes == 0u);
    assert(timeout_transport.recovery_timeout_count == 12u);
    assert(timeout_transport.recovery_invalid_response_count == 0u);
    assert(timeout_mock.now_ms == 25400u);
    assert(timeout_mock.slept_ms == 1400u);

    mock_link_t malformed_mock = {
        .baud = LAUNCH_UART_BAUD_2M,
        .radar_baud = LAUNCH_UART_BAUD_2M,
        .radar_responsive = false,
        .transition_responsive = false,
        .wake_supported = false,
        .break_ok = true,
    };
    launch_uart_t malformed_transport = make_transport(&malformed_mock,
                                                         LAUNCH_UART_BAUD_2M);
    malformed_transport.hal.gpio_reset = NULL;
    assert(launch_uart_recover(&malformed_transport) == LAUNCH_UART_FAILED);
    assert(malformed_transport.recovery_probe_attempts == 12u);
    assert(malformed_transport.recovery_response_bytes == 204u);
    assert(malformed_transport.recovery_timeout_count == 0u);
    assert(malformed_transport.recovery_invalid_response_count ==
           12u);

    assert(launch_uart_recover(&malformed_transport) == LAUNCH_UART_FAILED);
    assert(malformed_transport.recovery_probe_attempts == 12u);
    assert(malformed_transport.recovery_response_bytes == 204u);
    assert(malformed_transport.recovery_timeout_count == 0u);
    assert(malformed_transport.recovery_invalid_response_count ==
           12u);
}

static void test_nonresponsive_recovery_is_bounded_and_typed(void) {
    mock_link_t mock = {
        .baud = LAUNCH_UART_BAUD_19200,
        .radar_baud = LAUNCH_UART_BAUD_19200,
        .radar_responsive = false,
        .transition_responsive = false,
        .wake_supported = false,
        .gpio_reset_ok = true,
        .break_ok = true,
    };
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_19200);

    assert(launch_uart_recover(&transport) == LAUNCH_UART_FAILED);
    assert(transport.failure == LAUNCH_UART_FAILURE_INVALID_VERSION);
    assert(transport.metrics.recovery_outcomes == 1);
    assert(mock.wake_count == 1);
    assert(mock.gpio_reset_count == 1);
    assert(mock.break_count == 1);
    assert(transport.metrics.probe_attempts <= LAUNCH_UART_MAX_TOTAL_PROBES);
}

static void test_failed_transition_returns_to_bounded_recovery(void) {
    mock_link_t mock = {
        .baud = LAUNCH_UART_BAUD_19200,
        .radar_baud = LAUNCH_UART_BAUD_19200,
        .radar_responsive = true,
        .transition_responsive = false,
        .wake_supported = false,
        .gpio_reset_ok = true,
        .break_ok = true,
    };
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_19200);

    assert(launch_uart_recover(&transport) == LAUNCH_UART_FAILED);
    assert(transport.failure == LAUNCH_UART_FAILURE_TRANSITION_VERIFY);
    assert(transport.metrics.transition_attempts >= 1);
    assert(mock.write_lengths[1] == 4 && memcmp(mock.writes[1], "DII5", 4) == 0);
    assert(transport.metrics.probe_attempts <= LAUNCH_UART_MAX_TOTAL_PROBES);
}

static void test_event_path_handles_data_and_errors_without_pattern_detection(void) {
    mock_link_t mock = {0};
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_2M);
    static const ops_uart_event_t data = {
        .type = OPS_UART_EVENT_DATA,
        .size = 3,
        .error_flags = 0,
    };
    static const ops_uart_event_t error = {
        .type = OPS_UART_EVENT_PARITY_ERROR,
        .size = 0,
        .error_flags = OPS_UART_ERROR_PARITY,
    };
    static const uint8_t bytes[] = "abc";

    assert(launch_uart_handle_event(&transport, &data, bytes, sizeof(bytes) - 1) == LAUNCH_UART_OK);
    assert(mock.parser_called);
    assert(mock.fallback_calls == 0);
    assert(launch_uart_handle_event(&transport, &error, NULL, 0) == LAUNCH_UART_OK);
    assert(transport.metrics.uart_errors == 1);
    assert(transport.metrics.bytes == 3);
    assert(transport.metrics.max_ring_occupancy >= 3);

    const ops_uart_event_type_t error_types[] = {
        OPS_UART_EVENT_FIFO_OVERFLOW,
        OPS_UART_EVENT_BUFFER_FULL,
        OPS_UART_EVENT_FRAME_ERROR,
        OPS_UART_EVENT_BREAK,
    };
    for (size_t index = 0; index < sizeof(error_types) / sizeof(error_types[0]); index++) {
        ops_uart_event_t other = {
            .type = error_types[index],
            .size = 0,
            .error_flags = 0,
        };
        assert(launch_uart_handle_event(&transport, &other, NULL, 0) == LAUNCH_UART_OK);
    }
    assert(transport.metrics.uart_errors == 4);
    assert(transport.metrics.breaks == 1);
}

static void test_direct_adapter_fault_latches_and_blocks_later_reads(void) {
    static const uint8_t response[] = "bytes-after-direct-fault";
    const ops_uart_event_type_t faults[] = {
        OPS_UART_EVENT_FIFO_OVERFLOW,
        OPS_UART_EVENT_BUFFER_FULL,
        OPS_UART_EVENT_PARITY_ERROR,
        OPS_UART_EVENT_FRAME_ERROR,
        OPS_UART_EVENT_BREAK,
        OPS_UART_EVENT_UNKNOWN,
    };

    for (size_t index = 0u; index < sizeof(faults) / sizeof(faults[0]); ++index) {
        mock_link_t mock = {0};
        mock.drain_response = response;
        mock.drain_response_length = sizeof(response) - 1u;
        launch_uart_t transport = make_transport(&mock,
                                                  LAUNCH_UART_BAUD_230400);
        ops_uart_event_t event = {
            .type = faults[index],
            .size = 0u,
            .error_flags = 0u,
        };

        assert(launch_uart_handle_direct_fault(&transport, &event) ==
               LAUNCH_UART_FAILED);
        assert(transport.failure == LAUNCH_UART_FAILURE_BAD_ADAPTER);
        assert(mock.flush_rx_count == 1u);
        assert(launch_uart_drain_available(&transport) == LAUNCH_UART_FAILED);
        assert(mock.read_count == 0u);
        assert(mock.parser_received_bytes == 0u);
        if (faults[index] == OPS_UART_EVENT_FIFO_OVERFLOW)
            assert(transport.metrics.fifo_overflows == 1u);
        else if (faults[index] == OPS_UART_EVENT_BUFFER_FULL)
            assert(transport.metrics.buffer_full_events == 1u);
        else if (faults[index] == OPS_UART_EVENT_PARITY_ERROR)
            assert(transport.metrics.parity_errors == 1u);
        else if (faults[index] == OPS_UART_EVENT_FRAME_ERROR)
            assert(transport.metrics.frame_errors == 1u);
        else if (faults[index] == OPS_UART_EVENT_BREAK)
            assert(transport.metrics.breaks == 1u);
        else
            assert(transport.metrics.uart_errors == 1u);
    }
}

static void test_legacy_partial_line_is_reset_for_each_uart_error(void) {
    const ops_uart_event_type_t boundaries[] = {
        OPS_UART_EVENT_FIFO_OVERFLOW,
        OPS_UART_EVENT_BUFFER_FULL,
        OPS_UART_EVENT_PARITY_ERROR,
        OPS_UART_EVENT_FRAME_ERROR,
        OPS_UART_EVENT_BREAK,
    };
    static const uint8_t partial[] = "stale";
    static const uint8_t complete[] = "fresh\n";
    static const ops_uart_event_t data = {
        .type = OPS_UART_EVENT_DATA,
        .size = sizeof(partial) - 1,
        .error_flags = 0,
    };

    for (size_t index = 0; index < sizeof(boundaries) / sizeof(boundaries[0]); index++) {
        mock_link_t mock = {0};
        launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_2M);
        ops_uart_event_t error = {
            .type = boundaries[index],
            .size = 0,
            .error_flags = 0,
        };
        ops_uart_event_t post_boundary = data;
        post_boundary.size = sizeof(complete) - 1;

        assert(launch_uart_handle_event(&transport,
                                        &data,
                                        partial,
                                        sizeof(partial) - 1) == LAUNCH_UART_OK);
        assert(mock.legacy_line_length == sizeof(partial) - 1);
        assert(launch_uart_handle_event(&transport, &error, NULL, 0) == LAUNCH_UART_OK);
        assert(mock.reset_calls == 1);
        assert(mock.legacy_line_length == 0);
        assert(launch_uart_handle_event(&transport,
                                        &post_boundary,
                                        complete,
                                        sizeof(complete) - 1) == LAUNCH_UART_OK);
        assert(mock.delivered_line_count == 1);
        assert(strcmp(mock.delivered_lines[0], "fresh") == 0);
    }
}

static void test_legacy_partial_line_is_reset_for_recovery_and_input_reset(void) {
    static const uint8_t partial[] = "stale";
    static const uint8_t complete[] = "fresh\n";
    static const ops_uart_event_t data = {
        .type = OPS_UART_EVENT_DATA,
        .size = sizeof(partial) - 1,
        .error_flags = 0,
    };
    ops_uart_event_t post_boundary = data;
    post_boundary.size = sizeof(complete) - 1;

    mock_link_t recovery_mock = {
        .baud = LAUNCH_UART_BAUD_2M,
        .radar_baud = LAUNCH_UART_BAUD_2M,
        .radar_responsive = true,
        .transition_responsive = true,
        .gpio_reset_ok = true,
        .break_ok = true,
    };
    launch_uart_t recovery_transport = make_transport(&recovery_mock,
                                                       LAUNCH_UART_BAUD_2M);
    assert(launch_uart_handle_event(&recovery_transport,
                                    &data,
                                    partial,
                                    sizeof(partial) - 1) == LAUNCH_UART_OK);
    assert(launch_uart_recover(&recovery_transport) == LAUNCH_UART_READY);
    assert(recovery_mock.reset_calls == 1);
    assert(launch_uart_handle_event(&recovery_transport,
                                    &post_boundary,
                                    complete,
                                    sizeof(complete) - 1) == LAUNCH_UART_OK);
    assert(recovery_mock.delivered_line_count == 1);
    assert(strcmp(recovery_mock.delivered_lines[0], "fresh") == 0);

    mock_link_t input_reset_mock = {0};
    launch_uart_t input_reset_transport = make_transport(&input_reset_mock,
                                                          LAUNCH_UART_BAUD_2M);
    assert(launch_uart_handle_event(&input_reset_transport,
                                    &data,
                                    partial,
                                    sizeof(partial) - 1) == LAUNCH_UART_OK);
    launch_uart_reset_input(&input_reset_transport);
    assert(input_reset_mock.reset_calls == 1);
    assert(launch_uart_handle_event(&input_reset_transport,
                                    &post_boundary,
                                    complete,
                                    sizeof(complete) - 1) == LAUNCH_UART_OK);
    assert(input_reset_mock.delivered_line_count == 1);
    assert(strcmp(input_reset_mock.delivered_lines[0], "fresh") == 0);
}

static void test_explicit_flush_rx_clears_bookkeeping_and_delegates_once(void) {
    mock_link_t mock = {0};
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_2M);

    transport.ring_occupancy = 17u;
    assert(launch_uart_flush_rx(&transport));
    assert(transport.ring_occupancy == 0u);
    assert(mock.reset_calls == 1u);
    assert(mock.flush_rx_count == 1u);
    assert(!mock.parser_called);
}

static void test_explicit_flush_rx_fails_closed_for_null_or_hal_failure(void) {
    mock_link_t mock = {.fail_flush_rx = true};
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_2M);

    transport.ring_occupancy = 9u;
    assert(!launch_uart_flush_rx(&transport));
    assert(transport.ring_occupancy == 0u);
    assert(mock.reset_calls == 1u);
    assert(mock.flush_rx_count == 1u);
    assert(!mock.parser_called);
    assert(!launch_uart_flush_rx(NULL));
    assert(mock.flush_rx_count == 1u);
}

static void test_transport_lifecycle_reinit_releases_rx_mutex(void) {
    mock_link_t mock = {0};
    launch_uart_hal_t hal = {
        .context = &mock,
        .write = mock_write,
        .flush_tx = mock_flush,
        .set_baud = mock_set_baud,
        .read = mock_read,
        .now_ms = mock_now,
        .sleep_ms = mock_sleep,
        .flush_rx = mock_flush_rx,
    };
    launch_uart_t transport = {0};

    for (size_t cycle = 0u; cycle < 32u; ++cycle) {
        assert(launch_uart_init(&transport,
                                &hal,
                                LAUNCH_UART_BAUD_2M,
                                mock_parser,
                                &mock) == LAUNCH_UART_INIT_OK);
        assert(transport.rx_mutex != NULL);
        assert(launch_uart_init(&transport,
                                &hal,
                                LAUNCH_UART_BAUD_2M,
                                mock_parser,
                                &mock) == LAUNCH_UART_INIT_BAD_ADAPTER);
        if (cycle == 0u) {
            assert(launch_uart_flush_rx_begin(&transport));
            assert(!launch_uart_deinit(&transport));
            launch_uart_flush_rx_abort(&transport);
        }
        assert(launch_uart_deinit(&transport));
        assert(transport.rx_mutex == NULL);
        assert(launch_uart_deinit(&transport));
    }
}

static void test_post_boundary_event_waits_for_flush_ownership(void) {
    mock_link_t mock = {0};
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_2M);

    mock.boundary_transport = &transport;
    mock.interleave_boundary = true;
    /* Boot, resume, and re-arm all use this same serialized boundary. */
    for (size_t boundary = 0u; boundary < 3u; ++boundary) {
        atomic_store_explicit(&mock.boundary_event_started, false,
                              memory_order_release);
        assert(launch_uart_flush_rx_begin(&transport));
        assert(atomic_load_explicit(&mock.boundary_parser_calls,
                                    memory_order_acquire) == boundary);
        launch_uart_flush_rx_commit(&transport);
        assert(pthread_join(mock.boundary_thread, NULL) == 0);
        assert(atomic_load_explicit(&mock.boundary_parser_calls,
                                    memory_order_acquire) == boundary + 1u);
        assert(!atomic_load_explicit(&mock.boundary_parser_early,
                                     memory_order_acquire));
        assert(transport.metrics.bytes == (boundary + 1u) * 3u);
    }
}

static void test_unowned_data_reaches_fallback_dispatch_callback(void) {
    mock_link_t mock = {0};
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_2M);
    static const ops_uart_event_t data = {
        .type = OPS_UART_EVENT_DATA,
        .size = 6,
        .error_flags = 0,
    };
    static const uint8_t bytes[] = "fallback";

    assert(launch_uart_handle_event(&transport, &data, bytes, 6) == LAUNCH_UART_OK);
    assert(mock.parser_called);
    assert(mock.fallback_calls == 1);
}

static void test_transport_context_does_not_embed_second_rx_ring(void) {
    _Static_assert(LAUNCH_UART_RX_RING_SIZE == 8192u,
                   "the IDF RX ring size must remain 8 KiB");
    assert(sizeof(launch_uart_t) < LAUNCH_UART_RX_RING_SIZE);
}

static void test_each_recovery_phase_reports_typed_failure(void) {
    mock_link_t mock = {
        .baud = LAUNCH_UART_BAUD_2M,
        .radar_baud = LAUNCH_UART_BAUD_2M,
        .radar_responsive = false,
        .transition_responsive = false,
        .wake_supported = false,
        .gpio_reset_ok = false,
        .break_ok = false,
    };
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_2M);

    assert(launch_uart_recover(&transport) == LAUNCH_UART_FAILED);
    assert(transport.phases[LAUNCH_UART_PHASE_ESP_RESYNC].attempted);
    assert(transport.phases[LAUNCH_UART_PHASE_ESP_RESYNC].failure != LAUNCH_UART_FAILURE_NONE);
    assert(transport.phases[LAUNCH_UART_PHASE_GPIO_RECOVERY].failure == LAUNCH_UART_FAILURE_GPIO_RESET);
    assert(transport.phases[LAUNCH_UART_PHASE_XMC_RESET_CYCLE].failure == LAUNCH_UART_FAILURE_XMC_RESET);
    assert(transport.failure == LAUNCH_UART_FAILURE_GPIO_RESET);
}

static void test_xmc_reset_failure_is_preserved(void) {
    mock_link_t mock = {
        .baud = LAUNCH_UART_BAUD_2M,
        .radar_baud = LAUNCH_UART_BAUD_2M,
        .radar_responsive = false,
        .transition_responsive = false,
        .wake_supported = false,
        .gpio_reset_ok = true,
        .break_ok = false,
    };
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_2M);

    assert(launch_uart_recover(&transport) == LAUNCH_UART_FAILED);
    assert(transport.phases[LAUNCH_UART_PHASE_XMC_RESET_CYCLE].failure ==
           LAUNCH_UART_FAILURE_XMC_RESET);
    assert(transport.failure == LAUNCH_UART_FAILURE_XMC_RESET);
}

static void test_unavailable_gpio_reset_is_typed_and_does_not_block_xmc(void) {
    mock_link_t mock = {
        .baud = LAUNCH_UART_BAUD_2M,
        .radar_baud = LAUNCH_UART_BAUD_2M,
        .radar_responsive = false,
        .transition_responsive = false,
        .wake_supported = false,
        .break_ok = true,
    };
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_2M);
    transport.hal.gpio_reset = NULL;

    assert(launch_uart_recover(&transport) == LAUNCH_UART_FAILED);
    assert(transport.phases[LAUNCH_UART_PHASE_GPIO_RECOVERY].attempted);
    assert(transport.phases[LAUNCH_UART_PHASE_GPIO_RECOVERY].failure ==
           LAUNCH_UART_FAILURE_GPIO_UNAVAILABLE);
    assert(mock.gpio_reset_count == 0);
    assert(mock.break_count == 1);
}

static void test_unavailable_gpio_does_not_mask_xmc_failure(void) {
    mock_link_t mock = {
        .baud = LAUNCH_UART_BAUD_2M,
        .radar_baud = LAUNCH_UART_BAUD_2M,
        .radar_responsive = false,
        .transition_responsive = false,
        .wake_supported = false,
        .break_ok = false,
    };
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_2M);
    transport.hal.gpio_reset = NULL;

    assert(launch_uart_recover(&transport) == LAUNCH_UART_FAILED);
    assert(transport.phases[LAUNCH_UART_PHASE_GPIO_RECOVERY].failure ==
           LAUNCH_UART_FAILURE_GPIO_UNAVAILABLE);
    assert(transport.phases[LAUNCH_UART_PHASE_XMC_RESET_CYCLE].failure ==
           LAUNCH_UART_FAILURE_XMC_RESET);
    assert(transport.failure == LAUNCH_UART_FAILURE_XMC_RESET);
}

static void test_unavailable_gpio_does_not_mask_later_probe_failure(void) {
    mock_link_t mock = {
        .baud = LAUNCH_UART_BAUD_2M,
        .radar_baud = LAUNCH_UART_BAUD_2M,
        .radar_responsive = false,
        .transition_responsive = false,
        .wake_supported = false,
        .break_ok = true,
    };
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_2M);
    transport.hal.gpio_reset = NULL;

    assert(launch_uart_recover(&transport) == LAUNCH_UART_FAILED);
    assert(transport.phases[LAUNCH_UART_PHASE_GPIO_RECOVERY].failure ==
           LAUNCH_UART_FAILURE_GPIO_UNAVAILABLE);
    assert(transport.phases[LAUNCH_UART_PHASE_XMC_RESET_CYCLE].failure ==
           LAUNCH_UART_FAILURE_INVALID_VERSION);
    assert(transport.failure == LAUNCH_UART_FAILURE_INVALID_VERSION);
}

static void test_recovery_probe_count_is_per_attempt(void) {
    mock_link_t mock = {
        .baud = LAUNCH_UART_BAUD_2M,
        .radar_baud = LAUNCH_UART_BAUD_2M,
        .radar_responsive = false,
        .transition_responsive = false,
        .wake_supported = false,
        .break_ok = false,
    };
    launch_uart_t transport = make_transport(&mock, LAUNCH_UART_BAUD_2M);
    uint32_t first_attempt_probes;

    assert(launch_uart_recover(&transport) == LAUNCH_UART_FAILED);
    first_attempt_probes = transport.recovery_probe_attempts;
    assert(first_attempt_probes != 0u);
    assert(launch_uart_recover(&transport) == LAUNCH_UART_FAILED);
    assert(transport.recovery_probe_attempts == first_attempt_probes);
    assert(transport.metrics.probe_attempts == first_attempt_probes * 2u);
    assert(transport.recovery_probe_attempts != transport.metrics.probe_attempts);
}

int main(void) {
    test_byte_exact_write();
    test_bench_query_commands_are_exact_and_unverified();
    test_bench_query_capture_detection_spans_reads();
    test_bench_tail_drain_is_bounded_and_no_command();
    test_bench_tail_drain_has_independent_config_budget();
    test_bench_query_bounds_and_typed_failures();
    test_bench_query_rejects_unsupported_or_unowned_transactions();
    test_bench_query_and_tail_reject_missing_event_poll();
    test_old_event_size_reader_strands_consumed_hint();
    test_direct_fault_blocks_pending_capture_quiet_completion();
    test_normal_drain_metadata_only_and_truncated_capture();
    test_normal_drain_read_error_is_fail_closed();
    test_normal_drain_recovers_dropped_data_hint_and_is_bounded();
    test_normal_drain_delivers_full_capture_after_dropped_hint();
    test_normal_drain_rejects_boundary_and_recovery_ownership();
    test_normal_drain_resolves_queued_fault_before_read();
    test_baud_order_is_frozen_and_deduplicated();
    test_version_parser_rejects_framing_garbage();
    test_version_probe_retains_validated_xmc_version();
    test_version_probe_retention_bounds_and_reset();
    test_version_probe_rejects_unsafe_decoded_strings();
    test_probe_waits_for_quiet_before_accepting_unterminated_record();
    test_transition_drains_switches_settles_and_verifies();
    test_transition_observes_queued_response_before_probe_flush();
    test_factory_baud_is_probed_before_configured_baud();
    test_rolling_mode_recovery_uses_exact_gs_at_live_baud();
    test_runtime_rolling_mode_uses_exact_runtime_gs_baud();
    test_normal_runtime_probe_does_not_send_gs();
    test_configured_runtime_rolling_mode_reuses_failed_probe_for_gs();
    test_negative_probe_read_does_not_authorize_gs();
    test_configured_read_failure_still_reaches_valid_runtime_probe();
    test_probe_event_faults_are_retained_without_relaxing_validation();
    test_rolling_gs_requires_failed_version_probe();
    test_init_rejects_missing_monotonic_and_delay_callbacks();
    test_each_known_start_baud_reaches_runtime();
    test_gentle_command_reset_is_exact_and_precedes_19200_probe();
    test_recovery_diagnostics_separate_timeout_and_malformed_responses();
    test_nonresponsive_recovery_is_bounded_and_typed();
    test_failed_transition_returns_to_bounded_recovery();
    test_event_path_handles_data_and_errors_without_pattern_detection();
    test_direct_adapter_fault_latches_and_blocks_later_reads();
    test_legacy_partial_line_is_reset_for_each_uart_error();
    test_legacy_partial_line_is_reset_for_recovery_and_input_reset();
    test_explicit_flush_rx_clears_bookkeeping_and_delegates_once();
    test_explicit_flush_rx_fails_closed_for_null_or_hal_failure();
    test_transport_lifecycle_reinit_releases_rx_mutex();
    test_post_boundary_event_waits_for_flush_ownership();
    test_unowned_data_reaches_fallback_dispatch_callback();
    test_transport_context_does_not_embed_second_rx_ring();
    test_each_recovery_phase_reports_typed_failure();
    test_xmc_reset_failure_is_preserved();
    test_unavailable_gpio_reset_is_typed_and_does_not_block_xmc();
    test_unavailable_gpio_does_not_mask_xmc_failure();
    test_unavailable_gpio_does_not_mask_later_probe_failure();
    test_recovery_probe_count_is_per_attempt();
    puts("test_launch_uart: PASS");
    return 0;
}
