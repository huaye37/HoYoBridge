import Darwin
import Foundation
import ManifestSamplingCore

@main
struct BridgeManifestSampleMain {
  static func main() async {
    do {
      let output = try await ManifestSampleCommandRunner.execute(
        arguments: Array(CommandLine.arguments.dropFirst()),
        environment: ProcessInfo.processInfo.environment
      )
      guard let text = String(data: output, encoding: .utf8) else {
        throw ManifestSamplingError.transportFailure
      }
      print(text)
    } catch is CancellationError {
      fputs("cancelled\n", stderr)
      exit(2)
    } catch let error as ManifestSamplingError {
      fputs(error.safeCode + "\n", stderr)
      exit(1)
    } catch {
      fputs("transport-failure\n", stderr)
      exit(1)
    }
  }
}
