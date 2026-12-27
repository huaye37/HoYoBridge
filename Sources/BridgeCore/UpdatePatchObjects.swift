import CryptoKit
import Foundation
import SwiftProtobuf

/// Extract only opaque download objects. No path or patch instruction from the
/// manifest is ever applied by the launcher. HYP remains the sole game writer.
package enum UpdatePatchObjects {
  package static func read(_ compressed: Data, decodedBytes: Int, checksum: String,
    source: String, expectedBytes: UInt64) throws -> [String: UInt64] {
    guard (1...4_194_304).contains(compressed.count), (1...8_388_608).contains(decodedBytes),
      expectedBytes > 0 else { throw ManifestAdapterError.invalidManifest }
    let frame = try ManifestZstdDecompressor.decodeFrame(compressed, maximumOutputBytes: UInt64(decodedBytes),
      limits: .observedCNChunkManifest)
    guard frame.data.count == decodedBytes,
      Insecure.MD5.hash(data: frame.data).map({ String(format: "%02x", $0) }).joined() == checksum
    else { throw ManifestAdapterError.invalidManifest }
    var options = BinaryDecodingOptions()
    options.messageDepthLimit = 6
    let manifest = try DiffManifest(serializedBytes: frame.data, options: options)
    guard manifest.files.count <= 50_000 else { throw ManifestAdapterError.invalidManifest }
    var objects = [String: UInt64]()
    var total: UInt64 = 0
    for file in manifest.files {
      try Task.checkCancellation()
      var selected = false
      for patch in file.patches where patch.key == source {
        let info = patch.info
        guard !selected, info.tag == source, info.patchID.wholeMatch(of: /[0-9a-f]{16}_[0-9a-f]{32}/) != nil,
          (1...536_870_912).contains(info.patchSize), info.patchOffset >= 0, info.patchLength > 0,
          info.patchLength <= info.patchSize, info.patchOffset <= info.patchSize - info.patchLength
        else { throw ManifestAdapterError.invalidManifest }
        selected = true
        let bytes = UInt64(info.patchSize)
        if let old = objects[info.patchID] {
          guard old == bytes else { throw ManifestAdapterError.invalidManifest }
        } else {
          guard objects.count < 1024 else { throw ManifestAdapterError.invalidManifest }
          objects[info.patchID] = bytes
          total += bytes
        }
      }
    }
    guard total == expectedBytes else { throw ManifestAdapterError.invalidManifest }
    return objects
  }
}
