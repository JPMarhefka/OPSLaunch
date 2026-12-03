# SPDX-License-Identifier: AGPL-3.0-or-later

set(PROJECT_ROOT "${CMAKE_CURRENT_LIST_DIR}/..")
find_program(HOST_CC NAMES cc clang)
if(NOT HOST_CC)
    message(FATAL_ERROR "snapshot stack budget RED: no host C compiler")
endif()

set(PROBE_DIR "${CMAKE_CURRENT_BINARY_DIR}/snapshot-stack-probe")
file(MAKE_DIRECTORY "${PROBE_DIR}")
execute_process(
    COMMAND "${HOST_CC}" -std=c11 -Wall -Wextra -Werror -pedantic
            "-I${PROJECT_ROOT}/main"
            "-I${PROJECT_ROOT}/components/ops_protocol/include"
            "-I${PROJECT_ROOT}/components/ops_algorithms/include"
            -fstack-usage -c "${PROJECT_ROOT}/main/radar_controller.c"
            -o "${PROBE_DIR}/radar_controller.o"
    RESULT_VARIABLE COMPILE_RESULT
    OUTPUT_VARIABLE COMPILE_OUTPUT
    ERROR_VARIABLE COMPILE_ERROR)
if(NOT COMPILE_RESULT EQUAL 0)
    message(FATAL_ERROR "snapshot stack budget RED: compile failed\n${COMPILE_OUTPUT}\n${COMPILE_ERROR}")
endif()

file(READ "${PROBE_DIR}/radar_controller.su" STACK_USAGE)
string(REGEX MATCH "publish_snapshot[ \t]+([0-9]+)" PUBLISH_MATCH "${STACK_USAGE}")
if(NOT PUBLISH_MATCH)
    message(FATAL_ERROR "snapshot stack budget RED: publish_snapshot frame missing")
endif()
set(PUBLISH_BYTES "${CMAKE_MATCH_1}")
if(PUBLISH_BYTES GREATER 512)
    message(FATAL_ERROR
            "snapshot stack budget RED: publish_snapshot uses ${PUBLISH_BYTES} bytes (max 512)")
endif()
message(STATUS "snapshot stack budget GREEN: publish_snapshot=${PUBLISH_BYTES} bytes")

set(TARGET_PROBE_DIR "${CMAKE_CURRENT_BINARY_DIR}/snapshot-stack-probe-target")
file(MAKE_DIRECTORY "${TARGET_PROBE_DIR}")
execute_process(
    COMMAND "${HOST_CC}" -std=c11 -Wall -Wextra -Werror -pedantic
            -DESP_PLATFORM=1
            "-I${PROJECT_ROOT}/main"
            "-I${PROJECT_ROOT}/components/ops_protocol/include"
            "-I${PROJECT_ROOT}/components/ops_algorithms/include"
            -fstack-usage -c "${PROJECT_ROOT}/main/radar_controller.c"
            -o "${TARGET_PROBE_DIR}/radar_controller.o"
    RESULT_VARIABLE TARGET_COMPILE_RESULT
    OUTPUT_VARIABLE TARGET_COMPILE_OUTPUT
    ERROR_VARIABLE TARGET_COMPILE_ERROR)
if(NOT TARGET_COMPILE_RESULT EQUAL 0)
    message(FATAL_ERROR "target stack budget RED: compile failed\n${TARGET_COMPILE_OUTPUT}\n${TARGET_COMPILE_ERROR}")
endif()

file(READ "${TARGET_PROBE_DIR}/radar_controller.su" TARGET_STACK_USAGE)
string(REGEX MATCH "radar_controller_process_capture[ \t]+([0-9]+)" PROCESS_MATCH
       "${TARGET_STACK_USAGE}")
if(NOT PROCESS_MATCH)
    message(FATAL_ERROR "target stack budget RED: process_capture frame missing")
endif()
set(PROCESS_BYTES "${CMAKE_MATCH_1}")
if(PROCESS_BYTES GREATER 336)
    message(FATAL_ERROR
            "target stack budget RED: host radar_controller_process_capture uses ${PROCESS_BYTES} bytes (max 336)")
endif()
message(STATUS "target stack budget GREEN: host process_capture=${PROCESS_BYTES} bytes (max 336)")

