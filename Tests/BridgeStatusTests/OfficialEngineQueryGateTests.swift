import Foundation
import Testing
@testable import BridgeStatus

@MainActor
struct OfficialEngineQueryGateTests {
  @Test func throwingReaderAndCancelledWaiterNeverConsumeTheNextReply() async throws {
    let gate = OfficialEngineQueryGate()
    let (entered, signal) = AsyncStream<Void>.makeStream()
    let (release, resume) = AsyncStream<Void>.makeStream()
    var calls: [String] = []
    struct TransportError: Error {}
    let first = Task {
      try await gate.run {
        calls.append("first")
        signal.yield(); signal.finish()
        for await _ in release { break }
        throw TransportError()
      } as Void
    }
    for await _ in entered { break }
    let cancelled = Task { try await gate.run { calls.append("cancelled") } }
    let next = Task { try await gate.run { calls.append("next"); return 42 } }
    await Task.yield()
    #expect(calls == ["first"])
    cancelled.cancel()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    resume.yield(); resume.finish()
    await #expect(throws: TransportError.self) { try await first.value }
    #expect(try await next.value == 42)
    #expect(calls == ["first", "next"])
  }
}
