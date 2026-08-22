import SwiftUI

struct LauncherSettingsView: View {
  @State private var resolutionOptions = GameResolutionCatalog.available
  @AppStorage(LauncherPreferenceKeys.windowMode)
  private var windowModeRaw = GameWindowMode.windowed.rawValue
  @AppStorage(LauncherPreferenceKeys.resolution)
  private var resolutionRaw = GameResolution.balanced.rawValue
  @AppStorage(LauncherPreferenceKeys.textLanguage)
  private var textLanguageRaw = GameTextLanguage.simplifiedChinese.rawValue
  @AppStorage(LauncherPreferenceKeys.voiceLanguage)
  private var voiceLanguageRaw = GameVoiceLanguage.simplifiedChinese.rawValue
  @AppStorage(LauncherPreferenceKeys.hideAfterLaunch)
  private var hideAfterLaunch = true
  @AppStorage(LauncherPreferenceKeys.fpsUnlockMode)
  private var fpsUnlockModeRaw = GameFPSUnlockMode.disabled.rawValue
  @AppStorage(LauncherPreferenceKeys.detailedWineLoggingEnabled)
  private var detailedWineLoggingEnabled = false
  @AppStorage(LauncherPreferenceKeys.metalHUDEnabled)
  private var metalHUDEnabled = false
  @AppStorage(LauncherPreferenceKeys.automaticDXMTFallbackEnabled)
  private var automaticDXMTFallbackEnabled = true

  var body: some View {
    Form {
      Section("原神启动") {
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
        Toggle("启动后隐藏 MacGameBridge", isOn: $hideAfterLaunch)
      }

      Section {
        Text("这些设置会在每次启动前自动写入独立 Wine 前缀，不修改 macOS 的系统语言。")
          .font(.caption)
          .foregroundStyle(.secondary)
      }

      Section {
        Picker("解除帧率上限", selection: $fpsUnlockModeRaw) {
          ForEach(GameFPSUnlockMode.allCases) { mode in
            Text(mode.title).tag(mode.rawValue)
          }
        }
        Toggle("记录详细 Wine 诊断日志", isOn: $detailedWineLoggingEnabled)
        Toggle("显示 Metal 性能 HUD", isOn: $metalHUDEnabled)
        Toggle("GPTK 启动失败时自动回退 DXMT", isOn: $automaticDXMTFallbackEnabled)
        LabeledContent("Steam 兼容入口", value: "已启用（当前必需）")
      } header: {
        Text("实验功能")
      } footer: {
        Text("解帧会修改当次游戏进程的帧率目标，可能带来额外功耗、掉帧或账号风险；游戏更新后特征不匹配时会安全失效。")
      }
    }
  }
}
