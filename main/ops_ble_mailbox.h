/* SPDX-License-Identifier: AGPL-3.0-or-later */

#ifndef OPSLAUNCH_BLE_MAILBOX_H
#define OPSLAUNCH_BLE_MAILBOX_H

#include <stdatomic.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* Release a consumed BLE request only after every piece of connection
   metadata has been cleared.  The busy release is the publication edge that
   admits the next producer, so it must be the final operation. */
void ops_ble_mailbox_release(_Atomic bool *pending,
                             _Atomic bool *busy,
                             uint8_t *identity,
                             size_t identity_size,
                             uint32_t *generation,
                             bool *identity_valid);

#endif /* OPSLAUNCH_BLE_MAILBOX_H */
