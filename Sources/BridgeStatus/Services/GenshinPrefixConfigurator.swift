import Foundation

enum GenshinPrefixConfigurationError: Error, Equatable {
  case invalidRegistry
  case commandFailed
}

enum GenshinGeneralDataEditor {
  static let valueName = "GENERAL_DATA_h2389025596"

  static func updatedBinaryHex(
    userRegistryText: String,
    textLanguage: GameTextLanguage,
    voiceLanguage: GameVoiceLanguage,
    graphicsProfile: GameGraphicsProfile
  ) throws -> String? {
    guard let marker = userRegistryText.range(of: "\"\(valueName)\"=hex:") else {
      return nil
    }

    let suffix = userRegistryText[marker.upperBound...]
    var payload = ""
    for (index, line) in suffix.split(separator: "\n", omittingEmptySubsequences: false)
      .enumerated()
    {
      if index > 0, !line.hasPrefix("  ") { break }
      payload.append(contentsOf: line)
    }

    let expression = try NSRegularExpression(pattern: "(?i)(?<![0-9a-f])[0-9a-f]{2}(?![0-9a-f])")
    let fullRange = NSRange(payload.startIndex..<payload.endIndex, in: payload)
    let bytes = expression.matches(in: payload, range: fullRange).compactMap { match -> UInt8? in
      guard let range = Range(match.range, in: payload) else { return nil }
      return UInt8(payload[range], radix: 16)
    }
    guard !bytes.isEmpty else { throw GenshinPrefixConfigurationError.invalidRegistry }

    var data = Data(bytes)
    if data.last == 0 { data.removeLast() }
    guard
      var object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    else {
      throw GenshinPrefixConfigurationError.invalidRegistry
    }
    object["deviceLanguageType"] = textLanguage.gameValue
    object["deviceVoiceLanguageType"] = voiceLanguage.gameValue
    if graphicsProfile == .balanced {
      try applyBalancedGraphics(to: &object)
    }

    var updated = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    updated.append(0)
    return updated.map { String(format: "%02x", $0) }.joined()
  }

  private static func applyBalancedGraphics(to object: inout [String: Any]) throws {
    let settings = [
      1: 2,  // 60 FPS
      2: 3,  // 1.0 internal render scale
      3: 2,  // low shadows
      4: 3,  // medium visual effects
      5: 3,  // medium SFX
      6: 3,  // medium environment detail
      7: 1,  // game VSync off; DXMT owns frame pacing
      8: 3,  // antialiasing enabled
      9: 1,  // volumetric fog off
      10: 1,  // reflections off
      11: 1,  // motion blur off
      12: 2,  // bloom on
      13: 1,  // low crowd density
      15: 2,  // medium subsurface scattering
      16: 1,  // teammate effects reduced
      17: 3,  // 4x anisotropic filtering
    ]

    let existingGraphics = (object["graphicsData"] as? String)
      .flatMap { $0.data(using: .utf8) }
      .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    let version = existingGraphics?["volatileVersion"] as? String ?? "CNRELWin7.0.0"
    let grades = settings.keys.sorted().map { key in
      ["key": key, "value": settings[key] ?? 1]
    }
    let graphics: [String: Any] = [
      "currentVolatielGrade": -1,
      "customVolatileGrades": grades,
      "volatileVersion": version,
    ]
    object["graphicsData"] = String(
      decoding: try JSONSerialization.data(withJSONObject: graphics, options: [.sortedKeys]),
      as: UTF8.self
    )

    let perfItems = settings.keys.sorted().map { key in
      [
        "entryType": key,
        "index": (settings[key] ?? 1) - 1,
        "itemVersion": version,
      ] as [String: Any]
    }
    let performance: [String: Any] = [
      "saveItems": perfItems,
      "truePortedFromGraphicData": true,
      "portedVersion": version,
      "volatileUpgradeVersion": 0,
      "portedFromGraphicData": false,
    ]
    object["globalPerfData"] = String(
      decoding: try JSONSerialization.data(withJSONObject: performance, options: [.sortedKeys]),
      as: UTF8.self
    )
    object["motionBlur"] = false
  }
}

struct GenshinPrefixConfigurator: Sendable {
  private let gameRegistryKey = "HKCU\\Software\\miHoYo\\原神"

