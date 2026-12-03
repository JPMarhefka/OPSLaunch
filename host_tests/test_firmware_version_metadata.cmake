# SPDX-License-Identifier: AGPL-3.0-or-later

if(NOT DEFINED OPS_TARGET_BUILD_DIR OR OPS_TARGET_BUILD_DIR STREQUAL "")
    message(FATAL_ERROR "OPS_TARGET_BUILD_DIR is required")
endif()
if(NOT DEFINED OPS_EXPECTED_FIRMWARE_VERSION OR OPS_EXPECTED_FIRMWARE_VERSION STREQUAL "")
    message(FATAL_ERROR "OPS_EXPECTED_FIRMWARE_VERSION is required")
endif()

set(PROJECT_DESCRIPTION "${OPS_TARGET_BUILD_DIR}/project_description.json")
if(NOT EXISTS "${PROJECT_DESCRIPTION}")
    message(FATAL_ERROR "Missing ESP-IDF project descriptor: ${PROJECT_DESCRIPTION}")
endif()
file(READ "${PROJECT_DESCRIPTION}" PROJECT_DESCRIPTION_TEXT)
string(REPLACE "." "\\." OPS_EXPECTED_FIRMWARE_VERSION_REGEX
    "${OPS_EXPECTED_FIRMWARE_VERSION}")
string(REGEX MATCH
    "\"project_version\"[ \t]*:[ \t]*\"${OPS_EXPECTED_FIRMWARE_VERSION_REGEX}\""
    PROJECT_VERSION_MATCH "${PROJECT_DESCRIPTION_TEXT}")
if(PROJECT_VERSION_MATCH STREQUAL "")
    message(FATAL_ERROR
        "ESP-IDF project descriptor does not report ${OPS_EXPECTED_FIRMWARE_VERSION}")
endif()
if(NOT DEFINED OPS_TARGET_OBJDUMP OR OPS_TARGET_OBJDUMP STREQUAL "")
    message(FATAL_ERROR "OPS_TARGET_OBJDUMP is required for app descriptor verification")
endif()
set(APP_ELF "${OPS_TARGET_BUILD_DIR}/opslaunch.elf")
if(NOT EXISTS "${APP_ELF}")
    message(FATAL_ERROR "Missing ESP-IDF app ELF: ${APP_ELF}")
endif()
execute_process(
    COMMAND "${OPS_TARGET_OBJDUMP}" -s -j .flash.appdesc "${APP_ELF}"
    RESULT_VARIABLE OBJDUMP_STATUS
    OUTPUT_VARIABLE APPDESC_DUMP
    ERROR_VARIABLE OBJDUMP_ERROR)
if(NOT OBJDUMP_STATUS EQUAL 0)
    message(FATAL_ERROR "Unable to inspect app descriptor: ${OBJDUMP_ERROR}")
endif()
string(FIND "${APPDESC_DUMP}" "${OPS_EXPECTED_FIRMWARE_VERSION}" APPDESC_VERSION_OFFSET)
if(APPDESC_VERSION_OFFSET LESS 0)
    message(FATAL_ERROR
        "ESP-IDF app descriptor section does not contain ${OPS_EXPECTED_FIRMWARE_VERSION}")
endif()
message(STATUS
    "firmware version metadata GREEN: project descriptor and .flash.appdesc report ${OPS_EXPECTED_FIRMWARE_VERSION}")
