/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include "ops_ble_mailbox.h"

#include <string.h>

void ops_ble_mailbox_release(_Atomic bool *pending,
                             _Atomic bool *busy,
                             uint8_t *identity,
                             size_t identity_size,
                             uint32_t *generation,
                             bool *identity_valid) {
    atomic_store_explicit(pending, false, memory_order_release);
    memset(identity, 0, identity_size);
    *generation = 0u;
    *identity_valid = false;
    /* This is deliberately last: an admitted producer may immediately write
       a new request and metadata after this release/acquire handoff. */
    atomic_store_explicit(busy, false, memory_order_release);
}
