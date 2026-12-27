import Foundation

// Members measured from the pinned YAAGL ARM64 releases and DXMT 0.81.
// Keep the signed app loader in place. The upstream bin entries are relative links.
enum ARMRuntimeAssets {
  static let loader = "../lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine"
  static let wine1122: [RuntimeComponentPreflight.Asset] = [
    .init(component: .wine, path: "wine/lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine",
      expected: .init(byteSize: 53280, sha256: "7e5a6896afce699a698f932da4b4cf6be108e6eddb92d9e230501b91e9553ec6")),
    .init(component: .wineserver, path: "wine/bin/wineserver",
      expected: .init(byteSize: 539008, sha256: "b401eda61a342bb4780ffa262a30aacaa29d685ed9b5690d384f90142e6b26e1")),
    .init(component: .dxmt, path: "wine/lib/wine/aarch64-windows/xtajit64.dll",
      expected: .init(byteSize: 4284416, sha256: "e7ab1ec6f7eaf0d0f566a77cd2323047680816d4684937003c01676b699e0651"))
  ]
  static let wine12: [RuntimeComponentPreflight.Asset] = [
    .init(component: .wine, path: "wine/lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine",
      expected: .init(byteSize: 69840, sha256: "0ad92bd16942bb5f3663b06e589829095a09634d91b4608ecb07c94da10aa3e8")),
    .init(component: .wineserver, path: "wine/bin/wineserver",
      expected: .init(byteSize: 572288, sha256: "ee7000874794ec28b1873512aeab5838ab2a5e6c76a4d997dfa5f5073b30f48e")),
    .init(component: .dxmt, path: "wine/lib/wine/aarch64-windows/xtajit64.dll",
      expected: .init(byteSize: 4288512, sha256: "160a17af6cbaf817ded464a259e07410cc62ce99090870e74b6d91e940f42644"))
  ]
  static let dxmt: [RuntimeComponentPreflight.Asset] = [
    .init(component: .dxmt, path: "wine/lib/wine/aarch64-unix/winemetal.so",
      expected: .init(byteSize: 29619360, sha256: "d4d3571ad8b075701f467db4d2abd8aea46c98b7f1f2c6a8f688aa5e644304c0")),
    .init(component: .dxmt, path: "wine/lib/wine/aarch64-windows/d3d10core.dll",
      expected: .init(byteSize: 1908736, sha256: "eb7c1bf6581a2a94bdc94501a52c4221f9f52ec671dfffe6d0f1e84775939b33")),
    .init(component: .dxmt, path: "wine/lib/wine/aarch64-windows/d3d11.dll",
      expected: .init(byteSize: 8146944, sha256: "564719fc95ab10f520d777ab55cab5706a7e7eb80abead4b9fb17cdb80ffdcb5")),
    .init(component: .dxmt, path: "wine/lib/wine/aarch64-windows/dxgi.dll",
      expected: .init(byteSize: 2408448, sha256: "2cf178707c4da65f8489f5cb3f12b4108390d75e8d6425b2fb020b956da2fb96")),
    .init(component: .dxmt, path: "wine/lib/wine/aarch64-windows/nvapi64.dll",
      expected: .init(byteSize: 2482176, sha256: "5be41672657f59f735c811f1677cd270ffcb1b80b1f74020c04882361cfeac0b")),
    .init(component: .dxmt, path: "wine/lib/wine/aarch64-windows/nvngx.dll",
      expected: .init(byteSize: 1998848, sha256: "8b6676ae4a903bb69b18665e7066830d155b244465b161e39d4fee2de215ddd9")),
    .init(component: .dxmt, path: "wine/lib/wine/aarch64-windows/winemetal.dll",
      expected: .init(byteSize: 126976, sha256: "c391a733c5d89a36704cb0b3c26c5418d8f75b60a9d98898a001fc7f56bd25f6")),
    .init(component: .dxmt, path: "wine/lib/wine/i386-windows/d3d10core.dll",
      expected: .init(byteSize: 1518197, sha256: "766898c9b753f1a6954acbb0214b1148f22ec17e4c677864ed1e6067938d39b0")),
    .init(component: .dxmt, path: "wine/lib/wine/i386-windows/d3d11.dll",
      expected: .init(byteSize: 5976095, sha256: "fe3e53aa41229a83e3d7bbc731d1daf66567f54d9aaa0d010e42f140ece2df39")),
    .init(component: .dxmt, path: "wine/lib/wine/i386-windows/dxgi.dll",
      expected: .init(byteSize: 1936564, sha256: "d684a8a3f5f42e97a02fa20edf683b2d89cce6a51178cd9b78e127373d1238f6")),
    .init(component: .dxmt, path: "wine/lib/wine/i386-windows/winemetal.dll",
      expected: .init(byteSize: 74304, sha256: "de86739f50bf29788bdfc276810369caf3bfe16d0453985d2191500c3e3ebc4a"))
  ]
}
