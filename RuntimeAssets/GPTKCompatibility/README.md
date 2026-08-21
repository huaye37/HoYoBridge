# GPTK 4 D3D11 compatibility shim

`gptk4_msaa_version.c` is MacGameBridge-owned source for the native Windows
`version.dll` proxy bundled in the development app. It works around a GPTK 4.0 beta 2 crash in
`ID3D11Device::CheckMultisampleQualityLevels` while forwarding all VERSION APIs to the Wine
builtin module renamed to `versi0n.dll` during isolated-runtime preparation.

The workaround reports one quality level for sample count 1 and zero for multisampled counts.
All other D3D11 device methods continue to use GPTK/D3DMetal. This intentionally disables MSAA
exposure until the upstream COM call is safe.

Maintainer build command (Zig 0.14.1):

```bash
zig cc -target x86_64-windows-gnu -O2 -shared \
  -I/path/to/wine/include/wine/windows \
  RuntimeAssets/GPTKCompatibility/gptk4_msaa_version.c \
  -o RuntimeAssets/GPTKCompatibility/gptk4-msaa-version.dll
```

The app build verifies the checked-in DLL size and SHA-256 before copying it into the app bundle.
