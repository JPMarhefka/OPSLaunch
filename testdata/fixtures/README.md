# Public fixture provenance

The committed fixture files are deterministic parser and algorithm fixtures.
The binary parser inputs are generated framing cases; no phone history or raw
UART field-capture archive is included in this directory.

`synthetic-combined-stream.bin` is a deterministic parser input with generated
I/Q and SZ records. Public parser tests use it for split-boundary and
malformed-input coverage. The normalized algorithm fixtures under
`testdata/golden/` are documented separately by their manifests and retain
only the numeric values needed for reproducible tests.
