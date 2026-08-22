import Foundation

enum LauncherPreferenceKeys {
  static let windowMode = "launcher.windowMode"
  static let resolution = "launcher.resolution"
  static let graphicsProfile = "launcher.graphicsProfile"
  static let textLanguage = "launcher.textLanguage"
  static let voiceLanguage = "launcher.voiceLanguage"
  static let hideAfterLaunch = "launcher.hideAfterLaunch"
  static let graphicsBackend = "launcher.graphicsBackend"
  static let fpsUnlockMode = "launcher.experimental.fpsUnlockMode"
  static let detailedWineLoggingEnabled = "launcher.experimental.detailedWineLoggingEnabled"
  static let metalHUDEnabled = "launcher.experimental.metalHUDEnabled"
  static let automaticDXMTFallbackEnabled = "launcher.experimental.automaticDXMTFallbackEnabled"
}

enum GameGraphicsBackend: String, CaseIterable, Identifiable, Sendable {
  case dxmt
  case gptk4

  var id: Self { self }

  var title: String {
    switch self {
    case .dxmt: "DXMT 0.80（已验证）"
    case .gptk4: "GPTK 4 / D3DMetal（实验）"
    }
  }
}

enum GameFPSUnlockMode: String, CaseIterable, Identifiable, Sendable {
  case disabled
  case fps120
  case fps144

  var id: Self { self }

  var title: String {
    switch self {
    case .disabled: "关闭（60 FPS）"
    case .fps120: "120 FPS（实验）"
    case .fps144: "144 FPS（实验）"
    }
  }

  var targetFPS: Int? {
    switch self {
    case .disabled: nil
    case .fps120: 120
    case .fps144: 144
    }
  }
}

enum GameGraphicsProfile: String, CaseIterable, Identifiable, Sendable {
  case balanced
  case preserve

  var id: Self { self }

  var title: String {
    switch self {
    case .balanced: "平衡性能（推荐）"
    case .preserve: "保留游戏设置"
    }
  }
}

enum GameWindowMode: String, CaseIterable, Identifiable, Sendable {
  case windowed
  case fullScreen

  var id: Self { self }

  var title: String {
    switch self {
    case .windowed: "窗口模式"
    case .fullScreen: "全屏模式"
    }
  }
}

enum GameResolution: String, CaseIterable, Identifiable, Sendable {
  case compact = "1280x720"
  case balanced = "1600x900"
  case large = "1920x1080"
  case native = "2560x1440"

  var id: Self { self }

  var width: Int {
    Int(rawValue.split(separator: "x")[0]) ?? 1600
  }

  var height: Int {
    Int(rawValue.split(separator: "x")[1]) ?? 900
  }

  var title: String { rawValue.replacingOccurrences(of: "x", with: " × ") }
}

enum GameTextLanguage: String, CaseIterable, Identifiable, Sendable {
  case simplifiedChinese = "zh-CN"
  case english = "en-US"

  var id: Self { self }

  var title: String {
    switch self {
    case .simplifiedChinese: "简体中文"
    case .english: "English"
    }
  }

  var gameValue: Int {
    switch self {
    case .simplifiedChinese: 2
    case .english: 1
    }
  }
}

enum GameVoiceLanguage: String, CaseIterable, Identifiable, Sendable {
  case simplifiedChinese = "zh-CN"
  case english = "en-US"
  case japanese = "ja-JP"
  case korean = "ko-KR"

  var id: Self { self }

  var title: String {
    switch self {
    case .simplifiedChinese: "汉语"
    case .english: "英语"
    case .japanese: "日语"
    case .korean: "韩语"
    }
  }

  var gameValue: Int {
    switch self {
    case .simplifiedChinese: 0
    case .english: 1
    case .japanese: 2
    case .korean: 3
    }
  }
}

struct GameLaunchPreferences: Equatable, Sendable {
  let graphicsBackend: GameGraphicsBackend
  let windowMode: GameWindowMode
  let resolution: GameResolution
  let graphicsProfile: GameGraphicsProfile
  let textLanguage: GameTextLanguage
  let voiceLanguage: GameVoiceLanguage
  let hideAfterLaunch: Bool
  let fpsUnlockMode: GameFPSUnlockMode
  let detailedWineLoggingEnabled: Bool
  let metalHUDEnabled: Bool
  let automaticDXMTFallbackEnabled: Bool

  static let recommended = Self(
    graphicsBackend: .dxmt,
    windowMode: .windowed,
    resolution: .balanced,
    graphicsProfile: .balanced,
    textLanguage: .simplifiedChinese,
    voiceLanguage: .simplifiedChinese,
    hideAfterLaunch: true,
    fpsUnlockMode: .disabled,
    detailedWineLoggingEnabled: false,
    metalHUDEnabled: false,
    automaticDXMTFallbackEnabled: true
  )

  func usingGraphicsBackend(_ backend: GameGraphicsBackend) -> Self {
    Self(
      graphicsBackend: backend,
      windowMode: windowMode,
      resolution: resolution,
      graphicsProfile: graphicsProfile,
      textLanguage: textLanguage,
      voiceLanguage: voiceLanguage,
      hideAfterLaunch: hideAfterLaunch,
      fpsUnlockMode: fpsUnlockMode,
      detailedWineLoggingEnabled: detailedWineLoggingEnabled,
      metalHUDEnabled: metalHUDEnabled,
      automaticDXMTFallbackEnabled: automaticDXMTFallbackEnabled
    )
  }
}
