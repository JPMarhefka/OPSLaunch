# Historical Task 2 derivation and provenance

SPDX-License-Identifier: AGPL-3.0-or-later

This development-only corpus uses the six supplied hits in
`docs/session-20260813T004127Z.zip` (SHA-256
`9aad963526607bebf4e10c85e0810d22aeabbaea98938860e30de5115f0fb09e`).
The separate field-capture corpus is not an input to this derivation and is
not included in the public snapshot.

## OpenFlight oracle

The read-only oracle is the supplied OpenFlight AGPL-3.0-or-later snapshot;
its bounded `pyproject.toml` identifies the project as OpenFlight Contributors
under AGPL-3.0-or-later, which is preserved in the adapter notice:

* archive SHA-256:
  `ba2b386242f5c7787ab09301969729c3e04c764bbc5a885e54ea1802b12f9360`
* embedded HEAD: `a00b8e48cb977faf05be513f76454bce67bdf28f`
* snapshot: `dirty-supplied-snapshot`
* environment: `uv run --project reference/openflight --locked --isolated --python 3.11 python`

The bounded source identity is recorded in `testdata/golden/manifest.json`.
The adapter directly imports only these upstream paths:

* `src/openflight/rolling_buffer/processor.py` —
  `69ccf713634c67f9207c34f737b00238a492465d01851d52d2dc7445a78065f0`
* `src/openflight/rolling_buffer/types.py` —
  `fff7fd728a400c83d788adbebf37fed5b1024319a963c5c640718fe66971b0fa`

## Adapter and outputs

`openflight_rolling_buffer_adapter.py` is an attributed AGPL-3.0-or-later
adapter, version `openflight-rolling-buffer-adapter-v1`, with SHA-256
`58822128dab8c685b408160726f64335a586dcac02406985bf38026a2d14ece4`.
Its upstream source manifest SHA-256 is
`4ac07da4542c9826573d5181f1fcb46a725dc5f5e5440ae1e8156ab095b9e829`.
It exposes numeric standard/overlapping FFT readings and processed
scalars/counts; the canonical reprocess script remains the final-output
oracle.

The deterministic 31-file corpus tree has SHA-256
`b7b256baa7c61ab65edab3413bcae4c35c0eb6450d6964d8834c77a06b648403b`.
`manifest.json` and each shot `record.json` retain the complete per-artifact
SHA-256 map, both authoritative archive identities, adapter identity, and
validity/clipping state. No timestamp is serialized.

The regenerated numeric-stage output hashes are:

* `shot-01/stages.json`: `9febced9e8c089ac97bc957999f64831545a47ec9456d6fe402d4e3d8a5e4f78`
* `shot-02/stages.json`: `cd7c4c9ebd14546cc36a7831eec15937c6a94b24a95e385d3ab9c067d7fb31b6`
* `shot-03/stages.json`: `d4bfc2f70188ae4354a6faa863337a22b6b622c7c5ef7586c60700ac069f453b`
* `shot-04/stages.json`: `2d6cbe83f5997206a61b72fc64333bd5c73a6b1c03e2d18008fb190e9e810066`
* `shot-05/stages.json`: `6648671e2771fa89e79abd904199f27cb610b1fe9de69ba99a0b80f3b2aff4af`
* `shot-06/stages.json`: `90a3f40071c3b33f9d9bd558eeca5a820bdee787a4acfaa39b0e5146f6fc4467`
