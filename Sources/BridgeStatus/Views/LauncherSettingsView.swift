import SwiftUI

struct LauncherSettingsView: View {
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

  var body: some View {
    Form {
      Section("原神启动") {
        Picker("显示方式", selection: $windowModeRaw) {
          ForEach(GameWindowMode.allCases) { mode in
            Text(mode.title).tag(mode.rawValue)
          }
        }
        Picker("分辨率", selection: $resolutionRaw) {
          ForEach(GameResolution.allCases) { resolution in
            Text(resolution.title).tag(resolution.rawValue)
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
    }
  }
}
