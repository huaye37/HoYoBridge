import Foundation

enum GameClientRegion: String, CaseIterable, Identifiable, Sendable {
  case china, global
  var id: String { rawValue }
  var title: String { self == .china ? "国服" : "国际服" }
  var enginePort: UInt16 { self == .china ? 19223 : 19224 }
  var engineDirectory: String { self == .china ? "Installer" : "Installer-Global" }
  var frontendHost: String { self == .china ? "hyp-api.mihoyo.com" : "sg-hyp-api.hoyoverse.com" }
  var engineDownloadURL: URL {
    URL(string: self == .china
      ? "https://hyp-webstatic.mihoyo.com/hyp-client/miHoYoLauncher_1.18.exe"
      : "https://download-porter.hoyoverse.com/download-porter/2026/09/03/VYTpXlbWo8_1.18.0.380_1_0_hyp_hoyoverse_prod_202608121905_ULWMhGsg.exe")!
  }
  var engineByteSize: Int { self == .china ? 209_837_072 : 203_175_872 }
  var engineSHA256: String { self == .china
    ? "674ff7201b42058cd569889ccbdc15cdd97709b1442876757a0f81785d716517"
    : "c15852937fb9f3a3f66646df5ba4c8fdb08e9611d2bf42a3bd87ea71294a751c" }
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
