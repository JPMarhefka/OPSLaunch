# SPDX-License-Identifier: AGPL-3.0-or-later

cmake_minimum_required(VERSION 3.16)
project(ops_protocol_host_tests C)

enable_testing()
find_package(Threads REQUIRED)
find_package(Python3 COMPONENTS Interpreter REQUIRED)
set(CMAKE_C_STANDARD 11)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_C_EXTENSIONS OFF)

# The public snapshot deliberately omits the raw UART field-capture corpus.
# Keep those provenance tests available only when an operator explicitly
# supplies the preserved private directory at configure time.
set(OPS_PRIVATE_FIXTURES_DIR "" CACHE PATH
    "Opt-in path to the separately preserved private fixture corpus")
if(OPS_PRIVATE_FIXTURES_DIR AND NOT IS_DIRECTORY "${OPS_PRIVATE_FIXTURES_DIR}")
    message(FATAL_ERROR
        "OPS_PRIVATE_FIXTURES_DIR is not a directory: ${OPS_PRIVATE_FIXTURES_DIR}")
endif()
if(OPS_PRIVATE_FIXTURES_DIR)
    add_compile_definitions(OPS_PRIVATE_FIXTURES=1)
endif()

add_test(NAME test_nimble_cccd_store
    COMMAND ${Python3_EXECUTABLE} ${CMAKE_CURRENT_SOURCE_DIR}/test_nimble_cccd_store.py)
set_tests_properties(test_nimble_cccd_store PROPERTIES SKIP_RETURN_CODE 77)

add_executable(test_launch_uart
    test_launch_uart.c
    ../components/ops_transport_esp/launch_uart.c
    ../components/ops_protocol/ops_stream_parser.c
)
target_include_directories(test_launch_uart PRIVATE
    ../components/ops_transport_esp/include
    ../components/ops_protocol/include
)
target_compile_options(test_launch_uart PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_launch_uart PRIVATE m)
add_test(NAME test_launch_uart COMMAND test_launch_uart)

add_executable(test_device_info_encoder
    test_device_info_encoder.c
    ../main/device_info.c
    ../components/ops_protocol/ops_ble_codec.c
)
target_include_directories(test_device_info_encoder PRIVATE
    ../main
    ../components/ops_protocol/include
)
target_compile_options(test_device_info_encoder PRIVATE -Wall -Wextra -Werror -pedantic)
add_test(NAME test_device_info_encoder COMMAND test_device_info_encoder)

add_executable(test_ops_capture_diagnostics
    test_ops_capture_diagnostics.c
    ../components/ops_protocol/ops_capture_diagnostics.c
)
target_include_directories(test_ops_capture_diagnostics PRIVATE
    ../components/ops_protocol/include
)
target_compile_options(test_ops_capture_diagnostics PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_ops_capture_diagnostics PRIVATE m)
add_test(NAME test_ops_capture_diagnostics COMMAND test_ops_capture_diagnostics)

add_executable(test_ops_controller_failure_record
    test_ops_controller_failure_record.c
    ../components/ops_protocol/ops_controller_failure_record.c
    ../components/ops_protocol/ops_ble_codec.c
)
target_include_directories(test_ops_controller_failure_record PRIVATE
    ../components/ops_protocol/include
)
target_compile_options(test_ops_controller_failure_record PRIVATE
    -Wall -Wextra -Werror -pedantic)
add_test(NAME test_ops_controller_failure_record
    COMMAND test_ops_controller_failure_record)

add_executable(test_ops_launch_evidence
    test_ops_launch_evidence.c
    ../components/ops_algorithms/shot_processing.c
    ../components/ops_algorithms/ops_launch_evidence.c
)
target_include_directories(test_ops_launch_evidence PRIVATE
    ../components/ops_protocol/include
    ../components/ops_algorithms/include
)
target_compile_options(test_ops_launch_evidence PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_ops_launch_evidence PRIVATE m)
add_test(NAME test_ops_launch_evidence COMMAND test_ops_launch_evidence)

add_executable(test_iq_processing
    test_iq_processing.c
    ../components/ops_algorithms/iq_processing.c
)
target_include_directories(test_iq_processing PRIVATE
    ../components/ops_protocol/include
    ../components/ops_algorithms/include
)
target_compile_options(test_iq_processing PRIVATE -Wall -Wextra -Werror -pedantic)
target_compile_definitions(test_iq_processing PRIVATE OPS_IQ_TEST_HOOKS=1)
target_link_libraries(test_iq_processing PRIVATE m)
add_test(NAME test_iq_processing COMMAND test_iq_processing)

