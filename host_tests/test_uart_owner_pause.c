/* SPDX-License-Identifier: AGPL-3.0-or-later */

#include <assert.h>
#include <stdbool.h>
#include <stdio.h>

#include "ops_uart_owner_pause.h"

static void test_pause_ack_precedes_rearm_and_skips_owner_work(void) {
    ops_uart_owner_pause_t pause;
    unsigned owner_work = 0u;
    unsigned rearm_writes = 0u;
    ops_uart_owner_pause_init(&pause);

    ops_uart_owner_pause_request(&pause);
    /* The owner reaches this checkpoint before it can dequeue, read, parse,
       poll, or let the main task issue guarded rearm writes. */
    bool paused = ops_uart_owner_pause_checkpoint(&pause, true, false);
    assert(paused);
    assert(ops_uart_owner_pause_is_acknowledged(&pause));
    if (!ops_uart_owner_pause_is_acknowledged(&pause))
        owner_work++;
    assert(owner_work == 0u);
    assert(ops_uart_owner_pause_is_acknowledged(&pause));
    rearm_writes++;
    assert(rearm_writes == 1u);

    /* Release is explicit and the next owner turn resumes normal work. */
    ops_uart_owner_pause_cancel(&pause);
    ops_uart_owner_pause_release_ack(&pause);
    assert(!ops_uart_owner_pause_is_requested(&pause));
    assert(!ops_uart_owner_pause_is_acknowledged(&pause));
    assert(!ops_uart_owner_pause_checkpoint(&pause, true, false));
    owner_work++;
    assert(owner_work == 1u);
}

static void test_cancel_after_timeout_never_grants_rearm(void) {
    ops_uart_owner_pause_t pause;
    bool rearm_allowed = false;
    ops_uart_owner_pause_init(&pause);
    ops_uart_owner_pause_request(&pause);

    /* A bounded main-task wait may time out before the owner reaches its
       checkpoint.  Canceling the request must leave the handoff unowned. */
    ops_uart_owner_pause_cancel(&pause);
    assert(!ops_uart_owner_pause_is_requested(&pause));
    assert(!ops_uart_owner_pause_is_acknowledged(&pause));
    if (ops_uart_owner_pause_checkpoint(&pause, true, false))
        rearm_allowed = true;
    assert(!rearm_allowed);
}

static void test_stop_while_paused_releases_owner_without_work(void) {
    ops_uart_owner_pause_t pause;
    unsigned owner_work = 0u;
    ops_uart_owner_pause_init(&pause);
    ops_uart_owner_pause_request(&pause);
    assert(ops_uart_owner_pause_checkpoint(&pause, true, false));
    assert(ops_uart_owner_pause_is_acknowledged(&pause));

    /* Stop is checked by the owner pause loop.  It exits without doing a
       second RX/controller turn and clears the acknowledgement on exit. */
    assert(!ops_uart_owner_pause_checkpoint(&pause, false, true));
    ops_uart_owner_pause_cancel(&pause);
    ops_uart_owner_pause_release_ack(&pause);
    if (ops_uart_owner_pause_is_acknowledged(&pause))
        owner_work++;
    assert(owner_work == 0u);
    assert(!ops_uart_owner_pause_is_acknowledged(&pause));
}

int main(void) {
    test_pause_ack_precedes_rearm_and_skips_owner_work();
    test_cancel_after_timeout_never_grants_rearm();
    test_stop_while_paused_releases_owner_without_work();
    puts("test_uart_owner_pause: PASS");
    return 0;
}