if(OPS_TARGET_BUILD_DIR)
    if(NOT OPS_TARGET_OBJDUMP OR NOT EXISTS "${OPS_TARGET_OBJDUMP}")
        message(FATAL_ERROR "target stack budget RED: Xtensa objdump is required")
    endif()
    set(TARGET_ELF "${OPS_TARGET_BUILD_DIR}/opslaunch.elf")
    if(NOT EXISTS "${TARGET_ELF}")
        message(FATAL_ERROR "target stack budget RED: ELF missing: ${TARGET_ELF}")
    endif()
    execute_process(
        COMMAND "${OPS_TARGET_OBJDUMP}" -d "${TARGET_ELF}"
        RESULT_VARIABLE ELF_OBJDUMP_RESULT
        OUTPUT_VARIABLE ELF_DISASSEMBLY
        ERROR_VARIABLE ELF_OBJDUMP_ERROR)
    if(NOT ELF_OBJDUMP_RESULT EQUAL 0)
        message(FATAL_ERROR "target stack budget RED: ELF disassembly failed\n${ELF_OBJDUMP_ERROR}")
    endif()

    foreach(FUNCTION_NAME IN ITEMS radar_controller_process_capture app_main log_capture_snapshot uart_drain_task launch_uart_drain_available_locked)
        if(FUNCTION_NAME STREQUAL "radar_controller_process_capture")
            set(FUNCTION_LIMIT 128)
        elseif(FUNCTION_NAME STREQUAL "app_main")
            set(FUNCTION_LIMIT 240)
        elseif(FUNCTION_NAME STREQUAL "log_capture_snapshot")
            set(FUNCTION_LIMIT 320)
        elseif(FUNCTION_NAME STREQUAL "launch_uart_drain_available_locked")
            # The normal catch-up reader owns only one fixed 128-byte scratch
            # buffer.  Keep a separate explicit target gate so a future
            # parser or adapter change cannot grow the UART task frame
            # silently through this helper.
            set(FUNCTION_LIMIT 256)
        else()
            set(FUNCTION_LIMIT 128)
        endif()

        # Keep parsing local to the symbol.  CMake's list conversion of a
        # disassembly containing newlines is version dependent, while the
        # entry instruction is always in the first few hundred bytes after
        # the symbol label.  Xtensa objdump emits the frame as either a
        # decimal or hexadecimal literal depending on toolchain version.
        string(FIND "${ELF_DISASSEMBLY}" "<${FUNCTION_NAME}>:" FUNCTION_OFFSET)
        if(FUNCTION_OFFSET LESS 0)
            message(FATAL_ERROR "target stack budget RED: ${FUNCTION_NAME} symbol missing")
        endif()
        string(SUBSTRING "${ELF_DISASSEMBLY}" "${FUNCTION_OFFSET}" 512 FUNCTION_TEXT)
        string(REGEX MATCH "entry[ \t]+a1,[ \t]+(0[xX][0-9a-fA-F]+|[0-9]+)" ENTRY_MATCH
               "${FUNCTION_TEXT}")
        if(NOT ENTRY_MATCH)
            message(FATAL_ERROR "target stack budget RED: ${FUNCTION_NAME} Xtensa entry missing")
        endif()
        string(REGEX REPLACE ".*entry[ \t]+a1,[ \t]+" "" FRAME_TOKEN "${ENTRY_MATCH}")
        if(FRAME_TOKEN MATCHES "^0[xX]")
            string(REGEX REPLACE "^0[xX]" "" FRAME_HEX "${FRAME_TOKEN}")
            math(EXPR TARGET_FRAME_BYTES "0x${FRAME_HEX}")
        else()
            set(TARGET_FRAME_BYTES "${FRAME_TOKEN}")
        endif()
        if(TARGET_FRAME_BYTES GREATER FUNCTION_LIMIT)
            message(FATAL_ERROR
                    "target stack budget RED: Xtensa ${FUNCTION_NAME} uses ${TARGET_FRAME_BYTES} bytes (max ${FUNCTION_LIMIT})")
        endif()
        message(STATUS
                "target stack budget GREEN: Xtensa ${FUNCTION_NAME}=${TARGET_FRAME_BYTES} bytes (max ${FUNCTION_LIMIT})")
    endforeach()
endif()
