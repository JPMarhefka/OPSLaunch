# Toptracer field comparison — Nov 30, 2026

This comparison covers two validation sessions during one range visit. The
phone ran OPSLaunch 0.1.113 (114) before the Nov 30 workflow fixes and used
the integrated ESP32 I/Q firmware 0.1.13. The figures describe agreement under
the conditions of this visit.

The [per-shot CSV](toptracer-comparison-2026-11-30.csv) contains 31 numbered
rows with club labels, readings, and availability flags. The original photos,
raw captures, and device logs are held privately.

## Shot pairing and coverage

Each Toptracer photo was attached to a saved OPSLaunch shot. The record links
and import order agree across both exports. Each photo was imported after its
linked shot and before the next saved result where one exists. Pairing relies
on the operator's attachments because the Toptracer display supplies readings
without a shot identifier shared with OPSLaunch.

Apple Vision OCR and a separate visual transcription agreed on all 310 values
across the 31 photos. Every photo shows Ball Compensation off and Bounce &
Roll enabled. The CSV preserves both Toptracer carry fields. Curve and Offline
are signed in feet using the lit arrows, with left negative and right
positive. [Toptracer shot-parameter definitions](https://help.toptracer.com/article/65-understanding-shot-parameters-in-toptracer)

- **28 shots** have an OPSLaunch ball-speed reading and stored trajectory.
  Twenty-three have a raw I/Q archive. Shots 24–28 have saved results and no
  retained raw archive.
- **Three shots** (06, 07, and 12) have Toptracer readings and raw archives.
  OPSLaunch reported `no_ball` for those shots, so its speed and trajectory
  fields are blank.

## Paired results

The signed difference is `OPSLaunch − Toptracer` for each shot. The mean
absolute difference averages the magnitudes of the individual differences.
Every available pair is included. OPSLaunch apex is converted from yards to
feet to match the Toptracer display.

| Metric | Pairs | Mean signed difference | Mean absolute difference |
| --- | ---: | ---: | ---: |
| Ball speed | 28 | −4.2 mph | 4.2 mph |
| Flat carry | 28 | −6.8 yd | 11.8 yd |
| Total distance | 28 | +2.7 yd | 10.7 yd |
| Apex | 28 | −11.9 ft | 18.1 ft |
| Launch angle | 28 | +0.5° | 2.5° |
| Landing angle | 28 | −3.2° | 5.6° |
| Hang time | 28 | −0.50 s | 0.65 s |

OPSLaunch's radar-reported ball speed was lower on all 28 paired shots. The
other rows compare saved OPSLaunch trajectory estimates with the corresponding
Toptracer tiles. OPSLaunch uses a club-based launch angle, typical spin for
the club, centered horizontal launch, zero spin axis, standard atmosphere,
and a fairway rollout model. Modeled carry is compared with Toptracer Flat
Carry. Total distance includes each system's rollout treatment.

For the 23 paired shots with a raw archive, the mean signed and mean absolute
differences are −4.2 and 4.2 mph for ball speed, −6.8 and 11.0 yd for flat carry,
and +4.6 and 11.3 yd for total distance.

OpenFlight remains an immutable upstream source with attribution and license
information in the [license index](../LICENSES.md). It is not a field-comparison
result. Personal source exports, photos, raw captures, and diagnostic details
remain outside the public repository.
