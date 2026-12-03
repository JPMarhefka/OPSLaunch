set(APP_MAIN "${CMAKE_CURRENT_LIST_DIR}/../main/app_main.c")
file(READ "${APP_MAIN}" APP_MAIN_TEXT)

if(APP_MAIN_TEXT MATCHES "OPS_UART_RESET_GPIO")
    message(FATAL_ERROR "target app must not pass the retired GPIO23 reset macro")
endif()

# Extract the actual call, split its comma-delimited arguments, and inspect
# positional argument three (the reset GPIO), not merely any token in the call.
string(REGEX MATCH "launch_uart_esp_configure\\([^;]*\\)"
       RESET_CONFIG_CALL "${APP_MAIN_TEXT}")
if(NOT RESET_CONFIG_CALL)
    message(FATAL_ERROR "target app must call launch_uart_esp_configure")
endif()
string(REGEX REPLACE "^.*launch_uart_esp_configure\\(" ""
       CONFIG_ARGS "${RESET_CONFIG_CALL}")
string(REGEX REPLACE "\\)[ \\t\\r\\n]*$" "" CONFIG_ARGS "${CONFIG_ARGS}")
string(REGEX REPLACE "[ \\t\\r\\n]+" " " CONFIG_ARGS "${CONFIG_ARGS}")
string(REPLACE "," ";" CONFIG_ARG_LIST "${CONFIG_ARGS}")
list(LENGTH CONFIG_ARG_LIST CONFIG_ARG_COUNT)
if(CONFIG_ARG_COUNT LESS 5)
    message(FATAL_ERROR "UART configuration call does not expose five arguments")
endif()
list(GET CONFIG_ARG_LIST 2 RESET_ARG)
string(STRIP "${RESET_ARG}" RESET_ARG)
if(NOT RESET_ARG STREQUAL "GPIO_NUM_NC")
    message(FATAL_ERROR "UART configuration third argument must be GPIO_NUM_NC, got '${RESET_ARG}'")
endif()

if(APP_MAIN_TEXT MATCHES "metrics\\.probe_attempts")
    message(FATAL_ERROR "recovery summary must use the current attempt probe count")
endif()

set(COUNTEREXAMPLE_ARGS
    "backend, OPS_UART_PORT_NUMBER, GPIO_NUM_23, GPIO_NUM_NC, queue")
string(REPLACE "," ";" COUNTEREXAMPLE_LIST "${COUNTEREXAMPLE_ARGS}")
list(GET COUNTEREXAMPLE_LIST 2 COUNTEREXAMPLE_RESET_ARG)
string(STRIP "${COUNTEREXAMPLE_RESET_ARG}" COUNTEREXAMPLE_RESET_ARG)
if(COUNTEREXAMPLE_RESET_ARG STREQUAL "GPIO_NUM_NC")
    message(FATAL_ERROR "contract counterexample would incorrectly accept GPIO23 reset")
endif()

set(TRANSPORT_DOCS "${CMAKE_CURRENT_LIST_DIR}/../docs/xmc-transport.md")
file(READ "${TRANSPORT_DOCS}" TRANSPORT_DOCS_TEXT)
if(TRANSPORT_DOCS_TEXT MATCHES "GPIO23" OR
   TRANSPORT_DOCS_TEXT MATCHES "65,536" OR
   TRANSPORT_DOCS_TEXT MATCHES "65,536-byte" OR
   TRANSPORT_DOCS_TEXT MATCHES "65536")
    message(FATAL_ERROR "transport documentation contains stale GPIO23 reset or 65,536-byte ring guidance")
endif()
