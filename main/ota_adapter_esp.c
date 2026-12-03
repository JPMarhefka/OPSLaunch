/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "ota_adapter.h"

#ifdef ESP_PLATFORM

#include <ctype.h>
#include <stdio.h>
#include <string.h>

#include "esp_crt_bundle.h"
#include "esp_event.h"
#include "esp_http_client.h"
#include "esp_log.h"
#include "esp_netif.h"
#include "esp_ota_ops.h"
#include "esp_wifi.h"
#include "freertos/event_groups.h"
#include "freertos/FreeRTOS.h"
#include "mbedtls/sha256.h"

static EventGroupHandle_t wifi_events;
static esp_netif_t *wifi_sta_netif;
static esp_ota_handle_t pending_handle;
static const esp_partition_t *pending_partition;

enum {
    OTA_WIFI_CONNECTED = BIT0,
    OTA_WIFI_FAILED = BIT1,
};

static void wifi_event(void *arg,
                       esp_event_base_t event_base,
                       int32_t event_id,
                       void *event_data) {
    (void)arg;
    (void)event_data;
    if (wifi_events == NULL)
        return;
    if (event_base == WIFI_EVENT && event_id == WIFI_EVENT_STA_START)
        (void)esp_wifi_connect();
    else if (event_base == IP_EVENT && event_id == IP_EVENT_STA_GOT_IP)
        xEventGroupSetBits(wifi_events, OTA_WIFI_CONNECTED);
    else if (event_base == WIFI_EVENT && event_id == WIFI_EVENT_STA_DISCONNECTED)
        xEventGroupSetBits(wifi_events, OTA_WIFI_FAILED);
}

static bool ota_wifi_start(void *context, const ota_adapter_credentials_t *credentials) {
    (void)context;
    if (credentials == NULL)
        return false;
    if (esp_netif_init() != ESP_OK && esp_netif_init() != ESP_ERR_INVALID_STATE)
        return false;
    if (esp_event_loop_create_default() != ESP_OK &&
        esp_event_loop_create_default() != ESP_ERR_INVALID_STATE)
        return false;
    wifi_events = xEventGroupCreate();
    if (wifi_events == NULL)
        return false;
    wifi_init_config_t init = WIFI_INIT_CONFIG_DEFAULT();
    if (esp_wifi_init(&init) != ESP_OK)
        return false;
    wifi_sta_netif = esp_netif_create_default_wifi_sta();
    if (wifi_sta_netif == NULL)
        return false;
    if (esp_event_handler_register(WIFI_EVENT, ESP_EVENT_ANY_ID, wifi_event, NULL) != ESP_OK ||
        esp_event_handler_register(IP_EVENT, IP_EVENT_STA_GOT_IP, wifi_event, NULL) != ESP_OK)
        return false;
    wifi_config_t config = {0};
    memcpy(config.sta.ssid, credentials->ssid, strlen(credentials->ssid));
    memcpy(config.sta.password, credentials->passphrase, strlen(credentials->passphrase));
    config.sta.threshold.authmode = WIFI_AUTH_WPA2_PSK;
    if (esp_wifi_set_mode(WIFI_MODE_STA) != ESP_OK ||
        esp_wifi_set_config(WIFI_IF_STA, &config) != ESP_OK ||
        esp_wifi_start() != ESP_OK)
        return false;
    EventBits_t bits = xEventGroupWaitBits(wifi_events,
                                           OTA_WIFI_CONNECTED | OTA_WIFI_FAILED,
                                           pdFALSE, pdFALSE, pdMS_TO_TICKS(15000));
    return (bits & OTA_WIFI_CONNECTED) != 0u;
}

static void ota_wifi_stop(void *context) {
    (void)context;
    (void)esp_wifi_disconnect();
    (void)esp_wifi_stop();
    (void)esp_wifi_deinit();
    if (wifi_sta_netif != NULL) {
        esp_netif_destroy_default_wifi(wifi_sta_netif);
        wifi_sta_netif = NULL;
    }
    if (wifi_events != NULL) {
        vEventGroupDelete(wifi_events);
        wifi_events = NULL;
    }
}

