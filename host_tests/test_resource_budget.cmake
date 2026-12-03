# SPDX-License-Identifier: AGPL-3.0-or-later

set(PROJECT_ROOT "${CMAKE_CURRENT_LIST_DIR}/..")
file(READ "${PROJECT_ROOT}/components/ops_protocol/include/ops_transport.h" TRANSPORT_HEADER)
file(READ "${PROJECT_ROOT}/components/ops_transport_esp/include/launch_uart.h" LAUNCH_UART_HEADER)
file(READ "${PROJECT_ROOT}/sdkconfig.defaults" SDKCONFIG_DEFAULTS)
file(READ "${PROJECT_ROOT}/main/app_main.c" APP_MAIN)
file(READ "${PROJECT_ROOT}/main/ops_memory_budget.h" MEMORY_BUDGET_HEADER)

set(FAILURES)
if(NOT TRANSPORT_HEADER MATCHES "#define[ \t]+OPS_UART_RX_RING_SIZE[ \t]+8192u")
    list(APPEND FAILURES "OPS_UART_RX_RING_SIZE must be exactly 8192 bytes")
endif()
file(STRINGS "${PROJECT_ROOT}/sdkconfig.defaults" MAIN_STACK_LINES
     REGEX "^CONFIG_ESP_MAIN_TASK_STACK_SIZE=")
if(NOT MAIN_STACK_LINES STREQUAL "CONFIG_ESP_MAIN_TASK_STACK_SIZE=6144")
    list(APPEND FAILURES
         "sdkconfig.defaults must contain exactly CONFIG_ESP_MAIN_TASK_STACK_SIZE=6144")
endif()
file(STRINGS "${PROJECT_ROOT}/main/ops_memory_budget.h" MAIN_STACK_MIN_LINES
     REGEX "^#define[ \t]+OPS_MAIN_TASK_STACK_MIN_BYTES[ \t]+")
if(NOT MAIN_STACK_MIN_LINES STREQUAL "#define OPS_MAIN_TASK_STACK_MIN_BYTES 6144u")
    list(APPEND FAILURES
         "ops_memory_budget.h must contain exactly OPS_MAIN_TASK_STACK_MIN_BYTES 6144u")
endif()
if(NOT MEMORY_BUDGET_HEADER MATCHES
   "#define[ \t]+OPS_UART_DRAIN_TASK_STACK_BYTES[ \t]+4096u")
    list(APPEND FAILURES
         "ops_memory_budget.h must preserve the 4,096-byte UART drain stack")
endif()
if(NOT MEMORY_BUDGET_HEADER MATCHES
   "#define[ \t]+OPS_UART_DRAIN_TASK_STACK_MIN_BYTES[ \t]+4096u")
    list(APPEND FAILURES
         "ops_memory_budget.h must reject a UART stack below 4,096 bytes")
endif()
if(NOT MEMORY_BUDGET_HEADER MATCHES
   "#define[ \t]+OPS_UART_RX_RING_MIN_BYTES[ \t]+8192u")
    list(APPEND FAILURES
         "ops_memory_budget.h must preserve the 8,192-byte UART ring minimum")
endif()
if(APP_MAIN MATCHES "stack_hw_words|high_water_words")
    list(APPEND FAILURES "stack high-water telemetry must use byte-labelled names")
endif()
if(NOT APP_MAIN MATCHES "stack_hw_bytes|high_water_bytes")
    list(APPEND FAILURES "stack high-water telemetry must report bytes explicitly")
endif()

function(extract_function SOURCE START_MARKER END_MARKER OUTPUT_VARIABLE)
    string(FIND "${SOURCE}" "${START_MARKER}" START_INDEX)
    if(START_INDEX LESS 0)
        set(${OUTPUT_VARIABLE} "" PARENT_SCOPE)
        return()
    endif()
    string(LENGTH "${SOURCE}" SOURCE_LENGTH)
    if("${END_MARKER}" STREQUAL "")
        math(EXPR END_INDEX "${SOURCE_LENGTH}")
    else()
        string(FIND "${SOURCE}" "${END_MARKER}" END_INDEX)
        if(END_INDEX LESS 0 OR END_INDEX LESS START_INDEX)
            set(${OUTPUT_VARIABLE} "" PARENT_SCOPE)
            return()
        endif()
    endif()
    math(EXPR FUNCTION_LENGTH "${END_INDEX} - ${START_INDEX}")
    string(SUBSTRING "${SOURCE}" "${START_INDEX}" "${FUNCTION_LENGTH}" FUNCTION_TEXT)
    set(${OUTPUT_VARIABLE} "${FUNCTION_TEXT}" PARENT_SCOPE)