# Keep the optional device-I/Q float workspace on the ordinary host CTest
# matrix.  This is a compile/runtime contract check for the ESP branch; it
# does not claim host timing is representative of an ESP32.
add_executable(test_iq_processing_esp
    test_iq_processing.c
    ../components/ops_algorithms/iq_processing.c
)
target_include_directories(test_iq_processing_esp PRIVATE
    ../components/ops_protocol/include
    ../components/ops_algorithms/include
)
target_compile_definitions(test_iq_processing_esp PRIVATE
    ESP_PLATFORM=1
    OPS_DEVICE_IQ_PROCESSOR=1
    OPS_IQ_TEST_HOOKS=1
)
target_compile_options(test_iq_processing_esp PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_iq_processing_esp PRIVATE m)
add_test(NAME test_iq_processing_esp COMMAND test_iq_processing_esp)

add_executable(test_status_speed_preview
    test_status_speed_preview.c
    ../main/launch_status_preview.c
)
target_include_directories(test_status_speed_preview PRIVATE
    ../main
    ../components/ops_protocol/include
    ../components/ops_algorithms/include
)
target_compile_options(test_status_speed_preview PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_status_speed_preview PRIVATE m)
add_test(NAME test_status_speed_preview COMMAND test_status_speed_preview)

add_executable(test_launch_uart_esp_configure
    test_launch_uart_esp_configure.c
    ../components/ops_transport_esp/launch_uart.c
)
target_include_directories(test_launch_uart_esp_configure PRIVATE
    esp_configure_stubs
    ../components/ops_transport_esp/include
    ../components/ops_protocol/include
)
target_compile_definitions(test_launch_uart_esp_configure PRIVATE ESP_PLATFORM=1)
target_compile_options(test_launch_uart_esp_configure PRIVATE -Wall -Wextra -Werror -pedantic)
add_test(NAME test_launch_uart_esp_configure COMMAND test_launch_uart_esp_configure)

add_executable(test_startup_ownership
    test_startup_ownership.c
)
target_include_directories(test_startup_ownership PRIVATE
    ../main
)
target_compile_options(test_startup_ownership PRIVATE -Wall -Wextra -Werror -pedantic)
add_test(NAME test_startup_ownership COMMAND test_startup_ownership)

add_executable(test_uart_owner_pause
    test_uart_owner_pause.c
    ../main/ops_uart_owner_pause.c
)
target_include_directories(test_uart_owner_pause PRIVATE ../main)
target_compile_options(test_uart_owner_pause PRIVATE -Wall -Wextra -Werror -pedantic)
add_test(NAME test_uart_owner_pause COMMAND test_uart_owner_pause)

add_test(NAME test_target_gpio_contract
    COMMAND ${CMAKE_COMMAND} -P
        "${CMAKE_CURRENT_SOURCE_DIR}/test_target_gpio_contract.cmake")

add_test(NAME test_resource_budget
    COMMAND ${CMAKE_COMMAND} -P
        "${CMAKE_CURRENT_SOURCE_DIR}/test_resource_budget.cmake")

# The target-specific portion is enabled by the ESP-IDF verification build:
#   cmake -S host_tests -B build-host -DOPS_TARGET_BUILD_DIR=... \
#     -DOPS_TARGET_OBJDUMP=...
set(OPS_TARGET_BUILD_DIR "" CACHE PATH
    "ESP-IDF build directory containing the compiled app_main.c object")
set(OPS_TARGET_OBJDUMP "" CACHE FILEPATH
    "Xtensa objdump used for the app_main target stack budget")
if(OPS_TARGET_BUILD_DIR)
    add_test(NAME test_snapshot_stack_budget
        COMMAND ${CMAKE_COMMAND}
            -DOPS_TARGET_BUILD_DIR=${OPS_TARGET_BUILD_DIR}
            -DOPS_TARGET_OBJDUMP=${OPS_TARGET_OBJDUMP}
            -P "${CMAKE_CURRENT_SOURCE_DIR}/test_snapshot_stack_budget.cmake")
else()
    add_test(NAME test_snapshot_stack_budget
        COMMAND ${CMAKE_COMMAND} -P
            "${CMAKE_CURRENT_SOURCE_DIR}/test_snapshot_stack_budget.cmake")
endif()
if(OPS_TARGET_BUILD_DIR)
    add_test(NAME test_target_config_stack_budget
        COMMAND ${CMAKE_COMMAND}
            -DOPS_TARGET_BUILD_DIR=${OPS_TARGET_BUILD_DIR}
            -DOPS_TARGET_OBJDUMP=${OPS_TARGET_OBJDUMP}
            -P "${CMAKE_CURRENT_SOURCE_DIR}/test_target_config_stack_budget.cmake")
    add_test(NAME test_firmware_version_metadata
        COMMAND ${CMAKE_COMMAND}
            -DOPS_TARGET_BUILD_DIR=${OPS_TARGET_BUILD_DIR}
            -DOPS_TARGET_OBJDUMP=${OPS_TARGET_OBJDUMP}
            -DOPS_EXPECTED_FIRMWARE_VERSION=0.1.13
            -P "${CMAKE_CURRENT_SOURCE_DIR}/test_firmware_version_metadata.cmake")
