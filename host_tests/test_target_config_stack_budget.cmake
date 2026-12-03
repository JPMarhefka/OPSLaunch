# SPDX-License-Identifier: AGPL-3.0-or-later

# Verify the actual Xtensa app_main object produced by an ESP-IDF build.  This
# is intentionally separate from the portable host probe: stack frames are
# ABI/compiler dependent and must be measured in the target object.
if(NOT OPS_TARGET_BUILD_DIR)
    message(FATAL_ERROR "target config stack budget RED: OPS_TARGET_BUILD_DIR is required")
endif()

set(TARGET_APP_OBJ
    "${OPS_TARGET_BUILD_DIR}/esp-idf/main/CMakeFiles/__idf_main.dir/app_main.c.obj")
if(NOT EXISTS "${TARGET_APP_OBJ}")
    message(FATAL_ERROR
            "target config stack budget RED: app_main object missing: ${TARGET_APP_OBJ}")
endif()

# Treat the generated target configuration as a release invariant. The
# project defaults request WARNING, but a stale sdkconfig can otherwise select
# NimBLE INFO logging and add per-event traffic to raw-transfer timing.
set(TARGET_SDKCONFIG_HEADER
    "${OPS_TARGET_BUILD_DIR}/config/sdkconfig.h")
if(NOT EXISTS "${TARGET_SDKCONFIG_HEADER}")
    message(FATAL_ERROR
            "target config stack budget RED: generated sdkconfig header missing: "
            "${TARGET_SDKCONFIG_HEADER}")
endif()
file(READ "${TARGET_SDKCONFIG_HEADER}" TARGET_SDKCONFIG_TEXT)
if(NOT TARGET_SDKCONFIG_TEXT MATCHES "#define CONFIG_BT_NIMBLE_LOG_LEVEL_WARNING 1")
    message(FATAL_ERROR
            "target config stack budget RED: NimBLE WARNING logging is not enabled")
endif()
if(NOT TARGET_SDKCONFIG_TEXT MATCHES "#define CONFIG_BT_NIMBLE_LOG_LEVEL 2")
    message(FATAL_ERROR
            "target config stack budget RED: NimBLE log level is not WARNING/2")
endif()
if(TARGET_SDKCONFIG_TEXT MATCHES "#define CONFIG_BT_NIMBLE_LOG_LEVEL_INFO")
    message(FATAL_ERROR
            "target config stack budget RED: NimBLE INFO logging must remain disabled")
endif()
message(STATUS "target config logging GREEN: NimBLE WARNING (level 2)")

if(NOT OPS_TARGET_OBJDUMP)
    find_program(OPS_TARGET_OBJDUMP
        NAMES xtensa-esp32-elf-objdump xtensa-esp-elf-objdump)
endif()
if(NOT OPS_TARGET_OBJDUMP OR NOT EXISTS "${OPS_TARGET_OBJDUMP}")
    message(FATAL_ERROR "target config stack budget RED: Xtensa objdump is required")
endif()

foreach(FUNCTION_NAME IN ITEMS app_runtime_apply_config app_runtime_read_config)
    execute_process(
        COMMAND "${OPS_TARGET_OBJDUMP}" -d -j ".text.${FUNCTION_NAME}" "${TARGET_APP_OBJ}"
        RESULT_VARIABLE FUNCTION_OBJDUMP_RESULT
        OUTPUT_VARIABLE FUNCTION_DISASSEMBLY
        ERROR_VARIABLE FUNCTION_OBJDUMP_ERROR)
    if(NOT FUNCTION_OBJDUMP_RESULT EQUAL 0)
        message(FATAL_ERROR
                "target config stack budget RED: ${FUNCTION_NAME} disassembly failed\n"
                "${FUNCTION_OBJDUMP_ERROR}")
    endif()
    string(REPLACE "\n" ";" FUNCTION_DISASSEMBLY_LINES "${FUNCTION_DISASSEMBLY}")
    set(ENTRY_LINE "")
    foreach(FUNCTION_DISASSEMBLY_LINE IN LISTS FUNCTION_DISASSEMBLY_LINES)
        if(FUNCTION_DISASSEMBLY_LINE MATCHES "entry")
            set(ENTRY_LINE "${FUNCTION_DISASSEMBLY_LINE}")
            break()
        endif()
    endforeach()
    if(NOT ENTRY_LINE)
        message(FATAL_ERROR
                "target config stack budget RED: ${FUNCTION_NAME} frame missing")
    endif()
    string(FIND "${ENTRY_LINE}" "," ENTRY_COMMA_OFFSET)
    if(ENTRY_COMMA_OFFSET LESS 0)
        message(FATAL_ERROR
                "target config stack budget RED: ${FUNCTION_NAME} malformed entry "
                "${ENTRY_LINE}")
    endif()
    math(EXPR FRAME_TOKEN_OFFSET "${ENTRY_COMMA_OFFSET} + 1")
    string(SUBSTRING "${ENTRY_LINE}" "${FRAME_TOKEN_OFFSET}" -1 FRAME_TOKEN)
    string(STRIP "${FRAME_TOKEN}" FRAME_TOKEN)
    if(FRAME_TOKEN MATCHES "^0[xX][0-9a-fA-F]+$")
        math(EXPR FRAME_BYTES "${FRAME_TOKEN}")
    elseif(FRAME_TOKEN MATCHES "^[0-9]+$")
        math(EXPR FRAME_BYTES "${FRAME_TOKEN}")
    else()
        message(FATAL_ERROR
                "target config stack budget RED: ${FUNCTION_NAME} malformed frame token "
                "${FRAME_TOKEN}")
    endif()
    if(FRAME_BYTES GREATER 256)
        message(FATAL_ERROR
                "target config stack budget RED: ${FUNCTION_NAME} uses ${FRAME_BYTES} bytes (max 256)")
    endif()
    message(STATUS
            "target config stack budget GREEN: ${FUNCTION_NAME}=${FRAME_BYTES} bytes (max 256)")
endforeach()