endfunction()

extract_function("${APP_MAIN}"
                 "static void startup_runtime_quarantine(void) {"
                 "static void main_runtime_loop(void) {"
                 QUARANTINE_FUNCTION)
extract_function("${APP_MAIN}"
                 "static void main_runtime_loop(void) {"
                 "static void app_main_supervisor_loop(void) {"
                 MAIN_RUNTIME_FUNCTION)
extract_function("${APP_MAIN}" "void app_main(void) {" "" APP_MAIN_FUNCTION)

if(NOT LAUNCH_UART_HEADER MATCHES "LAUNCH_UART_STARTUP_SUPERVISION_BOUND_MS")
    list(APPEND FAILURES
         "launch UART startup supervision must expose the derived 20,000-ms bound")
endif()
# The protocol's compact `ops_controller_failure_record` helper is part of
# app_main's status encoder and must not be confused with a retained FreeRTOS
# controller task. Match task-specific names only.
if(APP_MAIN MATCHES "ops_controller_task|controller_task|5120u")
    list(APPEND FAILURES
         "main must not allocate or retain a separate controller task")
endif()
if(NOT APP_MAIN MATCHES "vTaskPrioritySet\\(main_task_handle,[ \t]*10u\\)")
    list(APPEND FAILURES
         "main must raise its existing runtime owner to priority 10")
endif()
if(NOT APP_MAIN MATCHES "xTaskCreate\\(uart_drain_task")
    list(APPEND FAILURES
         "main must retain the UART drain task allocation")
endif()
if(NOT APP_MAIN MATCHES "OPS_UART_DRAIN_TASK_STACK_BYTES")
    list(APPEND FAILURES
         "UART drain task must retain its 4,096-byte stack")
endif()
if(NOT APP_MAIN MATCHES "controller,[ \t]*12u")
    list(APPEND FAILURES
         "UART drain task must retain priority 12")
endif()
if(NOT APP_MAIN MATCHES "main_runtime_loop")
    list(APPEND FAILURES
         "main must contain the unified runtime loop")
endif()
if(MAIN_RUNTIME_FUNCTION STREQUAL "")
    list(APPEND FAILURES "main runtime loop function could not be extracted")
endif()
if(QUARANTINE_FUNCTION STREQUAL "")
    list(APPEND FAILURES "startup quarantine function could not be extracted")
endif()
if(QUARANTINE_FUNCTION MATCHES
   "radar_controller_|ops_app_runtime_|consume_ble_request|ota_|report_runtime_fatal|publish_status|main_runtime_loop")
    list(APPEND FAILURES
         "startup quarantine must not touch controller/runtime/supervisor/OTA state")
endif()
if(NOT QUARANTINE_FUNCTION MATCHES "launch_ble_indication_pump")
    list(APPEND FAILURES
         "startup quarantine must retain the already-owned BLE indication pump")
endif()
if(NOT QUARANTINE_FUNCTION MATCHES
   "atomic_store_explicit\\(&radar_runtime_active,[ \\t]*false")
    list(APPEND FAILURES
         "startup quarantine must keep the runtime inactive")
endif()
if(NOT QUARANTINE_FUNCTION MATCHES
   "atomic_store_explicit\\(&uart_stop_requested,[ \\t]*true")
    list(APPEND FAILURES
         "startup quarantine must keep the UART stop asserted")
endif()
if(NOT QUARANTINE_FUNCTION MATCHES "atomic_load_explicit\\(&uart_task_exited")
    list(APPEND FAILURES
         "startup quarantine must observe only the atomic UART exit state")
endif()
if(NOT QUARANTINE_FUNCTION MATCHES "vTaskDelay\\(pdMS_TO_TICKS\\(10\\)\\)")
    list(APPEND FAILURES
         "startup quarantine must retain its ten-millisecond wait")