endif()

if(OPS_TARGET_BUILD_DIR AND EXISTS "${OPS_TARGET_OBJDUMP}")
    get_filename_component(OPS_TARGET_TOOLCHAIN_DIR "${OPS_TARGET_OBJDUMP}" DIRECTORY)
    set(OPS_TARGET_XTENSA_CC "${OPS_TARGET_TOOLCHAIN_DIR}/xtensa-esp32-elf-gcc")
    if(NOT EXISTS "${OPS_TARGET_XTENSA_CC}")
        unset(OPS_TARGET_XTENSA_CC)
    endif()
endif()
if(OPS_TARGET_XTENSA_CC)
    add_test(NAME test_spin_stack_budget
        COMMAND ${CMAKE_COMMAND}
            -DOPS_STACK_PROBE_DIR=${CMAKE_CURRENT_BINARY_DIR}/spin-stack-probe
            -DOPS_XTENSA_CC=${OPS_TARGET_XTENSA_CC}
            -P "${CMAKE_CURRENT_SOURCE_DIR}/test_spin_stack_budget.cmake")
else()
    add_test(NAME test_spin_stack_budget
        COMMAND ${CMAKE_COMMAND}
            -DOPS_STACK_PROBE_DIR=${CMAKE_CURRENT_BINARY_DIR}/spin-stack-probe
            -P "${CMAKE_CURRENT_SOURCE_DIR}/test_spin_stack_budget.cmake")
endif()

add_executable(test_launch_config
    test_launch_config.c
    ../main/launch_config.c
)
target_include_directories(test_launch_config PRIVATE
    ../main
)
target_compile_options(test_launch_config PRIVATE -Wall -Wextra -Werror -pedantic)
add_test(NAME test_launch_config COMMAND test_launch_config)

add_executable(test_runtime_coordinator
    test_runtime_coordinator.c
    ../main/ops_app_runtime.c
    ../main/ops_runtime_coordinator.c
    ../main/ops_runtime_actions.c
    ../components/ops_protocol/ops_ble_codec.c
)
target_include_directories(test_runtime_coordinator PRIVATE
    ../main
    ../components/ops_protocol/include
    ../components/ops_algorithms/include
)
target_compile_options(test_runtime_coordinator PRIVATE -Wall -Wextra -Werror -pedantic)
add_test(NAME test_runtime_coordinator COMMAND test_runtime_coordinator)

add_executable(test_runtime_app_flow
    test_runtime_app_flow.c
    ../main/radar_controller.c
    ../main/ops_app_runtime.c
    ../main/ops_runtime_coordinator.c
    ../main/ops_runtime_actions.c
    ../main/launch_config.c
    ../main/launch_ble.c
    ../main/ota_adapter.c
    ../main/ota_policy.c
    ../components/ops_protocol/radar_sequence.c
    ../components/ops_protocol/radar_commands.c
    ../components/ops_protocol/ops_stream_parser.c
    ../components/ops_protocol/ops_capture_diagnostics.c
    ../components/ops_algorithms/ops_launch_evidence.c
    ../components/ops_algorithms/shot_processing.c
    ../components/ops_algorithms/spin_processing.c
    ../components/ops_algorithms/iq_processing.c
    ../components/ops_protocol/ops_ble_codec.c
)
target_include_directories(test_runtime_app_flow PRIVATE
    ../main
    ../components/ops_protocol/include
    ../components/ops_algorithms/include
)
target_compile_options(test_runtime_app_flow PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_runtime_app_flow PRIVATE m)
add_test(NAME test_runtime_app_flow COMMAND test_runtime_app_flow)

add_executable(test_app_runtime_supervisor
    test_app_runtime_supervisor.c
    ../main/ops_app_runtime.c
    ../main/ops_runtime_coordinator.c
    ../main/ops_runtime_actions.c
    ../components/ops_protocol/ops_ble_codec.c
)
target_include_directories(test_app_runtime_supervisor PRIVATE
    ../main
    ../components/ops_protocol/include
    ../components/ops_algorithms/include
)
target_compile_options(test_app_runtime_supervisor PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_app_runtime_supervisor PRIVATE Threads::Threads)
add_test(NAME test_app_runtime_supervisor COMMAND test_app_runtime_supervisor)

add_executable(test_runtime_actions
    test_runtime_actions.c
    ../main/ops_runtime_actions.c
    ../main/launch_config.c
)
target_include_directories(test_runtime_actions PRIVATE ../main)
target_compile_options(test_runtime_actions PRIVATE -Wall -Wextra -Werror -pedantic)
add_test(NAME test_runtime_actions COMMAND test_runtime_actions)

