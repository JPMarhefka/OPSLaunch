# SPDX-License-Identifier: AGPL-3.0-or-later

idf_component_register(
    SRCS "launch_uart.c"
    INCLUDE_DIRS "include"
    REQUIRES ops_protocol esp_driver_gpio esp_driver_uart esp_timer
)
