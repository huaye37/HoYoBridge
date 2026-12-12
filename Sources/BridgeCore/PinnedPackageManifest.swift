import CryptoKit
import Foundation
import SwiftProtobuf

/// Installed-file digests from a specific compressed manifest pinned by the application.
/// No download endpoints, executable instructions or compatibility settings come from this data.
package enum PinnedPackageManifest {
  package struct File: Sendable, Decodable {
    package let remoteName: String
    package let fileSize: UInt64
    package let md5: String
  }

  package static func files(in data: Data, sha256: String, decodedBytes: Int, count: Int) throws -> [File] {
    try Task.checkCancellation()
    guard (1...4_194_304).contains(data.count), (1...8_388_608).contains(decodedBytes),
      (1...50_000).contains(count),
      SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == sha256 else {
      throw ManifestAdapterError.invalidManifest
    }
    let frame = try ManifestZstdDecompressor.decodeFrame(
      data, maximumOutputBytes: UInt64(decodedBytes), limits: .observedCNChunkManifest)
    guard frame.data.count == decodedBytes else { throw ManifestAdapterError.invalidManifest }
    var options = BinaryDecodingOptions()
    options.messageDepthLimit = 4
    let manifest = try Manifest(serializedBytes: frame.data, options: options)
    guard manifest.files.count == count else { throw ManifestAdapterError.invalidManifest }
    return try manifest.files.map { file in
      try Task.checkCancellation()
      guard file.flags == 0, let bytes = UInt64(exactly: file.size) else {
        throw ManifestAdapterError.invalidManifest
      }
      return File(remoteName: file.filename, fileSize: bytes, md5: file.md5)
    }
  }
}