static bool ota_download_to_pending(void *context,
                                    const ota_policy_t *policy,
                                    char *actual_sha256,
                                    size_t actual_capacity) {
    (void)context;
    if (policy == NULL || actual_sha256 == NULL || actual_capacity < 65u)
        return false;
    esp_http_client_config_t config = {
        .url = policy->url,
        .transport_type = HTTP_TRANSPORT_OVER_SSL,
        .crt_bundle_attach = esp_crt_bundle_attach,
        .skip_cert_common_name_check = false,
        .disable_auto_redirect = true,
    };
    esp_http_client_handle_t client = esp_http_client_init(&config);
    if (client == NULL || esp_http_client_open(client, 0) != ESP_OK)
        goto fail_client;
    int content_length = esp_http_client_fetch_headers(client);
    if (content_length == 0 || esp_http_client_get_status_code(client) != 200)
        goto fail_client;
    pending_partition = esp_ota_get_next_update_partition(NULL);
    if (pending_partition == NULL ||
        esp_ota_begin(pending_partition,
                      content_length > 0 ? (size_t)content_length : OTA_SIZE_UNKNOWN,
                      &pending_handle) != ESP_OK)
        goto fail_client;
    mbedtls_sha256_context sha;
    mbedtls_sha256_init(&sha);
    if (mbedtls_sha256_starts(&sha, 0) != 0)
        goto fail_ota;
    uint8_t buffer[1024];
    for (;;) {
        int received = esp_http_client_read(client, (char *)buffer, sizeof(buffer));
        if (received < 0)
            goto fail_sha;
        if (received == 0)
            break;
        if (esp_ota_write(pending_handle, buffer, (size_t)received) != ESP_OK ||
            mbedtls_sha256_update(&sha, buffer, (size_t)received) != 0)
            goto fail_sha;
    }
    uint8_t digest[32];
    if (mbedtls_sha256_finish(&sha, digest) != 0 ||
        esp_ota_end(pending_handle) != ESP_OK)
        goto fail_client;
    pending_handle = 0;
    for (size_t index = 0u; index < sizeof(digest); ++index)
        (void)snprintf(actual_sha256 + index * 2u, actual_capacity - index * 2u,
                       "%02x", digest[index]);
    esp_http_client_close(client);
    esp_http_client_cleanup(client);
    return true;

fail_sha:
    mbedtls_sha256_free(&sha);
fail_ota:
    (void)esp_ota_abort(pending_handle);
    pending_handle = 0;
fail_client:
    if (client != NULL) {
        esp_http_client_close(client);
        esp_http_client_cleanup(client);
    }
    pending_partition = NULL;
    return false;
}

static bool ota_select_pending(void *context) {
    (void)context;
    return pending_partition != NULL &&
           esp_ota_set_boot_partition(pending_partition) == ESP_OK;
}

static bool ota_mark_valid(void *context) {
    (void)context;
    return esp_ota_mark_app_valid_cancel_rollback() == ESP_OK;
}

static void ota_rollback_reboot(void *context) {
    (void)context;
    (void)esp_ota_mark_app_invalid_rollback_and_reboot();
}

ota_adapter_ops_t ota_adapter_esp_ops(void) {
    return (ota_adapter_ops_t){
        .wifi_start = ota_wifi_start,
        .download_to_pending = ota_download_to_pending,
        .select_pending = ota_select_pending,
        .wifi_stop = ota_wifi_stop,
        .mark_valid = ota_mark_valid,
        .rollback_reboot = ota_rollback_reboot,
        .context = NULL,
    };
}

bool ota_adapter_esp_pending_verify(void) {
    const esp_partition_t *running = esp_ota_get_running_partition();
    esp_ota_img_states_t state;
    if (running == NULL || esp_ota_get_state_partition(running, &state) != ESP_OK)
        return false;
    return state == ESP_OTA_IMG_PENDING_VERIFY;
}

#endif /* ESP_PLATFORM */
