# Open-source licensing and derivation policy

The resulting OPS243 launch-monitor project for the integrated ESP32 on the
OPS243 Wi-Fi board is intended to be open source. OpenFlight is
AGPL-3.0-or-later, and AGPL-3.0-or-later is the
provisional compatible license for OpenFlight-derived portions and, unless a
later licensing decision changes it, for the combined launch-monitor software
project. Third-party dependencies retain their own licenses.

The OpenFlight snapshot in `reference/openflight/` supports offline validation
and selected code adaptations. Development workers may
inspect and directly port or adapt its algorithms, equations, processing
order, constants, thresholds, edge-case behavior, intermediate stages,
numerical behavior, tests, and expected outputs into C/C++ product code. No
artificial clean-room separation is required.

Development tooling may import or instrument OpenFlight to expose numeric
intermediate stages for deterministic Python-to-C/C++ parity. Instrumentation
may be implemented as an attributed adapter or as a reproducible patch or
worktree. The authoritative ZIP remains immutable, and all instrumentation
must record the source archive hash, embedded commit, supplied dirty-snapshot
identity, instrumentation patch/version, and generated-output hashes.

Every OpenFlight-derived or directly ported file must preserve applicable
upstream copyright and license notices and identify the upstream source path
and supplied source identity in the project's derivation documentation. New
project-authored or derived files should use an AGPL-3.0-or-later SPDX marker
unless a later documented licensing decision establishes another compatible
license.

OpenFlight-derived code must not be relicensed under a permissive-only license
such as MIT, BSD, or Apache without first establishing permission from the
relevant copyright holders. This policy records the project's provisional
licensing strategy; it does not alter the licenses of independent third-party
components.

## Public range-art boundary

Authorized OPSLaunch artwork and contributions in the following audited
Northeast package resources are available, to the extent the project is
authorized to share them, under the
[Creative Commons Attribution 4.0 International license (CC BY 4.0)](https://creativecommons.org/licenses/by/4.0/).
The package is the 12-file set listed in the [range-art license](../LICENSE-ART.md)
and checksum block of the [release asset audit](release-asset-audit.md). The
required attribution is **JP Marhefka**. This scope covers authorized
OPSLaunch contributions. Independent upstream material embedded in a resource
follows its original notices and licenses. See the repository's
[license index](../LICENSES.md) for the unified notice map.