add_executable(test_startup_diagnostic
    test_startup_diagnostic.c
    ../main/ops_startup_diagnostic.c
)
target_include_directories(test_startup_diagnostic PRIVATE ../main)
target_compile_options(test_startup_diagnostic PRIVATE -Wall -Wextra -Werror -pedantic)
add_test(NAME test_startup_diagnostic COMMAND test_startup_diagnostic)

add_executable(test_radar_controller
    test_radar_controller.c
    ../main/radar_controller.c
    ../main/launch_config.c
    ../components/ops_protocol/radar_sequence.c
    ../components/ops_protocol/radar_commands.c
    ../components/ops_protocol/ops_stream_parser.c
    ../components/ops_protocol/ops_capture_diagnostics.c
    ../components/ops_algorithms/ops_launch_evidence.c
    ../components/ops_algorithms/shot_processing.c
    ../components/ops_algorithms/spin_processing.c
)
target_include_directories(test_radar_controller PRIVATE
    ../main
    ../components/ops_protocol/include
    ../components/ops_algorithms/include
)
target_compile_options(test_radar_controller PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_radar_controller PRIVATE m Threads::Threads)
if(OPS_PRIVATE_FIXTURES_DIR)
    target_compile_definitions(test_radar_controller PRIVATE
        "OPS_PRIVATE_FIXTURE_ROOT=\"${OPS_PRIVATE_FIXTURES_DIR}\"")
endif()
add_test(NAME test_radar_controller COMMAND test_radar_controller)

add_executable(test_radar_controller_iq
    test_radar_controller_iq.c
    ../main/radar_controller.c
    ../main/launch_config.c
    ../components/ops_protocol/radar_sequence.c
    ../components/ops_protocol/radar_commands.c
    ../components/ops_protocol/ops_stream_parser.c
    ../components/ops_protocol/ops_capture_diagnostics.c
    ../components/ops_algorithms/ops_launch_evidence.c
    ../components/ops_algorithms/shot_processing.c
    ../components/ops_algorithms/spin_processing.c
    ../components/ops_algorithms/iq_processing.c
)
target_include_directories(test_radar_controller_iq PRIVATE
    ../main
    ../components/ops_protocol/include
    ../components/ops_algorithms/include
)
target_compile_definitions(test_radar_controller_iq PRIVATE
    OPS_DEVICE_IQ_PROCESSOR=1
)
target_compile_options(test_radar_controller_iq PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_radar_controller_iq PRIVATE m Threads::Threads)
add_test(NAME test_radar_controller_iq COMMAND test_radar_controller_iq)

add_executable(test_radar_controller_iq_esp
    test_radar_controller_iq.c
    ../main/radar_controller.c
    ../main/launch_config.c
    ../components/ops_protocol/radar_sequence.c
    ../components/ops_protocol/radar_commands.c
    ../components/ops_protocol/ops_stream_parser.c
    ../components/ops_protocol/ops_capture_diagnostics.c
    ../components/ops_algorithms/ops_launch_evidence.c
    ../components/ops_algorithms/shot_processing.c
    ../components/ops_algorithms/spin_processing.c
    ../components/ops_algorithms/iq_processing.c
)
target_include_directories(test_radar_controller_iq_esp PRIVATE
    ../main
    ../components/ops_protocol/include
    ../components/ops_algorithms/include
)
target_compile_definitions(test_radar_controller_iq_esp PRIVATE
    ESP_PLATFORM=1
    OPS_DEVICE_IQ_PROCESSOR=1
)
target_compile_options(test_radar_controller_iq_esp PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_radar_controller_iq_esp PRIVATE m Threads::Threads)
add_test(NAME test_radar_controller_iq_esp COMMAND test_radar_controller_iq_esp)

add_executable(test_radar_controller_transport
    test_radar_controller_transport.c
    ../main/radar_controller.c
    ../main/launch_config.c
    ../components/ops_protocol/radar_sequence.c
    ../components/ops_protocol/radar_commands.c
    ../components/ops_protocol/ops_stream_parser.c
    ../components/ops_protocol/ops_capture_diagnostics.c
    ../components/ops_algorithms/ops_launch_evidence.c
    ../components/ops_algorithms/shot_processing.c
    ../components/ops_algorithms/spin_processing.c
)
target_include_directories(test_radar_controller_transport PRIVATE
    ../main
    ../components/ops_protocol/include
    ../components/ops_algorithms/include
)
target_compile_options(test_radar_controller_transport PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_radar_controller_transport PRIVATE m)
if(OPS_PRIVATE_FIXTURES_DIR)
    target_compile_definitions(test_radar_controller_transport PRIVATE
        "OPS_PRIVATE_FIXTURE_ROOT=\"${OPS_PRIVATE_FIXTURES_DIR}\"")
