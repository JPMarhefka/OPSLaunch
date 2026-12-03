# SPDX-License-Identifier: AGPL-3.0-or-later

cmake_minimum_required(VERSION 3.16)

if(NOT DEFINED FIXTURE_ROOT OR FIXTURE_ROOT STREQUAL "")
    message(FATAL_ERROR
        "FIXTURE_ROOT is required; the private field corpus is not part of the public snapshot")
endif()
set(EXPECTED_MANIFEST_SHA256
    "1d923d9c44e731dc396abbf97892988002814667e03eb679e5d8ea9806420946")

function(require_hash path expected label)
    if(NOT EXISTS "${path}")
        message(FATAL_ERROR "missing fixture ${label}: ${path}")
    endif()
    file(SHA256 "${path}" actual)
    if(NOT actual STREQUAL expected)
        message(FATAL_ERROR "fixture hash mismatch for ${label}: ${actual} != ${expected}")
    endif()
endfunction()

function(require_text path expected label)
    if(NOT EXISTS "${path}")
        message(FATAL_ERROR "missing fixture ${label}: ${path}")
    endif()
    file(READ "${path}" actual)
    if(NOT actual STREQUAL expected)
        message(FATAL_ERROR "fixture record mismatch for ${label}")
    endif()
endfunction()

set(manifest_path "${FIXTURE_ROOT}/manifest.json")
require_hash("${manifest_path}" "${EXPECTED_MANIFEST_SHA256}" "manifest.json")
file(READ "${manifest_path}" manifest_text)

set(shots shot-001 shot-002 shot-003 shot-004 shot-005)
set(rx_hashes
    7e0f9cf11a5bbc429c573b7c5559abcec8e75a17d9a1db8aac57163567e3c009
    c38bbf47f83211f274c861ff044807e5f74a9ebc9ac001610b45531b0f3aa3d6
    6e464231207131a87163955c597d5a1daf9c4a44875a888064723ecdca272ca0
    a4bef34da3d1dba474342513343e2a187b996912a1d7b3236432537ec2728132
    53c1a0046d863861b6c593db5ca159924363a5a1ea8c722782313a63a70c6dc3)
set(chunk_hashes
    80455b062db8fed75762cafce41d8d6259a16052d5b1f293777f338986ff1ce0
    bdf29af15487e6abfca6b25844f468dd806294bc0e1c07823cd4611b05864bd1
    cca0cfd85f2c3306fcb06fdc5209c202ca2ca90e0f62adf00dbf12ab9c65bee5
    6adb7c8354b34408654b5789ac6eeca02c87a561e30da941add08098b943838a
    72b771053448ed0051f759a5622d9d5416c313bb216cd440f742443c035d93ff)
set(metadata_hashes
    5c9e25848e07bd2ab7a31ede275c6ac8a68b2c168efbf23bb40b0a6c91005885
    6fc9654a92a832b4533fab3b9ec590f86443f30cc6f8c9446363485ab8ad07ac
    994e90422e56a218261d483388e0e7ef17812807e0b2e2ca33e998f7136010de
    228a417d2fb06a0684e1a1e55ab71b2fe6a039b986eeb3c9b3f18da843bf6b60
    31156496f15bd5c34dfa8d93c4ead1dc6a25bc9dca032895cd7cc303f7ed2ea5)
set(hash_record_hashes
    bee45e99d1b03a6b99fd68da945b732267767f32bc214c8769ff6766649a6fc5
    999bdb46e6738bb4b741ca611fc04363c611769fa5b0e904aef075690c1b1c35
    c976b40ea9b8da58726f13a9cbcb5ad3d0e62f85e313aaf23598ea981361885c
    969f35d6382e8f67080a0bcefb1557474a1dc595980f0f4a3029f600e8b34966
    e224e798d505bdae9f51d97e47a71f2ecfe20d693f39bb98195f41025d450a9b)

foreach(index RANGE 0 4)
    list(GET shots ${index} shot)
    list(GET rx_hashes ${index} rx_hash)
    list(GET chunk_hashes ${index} chunk_hash)
    list(GET metadata_hashes ${index} metadata_hash)
    list(GET hash_record_hashes ${index} hash_record_hash)
    set(shot_root "${FIXTURE_ROOT}/${shot}")
    require_hash("${shot_root}/rx.bin" "${rx_hash}" "${shot}/rx.bin")
    require_hash("${shot_root}/chunks.jsonl" "${chunk_hash}" "${shot}/chunks.jsonl")
    require_hash("${shot_root}/metadata.json" "${metadata_hash}" "${shot}/metadata.json")
    require_hash("${shot_root}/sha256.txt" "${hash_record_hash}" "${shot}/sha256.txt")
    require_text("${shot_root}/sha256.txt" "${rx_hash}  rx.bin\n" "${shot}/sha256.txt")
    string(FIND "${manifest_text}" "\"sha256\": \"${rx_hash}\"" manifest_hash_position)
    if(manifest_hash_position EQUAL -1)
        message(FATAL_ERROR "manifest is missing ${shot} hash record")
    endif()
endforeach()

message(STATUS "Task 5 fixture provenance verified: manifest plus five rx/chunks/metadata/hash sets")
