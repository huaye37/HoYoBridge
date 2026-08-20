import CZstdBridge
import CryptoKit
import Foundation

package enum ManifestChunkPayloadVerificationError: Error, Equatable, Sendable {
  case invalidCandidate
  case sizeMismatch
  case compressedXXHashMismatch
  case field7MD5Mismatch
}

package struct ManifestChunkPayloadVerificationEvidence: Equatable, Sendable {
  package let byteSize: UInt64
  package let sha256: String
  package let compressedXXHash: UInt64
  package let compressedMD5: String
}

extension ManifestChunkPayloadVerificationEvidence: CustomStringConvertible,
  CustomDebugStringConvertible, CustomReflectable
{
  package var description: String { "<redacted>" }
  package var debugDescription: String { "<redacted>" }
  package var customMirror: Mirror {
    Mirror(self, children: ["redacted": true], displayStyle: .struct)
  }
}

package enum ManifestChunkPayloadVerifier {
  package static func verify(
    _ data: Data,
    candidate: ManifestLiveChunkPayloadCandidate
  ) throws -> ManifestChunkPayloadVerificationEvidence {
    try Task.checkCancellation()
    guard candidate.compressedBytes > 0,
      candidate.wireField7OpaqueHash.utf8.count == 32,
      candidate.wireField7OpaqueHash.utf8.allSatisfy({
        (48...57).contains($0) || (97...102).contains($0)
      })
    else {
      throw ManifestChunkPayloadVerificationError.invalidCandidate
    }
    let owned = data.withUnsafeBytes { Data($0) }
    guard UInt64(exactly: owned.count) == candidate.compressedBytes else {
      throw ManifestChunkPayloadVerificationError.sizeMismatch
    }
    try Task.checkCancellation()
    let actualXXHash = owned.withUnsafeBytes { bytes in
      mgb_xxhash64(
        bytes.bindMemory(to: UInt8.self).baseAddress,
        bytes.count,
        0
      )
    }
    guard actualXXHash == candidate.compressedXXHash else {
      throw ManifestChunkPayloadVerificationError.compressedXXHashMismatch
    }
    let actualMD5 = Insecure.MD5.hash(data: owned)
      .map { String(format: "%02x", $0) }
      .joined()
    guard actualMD5 == candidate.wireField7OpaqueHash else {
      throw ManifestChunkPayloadVerificationError.field7MD5Mismatch
    }
    let actualSHA256 = SHA256.hash(data: owned)
      .map { String(format: "%02x", $0) }
      .joined()
    try Task.checkCancellation()
    return ManifestChunkPayloadVerificationEvidence(
      byteSize: candidate.compressedBytes,
      sha256: actualSHA256,
      compressedXXHash: actualXXHash,
      compressedMD5: actualMD5
    )
  }
}