endif()
add_test(NAME test_radar_controller_transport COMMAND test_radar_controller_transport)

add_executable(test_radar_controller_bench
    test_radar_controller_bench.c
    ../main/radar_controller.c
    ../main/launch_config.c
    ../components/ops_protocol/radar_sequence.c
    ../components/ops_protocol/radar_commands.c
    ../components/ops_protocol/ops_stream_parser.c
    ../components/ops_protocol/ops_capture_diagnostics.c
    ../components/ops_algorithms/ops_launch_evidence.c
    ../components/ops_algorithms/shot_processing.c
    ../components/ops_algorithms/spin_processing.c
)
target_include_directories(test_radar_controller_bench PRIVATE
    ../main
    ../components/ops_protocol/include
    ../components/ops_algorithms/include
)
target_compile_options(test_radar_controller_bench PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_radar_controller_bench PRIVATE m)
add_test(NAME test_radar_controller_bench COMMAND test_radar_controller_bench)

add_executable(test_shot_result_protocol
    test_shot_result_protocol.c
    ../main/launch_shot_result.c
    ../main/radar_controller.c
    ../main/launch_config.c
    ../components/ops_protocol/radar_sequence.c
    ../components/ops_protocol/radar_commands.c
    ../components/ops_protocol/ops_stream_parser.c
    ../components/ops_protocol/ops_capture_diagnostics.c
    ../components/ops_algorithms/ops_launch_evidence.c
    ../components/ops_protocol/ops_ble_codec.c
    ../components/ops_algorithms/shot_processing.c
    ../components/ops_algorithms/spin_processing.c
)
target_include_directories(test_shot_result_protocol PRIVATE
    ../main
    ../components/ops_protocol/include
    ../components/ops_algorithms/include
)
target_compile_options(test_shot_result_protocol PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_shot_result_protocol PRIVATE m)
add_test(NAME test_shot_result_protocol COMMAND test_shot_result_protocol)

add_executable(test_ble_codec
    test_ble_codec.c
    ../components/ops_protocol/ops_ble_codec.c
)
target_include_directories(test_ble_codec PRIVATE
    ../components/ops_protocol/include
)
target_compile_options(test_ble_codec PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_ble_codec PRIVATE m)
add_test(NAME test_ble_codec COMMAND test_ble_codec)

add_executable(test_launch_ble
    test_launch_ble.c
    ../main/launch_ble.c
    ../main/launch_config.c
    ../main/ops_ble_mailbox.c
    ../components/ops_protocol/ops_ble_codec.c
)
target_include_directories(test_launch_ble PRIVATE
    ../main
    ../components/ops_protocol/include
)
target_compile_options(test_launch_ble PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_launch_ble PRIVATE m Threads::Threads)
add_test(NAME test_launch_ble COMMAND test_launch_ble)

add_executable(test_launch_ble_esp
    test_launch_ble_esp.c
    ../main/launch_ble.c
    ../main/launch_config.c
    ../main/ops_capture_lifecycle.c
    ../main/ops_raw_capture.c
    ../main/ops_raw_service.c
    ../components/ops_protocol/ops_ble_codec.c
)
target_include_directories(test_launch_ble_esp PRIVATE
    ../main
    ../components/ops_protocol/include
    ${CMAKE_CURRENT_SOURCE_DIR}
)
target_compile_definitions(test_launch_ble_esp PRIVATE
    ESP_PLATFORM=1
    OPSLAUNCH_BLE_HOST_ESP_TEST=1
)
target_compile_options(test_launch_ble_esp PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_launch_ble_esp PRIVATE m Threads::Threads)
add_test(NAME test_launch_ble_esp COMMAND test_launch_ble_esp)

add_executable(test_ops_gatt_schema_migration
    test_ops_gatt_schema_migration.c
    ../main/ops_gatt_schema_migration.c
)
target_include_directories(test_ops_gatt_schema_migration PRIVATE ../main)
target_compile_options(test_ops_gatt_schema_migration PRIVATE -Wall -Wextra -Werror -pedantic)
add_test(NAME test_ops_gatt_schema_migration COMMAND test_ops_gatt_schema_migration)

add_executable(test_ops_nvs_bootstrap
    test_ops_nvs_bootstrap.c
    ../main/ops_nvs_bootstrap.c
)
target_include_directories(test_ops_nvs_bootstrap PRIVATE ../main)
target_compile_options(test_ops_nvs_bootstrap PRIVATE -Wall -Wextra -Werror -pedantic)
add_test(NAME test_ops_nvs_bootstrap COMMAND test_ops_nvs_bootstrap)

add_executable(test_ota_policy
    test_ota_policy.c
    ../main/ota_policy.c
)
target_include_directories(test_ota_policy PRIVATE ../main)
target_compile_options(test_ota_policy PRIVATE -Wall -Wextra -Werror -pedantic)
add_test(NAME test_ota_policy COMMAND test_ota_policy)

