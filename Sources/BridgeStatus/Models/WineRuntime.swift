import Foundation

/// Only pinned combinations supported by the launcher. Absence of an override means automatic.
enum WineRuntime: String, CaseIterable, Sendable {
  case crossover = "cx11"
  case wine118
  case wine1122 = "wine1122-arm64"
  case wine12 = "wine12rc3-arm64"

  var isARM: Bool { self == .wine1122 || self == .wine12 }
  var name: String {
    switch self {
    case .crossover: "CrossOver 11.0-1"
    case .wine118: "Wine 11.8"
    case .wine1122: "Wine 11.22 ARM64"
    case .wine12: "Wine 12.0-rc3 ARM64"
    }
  }
  var dxmtVersion: String { isARM ? "0.81" : "0.80" }
  var description: String { "\(name) + DXMT \(dxmtVersion)" }
  var archive: DownloadableRuntimeAsset {
    switch self {
    case .crossover: RuntimeDownloadCatalog.wine
    case .wine118: RuntimeDownloadCatalog.planetWine
    case .wine1122: RuntimeDownloadCatalog.arm1122
    case .wine12: RuntimeDownloadCatalog.arm12
    }
  }
  var dxmt: DownloadableRuntimeAsset { isARM ? RuntimeDownloadCatalog.armDXMT : RuntimeDownloadCatalog.dxmt }
  var folder: String { "isolated-\(rawValue)-dxmt\(isARM ? "081" : "080")-v1" }

  static func key(_ game: MiHoYoGame) -> String { "games.\(game.rawValue).wineRuntime" }

  func supports(_ game: MiHoYoGame, os: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> Bool {
    // Star Rail's managed launcher currently ships the x86 companion only.
    !isARM || (game.baseGame != .starRail && (os.majorVersion > 26 || (os.majorVersion == 26 && os.minorVersion >= 4)))
  }

  static func fixed(for game: MiHoYoGame, defaults: UserDefaults = .standard) -> Self? {
    guard let value = defaults.string(forKey: key(game)), let runtime = Self(rawValue: value),
      runtime.supports(game) else { return nil }
    return runtime
  }

  static func available(for game: MiHoYoGame) -> [Self] { allCases.filter { $0.supports(game) } }

  func instance(_ id: String) -> String {
    self == .crossover ? id : id + "-" + rawValue
  }
}