endif()
if(NOT MAIN_RUNTIME_FUNCTION MATCHES "ops_app_runtime_supervisor_pump")
    list(APPEND FAILURES
         "unified main runtime must pump the fatal app supervisor")
endif()
foreach(RUNTIME_OPERATION
        "launch_ble_indication_pump"
        "ops_app_runtime_poll"
        "consume_ble_request"
        "OTA_POLICY_HEALTH_WATCHDOG_HEALTHY"
        "ops_raw_process_owned"
        "radar_controller_rearm"
        "vTaskDelay")
    if(NOT MAIN_RUNTIME_FUNCTION MATCHES "${RUNTIME_OPERATION}")
        list(APPEND FAILURES
             "unified main runtime is missing ${RUNTIME_OPERATION}")
    endif()
endforeach()
if(NOT APP_MAIN MATCHES "raw_process_capture_owned[^}]*radar_controller_process_capture")
    list(APPEND FAILURES "guarded processing must call radar_controller_process_capture")
endif()
if(NOT MAIN_RUNTIME_FUNCTION MATCHES "ops_raw_process_owned\\(raw_pause_owner, raw_process_capture_owned")
    list(APPEND FAILURES "processing must acquire UART ownership before invoking the controller")
endif()
if(NOT MAIN_RUNTIME_FUNCTION MATCHES "vTaskDelay\\(pdMS_TO_TICKS\\(10\\)\\)")
    list(APPEND FAILURES
         "unified main runtime must preserve the ten-millisecond cadence")
endif()
if(NOT APP_MAIN MATCHES "main_task_handle = xTaskGetCurrentTaskHandle")
    list(APPEND FAILURES
         "main task handle must remain the runtime owner identity")
endif()
if(NOT APP_MAIN MATCHES "xTaskNotifyGive\\(main_task_handle\\)")
    list(APPEND FAILURES
         "BLE callbacks must notify the unified main runtime owner")
endif()
if(NOT APP_MAIN MATCHES
   "pdMS_TO_TICKS\\(LAUNCH_UART_STARTUP_SUPERVISION_BOUND_MS\\)")
    list(APPEND FAILURES
         "startup wait must use the derived supervision bound")
endif()
if(NOT APP_MAIN MATCHES "pdMS_TO_TICKS\\(5000\\)")
    list(APPEND FAILURES
         "stop/join must retain its five-second bound")
endif()
if(NOT APP_MAIN_FUNCTION MATCHES "OPS_STARTUP_OWNERSHIP_FAILED_PENDING")
    list(APPEND FAILURES
         "app_main must represent a pending UART ownership outcome")
endif()
string(FIND "${APP_MAIN_FUNCTION}" "startup_runtime_quarantine();" QUARANTINE_CALL)
string(FIND "${APP_MAIN_FUNCTION}" "publish_status((uint64_t)esp_timer_get_time());" PUBLISH_STATUS_CALL)
string(FIND "${APP_MAIN_FUNCTION}" "main_runtime_loop();" MAIN_RUNTIME_CALL)
if(QUARANTINE_CALL LESS 0 OR PUBLISH_STATUS_CALL LESS 0 OR
   QUARANTINE_CALL GREATER PUBLISH_STATUS_CALL OR
   MAIN_RUNTIME_CALL LESS 0 OR QUARANTINE_CALL GREATER MAIN_RUNTIME_CALL)
    list(APPEND FAILURES
         "app_main must quarantine pending startup before status/runtime ownership")
endif()
string(FIND "${APP_MAIN}" "publish_status((uint64_t)esp_timer_get_time());\n        log_runtime_memory(\"main-post-status\");" POST_STATUS_SAMPLE)
if(POST_STATUS_SAMPLE LESS 0)
    list(APPEND FAILURES
         "main must sample memory once after normal-path publish_status returns")
endif()

find_program(HOST_CC NAMES cc clang)
if(NOT HOST_CC)
    list(APPEND FAILURES "a host C compiler is required for the stack guard probe")
