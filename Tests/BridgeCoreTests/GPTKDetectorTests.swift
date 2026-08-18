import Testing

@testable import BridgeCore

struct GPTKDetectorTests {
  @Test
  func explicitEnvironmentPathTakesPriority() {
    let status = GPTKDetector.detect(
      environment: ["GPTK_HOME": "/custom/gptk"],
      candidates: ["/fallback/gptk"],
      fileExists: { $0 == "/custom/gptk" }
    )

    #expect(status.availability == .installed)
    #expect(status.path == "/custom/gptk")
  }

  @Test
  func reportsMissingWhenNoCandidateExists() {
    let status = GPTKDetector.detect(
      environment: [:],
      candidates: ["/missing/gptk"],
      fileExists: { _ in false }
    )

    #expect(status.availability == .missing)
    #expect(status.path == nil)
  }
}
