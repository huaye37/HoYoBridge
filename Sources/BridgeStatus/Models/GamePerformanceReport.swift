import Foundation

struct GamePerformanceReport: Equatable, Sendable {
  let graphicsProfile: String
  let resolution: String
  let durationSeconds: Int
  let sampleCount: Int
  let peakMemoryBytes: UInt64
  let averageMemoryBytes: UInt64
  let averageCPUPercent: Double
  let maximumCPUPercent: Double
  let maximumProcessCount: Int
  let shaderLoadCount: Int
  let streamOutputWarningCount: Int

  var durationText: String {
    let minutes = durationSeconds / 60
    let seconds = durationSeconds % 60
    return "\(minutes) 分 \(seconds) 秒"
  }

  var peakMemoryText: String { Self.bytes(peakMemoryBytes) }
  var averageMemoryText: String { Self.bytes(averageMemoryBytes) }

  var assessmentTitle: String {
    if peakMemoryBytes >= 5 * 1_073_741_824 {
      return "内存仍然偏高"
    }
    if shaderLoadCount > 0 || streamOutputWarningCount > 0 {
      return "内存受控，掉帧仍需继续优化"
    }
    return "本轮运行负载稳定"
  }

  var assessmentDetail: String {
    var findings: [String] = []
    if peakMemoryBytes >= 5 * 1_073_741_824 {
      findings.append("兼容层峰值超过 5 GB")
    }
    if shaderLoadCount > 0 {
      findings.append("游戏仍提交了 \(shaderLoadCount) 次 shader load")
    }
    if streamOutputWarningCount > 0 {
      findings.append("DXMT 出现 \(streamOutputWarningCount) 次 stream-output 兼容警告")
    }
    return findings.isEmpty ? "未发现新的明显异常；帧时间仍需图形后端采样确认。" : findings.joined(separator: "；") + "。"
  }

  private static func bytes(_ value: UInt64) -> String {
    String(format: "%.1f GB", Double(value) / 1_073_741_824)
  }
}

enum GamePerformanceReportParser {
  static func parse(launcherLog: String, gameLog: String?) -> GamePerformanceReport? {
    var graphicsProfile = "unknown"
    var resolution = "unknown"
    var sampleCount = 0
    var elapsedSeconds = 0
    var peakMemoryBytes: UInt64 = 0
    var memorySum = 0.0
    var cpuSum = 0.0
    var maximumCPU = 0.0
    var maximumProcessCount = 0
    var streamOutputWarnings = 0

    for line in launcherLog.split(separator: "\n") {
      let text = String(line)
      if text.hasPrefix("MGB_CONFIG ") {
        let fields = keyValues(text)
        graphicsProfile = fields["graphics"] ?? graphicsProfile
        resolution = fields["resolution"] ?? resolution
      } else if text.hasPrefix("MGB_PERF ") {
        let fields = keyValues(text)
        guard let memory = fields["rss_bytes"].flatMap(UInt64.init),
          let cpu = fields["cpu_percent"].flatMap(Double.init),
          let processes = fields["processes"].flatMap(Int.init)
        else { continue }
        sampleCount += 1
        peakMemoryBytes = max(peakMemoryBytes, memory)
        if let reportedPeak = fields["peak_rss_bytes"].flatMap(UInt64.init) {
          peakMemoryBytes = max(peakMemoryBytes, reportedPeak)
        }
        if let reportedElapsed = fields["elapsed_seconds"].flatMap(Int.init) {
          elapsedSeconds = max(elapsedSeconds, reportedElapsed)
        }
        memorySum += Double(memory)
        cpuSum += cpu
        maximumCPU = max(maximumCPU, cpu)
        maximumProcessCount = max(maximumProcessCount, processes)
      }
      if text.contains("Emulate stream output") {
        streamOutputWarnings += 1
      }
    }

    guard sampleCount > 0 else { return nil }
    let shaderLoadCount =
      gameLog?.split(separator: "\n")
      .count(where: { $0.hasPrefix("submit shader load ") }) ?? 0
    return GamePerformanceReport(
      graphicsProfile: graphicsProfile,
      resolution: resolution,
      durationSeconds: max(elapsedSeconds, sampleCount * 2),
      sampleCount: sampleCount,
      peakMemoryBytes: peakMemoryBytes,
      averageMemoryBytes: UInt64(memorySum / Double(sampleCount)),
      averageCPUPercent: cpuSum / Double(sampleCount),
      maximumCPUPercent: maximumCPU,
      maximumProcessCount: maximumProcessCount,
      shaderLoadCount: shaderLoadCount,
      streamOutputWarningCount: streamOutputWarnings
    )
  }

  private static func keyValues(_ line: String) -> [String: String] {
    var result: [String: String] = [:]
    for component in line.split(separator: " ").dropFirst() {
      guard let separator = component.firstIndex(of: "=") else { continue }
      let key = String(component[..<separator])
      let value = String(component[component.index(after: separator)...])
      guard !key.isEmpty, !value.isEmpty else { continue }
      result[key] = value
    }
    return result
  }
}

enum GamePerformanceReportLoader {
  static func latest(paths: GameRuntimePaths) -> GamePerformanceReport? {
    let manager = FileManager.default
    guard
      let logs = try? manager.contentsOfDirectory(
        at: paths.diagnosticsDirectory,
        includingPropertiesForKeys: [.contentModificationDateKey],
        options: [.skipsHiddenFiles]
      )
    else { return nil }
    let launcherLogURL =
      logs
      .filter { $0.lastPathComponent.hasPrefix("launcher-") && $0.pathExtension == "log" }
      .max { left, right in
        modificationDate(left) < modificationDate(right)
      }
    guard let launcherLogURL,
      let launcherLog = try? String(contentsOf: launcherLogURL, encoding: .utf8)
    else { return nil }
    let gameLog = gameOutputLogURL(prefix: paths.prefix)
      .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    return GamePerformanceReportParser.parse(launcherLog: launcherLog, gameLog: gameLog)
  }

  private static func modificationDate(_ url: URL) -> Date {
    (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
      ?? .distantPast
  }

  private static func gameOutputLogURL(prefix: URL) -> URL? {
    let users = prefix.appending(path: "drive_c/users", directoryHint: .isDirectory)
    guard
      let userDirectories = try? FileManager.default.contentsOfDirectory(
        at: users,
        includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles]
      )
    else { return nil }
    return userDirectories.lazy
      .map {
        $0.appending(
          path: "AppData/LocalLow/miHoYo/原神/output_log.txt",
          directoryHint: .notDirectory
        )
      }
      .first(where: { FileManager.default.fileExists(atPath: $0.path) })
  }
}
