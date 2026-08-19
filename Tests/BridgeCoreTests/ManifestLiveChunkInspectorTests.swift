import CZstdTestSupport
import CryptoKit
import Foundation
import SwiftProtobuf
import Testing

@testable import BridgeCore

struct ManifestLiveChunkInspectorTests {
  @Test
  func inspectsCompressedChunkManifestThroughExistingGates() throws {
    let compressed = try compress(try validManifest().serializedData())
    let evidence = try inspect(compressed)
    #expect(evidence.wirePolicyVersion == 1)
    #expect(evidence.fileCount == 1)
    #expect(evidence.directoryCount == 0)
    #expect(evidence.chunkReferenceCount == 1)
    #expect(evidence.uniqueChunkObjectCount == 1)
    #expect(evidence.targetInstalledBytes == 4)
    #expect(evidence.referencedChunkCompressedBytes == 5)
    #expect(evidence.uniqueChunkObjectBytes == 5)
    #expect(evidence.wireNodeCount == 3)
    #expect(evidence.decompressedByteSize > 0)
  }

  @Test
  func rejectsIdentityDecompressionWireAndStructuralMismatches() throws {
    let valid = try compress(try validManifest().serializedData())
    #expect(throws: ManifestLiveChunkInspectionError.invalidInput) {
      try ManifestLiveChunkInspector.inspect(
        compressedData: valid,
        compressedSHA256: String(repeating: "0", count: 64),
        compressedByteSize: UInt64(valid.count),
        manifestID: "live-inspector",
        profileRevision: 1,
        release: "genshinOfficialCN",
        category: "game",
        schemaBaseline: "yaagl-ca78abc-sophon-protobuf-structural-v1"
      )
    }
    #expect(throws: ManifestLiveChunkInspectionError.decompressionRejected) {
      try inspect(Data("not-zstd".utf8))
    }
    #expect(throws: ManifestLiveChunkInspectionError.wireRejected) {
      try inspect(try compress(Data([0xFF])))
    }
    #expect(throws: ManifestLiveChunkInspectionError.structuralRejected) {
      try inspect(try compress(try Manifest().serializedData()))
    }
  }

  private func inspect(_ compressed: Data) throws -> ManifestLiveChunkInspectionEvidence {
    try ManifestLiveChunkInspector.inspect(
      compressedData: compressed,
      compressedSHA256: sha256(compressed),
      compressedByteSize: UInt64(compressed.count),
      manifestID: "live-inspector",
      profileRevision: 1,
      release: "genshinOfficialCN",
      category: "game",
      schemaBaseline: "yaagl-ca78abc-sophon-protobuf-structural-v1"
    )
  }

  private func validManifest() -> Manifest {
    var chunk = ChunkInfo()
    chunk.chunkID = "object"
    chunk.offset = 0
    chunk.compressedSize = 5
    chunk.uncompressedSize = 4
    chunk.md5 = String(repeating: "a", count: 32)
    chunk.xxhash = 0

    var file = FileInfo()
    file.filename = "asset.bin"
    file.flags = 0
    file.size = 4
    file.md5 = String(repeating: "b", count: 32)
    file.chunks = [chunk]

    var manifest = Manifest()
    manifest.files = [file]
    return manifest
  }

  private func compress(_ input: Data) throws -> Data {
    var buffer = MGBZstdTestBuffer(bytes: nil, size: 0)
    let status = input.withUnsafeBytes { bytes in
      mgb_zstd_test_compress(
        bytes.bindMemory(to: UInt8.self).baseAddress,
        bytes.count,
        0,
        0,
        &buffer
      )
    }
    guard status == 0 else { throw ManifestLiveChunkInspectionError.decompressionRejected }
    defer { mgb_zstd_test_buffer_destroy(&buffer) }
    return Data(bytes: buffer.bytes, count: buffer.size)
  }

  private func sha256(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
}
