<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->

# OPSLaunch build 117 result contract

This document describes the result boundary shipped in OPSLaunch beta build
117 (`0.1.115`) when paired with ESP32 I/Q firmware `0.1.13`. It separates
values reported by the integrated radar from values modeled by the iPhone.
The SZ/IQ comparison report and the six-shot corpus document provenance and
parity. The corpus has no external ground truth for measuring accuracy.

## Result representation

The app stores each raw metric as a `MetricValue` with `value`, `unit`,
`source`, `kind`, `validity`, `reason`, optional `confidence`, and `present`.
A present value is finite and has `present=true`. An unavailable or rejected
value has `present=false`, no numeric value, and a reason. Zero is a valid
measurement, not a missing sentinel. App validity is one of `valid`,
`estimated`, `invalid`, or `absent`; `reason` carries the more specific cause
such as clipping, invalid input, missing evidence, or an unavailable model.
When confidence is present it is finite in `[0,1]` and describes algorithm
evidence only, not calibrated measurement accuracy.

## Build 117 I/Q path

The integrated ESP32 publishes compact I/Q metrics using the existing metric
slots: `metric_1` is ball speed, `metric_2` is club speed, `metric_3` is smash
factor, `metric_4` is impact time, and `metric_5` is spin. The current source
token for these compact I/Q values is `ops243_iq`. The firmware can provide
radar-derived ball and club speed when the capture supports them, optional
sensor-derived spin when the firmware returns a usable result, and smash factor
when both positive speed values are valid. The Support 3 gate is deliberately
specific: the accepted compact ball-speed candidate must be a finite
`metric_1` from `ops243_iq`; an optional `metric_2` is carried into the
analysis when it is finite and valid.

Smash factor is a derived ratio, not an independent radar observation. Impact
time is optional and remains a diagnostic metric in the normal product UI.
The SZ path remains supported for compatible records (`ops243_sz`), with its
own `sz_derived` smash source and its existing fallback/parity behavior.

## Compact Support 3 flight model

For a qualifying live compact I/Q shot, `LaunchMetricsPipeline` invokes the
Support 3 path in `ExperimentalIQFlight`. The phone model uses the selected
club and compact ball speed to choose a club prior. The optional packet club
speed remains a reported radar metric and can contribute to smash factor; it
is not a measured launch-angle input. The resulting
vertical launch is therefore an estimate (`source=clubPrior`, confidence
`0.2` in the shipped compact path), not a radar-measured launch angle.

The compact trajectory call passes no measured spin, horizontal launch, or
spin-axis value. The trajectory engine consequently uses the selected club's
typical-spin prior and assumes centered horizontal launch and zero spin axis.
An optional radar spin value may be displayed as `metric_5`, but its presence
does not mean that spin feeds this compact Support 3 trajectory. This is
distinct from the raw-evidence path, where a qualifying `ops243_iq` spin
metric with confidence at least `0.7` may be supplied to the generic
trajectory engine.

When the stored trajectory is complete and finite, the iPhone can expose
estimated carry, modeled rollout and total distance, apex, and modeled flight
time. The normal Launch card may show the currently available subset; saved
shot metrics add Flight Time when a stored trajectory provides it. These are
model outputs, not independent radar measurements. Because horizontal launch
direction and spin axis are unavailable in this path, actual lateral launch
direction and spin-axis behavior are not measured or promised.

## Field contract

| Field | Unit | Radar / model provenance | Availability and meaning |
| --- | --- | --- | --- |
| `metric_1` / `ball_speed_mph` | mph | `ops243_iq` or `ops243_sz` | Radar-derived speed when the packet and association checks qualify. Support 3 compact flight requires qualifying I/Q ball speed. |
| `metric_2` / `club_speed_mph` | mph | `ops243_iq` or `ops243_sz` | Optional radar-derived club speed when the firmware reports a usable candidate. |
| `metric_3` / `smash_factor` | ratio | `ops243_iq` or `sz_derived` | Derived only when positive valid ball and club speeds are both present. |
| `metric_4` / `impact_time_us` | µs | `ops243_iq`, `ops243_sz`, or `xmc_trigger` | Optional transition or trigger timing, retained primarily for diagnostics and provenance. |
| `metric_5` / `spin_rpm` | rpm | `ops243_iq` | Optional spin inferred from the radar I/Q signal. The separate raw-evidence trajectory path checks spin validity and confidence before using it as a model input. |
| `verticalLaunch` / `launch_angle_deg` | degrees | iPhone model | Estimated from club and compact ball-speed priors, or from validated raw evidence on the raw path. |
| `carry` / `carry_yards` | yards | iPhone trajectory model | Estimated airborne distance when the stored trajectory is valid. |
| `rollout` / `rollout_yards` | yards | iPhone ground model | Modeled ground travel after landing when trajectory data includes it. |
| `total` / `total_yards` | yards | iPhone trajectory + ground model | Estimated carry plus modeled rollout when finite and available. |
| `apex` / `apex_yards` | yards | iPhone trajectory model | Estimated highest point when a trajectory is stored and surfaced. |
| `flightTime` / `flight_time_s` | seconds | iPhone trajectory model | Modeled airborne time when a stored trajectory provides it. |
| `horizontal_launch_deg` | degrees | unavailable in compact path | No actual horizontal launch angle or direction is measured by this contract. The integrator assumes zero only to produce a bounded model result. |
| `spin_axis_deg` | degrees | unavailable in compact path | No actual spin axis is measured by this contract. The integrator assumes zero only to produce a bounded model result. |

The app's display keys (`ballSpeed`, `clubSpeed`, `spin`, `carry`, `total`,
`apex`, `verticalLaunch`, and `flightTime`) are projections of these stored
fields. The UI marks unavailable values explicitly.

## Presence, provenance, and invalid input

The app marks rejected metric fields as absent or invalid and records the
reason. Classification can still produce a false ball reading on a practice
swing. See [known limitations](known-limitations.md).
In particular, missing compact club speed does not prevent ball-speed
acceptance or the compact flight model, but it prevents smash factor and is
recorded as unavailable. Missing or invalid profile, environment,
club, or trajectory output leaves the modeled flight fields absent. A stored
trajectory's confidence is bounded evidence for the model and is not a claim
that the distance is calibrated.

The compact Support 3 result is accepted without waiting for a phone raw
capture. Raw-evidence records have their own version, association, ordering,
clipping, and selected-speed checks. A failed check is retained as an
evidence issue or reason and cannot silently attach a result to a different
shot, club snapshot, or connection.

## Legacy parity and calibration boundary

The older SZ fallback and raw-evidence paths remain part of the compatibility
contract. Their source tokens are `ops243_sz`, `ops243_iq`, `xmc_trigger`,
`sz_derived`, and `none`; their existing metric and evidence reasons must not
be silently relabeled as compact Support 3 output. Discrete classifications,
selected bins, and rejection/fallback reasons must match exactly. For
normalized numeric intermediates, the accepted parity criterion remains
absolute error `<= 1e-5` or relative error `<= 5e-4`. Deterministic spin, once
accepted on the applicable path, uses half one 8192-point FFT bin at 30 kHz
(about `109.9 RPM`). These are reproducibility and parity tolerances, not
measurement-accuracy tolerances.

The source-of-truth identity remains copied from
`testdata/golden/manifest.json`, including the supplied session archive,
OpenFlight archive/commit/dirty snapshot, generator, adapter, bounded source
hashes/paths, and AGPL attribution. The comparison report lists source values
and their differences for parity review.
