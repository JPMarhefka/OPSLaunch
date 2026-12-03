# SPDX-License-Identifier: AGPL-3.0-or-later

idf_component_register(
    SRCS "app_main.c" "device_info.c" "launch_config.c" "radar_controller.c" "launch_ble.c" "launch_shot_result.c" "launch_status_preview.c"
         "ops_ble_mailbox.c" "ops_raw_capture.c" "ops_raw_service.c"
         "ops_gatt_schema_migration.c" "ops_nvs_bootstrap.c"
         "ops_capture_lifecycle.c"
         "ops_uart_owner_pause.c"
         "ota_policy.c" "ota_adapter.c" "ota_adapter_esp.c" "ops_runtime_coordinator.c"
         "ops_runtime_actions.c" "ops_startup_diagnostic.c"
         "ops_app_runtime.c"
    INCLUDE_DIRS "."
    REQUIRES ops_transport_esp ops_protocol ops_algorithms nvs_flash bt
             esp_wifi esp_netif esp_event esp_http_client app_update mbedtls
             esp-tls esp_hw_support
)
