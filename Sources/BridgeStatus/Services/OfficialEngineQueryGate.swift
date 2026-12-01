import Foundation

/// Each region has one reader for a query/reply socket. MainActor alone is not a lock across await.
@MainActor
final class OfficialEngineQueryGate {
  private var occupied = false
  private var waiters: [(UUID, CheckedContinuation<Void, Error>)] = []

  func run<T>(_ body: @MainActor () async throws -> T) async throws -> T {
    try Task.checkCancellation()
    if occupied {
      let id = UUID()
      try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in waiters.append((id, continuation)) }
      } onCancel: {
        Task { @MainActor in
          if let i = self.waiters.firstIndex(where: { $0.0 == id }) {
            self.waiters.remove(at: i).1.resume(throwing: CancellationError())
          }
        }
      }
    } else { occupied = true }
    defer {
      if waiters.isEmpty { occupied = false }
      else { waiters.removeFirst().1.resume() }
    }
    try Task.checkCancellation()
    return try await body()
  }
}
