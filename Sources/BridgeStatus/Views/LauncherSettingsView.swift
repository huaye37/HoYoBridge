import SwiftUI

struct LauncherSettingsView: View {
  @ObservedObject var gptkRuntime: GPTKRuntimeService
  @ObservedObject var launcher: GameLaunchService
  @ObservedObject var runtimePreparer: RuntimePreparationService
  @State private var resolutionOptions: [GameResolutionOption] = []
  @AppStorage(LauncherPreferenceKeys.windowMode)
  private var windowModeRaw = GameWindowMode.windowed.rawValue
  @AppStorage(LauncherPreferenceKeys.resolution)
  private var resolutionRaw = GameResolution.balanced.rawValue
  @AppStorage(LauncherPreferenceKeys.graphicsProfile)
  private var graphicsProfileRaw = GameGraphicsProfile.balanced.rawValue
  @AppStorage(LauncherPreferenceKeys.textLanguage)
  private var textLanguageRaw = GameTextLanguage.simplifiedChinese.rawValue
  @AppStorage(LauncherPreferenceKeys.voiceLanguage)
  private var voiceLanguageRaw = GameVoiceLanguage.simplifiedChinese.rawValue
  @AppStorage(LauncherPreferenceKeys.hideAfterLaunch)
  private var hideAfterLaunch = true
  @AppStorage(LauncherPreferenceKeys.fpsUnlockMode)
  private var fpsUnlockModeRaw = GameFPSUnlockMode.disabled.rawValue
  @AppStorage(LauncherPreferenceKeys.metalHUDEnabled)
  private var metalHUDEnabled = false

  var body: some View {
    TabView {
      Tab("游戏", systemImage: "display") {
        Form {
          Section("画面") {
            Picker("显示方式", selection: $windowModeRaw) {
              ForEach(GameWindowMode.allCases) { mode in
                Text(mode.title).tag(mode.rawValue)
              }
            }
            Picker("分辨率", selection: $resolutionRaw) {
              ForEach(resolutionOptions) { option in
                Text(option.title).tag(option.resolution.rawValue)
              }
            }
            Picker("图形档位", selection: $graphicsProfileRaw) {
              ForEach(GameGraphicsProfile.allCases) { profile in
                Text(profile.title).tag(profile.rawValue)
              }
            }
          }
          Section("语言") {
            Picker("界面语言", selection: $textLanguageRaw) {
              ForEach(GameTextLanguage.allCases) { language in
                Text(language.title).tag(language.rawValue)
              }
            }
            Picker("语音语言", selection: $voiceLanguageRaw) {
              ForEach(GameVoiceLanguage.allCases) { language in
                Text(language.title).tag(language.rawValue)
              }
            }
          }
          Section {
            Toggle("启动后隐藏启动器", isOn: $hideAfterLaunch)
            Text("设置自动保存，下次启动游戏时生效。").font(.caption).foregroundStyle(.secondary)
          }
        }
        .formStyle(.grouped)
      }
      Tab("运行环境", systemImage: "shippingbox") {
        RuntimeSettingsView(
          gptkRuntime: gptkRuntime,
          isBusy: launcher.state.isBusy || launcher.state == .running
            || runtimePreparer.state == .preparing
        )
      }
      Tab("实验功能", systemImage: "testtube.2") {
        Form {
          Section {
            Toggle(
              "解锁至 120 FPS",
              isOn: Binding(
                get: { fpsUnlockModeRaw == GameFPSUnlockMode.fps120.rawValue },
                set: { fpsUnlockModeRaw = ($0 ? GameFPSUnlockMode.fps120 : .disabled).rawValue }
              ))
            Text("默认关闭。120 是目标上限，不保证达到；会增加负载，并可能导致兼容问题或账号风险。游戏更新后不匹配时保持默认帧率。")
              .font(.caption).foregroundStyle(.secondary)
          }
          Section {
            Toggle("显示 Metal HUD 面板", isOn: $metalHUDEnabled)
            Text("默认关闭。手动开启后，在游戏画面上显示 Metal 性能指标；下次启动生效。")
              .font(.caption).foregroundStyle(.secondary)
          }
        }
        .formStyle(.grouped)
      }
    }
    .padding(.top, 12)
    .task {
      resolutionOptions = GameResolutionCatalog.available
      if GameFPSUnlockMode(rawValue: fpsUnlockModeRaw) == nil {
        fpsUnlockModeRaw = GameFPSUnlockMode.disabled.rawValue
      }
    }
  }
}