add_executable(test_ota_adapter
    test_ota_adapter.c
    ../main/ota_adapter.c
    ../main/ota_policy.c
)
target_include_directories(test_ota_adapter PRIVATE ../main)
target_compile_options(test_ota_adapter PRIVATE -Wall -Wextra -Werror -pedantic)
add_test(NAME test_ota_adapter COMMAND test_ota_adapter)

add_executable(test_radar_sequence
    test_radar_sequence.c
    ../components/ops_protocol/radar_sequence.c
    ../components/ops_protocol/radar_commands.c
)
target_include_directories(test_radar_sequence PRIVATE
    ../components/ops_protocol/include
)
target_compile_options(test_radar_sequence PRIVATE -Wall -Wextra -Werror -pedantic)
add_test(NAME test_radar_sequence COMMAND test_radar_sequence)

add_executable(test_radar_bench_sequence
    test_radar_bench_sequence.c
    ../components/ops_protocol/radar_commands.c
)
target_include_directories(test_radar_bench_sequence PRIVATE
    ../components/ops_protocol/include
)
target_compile_options(test_radar_bench_sequence PRIVATE -Wall -Wextra -Werror -pedantic)
add_test(NAME test_radar_bench_sequence COMMAND test_radar_bench_sequence)

add_executable(test_stream_parser
    test_stream_parser.c
    ../components/ops_protocol/ops_stream_parser.c
)
target_include_directories(test_stream_parser PRIVATE
    ../components/ops_protocol/include
)
target_compile_options(test_stream_parser PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_stream_parser PRIVATE m)
if(OPS_PRIVATE_FIXTURES_DIR)
    target_compile_definitions(test_stream_parser PRIVATE
        "OPS_STREAM_FIXTURE_DIR=\"${OPS_PRIVATE_FIXTURES_DIR}\"")
endif()
add_test(NAME test_stream_parser COMMAND test_stream_parser)

add_executable(test_stream_parser_chunks
    test_stream_parser_chunks.c
    ../components/ops_protocol/ops_stream_parser.c
)
target_include_directories(test_stream_parser_chunks PRIVATE
    ../components/ops_protocol/include
)
target_compile_options(test_stream_parser_chunks PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_stream_parser_chunks PRIVATE m)
if(OPS_PRIVATE_FIXTURES_DIR)
    target_compile_definitions(test_stream_parser_chunks PRIVATE
        "OPS_STREAM_FIXTURE_DIR=\"${OPS_PRIVATE_FIXTURES_DIR}\"")
endif()
add_test(NAME test_stream_parser_chunks COMMAND test_stream_parser_chunks)

if(OPS_PRIVATE_FIXTURES_DIR)
    add_test(NAME test_stream_parser_provenance
        COMMAND ${CMAKE_COMMAND}
            -DFIXTURE_ROOT=${OPS_PRIVATE_FIXTURES_DIR}
            -P "${CMAKE_CURRENT_SOURCE_DIR}/verify_fixtures.cmake"
    )
endif()

add_executable(test_shot_processing
    test_shot_processing.c
    ../components/ops_algorithms/shot_processing.c
)
target_include_directories(test_shot_processing PRIVATE
    ../components/ops_algorithms/include
    ../components/ops_protocol/include
)
target_compile_options(test_shot_processing PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_shot_processing PRIVATE m)
add_test(NAME test_shot_processing COMMAND test_shot_processing)

add_executable(test_algorithm_trace
    test_algorithm_trace.c
    ../components/ops_algorithms/shot_processing.c
    ../components/ops_algorithms/spin_processing.c
)
target_include_directories(test_algorithm_trace PRIVATE
    ../components/ops_algorithms/include
    ../components/ops_protocol/include
)
target_compile_options(test_algorithm_trace PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_algorithm_trace PRIVATE m)
add_test(NAME test_algorithm_trace COMMAND test_algorithm_trace)

add_executable(test_processing_cooperation
    test_processing_cooperation.c
    ../components/ops_algorithms/shot_processing.c
    ../components/ops_algorithms/spin_processing.c
)
target_include_directories(test_processing_cooperation PRIVATE
    ../components/ops_algorithms/include
    ../components/ops_protocol/include
)
target_compile_definitions(test_processing_cooperation PRIVATE ESP_PLATFORM=1)
target_compile_options(test_processing_cooperation PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_processing_cooperation PRIVATE m)
add_test(NAME test_processing_cooperation COMMAND test_processing_cooperation)

add_executable(test_shot_processing_golden
    test_shot_processing_golden.c
    ../components/ops_algorithms/shot_processing.c
)
target_include_directories(test_shot_processing_golden PRIVATE
    ../components/ops_algorithms/include
    ../components/ops_protocol/include
)
target_compile_options(test_shot_processing_golden PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_shot_processing_golden PRIVATE m)
add_test(NAME test_shot_processing_golden COMMAND test_shot_processing_golden)

