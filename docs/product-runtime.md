# OPSLaunch runtime boundary

Normal startup is local radar + BLE. `app_main.c` initializes NVS/config,
starts the priority-12 UART drain, starts the lower-priority controller, and
starts NimBLE. It does not initialize Wi-Fi or a network client. The source
retains a guarded maintenance compatibility boundary and its encrypted,
bounded request validation, but this beta does not offer network firmware
distribution or a maintenance update workflow. Normal radar/BLE workspaces
remain bounded and the no-PSRAM target image stays build-correct. No linked
artifact is authorization to flash or update a device.

NimBLE startup is a health-gated prerequisite: GATT registration, persistent
store setup, host-task startup, synchronization, and advertising must all
complete before the runtime can claim BLE readiness. The initial status is
published from the controller snapshot, and iPhone Ready is entered only from
that firmware status (subscription completion alone is not readiness).

The active source graph contains the standalone OPSLaunch transport, parser,
algorithms, controller, BLE codec/service, and maintenance compatibility
policy. The supplied `mqtt_blufi_uart` archive is reference-only for
maintenance engineering and XMC reads;
its Verkada, MQTT, webhook, UDP, Ethernet, Wi-Fi/BluFi, legacy JSON-command,
and cloud runtime are not imported into this image.

## Runtime boundaries

| Mode | Owners | Network behavior |
| --- | --- | --- |
| Normal | UART drain, controller, NimBLE | local BLE/radar only; no network client |
| Reserved compatibility | typed maintenance/boot guards | not exposed or distributed by this beta |
| Rollback contract | boot metadata and health gates | prior image remains selectable after a failed boot |

The reserved policy still validates bounded credentials, HTTPS URL syntax, and
version/hash inputs in source and regression tests. Those guards are retained
for firmware compatibility and are not an end-user update feature in this
release.
