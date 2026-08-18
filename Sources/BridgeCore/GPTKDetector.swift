import Foundation

public enum GPTKDetector {
  public static let defaultCandidates = [
    "/Library/Apple/usr/lib/external/D3DMetal.framework",
    "/usr/local/lib/external/D3DMetal.framework",
    "/opt/homebrew/lib/external/D3DMetal.framework",
    "/Applications/Game Porting Toolkit.app",
    "/Applications/CrossOver.app/Contents/SharedSupport/CrossOver/lib64/apple_gptk/external/D3DMetal.framework",
  ]

  public static func detect(
    environment: [String: String] = ProcessInfo.processInfo.environment,
    candidates: [String] = defaultCandidates,
    fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
  ) -> ComponentStatus {
    var searchPaths: [String] = []
    if let explicitPath = environment["GPTK_HOME"], !explicitPath.isEmpty {
      searchPaths.append(explicitPath)
    }
    searchPaths.append(contentsOf: candidates)

    if let path = searchPaths.first(where: fileExists) {
      return ComponentStatus(
        availability: .installed,
        path: path,
        detail:
          "Detected a GPTK/D3DMetal installation candidate. Version verification is still required."
      )
    }

    return ComponentStatus(
      availability: .missing,
      detail: "No GPTK/D3DMetal installation was found in known locations."
    )
  }
}
