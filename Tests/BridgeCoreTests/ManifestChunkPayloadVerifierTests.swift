import CZstdBridge
import Foundation
import Testing

@testable import BridgeCore

struct ManifestChunkPayloadVerifierTests {
  @Test
  func verifiesCompressedSizeXXHashAndObservedField7MD5() throws {
    let data = Data("hello".utf8)
    let candidate = ManifestLiveChunkPayloadCandidate(
      objectID: "object",
      compressedBytes: 5,
      uncompressedBytes: 8,
      uncompressedMD5: String(repeating: "a", count: 32),
      compressedXXHash: xxhash64(data),
      wireField7OpaqueHash: "5d41402abc4b2a76b9719d911017c592"
    )
    let evidence = try ManifestChunkPayloadVerifier.verify(data, candidate: candidate)

    #expect(evidence.byteSize == 5)
    #expect(evidence.compressedXXHash == 0x26C7_827D_889F_6DA3)
    #expect(evidence.compressedMD5 == "5d41402abc4b2a76b9719d911017c592")
    #expect(
      evidence.sha256
        == "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824")
  }

  @Test
  func rejectsSizeAndBothIntegrityMismatches() {
    let data = Data("hello".utf8)
    let base = ManifestLiveChunkPayloadCandidate(
      objectID: "object",
      compressedBytes: 5,
      uncompressedBytes: 8,
      uncompressedMD5: String(repeating: "a", count: 32),
      compressedXXHash: xxhash64(data),
      wireField7OpaqueHash: "5d41402abc4b2a76b9719d911017c592"
    )
    #expect(throws: ManifestChunkPayloadVerificationError.sizeMismatch) {
      try ManifestChunkPayloadVerifier.verify(
        data,
        candidate: ManifestLiveChunkPayloadCandidate(
          objectID: base.objectID,
          compressedBytes: 6,
          uncompressedBytes: base.uncompressedBytes,
          uncompressedMD5: base.uncompressedMD5,
          compressedXXHash: base.compressedXXHash,
          wireField7OpaqueHash: base.wireField7OpaqueHash
        )
      )
    }
    #expect(throws: ManifestChunkPayloadVerificationError.compressedXXHashMismatch) {
      try ManifestChunkPayloadVerifier.verify(
        data,
        candidate: ManifestLiveChunkPayloadCandidate(
          objectID: base.objectID,
          compressedBytes: base.compressedBytes,
          uncompressedBytes: base.uncompressedBytes,
          uncompressedMD5: base.uncompressedMD5,
          compressedXXHash: 0,
          wireField7OpaqueHash: base.wireField7OpaqueHash
        )
      )
    }
    #expect(throws: ManifestChunkPayloadVerificationError.field7MD5Mismatch) {
      try ManifestChunkPayloadVerifier.verify(
        data,
        candidate: ManifestLiveChunkPayloadCandidate(
          objectID: base.objectID,
          compressedBytes: base.compressedBytes,
          uncompressedBytes: base.uncompressedBytes,
          uncompressedMD5: base.uncompressedMD5,
          compressedXXHash: base.compressedXXHash,
          wireField7OpaqueHash: String(repeating: "0", count: 32)
        )
      )
    }
  }

  private func xxhash64(_ data: Data) -> UInt64 {
    data.withUnsafeBytes { bytes in
      mgb_xxhash64(bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count, 0)
    }
  }
}
