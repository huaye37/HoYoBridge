import Foundation

enum GameRuntimePathError: Error, Equatable {
  case projectNotFound
  case runtimeNotFound
  case gameNotFound
}

struct GameRuntimePaths: Equatable, Sendable {
  let projectRoot: URL
  let runtimeRoot: URL
  let prefix: URL
  let gameExecutable: URL

  var wine: URL { runtimeRoot.appending(path: "wine/bin/wine") }
  var wineserver: URL { runtimeRoot.appending(path: "wine/bin/wineserver") }
  var diagnosticsDirectory: URL {
    projectRoot.appending(path: "LocalRuntimes/Diagnostics", directoryHint: .isDirectory)
  }

  var windowsGamePath: String {
    "Z:" + gameExecutable.path.replacingOccurrences(of: "/", with: "\\")
  }

  var isRuntimeReady: Bool {
    FileManager.default.isExecutableFile(atPath: wine.path)
      && FileManager.default.isExecutableFile(atPath: wineserver.path)
      && FileManager.default.fileExists(atPath: prefix.path)
  }

  var isGameReady: Bool {
    FileManager.default.fileExists(atPath: gameExecutable.path)
  }

  static func resolve(
    environment: [String: String] = ProcessInfo.processInfo.environment,
    bundleURL: URL = Bundle.main.bundleURL,
    currentDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
  ) throws -> Self {
    let projectRoot = try locateProjectRoot(
      environment: environment,
      bundleURL: bundleURL,
      currentDirectory: currentDirectory
    )
    let runtimeRoot = projectRoot.appending(
      path: "LocalRuntimes/Active/genshin-cn-crossover11-steam",
      directoryHint: .isDirectory
    )
    let prefix = projectRoot.appending(
      path: "LocalRuntimes/Prefixes/genshin-cn-7.0.0-crossover11-steam",
      directoryHint: .isDirectory
    )
    let gameRoot: URL
    if let override = environment["MGB_GENSHIN_CN_HOME"], !override.isEmpty {
      gameRoot = URL(fileURLWithPath: override, isDirectory: true)
    } else {
      gameRoot = FileManager.default.homeDirectoryForCurrentUser.appending(
        path: "Games/MacGameBridge/Genshin Impact",
        directoryHint: .isDirectory
      )
    }

    let paths = Self(
      projectRoot: projectRoot,
      runtimeRoot: runtimeRoot,
      prefix: prefix,
      gameExecutable: gameRoot.appending(path: "YuanShen.exe")
    )
    guard paths.isRuntimeReady else { throw GameRuntimePathError.runtimeNotFound }
    guard paths.isGameReady else { throw GameRuntimePathError.gameNotFound }
    return paths
  }

  private static func locateProjectRoot(
    environment: [String: String],
    bundleURL: URL,
    currentDirectory: URL
  ) throws -> URL {
    var candidates: [URL] = []
    if let override = environment["MGB_PROJECT_ROOT"], !override.isEmpty {
      candidates.append(URL(fileURLWithPath: override, isDirectory: true))
    }
    candidates.append(bundleURL)
    candidates.append(currentDirectory)

    for candidate in candidates {
      var cursor = candidate
      if !cursor.hasDirectoryPath {
        cursor.deleteLastPathComponent()
      }
      for _ in 0..<8 {
        let package = cursor.appending(path: "Package.swift")
        let runtime = cursor.appending(path: "LocalRuntimes")
        if FileManager.default.fileExists(atPath: package.path),
          FileManager.default.fileExists(atPath: runtime.path)
        {
          return cursor.standardizedFileURL
        }
        let parent = cursor.deletingLastPathComponent()
        guard parent.path != cursor.path else { break }
        cursor = parent
      }
    }
    throw GameRuntimePathError.projectNotFound
  }
}
