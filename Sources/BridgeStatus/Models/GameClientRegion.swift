import Foundation

enum GameClientRegion: String, CaseIterable, Identifiable, Sendable {
  case china, global
  var id: String { rawValue }
  var title: String { self == .china ? "国服" : "国际服" }
  var enginePort: UInt16 { self == .china ? 19223 : 19224 }
  var engineDirectory: String { self == .china ? "Installer" : "Installer-Global" }
  static let legacyEngineVersion = "1.18.0.380"
  static let legacyEngineExecutablePath = "drive_c/MacGameBridge/miHoYo Launcher/" + legacyEngineVersion + "/HYP.exe"
  var engineVersion: String { self == .china ? Self.legacyEngineVersion : "1.20.1.392" }
  // HoYoPlay removes older version folders on startup. Keep the new global
  // binaries outside the legacy launcher's directory, in the same Wine prefix.
  var engineInstallPath: String {
    "drive_c/MacGameBridge/" + (self == .china ? "miHoYo Launcher" : "HoYoPlay Global")
  }
  var engineExecutablePath: String { engineInstallPath + "/" + engineVersion + "/HYP.exe" }
  var frontendHost: String { self == .china ? "hyp-api.mihoyo.com" : "sg-hyp-api.hoyoverse.com" }
  var engineDownloadURL: URL {
    URL(string: self == .china
      ? "https://hyp-webstatic.mihoyo.com/hyp-client/miHoYoLauncher_1.18.exe"
      : "https://download-porter.hoyoverse.com/download-porter/2026/11/27/VYTpXlbWo8_1.20.1.392_1_0_hyp_hoyoverse_prod_202611031554_CDEphjwx.exe")!
  }
  var engineByteSize: Int { self == .china ? 209_837_072 : 204_838_832 }
  var engineSHA256: String { self == .china
    ? "674ff7201b42058cd569889ccbdc15cdd97709b1442876757a0f81785d716517"
    : "03b3ab79cab39ca5ae9754ef46cf23fbd06f05ed78fa760b1b50a5cf06bd551c" }
}

extension MiHoYoGame {
  static let navigationGames: [Self] = [.genshin, .starRail, .zenlessZoneZero, .honkaiImpact3, .petitPlanet]
  var region: GameClientRegion {
    switch self {
    case .genshin, .starRail, .zenlessZoneZero, .honkaiImpact3, .petitPlanet: .china
    default: .global
    }
  }
  var baseGame: Self {
    switch self {
    case .genshin, .genshinGlobal: .genshin
    case .starRail, .starRailGlobal: .starRail
    case .zenlessZoneZero, .zenlessZoneZeroGlobal: .zenlessZoneZero
    case .honkaiImpact3, .honkaiImpact3Global: .honkaiImpact3
    case .petitPlanet, .petitPlanetGlobal: .petitPlanet
    }
  }
  func client(in region: GameClientRegion) -> Self {
    if region == .china { return baseGame }
    switch self {
    case .genshin, .genshinGlobal: return .genshinGlobal
    case .starRail, .starRailGlobal: return .starRailGlobal
    case .zenlessZoneZero, .zenlessZoneZeroGlobal: return .zenlessZoneZeroGlobal
    case .honkaiImpact3, .honkaiImpact3Global: return .honkaiImpact3Global
    case .petitPlanet, .petitPlanetGlobal: return .petitPlanetGlobal
    }
  }
  var clientTitle: String { "\(title) · \(regionDescription)" }
  var officialBiz: String {
    let family: String = switch self {
    case .genshin, .genshinGlobal: "hk4e"
    case .starRail, .starRailGlobal: "hkrpg"
    case .zenlessZoneZero, .zenlessZoneZeroGlobal: "nap"
    case .honkaiImpact3, .honkaiImpact3Global: "bh3"
    case .petitPlanet, .petitPlanetGlobal: "hyg"
    }
    return family + (region == .china ? "_cn" : "_global")
  }
  // HoYoPlay separates HI3's regional distributions into packages under one biz.
  var officialPackage: String { self == .honkaiImpact3Global ? "glb_official" : "" }
  var regionDescription: String { self == .honkaiImpact3Global ? "国际服（欧美）" : region.title }
  func rememberedClient(defaults: UserDefaults = .standard) -> Self {
    client(in: GameClientRegion(rawValue: defaults.string(forKey: "games.\(baseGame.rawValue).selectedRegion") ?? "") ?? .china)
  }
  func rememberRegion(defaults: UserDefaults = .standard) {
    defaults.set(region.rawValue, forKey: "games.\(baseGame.rawValue).selectedRegion")
  }
}