  func prepare(paths: GameRuntimePaths, preferences: GameLaunchPreferences) throws {
    try run(paths.wineserver, ["-k"], paths: paths, requireSuccess: false)
    try run(paths.wineserver, ["-w"], paths: paths)

    try setString(
      "LocaleName", value: "zh-CN", key: "HKCU\\Control Panel\\International", paths: paths)
    try setString(
      "Locale", value: "00000804", key: "HKCU\\Control Panel\\International", paths: paths)
    try setString(
      "sLanguage", value: "CHS", key: "HKCU\\Control Panel\\International", paths: paths)
    try setString(
      "sCountry", value: "China", key: "HKCU\\Control Panel\\International", paths: paths)
    try setString("iCountry", value: "86", key: "HKCU\\Control Panel\\International", paths: paths)

    let fullScreen = preferences.windowMode == .fullScreen ? 1 : 0
    if preferences.graphicsProfile == .balanced {
      try setDword("UnityGraphicsQuality_h1669003810", value: 2, key: gameRegistryKey, paths: paths)
    }
    try setDword(
      "Screenmanager Is Fullscreen mode_h3981298716",
      value: fullScreen,
      key: gameRegistryKey,
      paths: paths
    )
    try setDword(
      "Screenmanager Resolution Width_h182942802",
      value: preferences.resolution.width,
      key: gameRegistryKey,
      paths: paths
    )
    try setDword(
      "Screenmanager Resolution Height_h2627697771",
      value: preferences.resolution.height,
      key: gameRegistryKey,
      paths: paths
    )
    try setBinary(
      "MIHOYOSDK_CURRENT_LANGUAGE_h2559149783",
      value: Data("zh-cn\0".utf8).map { String(format: "%02x", $0) }.joined(),
      key: gameRegistryKey,
      paths: paths
    )

    let userRegistry = paths.prefix.appending(path: "user.reg")
    if let text = try? String(contentsOf: userRegistry, encoding: .utf8),
      let generalData = try GenshinGeneralDataEditor.updatedBinaryHex(
        userRegistryText: text,
        textLanguage: preferences.textLanguage,
        voiceLanguage: preferences.voiceLanguage,
        graphicsProfile: preferences.graphicsProfile
      )
    {
      try setBinary(
        GenshinGeneralDataEditor.valueName, value: generalData, key: gameRegistryKey, paths: paths)
    }

    try run(paths.wineserver, ["-w"], paths: paths)
  }

  func stop(paths: GameRuntimePaths) throws {
    try run(paths.wineserver, ["-k"], paths: paths, requireSuccess: false)
    try run(paths.wineserver, ["-w"], paths: paths)
  }

  private func setString(_ name: String, value: String, key: String, paths: GameRuntimePaths) throws
  {
    try regAdd(name, type: "REG_SZ", value: value, key: key, paths: paths)
  }

  private func setDword(_ name: String, value: Int, key: String, paths: GameRuntimePaths) throws {
    try regAdd(name, type: "REG_DWORD", value: String(value), key: key, paths: paths)
  }

  private func setBinary(_ name: String, value: String, key: String, paths: GameRuntimePaths) throws
  {
    try regAdd(name, type: "REG_BINARY", value: value, key: key, paths: paths)
  }

  private func regAdd(
    _ name: String,
    type: String,
    value: String,
    key: String,
    paths: GameRuntimePaths
  ) throws {
    try run(
      paths.wine,
      ["reg", "add", key, "/v", name, "/t", type, "/d", value, "/f"],
      paths: paths
    )
  }

  private func run(
    _ executable: URL,
    _ arguments: [String],
    paths: GameRuntimePaths,
    requireSuccess: Bool = true
  ) throws {
    let process = Process()
    process.executableURL = executable
    process.arguments = arguments
    process.environment = launchEnvironment(paths: paths)
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    if requireSuccess, process.terminationStatus != 0 {
      throw GenshinPrefixConfigurationError.commandFailed
    }
  }

  private func launchEnvironment(paths: GameRuntimePaths) -> [String: String] {
    var environment = ProcessInfo.processInfo.environment
    environment["WINEPREFIX"] = paths.prefix.path
    environment["LANG"] = "zh_CN.UTF-8"
    environment["LC_ALL"] = "zh_CN.UTF-8"
    return environment
  }
}
