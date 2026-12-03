#!/usr/bin/env python3
"""Exercise the pinned NimBLE CCCD paths with bounded in-memory primitives.

The two compiled function bodies come directly from ESP-IDF, not copies of the
algorithm. The harness replaces the host connection, locking and NVS layers;
it is not a radio or full NimBLE integration test.
"""
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def extract_function(path, name):
    source = path.read_text()
    match = re.search(r'\n(?:static\s+)?int\s*\n' + name + r'\s*\(', source)
    if not match:
        raise RuntimeError(f"SDK function not found: {name}")
    start = match.start() + 1
    opening = source.index('{', match.end())
    depth = 0
    for index in range(opening, len(source)):
        if source[index] == '{':
            depth += 1
        elif source[index] == '}':
            depth -= 1
            if depth == 0:
                return source[start:index + 1]
    raise RuntimeError(f"Unterminated SDK function: {name}")


HARNESS = r'''
#include <assert.h>
#include <stdint.h>
#include <string.h>
#define MYNEWT_VAL(x) MYNEWT_VAL_##x
#define MYNEWT_VAL_BLE_STORE_MAX_CCCDS CAPACITY
#define BLE_HS_ESTORE_CAP 27
#define BLE_ATT_ERR_UNLIKELY 14
#define BLE_GAP_SUBSCRIBE_REASON_WRITE 1
#define BLE_HS_LOG(...) ((void)0)
typedef struct { uint8_t bytes[6]; } ble_addr_t;
struct ble_store_value_cccd { ble_addr_t peer_addr; uint16_t chr_val_handle; uint16_t flags; unsigned value_changed:1; };
struct ble_store_key_cccd { ble_addr_t peer_addr; uint16_t chr_val_handle; };
struct ble_hs_conn { int unused; };
struct os_mbuf { int unused; };
static struct ble_store_value_cccd ble_store_config_cccds[CAPACITY];
static int ble_store_config_num_cccds, observed_event, changed_live;
static void ble_store_key_from_value_cccd(struct ble_store_key_cccd *k, const struct ble_store_value_cccd *v) { k->peer_addr=v->peer_addr; k->chr_val_handle=v->chr_val_handle; }
static int ble_store_config_find_cccd(const struct ble_store_key_cccd *k) { for (int i=0;i<ble_store_config_num_cccds;i++) if (ble_store_config_cccds[i].chr_val_handle==k->chr_val_handle && !memcmp(&ble_store_config_cccds[i].peer_addr,&k->peer_addr,sizeof(k->peer_addr))) return i; return -1; }
static int ble_store_config_persist_cccds(void) { return 0; }
/* ACTUAL_STORE_FUNCTION */
static void ble_hs_lock(void) {} static void ble_hs_unlock(void) {}
static struct ble_hs_conn *ble_hs_conn_find(uint16_t h) { static struct ble_hs_conn c; (void)h; return &c; }
static int ble_gatts_clt_cfg_access_locked(struct ble_hs_conn *c, uint16_t h, uint8_t op, uint16_t off, struct os_mbuf *m, struct ble_store_value_cccd *v, uint8_t *prev, uint8_t *cur) { (void)c;(void)op;(void)off;(void)m; memset(v,0,sizeof(*v)); v->peer_addr.bytes[0]=1; v->chr_val_handle=h-1; v->flags=1; *prev=0;*cur=1;changed_live=1;return 0; }
static void ble_gatts_subscribe_event(uint16_t c,uint16_t h,int reason,uint8_t prev,uint8_t cur) { (void)c;(void)h;(void)reason;(void)prev;(void)cur; assert(changed_live);observed_event++; }
static int ble_store_delete_cccd(const struct ble_store_key_cccd *key) { (void)key;return 0; }
static int ble_store_write_cccd(const struct ble_store_value_cccd *value) { assert(observed_event && changed_live);return ble_store_config_write_cccd(value); }
/* ACTUAL_GATT_FUNCTION */
int main(void) {
  struct os_mbuf *mbuf=0; int rc;
  for (int i=0;i<6;i++) {
    observed_event=changed_live=0;
    rc=ble_gatts_clt_cfg_access(1,(uint16_t)(101+i*2),0,0,&mbuf,0);
    assert(observed_event==1 && changed_live==1);
    if (i<CAPACITY) assert(rc==0); else assert(rc==BLE_HS_ESTORE_CAP);
  }
#if CAPACITY >= 12
  for (int i=0;i<6;i++) { struct ble_store_value_cccd v={0};v.peer_addr.bytes[0]=2;v.chr_val_handle=(uint16_t)(100+i*2);v.flags=1;assert(ble_store_config_write_cccd(&v)==0); }
  assert(ble_store_config_num_cccds==12);
#endif
  return 0;
}
'''


def sdk_fixture():
    idf = os.environ.get('IDF_PATH')
    if not idf:
        print('IDF_PATH not set: pinned SDK function fixture skipped')
        return False
    nimble = Path(idf) / 'components/bt/host/nimble/nimble/nimble/host'
    store = extract_function(nimble / 'store/config/src/ble_store_config.c', 'ble_store_config_write_cccd')
    gatt = extract_function(nimble / 'src/ble_gatts.c', 'ble_gatts_clt_cfg_access')
    source = HARNESS.replace('/* ACTUAL_STORE_FUNCTION */', store).replace('/* ACTUAL_GATT_FUNCTION */', gatt)
    with tempfile.TemporaryDirectory(prefix='ops-cccd-test-', dir=os.environ.get('TMPDIR')) as folder:
        path = Path(folder) / 'probe.c'
        path.write_text(source)
        for cap in (4, 12):
            binary = Path(folder) / f'probe-{cap}'
            subprocess.run([os.environ.get('CC', 'cc'), '-std=c11', '-Wall', '-Wextra', '-Werror', '-Wno-unused-parameter', f'-DCAPACITY={cap}', str(path), '-o', str(binary)], check=True)
            subprocess.run([str(binary)], check=True)
    print('Pinned SDK functions: 4 entries exhaust; 12 cover 2 peers x 6, GAP precedes failed persist')
    return True


def main():
    fixture_run = sdk_fixture()
    config = (ROOT / 'sdkconfig.defaults').read_text()
    def val(key):
        match = re.search(r'^' + key + r'=(\d+)$', config, re.M)
        if not match: raise AssertionError(f'missing {key}')
        return int(match.group(1))
    bonds = val('CONFIG_BT_NIMBLE_MAX_BONDS')
    slots = val('CONFIG_BT_NIMBLE_MAX_CCCDS')
    assert slots >= bonds * 6, f'{slots} CCCDs cannot cover {bonds} peers x 6 CCCDs'
    if not fixture_run:
        sys.exit(77)

if __name__ == '__main__': main()
