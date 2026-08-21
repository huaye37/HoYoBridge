import Foundation

enum GameCompatibilityProfile: String, Codable, Sendable {
  case genshinCN
  case unconfigured
}

struct GameLibraryItem: Identifiable, Hashable, Codable, Sendable {
  let id: String
  let title: String
  let subtitle: String
  let executablePath: String?
  let profile: GameCompatibilityProfile

  var isConfigured: Bool { profile == .genshinCN }

  static let genshinCN = Self(
    id: "genshin-cn",
    title: "原神",
    subtitle: "国服 · 7.0.0",
    executablePath: nil,
    profile: .genshinCN
  )
}

enum SidebarDestination: Hashable {
  case game(String)
  case tool(StatusSection)
}
