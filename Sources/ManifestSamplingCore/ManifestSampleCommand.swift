import Foundation

package enum ManifestSampleCommandRunner {
  package static func execute(
    arguments: [String],
    environment: [String: String],
    client: BranchDiscoveryClient = BranchDiscoveryClient()
  ) async throws -> Data {
    if arguments == ["plan"] {
      return try ManifestSamplingCanonicalJSON.encode(BranchDiscoveryClient.plan())
    }
    guard arguments.count == 3,
      arguments[0] == "sample-branches-cn",
      arguments[1] == "--ack"
    else {
      throw ManifestSamplingError.invalidCommand
    }
    let receipt = try await client.sampleCN(
      acknowledgedPlanSHA256: arguments[2],
      networkGate: environment[BranchDiscoveryClient.networkGateEnvironmentKey]
    )
    return try ManifestSamplingCanonicalJSON.encode(receipt)
  }
}
