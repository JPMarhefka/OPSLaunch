# OPS243 reference corpus tooling

This is development-only tooling for the six-shot launch-monitor reference
corpus. It is not product parser, transport, firmware, BLE, mobile, or
hardware code.

## Source precedence and provenance

The authoritative input is `docs/session-20260813T004127Z.zip` with SHA-256
`9aad963526607bebf4e10c85e0810d22aeabbaea98938860e30de5115f0fb09e`. It is
the only source used for `shot-01` through `shot-06`. Separate field-capture
material is not imported here and is not included in the public snapshot.

The public checkout retains the normalized six-shot fixtures, their reports, and
the exact corresponding OpenFlight `uv.lock` needed to verify the committed
lineage. It intentionally does not include the authoritative session archive;
raw corpus regeneration remains a private archival workflow that requires that
out-of-tree input and the exact provenance hashes recorded below.

The oracle is the supplied, read-only `reference/openflight/` snapshot
(archive SHA-256 `ba2b386242f5c7787ab09301969729c3e04c764bbc5a885e54ea1802b12f9360`,
embedded commit `a00b8e48cb977faf05be513f76454bce67bdf28f`, dirty supplied
snapshot). The runner invokes it through the explicit reproducible command:

```text
uv run --project reference/openflight --locked --isolated --python 3.11 python
```

The generator invokes the bounded canonical
`reference/openflight/scripts/analysis/reprocess_sigmf_session.py` entry point
and the attributed `openflight_rolling_buffer_adapter.py` as external
processes. The adapter is SPDX `AGPL-3.0-or-later`, imports only the public
`RollingBufferProcessor`/`IQCapture` entry points from the verified source
tree, and serializes numeric standard/overlapping FFT timelines plus processed
scalars. The preserved `.venv` is never followed, and neither the reference
tree nor the supplied archive is written. See
`derivation-provenance.md` for exact source paths, hashes, identity, and output
hash evidence.

## Validate committed fixtures

From the repository root:

```sh
python3 tools/reference/compare_sz_iq.py testdata/golden testdata/golden
uv run --isolated --python 3.11 --with numpy --with scipy --with pyserial \
  python -B -m unittest discover -s tools/reference/tests -p 'test_*.py'
```

Generation omits timestamps from deterministic artifacts. `manifest.json`,
each `record.json`, and every shot artifact carry the generator version and
authoritative archive/OpenFlight identity. Re-running generation must leave
the artifact hashes unchanged.

The public-clone test command consumes the checked-in fixtures without importing
an editable development environment. It skips only the opt-in raw integration
run, which requires the private session archive. Do not treat that skip as field
validation.

## Regenerate the private archival corpus

`tools/reference/generate_golden.py`, `tools/reference/generate_spin_golden.py`,
and `tools/reference/sz_pipeline_oracle.py` regenerate or rederive artifacts
from the private session archive and the vendored snapshot. Run them only with
the exact out-of-tree archive and recorded source identities; the public
checkout is not expected to regenerate the raw corpus.

`reference/openflight/uv.lock` is tracked despite the upstream ignore rule. Its
SHA-256 is `6f97f7800b743071d16514c77063f1bbf685a45f436965489295b38ad3c81b38`,
matching the lock identity recorded in the committed manifests. It pins the
corresponding upstream dependency graph for lineage verification; it does not
contain the private session archive or any device captures.

## Fixture and field-evidence boundary

`testdata/golden/` and `testdata/reports/` form a consumed fixture chain. The
normalized historical inputs under `testdata/golden/` are read by the Swift
`ExperimentalIQTests` regression tests and by the Python regeneration tools;
report artifacts under `testdata/reports/` feed generated C fixtures and their
host tests. Preserve the recorded values and hashes when making unrelated
changes; regenerate them only as an intentional, provenance-preserving update.

These normalized regression inputs come from an earlier reference session and
the vendored OpenFlight snapshot. The original session archive stays outside the
repository. The Nov. 30 [Toptracer comparison](../../docs/toptracer-comparison-2026-11-30.md)
is the only field comparison reported for this beta.

## Shot layout

Each shot directory contains:

* `input.json` — normalized native split I/Q values, portable source metadata,
  source member/file hashes, sample/trigger times, and explicit
  validity/clipping. The workstation-local SigMF capture directory is omitted
  from the checked-in metadata; private regeneration still reads the original
  archive metadata without mutating it.
* `sz.jsonl` — normalized board speed/magnitude records. The archive's header
  and records remain separate from `iq.txt`; this is not a reconstructed raw
  UART capture.
* `stages.json` — deterministic numeric standard/overlapping FFT timelines,
  processed scalar/count stages, adapter attribution, and the canonical
  script's processed result.
* `output.json` — final canonical result and validity state.
* `record.json` — per-shot provenance and artifact hashes.

Source values are retained. Malformed or clipped values are labeled rather
than repaired in the committed inputs. Shot 2 is explicitly
`severely_clipped`; shots 3–6 are `partially_clipped`; shot 1 is `clean`.
