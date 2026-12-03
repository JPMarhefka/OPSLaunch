# SPDX-License-Identifier: AGPL-3.0-or-later

idf_component_register(
    SRCS "shot_processing.c" "spin_processing.c" "iq_processing.c" "ops_launch_evidence.c"
    INCLUDE_DIRS "include"
    REQUIRES ops_protocol
)
