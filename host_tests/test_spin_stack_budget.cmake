# SPDX-License-Identifier: AGPL-3.0-or-later

set(PROJECT_ROOT "${CMAKE_CURRENT_LIST_DIR}/..")
if(OPS_XTENSA_CC)
    set(XTENSA_CC "${OPS_XTENSA_CC}")
else()
    find_program(XTENSA_CC NAMES xtensa-esp32-elf-gcc)
endif()
if(NOT XTENSA_CC)
    message(STATUS "spin stack budget SKIPPED: xtensa-esp32-elf-gcc is unavailable")
    return()
endif()

if(DEFINED OPS_STACK_PROBE_DIR)
    set(PROBE_DIR "${OPS_STACK_PROBE_DIR}")
else()
    set(PROBE_DIR "${CMAKE_CURRENT_BINARY_DIR}/spin-stack-probe")
endif()
if(DEFINED OPS_SPIN_SOURCE)
    set(SPIN_SOURCE "${OPS_SPIN_SOURCE}")
else()
    set(SPIN_SOURCE "${PROJECT_ROOT}/components/ops_algorithms/spin_processing.c")
endif()
file(MAKE_DIRECTORY "${PROBE_DIR}")
execute_process(
    COMMAND "${XTENSA_CC}" -std=c11 -O3 -Wall -Wextra -Werror -pedantic
            -DESP_PLATFORM=1 -fstack-usage
            "-I${PROJECT_ROOT}/main"
            "-I${PROJECT_ROOT}/components/ops_protocol/include"
            "-I${PROJECT_ROOT}/components/ops_algorithms/include"
            -c "${SPIN_SOURCE}"
            -o "${PROBE_DIR}/spin_processing.o"
    RESULT_VARIABLE COMPILE_RESULT
    OUTPUT_VARIABLE COMPILE_OUTPUT
    ERROR_VARIABLE COMPILE_ERROR)
if(NOT COMPILE_RESULT EQUAL 0)
    message(FATAL_ERROR "spin stack budget RED: Xtensa compile failed\n${COMPILE_OUTPUT}\n${COMPILE_ERROR}")
endif()

file(READ "${PROBE_DIR}/spin_processing.su" STACK_USAGE)
string(REGEX MATCH "ops_detect_spin_core[ \t]+([0-9]+)" CORE_MATCH "${STACK_USAGE}")
string(REGEX MATCH "fill_candidates[ \t]+([0-9]+)" FILL_MATCH "${STACK_USAGE}")
string(REGEX MATCH "phase_candidate[ \t]+([0-9]+)" PHASE_MATCH "${STACK_USAGE}")
if(NOT CORE_MATCH OR NOT FILL_MATCH OR NOT PHASE_MATCH)
    message(FATAL_ERROR "spin stack budget RED: required stack frames missing")
endif()
set(CORE_BYTES "${CMAKE_MATCH_1}")
string(REGEX REPLACE ".*ops_detect_spin_core[ \t]+([0-9]+).*" "\\1" CORE_BYTES "${STACK_USAGE}")
string(REGEX REPLACE ".*fill_candidates[ \t]+([0-9]+).*" "\\1" FILL_BYTES "${STACK_USAGE}")
string(REGEX REPLACE ".*phase_candidate[ \t]+([0-9]+).*" "\\1" PHASE_BYTES "${STACK_USAGE}")
if(CORE_BYTES GREATER 1024 OR FILL_BYTES GREATER 512 OR PHASE_BYTES GREATER 512)
    message(FATAL_ERROR
            "spin stack budget RED: core=${CORE_BYTES} fill=${FILL_BYTES} phase=${PHASE_BYTES} "
            "(limits core=1024 fill=512 phase=512)")
endif()
message(STATUS "spin stack budget GREEN: core=${CORE_BYTES} fill=${FILL_BYTES} phase=${PHASE_BYTES} "
               "bytes (limits core=1024 fill=512 phase=512)")
