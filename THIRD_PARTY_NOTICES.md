# Third-Party Notices

This file records third-party code and schemas used by MacGameBridge. Complete offline copies of
the license texts for components approved for distribution are stored under `LICENSES/`.

## Development game-downloader bundle

The local development `.app` currently carries a relocatable CPython 3.11.15 runtime, YAAGL at
`ca78abc29c2fc236261d088c6907d28cab6e9476`, Python Protobuf 6.31.1, python-zstandard 0.23.0,
psutil 7.0.0 and PycURL 7.45.6 with its bundled transport libraries. Package metadata and the
license files shipped by those Python distributions are retained inside `GameDownloader`.

This development bundle is not yet approved for public redistribution. Before a signed public
build, every embedded runtime binary and transitive transport library must be inventoried, its
license text copied into the top-level offline notice set, and the resulting fresh-Mac application
must pass signing/notarization and downloader acceptance. This section records the current build
contents; it is not a claim that the public-distribution audit is complete.

## SwiftProtobuf 1.38.1

- Project: [apple/swift-protobuf](https://github.com/apple/swift-protobuf)
- Version: `1.38.1`
- License: Apache License 2.0 with the SwiftProtobuf Runtime Library Exception.
- License text: [`LICENSES/SwiftProtobuf-1.38.1.txt`](LICENSES/SwiftProtobuf-1.38.1.txt), copied
  exactly from upstream [`LICENSE.txt`](https://github.com/apple/swift-protobuf/blob/1.38.1/LICENSE.txt).

The exact upstream Apache 2.0 and Runtime Library Exception text applies. The Runtime Library
Exception is part of the SwiftProtobuf license text only; it does not alter or replace the licenses
of Protocol Buffers, Abseil, utf8_range, YAAGL, or any other component.

SwiftProtobuf's build-tool plugin includes source used to build `protoc`. Its vendored components
include:

- Google Protocol Buffers: BSD 3-Clause license. Offline text:
  [`LICENSES/Google-Protobuf-BSD-3-Clause.txt`](LICENSES/Google-Protobuf-BSD-3-Clause.txt).
- Abseil: Apache License 2.0. Offline text:
  [`LICENSES/Abseil-Apache-2.0.txt`](LICENSES/Abseil-Apache-2.0.txt).
- utf8_range: MIT license. Offline text:
  [`LICENSES/utf8-range-MIT.txt`](LICENSES/utf8-range-MIT.txt).

The offline texts above were copied exactly from the corresponding paths in the SwiftProtobuf
1.38.1 source package resolved by SwiftPM.

## Zstandard 1.5.7

- Project: [facebook/zstd](https://github.com/facebook/zstd)
- Version: `1.5.7`
- Resolved revision: [`f8745da6ff1ad1e7bab384bd1f9d742439278e99`](https://github.com/facebook/zstd/commit/f8745da6ff1ad1e7bab384bd1f9d742439278e99)
- License selection: BSD license distributed in the Zstandard repository root.
- License text: [`LICENSES/Zstd-BSD.txt`](LICENSES/Zstd-BSD.txt), copied exactly from upstream
  [`LICENSE`](https://github.com/facebook/zstd/blob/v1.5.7/LICENSE).

MacGameBridge builds the upstream `libzstd` SwiftPM product from source. The narrow production C
bridge exposes decompression only; compression helpers exist only in the test target.

## YAAGL manifest schemas

- Project: [yaagl/yet-another-anime-game-launcher](https://github.com/yaagl/yet-another-anime-game-launcher)
- Fixed commit: [`ca78abc29c2fc236261d088c6907d28cab6e9476`](https://github.com/yaagl/yet-another-anime-game-launcher/commit/ca78abc29c2fc236261d088c6907d28cab6e9476)
- License: MIT, as distributed in the YAAGL repository root.
- License text: [`LICENSES/YAAGL-MIT.txt`](LICENSES/YAAGL-MIT.txt)
- Vendored files:
  - `sophon_server/manifest.proto` -> `Sources/BridgeCore/Protobuf/manifest.proto`
  - `sophon_server/manifest_ldiff.proto` -> `Sources/BridgeCore/Protobuf/manifest_ldiff.proto`

The original provenance comments in both schema files are retained. In particular,
`manifest_ldiff.proto` states that its source was a Lightczx contribution associated with
`DGP-Studio/Snap.Hutao/issues/2446` and records YAAGL's MIT-license assumption for that comment.
MacGameBridge locally adds `ChunkInfo` field 7 to `manifest.proto` under an explicitly separate
observed-CN-v2 comment; that local field name and validation policy are not attributed to YAAGL.

## genshin-fps-unlock

- Project: [34736384/genshin-fps-unlock](https://github.com/34736384/genshin-fps-unlock)
- Reference branch: `netcore`
- License: MIT.
- License text: [`LICENSES/genshin-fps-unlock-MIT.txt`](LICENSES/genshin-fps-unlock-MIT.txt)
- Derived work: frame-rate target discovery in
  `RuntimeAssets/GPTKCompatibility/gptk4_msaa_version.c`.

MacGameBridge reimplements the narrow in-process target-resolution approach with additional
boundary, page-protection and unique-target checks; it does not bundle the upstream executable.