else()
    set(PROBE_DIR "${PROJECT_ROOT}/build/three-gap-host/resource-budget-probe")
    file(MAKE_DIRECTORY "${PROBE_DIR}")
    file(WRITE "${PROBE_DIR}/stack_guard_probe.c"
         "#include \"ops_memory_budget.h\"\nint main(void) { return 0; }\n")
    execute_process(
        COMMAND "${HOST_CC}" -std=c11 -Wall -Wextra -Werror -pedantic
                "-I${PROJECT_ROOT}/main"
                -DCONFIG_ESP_MAIN_TASK_STACK_SIZE=6144
                -c "${PROBE_DIR}/stack_guard_probe.c"
                -o "${PROBE_DIR}/stack_guard_6144.o"
        RESULT_VARIABLE STACK_GUARD_PASS_RESULT
        OUTPUT_VARIABLE STACK_GUARD_PASS_OUTPUT
        ERROR_VARIABLE STACK_GUARD_PASS_ERROR)
    if(NOT STACK_GUARD_PASS_RESULT EQUAL 0)
        list(APPEND FAILURES "stack guard probe must compile at 6144 bytes")
    endif()

    execute_process(
        COMMAND "${HOST_CC}" -std=c11 -Wall -Wextra -Werror -pedantic
                "-I${PROJECT_ROOT}/main"
                -DCONFIG_ESP_MAIN_TASK_STACK_SIZE=3584
                -c "${PROBE_DIR}/stack_guard_probe.c"
                -o "${PROBE_DIR}/stack_guard_3584.o"
        RESULT_VARIABLE STACK_GUARD_FAIL_RESULT
        OUTPUT_VARIABLE STACK_GUARD_FAIL_OUTPUT
        ERROR_VARIABLE STACK_GUARD_FAIL_ERROR)
    if(STACK_GUARD_FAIL_RESULT EQUAL 0 OR
       NOT STACK_GUARD_FAIL_ERROR MATCHES "CONFIG_ESP_MAIN_TASK_STACK_SIZE")
        list(APPEND FAILURES
             "stack guard probe must reject a generated 3584-byte main stack")
    endif()

    file(WRITE "${PROBE_DIR}/uart_stack_guard_probe.c"
         "#include \"ops_memory_budget.h\"\nint main(void) { return 0; }\n")
    execute_process(
        COMMAND "${HOST_CC}" -std=c11 -Wall -Wextra -Werror -pedantic
                "-I${PROJECT_ROOT}/main"
                -DCONFIG_ESP_MAIN_TASK_STACK_SIZE=6144
                -DOPS_UART_DRAIN_TASK_STACK_BYTES=4096
                -c "${PROBE_DIR}/uart_stack_guard_probe.c"
                -o "${PROBE_DIR}/uart_stack_guard_4096.o"
        RESULT_VARIABLE UART_STACK_GUARD_PASS_RESULT
        OUTPUT_VARIABLE UART_STACK_GUARD_PASS_OUTPUT
        ERROR_VARIABLE UART_STACK_GUARD_PASS_ERROR)
    if(NOT UART_STACK_GUARD_PASS_RESULT EQUAL 0)
        list(APPEND FAILURES "UART stack guard probe must compile at 4096 bytes")
    endif()

    execute_process(
        COMMAND "${HOST_CC}" -std=c11 -Wall -Wextra -Werror -pedantic
                "-I${PROJECT_ROOT}/main"
                -DCONFIG_ESP_MAIN_TASK_STACK_SIZE=6144
                -DOPS_UART_DRAIN_TASK_STACK_BYTES=3584
                -c "${PROBE_DIR}/uart_stack_guard_probe.c"
                -o "${PROBE_DIR}/uart_stack_guard_3584.o"
        RESULT_VARIABLE UART_STACK_GUARD_FAIL_RESULT
        OUTPUT_VARIABLE UART_STACK_GUARD_FAIL_OUTPUT
        ERROR_VARIABLE UART_STACK_GUARD_FAIL_ERROR)
    if(UART_STACK_GUARD_FAIL_RESULT EQUAL 0 OR
       NOT UART_STACK_GUARD_FAIL_ERROR MATCHES "UART drain task stack")
        list(APPEND FAILURES
             "UART stack guard probe must reject a generated 3584-byte stack")
    endif()
endif()

if(FAILURES)
    string(JOIN "\n" FAILURE_TEXT ${FAILURES})
    message(FATAL_ERROR "resource sizing contract RED:\n${FAILURE_TEXT}")
endif()

message(STATUS "resource sizing contract GREEN")
