# OPSLaunch OpenEXRCore vendor pin

This target vendors the official OpenEXR Core C API and its stock codec
sources for source-preserving runtime EXR decoding. It consumes immutable
bytes supplied by the already-authenticated range package; it does not write,
convert, downsample, or replace any source asset.

## Pins

- OpenEXR 3.5.3 release tag, upstream commit
  `e0c918757337f325e5d17e3896155376a8e8c0ee`.
- OpenEXR source archive SHA-256:
  `ff1de95f4031c1c57c633e647dc97c15282d3aa3bc7fb90745f00f74de4a054f`.
- Imath 3.2.3 source archive SHA-256:
  `e10c12b3f21f45bf08e09d4215d9c7691368d747beebd840de0b6fefed2df9f8`.
- Stock bundled dependencies retained from that OpenEXR release: Imath
  3.2.3, OpenJPH 0.32.0, zstd 1.5.7, and libdeflate 1.26.

`Sources/OPSLaunchOpenEXRCore/OpenEXRConfig.h` is generated for these exact
versions. In particular, its zstd patch version is 7 and matches the bundled
`external/zstd/lib/zstd.h`.

The complete upstream notices are retained in `Sources/OPSLaunchOpenEXRCore/licenses/`:
OpenEXR, Imath, OpenJPH, zstd, and libdeflate. The OpenEXR and Imath source
archives remain in the additive simulator proof area used to verify this pin;
the production package does not reference that dated external path.

## Reproducible target build

From the repository root, with Xcode's selected toolchain:

```sh
swift build --package-path mobile/ios \
  --target OPSLaunchOpenEXRCore \
  --scratch-path "$TMPDIR/opslaunch-openexr-core" \
  -Xswiftc -j1
```

The package manifest compiles the stock Core sources, bundled zstd,
libdeflate, OpenJPH, and Imath with the public module boundary limited to the
OPSLaunch C shim. OpenJPH SIMD translation units are excluded only for the
portable `OJPH_DISABLE_SIMD=1` build; codec implementations, including DWA,
remain stock. The app links the target through
`OPSLaunchRangeRenderSupport`; no personal proof directory is an input.
