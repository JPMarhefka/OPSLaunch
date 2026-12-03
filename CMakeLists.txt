# OPSLaunch standalone ESP-IDF image.
cmake_minimum_required(VERSION 3.5)

# The release default is the corrected coherent SZ processor.  The support-
# qualified device-I/Q image is an explicit build-time variant and carries a
# capability/provenance bit in DeviceInfo; it is never selected implicitly.
option(OPS_DEVICE_IQ_PROCESSOR
       "Build the support-qualified compact device-I/Q processor variant"
       OFF)
if(OPS_DEVICE_IQ_PROCESSOR)
    add_compile_definitions(OPS_DEVICE_IQ_PROCESSOR=1)
endif()

# Keep the firmware product version in one source file shared by C and the
# ESP-IDF project metadata.  ESP-IDF otherwise falls back to git describe,
# which makes the app descriptor differ from DeviceInfo and OTA policy.
set(OPS_FIRMWARE_VERSION_HEADER
    "${CMAKE_CURRENT_LIST_DIR}/main/firmware_version.h")
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS
    "${OPS_FIRMWARE_VERSION_HEADER}")
if(NOT EXISTS "${OPS_FIRMWARE_VERSION_HEADER}")
    message(FATAL_ERROR "Missing firmware version header: ${OPS_FIRMWARE_VERSION_HEADER}")
endif()
file(STRINGS "${OPS_FIRMWARE_VERSION_HEADER}" OPS_FIRMWARE_VERSION_DEFINE
    REGEX [[^[ \t]*#define[ \t]+OPS_FIRMWARE_VERSION[ \t]+"[^"]+"[ \t]*$]])
list(LENGTH OPS_FIRMWARE_VERSION_DEFINE OPS_FIRMWARE_VERSION_DEFINE_COUNT)
if(NOT OPS_FIRMWARE_VERSION_DEFINE_COUNT EQUAL 1)
    message(FATAL_ERROR
        "Expected exactly one OPS_FIRMWARE_VERSION define in ${OPS_FIRMWARE_VERSION_HEADER}")
endif()
list(GET OPS_FIRMWARE_VERSION_DEFINE 0 OPS_FIRMWARE_VERSION_DEFINE)
string(REGEX REPLACE
    [[^[ \t]*#define[ \t]+OPS_FIRMWARE_VERSION[ \t]+"([^"]+)"[ \t]*$]]
    [[\1]] OPS_FIRMWARE_VERSION "${OPS_FIRMWARE_VERSION_DEFINE}")
if(NOT OPS_FIRMWARE_VERSION MATCHES "^[0-9]+\\.[0-9]+\\.[0-9]+$")
    message(FATAL_ERROR
        "Malformed OPS_FIRMWARE_VERSION '${OPS_FIRMWARE_VERSION}' in ${OPS_FIRMWARE_VERSION_HEADER}")
endif()

# Keep the active graph limited to the standalone app and portable OPS243
# components. ESP-IDF requirements pull in only their declared dependencies.
set(COMPONENTS main ops_transport_esp ops_protocol ops_algorithms)

include($ENV{IDF_PATH}/tools/cmake/project.cmake)

project(opslaunch VERSION "${OPS_FIRMWARE_VERSION}")
