# SPDX-License-Identifier: AGPL-3.0-or-later

idf_component_register(
    SRCS "radar_sequence.c" "radar_commands.c" "ops_stream_parser.c" "ops_ble_codec.c"
         "ops_capture_diagnostics.c" "ops_controller_failure_record.c"
    INCLUDE_DIRS "include"
)