# Compile and execute the ESP_PLATFORM SZ workspace/selector branch against
# the accepted T7 six-shot fixture.  This is a host parity harness only.
add_executable(test_shot_processing_target
    test_shot_processing_golden.c
    ../components/ops_algorithms/shot_processing.c
)
target_include_directories(test_shot_processing_target PRIVATE
    ../components/ops_algorithms/include
    ../components/ops_protocol/include
    ${CMAKE_CURRENT_SOURCE_DIR}
)
target_compile_definitions(test_shot_processing_target PRIVATE ESP_PLATFORM=1)
target_compile_options(test_shot_processing_target PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_shot_processing_target PRIVATE m)
add_test(NAME test_shot_processing_target COMMAND test_shot_processing_target)

# Run the focused histogram regressions through the bounded ESP workspace as
# well as the portable host target above; the two branches use different
# scratch layouts and both must enforce distinct-record support.
add_executable(test_shot_processing_target_focus
    test_shot_processing.c
    ../components/ops_algorithms/shot_processing.c
)
target_include_directories(test_shot_processing_target_focus PRIVATE
    ../components/ops_algorithms/include
    ../components/ops_protocol/include
)
target_compile_definitions(test_shot_processing_target_focus PRIVATE ESP_PLATFORM=1)
target_compile_options(test_shot_processing_target_focus PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_shot_processing_target_focus PRIVATE m)
add_test(NAME test_shot_processing_target_focus COMMAND test_shot_processing_target_focus)

add_executable(test_shot_processing_perf
    test_shot_processing_perf.c
    ../components/ops_algorithms/shot_processing.c
)
target_include_directories(test_shot_processing_perf PRIVATE
    ../components/ops_algorithms/include
    ../components/ops_protocol/include
)
target_compile_definitions(test_shot_processing_perf PRIVATE ESP_PLATFORM=1)
target_compile_options(test_shot_processing_perf PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_shot_processing_perf PRIVATE m)
add_test(NAME test_shot_processing_perf COMMAND test_shot_processing_perf)

add_executable(test_spin_processing
    test_spin_processing.c
    ../components/ops_algorithms/spin_processing.c
)
target_include_directories(test_spin_processing PRIVATE
    ../components/ops_algorithms/include
    ../components/ops_protocol/include
)
target_compile_options(test_spin_processing PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_spin_processing PRIVATE m)
add_test(NAME test_spin_processing COMMAND test_spin_processing)

add_executable(test_spin_processing_trig
    test_spin_processing_trig.c
)
target_include_directories(test_spin_processing_trig PRIVATE
    ../components/ops_algorithms/include
    ../components/ops_protocol/include
    ${CMAKE_CURRENT_SOURCE_DIR}
)
target_compile_options(test_spin_processing_trig PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_spin_processing_trig PRIVATE m)
add_test(NAME test_spin_processing_trig COMMAND test_spin_processing_trig)

add_executable(test_spin_processing_golden
    test_spin_processing_golden.c
    ../components/ops_algorithms/spin_processing.c
)
target_include_directories(test_spin_processing_golden PRIVATE
    ../components/ops_algorithms/include
    ../components/ops_protocol/include
    ${CMAKE_CURRENT_SOURCE_DIR}
)
target_compile_options(test_spin_processing_golden PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_spin_processing_golden PRIVATE m)
add_test(NAME test_spin_processing_golden COMMAND test_spin_processing_golden)

# Compile and execute the ESP_PLATFORM pointer-backed workspace branch against
# the same accepted T8 golden fixture.  This is a host parity harness only;
# it does not claim ESP32 hardware execution.
add_executable(test_spin_processing_target
    test_spin_processing_golden.c
    ../components/ops_algorithms/spin_processing.c
)
target_include_directories(test_spin_processing_target PRIVATE
    ../components/ops_algorithms/include
    ../components/ops_protocol/include
    ${CMAKE_CURRENT_SOURCE_DIR}
)
target_compile_definitions(test_spin_processing_target PRIVATE ESP_PLATFORM=1)
target_compile_options(test_spin_processing_target PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_spin_processing_target PRIVATE m)
add_test(NAME test_spin_processing_target COMMAND test_spin_processing_target)

add_executable(test_spin_processing_null
    test_spin_processing_null.c
    ../components/ops_algorithms/spin_processing.c
)
target_include_directories(test_spin_processing_null PRIVATE
    ../components/ops_algorithms/include
    ../components/ops_protocol/include
)
target_compile_definitions(test_spin_processing_null PRIVATE ESP_PLATFORM=1)
target_compile_options(test_spin_processing_null PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_spin_processing_null PRIVATE m)
add_test(NAME test_spin_processing_null COMMAND test_spin_processing_null)

