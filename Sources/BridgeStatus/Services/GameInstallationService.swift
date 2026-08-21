import AppKit
import Foundation

enum GameInstallationState: Equatable {
  case checking
  case installed(version: String?)
  case notInstalled
  case resumable
  case installing(GameInstallationProgress)
  case cancelling
  case unavailable(String)
  case failed(String)
}

struct GameInstallationProgress: Equatable, Sendable {
  let fraction: Double
  let downloadedBytes: UInt64
  let totalBytes: UInt64
  let bytesPerSecond: UInt64
  let etaSeconds: Int?
}

enum GameInstallerOutputParser {
  static func progress(from line: String) -> GameInstallationProgress? {
    guard line.hasPrefix("PROGRESS ") else { return nil }
    let fields = keyValues(in: line)
    guard let percent = fields["percent"].flatMap(Double.init),
      let downloadedBytes = fields["downloaded"].flatMap(UInt64.init),
      let totalBytes = fields["total"].flatMap(UInt64.init),
      totalBytes > 0,
      downloadedBytes <= totalBytes,
      let bytesPerSecond = fields["bytes_per_second"].flatMap(UInt64.init),
      let rawETA = fields["eta_seconds"].flatMap(Int.init)
    else {
      return nil
    }
    return GameInstallationProgress(
      fraction: min(max(percent / 100, 0), 1),
      downloadedBytes: downloadedBytes,
      totalBytes: totalBytes,
      bytesPerSecond: bytesPerSecond,
      etaSeconds: rawETA >= 0 ? rawETA : nil
    )
  }

  static func completedVersion(from line: String) -> String? {
    guard line.hasPrefix("COMPLETE ") else { return nil }
    return keyValues(in: line)["version"]
  }

  private static func keyValues(in line: String) -> [String: String] {
    var result: [String: String] = [:]
    for component in line.split(separator: " ").dropFirst() {
      guard let separator = component.firstIndex(of: "=") else { continue }
      let key = String(component[..<separator])
      let value = String(component[component.index(after: separator)...])
      guard !key.isEmpty, !value.isEmpty, result[key] == nil else { continue }
      result[key] = value
    }
    return result
  }
}

@MainActor
final class GameInstallationService: ObservableObject {
  @Published private(set) var state: GameInstallationState = .checking
  @Published private(set) var targetURL: URL
  @Published private(set) var latestLogURL: URL?

  private var installationTask: Task<Void, Never>?
  private var process: Process?

  init() {
    targetURL = GameInstallLocationPreference.load() ?? Self.defaultTargetURL
    refresh()
  }

  func refresh(selectedLocation: InstallVolumeSelection? = nil) {
    guard installationTask == nil else { return }
    targetURL = Self.targetURL(for: selectedLocation)
    let executable = targetURL.appending(path: "YuanShen.exe")
    let marker = targetURL.appending(path: ".mgb-managed-cn-download")

    if FileManager.default.fileExists(atPath: executable.path) {
      GameInstallLocationPreference.save(targetURL)
      state = .installed(version: Self.installedVersion(at: marker))
      return
    }
    if Self.markerState(at: marker) == "downloading" {
      state = .resumable
      return
    }
    do {
      _ = try Self.resolveToolchain()
      state = .notInstalled
    } catch {
      state = .unavailable("此构建尚未包含可独立分发的下载组件")
    }
  }

  func startOrResume(selectedLocation: InstallVolumeSelection?) {
    guard installationTask == nil else { return }
    targetURL = Self.targetURL(for: selectedLocation)
    GameInstallLocationPreference.save(targetURL)
    state = .installing(
      GameInstallationProgress(
        fraction: 0,
        downloadedBytes: 0,
        totalBytes: DownloadSpacePlan.genshinOfficialCNInitialInstall.resourceCacheBytes,
        bytesPerSecond: 0,
        etaSeconds: nil
      ))

    installationTask = Task { [weak self] in
      guard let self else { return }
      do {
        let toolchain = try Self.resolveToolchain()
        let logURL = try Self.makeLogURL()
        latestLogURL = logURL
        let logHandle = try FileHandle(forWritingTo: logURL)
        defer { try? logHandle.close() }

        let pipe = Pipe()
        let child = Process()
        child.executableURL = toolchain.python
        child.arguments = [
          toolchain.script.path,
          "--target", targetURL.path,
          "--workers", "4",
        ]
        var environment = ProcessInfo.processInfo.environment
        environment["MGB_YAAGL_ROOT"] = toolchain.upstream.path
        environment["PYTHONUNBUFFERED"] = "1"
        if let pythonPackages = toolchain.pythonPackages {
          environment["PYTHONPATH"] = pythonPackages.path
          environment["PYTHONNOUSERSITE"] = "1"
        }
        child.environment = environment
        child.standardOutput = pipe
        child.standardError = pipe
        try child.run()
        process = child

        var completedVersion: String?
        for try await line in pipe.fileHandleForReading.bytes.lines {
          try Task.checkCancellation()
          if let bytes = "\(line)\n".data(using: .utf8) {
            try logHandle.write(contentsOf: bytes)
          }
          if let progress = GameInstallerOutputParser.progress(from: line) {
            state = .installing(progress)
          }
          if let version = GameInstallerOutputParser.completedVersion(from: line) {
            completedVersion = version
          }
        }
        child.waitUntilExit()
        process = nil
        try Task.checkCancellation()

        guard child.terminationStatus == 0,
          FileManager.default.fileExists(
            atPath: targetURL.appending(path: "YuanShen.exe").path)
        else {
          throw GameInstallationServiceError.installerFailed
        }
        state = .installed(version: completedVersion)
      } catch is CancellationError {
        process?.interrupt()
        process = nil
        state = .resumable
      } catch {
        process?.interrupt()
        process = nil
        state = .failed("安装没有完成，可以稍后继续")
      }
      installationTask = nil
    }
  }

