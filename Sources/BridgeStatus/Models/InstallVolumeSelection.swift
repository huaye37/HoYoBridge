import Darwin
import Foundation

enum InstallVolumeProbeError: Error, Equatable, Sendable {
  case invalidLocation
  case unavailable
  case arithmeticOverflow
}

struct InstallVolumeSelection: Equatable, Sendable {
  let url: URL
  let volumeName: String
  let freeDiskBytes: UInt64
  let isDefaultPreview: Bool

  var directoryName: String {
    let name = url.lastPathComponent
    return name.isEmpty ? volumeName : name
  }
}

enum InstallVolumeProbe {
  static func inspect(_ url: URL, isDefaultPreview: Bool) throws -> InstallVolumeSelection {
    guard url.isFileURL, url.path.hasPrefix("/") else {
      throw InstallVolumeProbeError.invalidLocation
    }

    let descriptor = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard descriptor >= 0 else {
      throw InstallVolumeProbeError.unavailable
    }
    defer { _ = close(descriptor) }

    var metadata = stat()
    guard fstat(descriptor, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFDIR else {
      throw InstallVolumeProbeError.invalidLocation
    }

    var fileSystem = statfs()
    guard fstatfs(descriptor, &fileSystem) == 0 else {
      throw InstallVolumeProbeError.unavailable
    }

    let (freeDiskBytes, overflow) = UInt64(fileSystem.f_bavail)
      .multipliedReportingOverflow(by: UInt64(fileSystem.f_bsize))
    guard !overflow else {
      throw InstallVolumeProbeError.arithmeticOverflow
    }

    let volumeName =
      (try? url.resourceValues(forKeys: [.volumeNameKey]).volumeName)
      ?? "本地卷"
    return InstallVolumeSelection(
      url: url,
      volumeName: volumeName,
      freeDiskBytes: freeDiskBytes,
      isDefaultPreview: isDefaultPreview
    )
  }
}