if(CMAKE_C_COMPILER_ID MATCHES "GNU|Clang|AppleClang")
    add_executable(test_stream_parser_asan
        test_stream_parser.c
        ../components/ops_protocol/ops_stream_parser.c
    )
    target_include_directories(test_stream_parser_asan PRIVATE
        ../components/ops_protocol/include
    )
    target_compile_options(test_stream_parser_asan PRIVATE
        -Wall -Wextra -Werror -pedantic -fsanitize=address -fno-omit-frame-pointer
    )
    target_link_options(test_stream_parser_asan PRIVATE -fsanitize=address)
    target_link_libraries(test_stream_parser_asan PRIVATE m)
    if(OPS_PRIVATE_FIXTURES_DIR)
        target_compile_definitions(test_stream_parser_asan PRIVATE
            "OPS_STREAM_FIXTURE_DIR=\"${OPS_PRIVATE_FIXTURES_DIR}\"")
    endif()
    add_test(NAME test_stream_parser_asan COMMAND test_stream_parser_asan)

    add_executable(test_stream_parser_ubsan
        test_stream_parser.c
        ../components/ops_protocol/ops_stream_parser.c
    )
    target_include_directories(test_stream_parser_ubsan PRIVATE
        ../components/ops_protocol/include
    )
    target_compile_options(test_stream_parser_ubsan PRIVATE
        -Wall -Wextra -Werror -pedantic -fsanitize=undefined -fno-omit-frame-pointer
    )
    target_link_options(test_stream_parser_ubsan PRIVATE -fsanitize=undefined)
    target_link_libraries(test_stream_parser_ubsan PRIVATE m)
    if(OPS_PRIVATE_FIXTURES_DIR)
        target_compile_definitions(test_stream_parser_ubsan PRIVATE
            "OPS_STREAM_FIXTURE_DIR=\"${OPS_PRIVATE_FIXTURES_DIR}\"")
    endif()
    add_test(NAME test_stream_parser_ubsan COMMAND test_stream_parser_ubsan)
    set_tests_properties(test_stream_parser_asan test_stream_parser_ubsan PROPERTIES
        WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/.."
    )
    if(APPLE)
        # AppleClang links the target, but this host's ASan runtime aborts
        # during initialization before main; keep the target for CI/Linux.
        set_tests_properties(test_stream_parser_asan PROPERTIES DISABLED TRUE)
    endif()
endif()

set_tests_properties(test_launch_uart test_target_gpio_contract test_resource_budget test_launch_config test_runtime_coordinator test_runtime_app_flow test_app_runtime_supervisor test_runtime_actions test_startup_diagnostic test_radar_controller test_radar_controller_transport test_radar_controller_bench test_radar_bench_sequence test_shot_result_protocol test_ble_codec test_launch_ble test_launch_ble_esp test_ota_policy test_ota_adapter test_radar_sequence test_stream_parser test_stream_parser_chunks test_algorithm_trace test_processing_cooperation
    test_shot_processing test_shot_processing_golden
    test_shot_processing_target test_shot_processing_perf test_spin_processing test_spin_processing_trig test_spin_processing_golden
    test_spin_processing_target PROPERTIES
    WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/.."
)
if(OPS_PRIVATE_FIXTURES_DIR)
    set_tests_properties(test_stream_parser_provenance PROPERTIES
        WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/..")
endif()

add_executable(test_ops_raw_capture test_ops_raw_capture.c ../main/ops_raw_capture.c)
target_include_directories(test_ops_raw_capture PRIVATE ../main ../components/ops_protocol/include ../components/ops_algorithms/include)
target_compile_options(test_ops_raw_capture PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_ops_raw_capture PRIVATE m)
add_test(NAME test_ops_raw_capture COMMAND test_ops_raw_capture)
add_executable(test_ops_raw_protocol test_ops_raw_protocol.c ../components/ops_protocol/ops_ble_codec.c)
target_include_directories(test_ops_raw_protocol PRIVATE ../components/ops_protocol/include)
target_compile_options(test_ops_raw_protocol PRIVATE -Wall -Wextra -Werror -pedantic)
target_link_libraries(test_ops_raw_protocol PRIVATE m)
add_test(NAME test_ops_raw_protocol COMMAND test_ops_raw_protocol)
add_executable(test_ops_raw_service test_ops_raw_service.c ../main/ops_raw_capture.c ../main/ops_raw_service.c ../components/ops_protocol/ops_ble_codec.c)
target_include_directories(test_ops_raw_service PRIVATE ../main ../components/ops_protocol/include)
target_compile_options(test_ops_raw_service PRIVATE -Wall -Wextra -Werror -pedantic)
add_test(NAME test_ops_raw_service COMMAND test_ops_raw_service)