  func cancel() {
    guard installationTask != nil else { return }
    state = .cancelling
    process?.interrupt()
    installationTask?.cancel()
  }

  func revealGameFolder() {
    NSWorkspace.shared.activateFileViewerSelecting([targetURL])
  }

  func openLatestLog() {
    guard let latestLogURL else { return }
    NSWorkspace.shared.open(latestLogURL)
  }

  private static let defaultTargetURL = FileManager.default.homeDirectoryForCurrentUser
    .appending(path: "Games/MacGameBridge/Genshin Impact", directoryHint: .isDirectory)

  private static func targetURL(for selection: InstallVolumeSelection?) -> URL {
    guard let selection else {
      return GameInstallLocationPreference.load() ?? defaultTargetURL
    }
    guard !selection.isDefaultPreview else { return defaultTargetURL }
    return selection.url.appending(path: "Genshin Impact", directoryHint: .isDirectory)
  }

  private static func markerState(at url: URL) -> String? {
    guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
    return text.split(separator: "\n").first(where: { $0.hasPrefix("state=") })
      .map { String($0.dropFirst("state=".count)) }
  }

  private static func installedVersion(at url: URL) -> String? {
    guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
    return text.split(separator: "\n").first(where: { $0.hasPrefix("version=") })
      .map { String($0.dropFirst("version=".count)) }
  }

  static func resolveToolchain(
    bundleResourceURL: URL? = Bundle.main.resourceURL,
    environment: [String: String] = ProcessInfo.processInfo.environment,
    currentDirectoryURL: URL = URL(
      fileURLWithPath: FileManager.default.currentDirectoryPath,
      isDirectory: true
    )
  ) throws -> GameInstallerToolchain {
    if let bundleResourceURL {
      let root = bundleResourceURL.appending(
        path: "GameDownloader",
        directoryHint: .isDirectory
      )
      let python = root.appending(path: "python/bin/python3.11")
      let script = root.appending(path: "download_genshin_cn_full.py")
      let upstream = root.appending(path: "upstream", directoryHint: .isDirectory)
      let pythonPackages = root.appending(path: "python-packages", directoryHint: .isDirectory)
      let marker = upstream.appending(path: ".mgb-pinned-upstream")
      if FileManager.default.isExecutableFile(atPath: python.path),
        FileManager.default.fileExists(atPath: script.path),
        FileManager.default.fileExists(atPath: pythonPackages.path),
        (try? String(contentsOf: marker, encoding: .utf8))
          == "revision=ca78abc29c2fc236261d088c6907d28cab6e9476\n"
      {
        return GameInstallerToolchain(
          python: python,
          pythonPackages: pythonPackages,
          script: script,
          upstream: upstream,
          isBundled: true
        )
      }
    }

    var candidates: [URL] = []
    if let override = environment["MGB_PROJECT_ROOT"], !override.isEmpty {
      candidates.append(URL(fileURLWithPath: override, isDirectory: true))
    }
    candidates.append(currentDirectoryURL)

    for candidate in candidates {
      var cursor = candidate.hasDirectoryPath ? candidate : candidate.deletingLastPathComponent()
      for _ in 0..<8 {
        let script = cursor.appending(path: "script/download_genshin_cn_full.py")
        let upstream = cursor.appending(
          path: "LocalRuntimes/Tools/YAAGL-ca78abc",
          directoryHint: .isDirectory
        )
        let python = upstream.appending(path: ".venv/bin/python")
        if FileManager.default.isExecutableFile(atPath: python.path),
          FileManager.default.fileExists(atPath: script.path),
          FileManager.default.fileExists(atPath: upstream.appending(path: ".git").path)
        {
          return GameInstallerToolchain(
            python: python,
            pythonPackages: nil,
            script: script,
            upstream: upstream,
            isBundled: false
          )
        }
        let parent = cursor.deletingLastPathComponent()
        guard parent.path != cursor.path else { break }
        cursor = parent
      }
    }
    throw GameInstallationServiceError.toolchainUnavailable
  }

  private static func makeLogURL() throws -> URL {
    let directory = FileManager.default.homeDirectoryForCurrentUser.appending(
      path: "Library/Logs/MacGameBridge",
      directoryHint: .isDirectory
    )
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyyMMdd-HHmmss"
    let url = directory.appending(
      path: "installer-\(formatter.string(from: Date())).log"
    )
    guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
      throw GameInstallationServiceError.logUnavailable
    }
    return url
  }
}

struct GameInstallerToolchain {
  let python: URL
  let pythonPackages: URL?
  let script: URL
  let upstream: URL
  let isBundled: Bool
}

enum GameInstallationServiceError: Error {
  case toolchainUnavailable
  case logUnavailable
  case installerFailed
}
