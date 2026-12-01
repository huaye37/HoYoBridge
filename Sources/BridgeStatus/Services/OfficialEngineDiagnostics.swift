import Foundation
import OSLog
import Darwin

@MainActor
final class OfficialEngineDiagnostics {
  private let logger = Logger(subsystem: "cn.yeutech.MacGameBridge", category: "OfficialEngine")
  private let log: DiagnosticEngineLog
  var url: URL { log.url }

  init(storageRoot: URL = GameRuntimePaths.userStorageRoot) {
    log = DiagnosticEngineLog(storageRoot: storageRoot)
  }

  /// Callers supply fixed event identifiers and numeric results, never raw engine payloads.
  func record(_ event: String, code: Int32 = 0) {
    guard DiagnosticEngineEvent.known(event) != nil else { return }
    logger.notice("event=\(event, privacy: .public) code=\(code, privacy: .public)")
    if !log.append(event, code: code) { logger.error("diagnostic_file_write_failed") }
  }

  static func portIsOccupied(_ port: UInt16) -> Bool {
    let descriptor = socket(AF_INET, SOCK_STREAM, 0)
    guard descriptor >= 0 else { return true }
    defer { close(descriptor) }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = port.bigEndian
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    return withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
      }
    }
  }
}
