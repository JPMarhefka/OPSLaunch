/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef OPS_STARTUP_OWNERSHIP_H
#define OPS_STARTUP_OWNERSHIP_H

#include <stdbool.h>

typedef enum {
    OPS_STARTUP_OWNERSHIP_READY = 0,
    OPS_STARTUP_OWNERSHIP_FAILED_RELEASED,
    OPS_STARTUP_OWNERSHIP_FAILED_PENDING,
} ops_startup_ownership_state_t;

/* A failed startup is runnable only after the UART owner has exited. */
static inline ops_startup_ownership_state_t
ops_startup_ownership_state(bool startup_succeeded, bool uart_exited) {
    if (startup_succeeded)
        return OPS_STARTUP_OWNERSHIP_READY;
    return uart_exited
               ? OPS_STARTUP_OWNERSHIP_FAILED_RELEASED
               : OPS_STARTUP_OWNERSHIP_FAILED_PENDING;
}

#endif /* OPS_STARTUP_OWNERSHIP_H */
