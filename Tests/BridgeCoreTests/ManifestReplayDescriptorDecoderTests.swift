import CryptoKit
import Foundation
import Testing

@testable import BridgeCore

struct ManifestReplayDescriptorDecoderTests {
  @Test
  func decodesCanonicalSevenShapeMatrix() throws {
    let cases = descriptorCases()
    for item in cases {
      let data = try canonicalData(item.dto)
      let descriptor = try ManifestReplayDescriptorDecoder.decode(data)
      #expect(descriptor.fixtureID.value == item.dto.scope.fixtureID)
      #expect(descriptor.availability.rawValue == item.dto.availability)
      #expect(descriptor.expectedArtifactKinds == item.expectedKinds)
      #expect(!descriptor.expectedArtifactKinds.contains(.fixtureDescriptor))
      #expect(descriptor.fixtureDescriptorSHA256 == sha256(data))
      #expect(descriptor.fixtureDescriptorByteSize == UInt64(data.count))
      if case .fixtureOnly(let requestID) = descriptor.expectedRequest.cachePolicy {
        #expect(requestID == descriptor.fixtureID)
      } else {
        Issue.record("Descriptor request was not fixture-only")
      }
    }
  }

  @Test
  func matchesIndependentCanonicalKnownVector() throws {
    let data = Data(knownVectorJSON.utf8)
    let descriptor = try ManifestReplayDescriptorDecoder.decode(data)

    #expect(
      descriptor.fixtureDescriptorSHA256
        == "2902699c5aa37940ebf8384d90a5f06047df37d0e69363bb03c7ef61b934a326")
    #expect(descriptor.fixtureDescriptorByteSize == 326)
    #expect(descriptor.fixtureID.value == "known")
    #expect(descriptor.availability == .preDownloadNotPublished)
    #expect(descriptor.expectedArtifactKinds == [.branchResponse])
  }

  @Test
  func rejectsNoncanonicalUnknownDuplicateDeepAndOversizedJSON() throws {
    let canonical = try canonicalData(descriptorCases()[0].dto)
    var whitespace = Data([0x20])
    whitespace.append(canonical)
    #expect(throws: ManifestReplayDescriptorDecodingError.nonCanonical) {
      try ManifestReplayDescriptorDecoder.decode(whitespace)
    }
    var trailingNewline = canonical
    trailingNewline.append(0x0A)
    #expect(throws: ManifestReplayDescriptorDecodingError.nonCanonical) {
      try ManifestReplayDescriptorDecoder.decode(trailingNewline)
    }

    let text = try #require(String(data: canonical, encoding: .utf8))
    let unknown = Data(("{\"unknown\":0," + text.dropFirst()).utf8)
    #expect(throws: ManifestReplayDescriptorDecodingError.nonCanonical) {
      try ManifestReplayDescriptorDecoder.decode(unknown)
    }
    let duplicate = Data(("{\"schemaVersion\":1," + text.dropFirst()).utf8)
    #expect(throws: (any Error).self) {
      try ManifestReplayDescriptorDecoder.decode(duplicate)
    }
    let explicitNull = Data(
      knownVectorJSON.replacingOccurrences(
        of: #""intent":{"kind":"preDownload"}"#,
        with: #""intent":{"kind":"preDownload","sourceVersion":null}"#
      ).utf8)
    #expect(throws: ManifestReplayDescriptorDecodingError.nonCanonical) {
      try ManifestReplayDescriptorDecoder.decode(explicitNull)
    }
    let reorderedJSON =
      #"{"branches":{"officialVersion":"2.0.0"},"#
      + #""availability":"preDownloadNotPublished","#
      + #""evidenceMetadata":{"observedAtUnixSeconds":1,"profileRevision":1,"#
      + #""schemaBaseline":"schema-1"},"observations":[],"schemaVersion":1,"#
      + #""scope":{"categories":["game"],"fixtureID":"known","#
      + #""intent":{"kind":"preDownload"},"release":"genshinOfficialCN"}}"#
    let reordered = Data(reorderedJSON.utf8)
    #expect(throws: ManifestReplayDescriptorDecodingError.nonCanonical) {
      try ManifestReplayDescriptorDecoder.decode(reordered)
    }
    let deep = Data(
      ("{\"unknown\":" + String(repeating: "[", count: 17) + "0"
        + String(repeating: "]", count: 17) + "," + text.dropFirst()).utf8)
    #expect(throws: ManifestReplayDescriptorDecodingError.malformed) {
      try ManifestReplayDescriptorDecoder.decode(deep)
    }
    #expect(throws: ManifestReplayDescriptorDecodingError.oversized) {
      try ManifestReplayDescriptorDecoder.decode(
        Data(repeating: 0x20, count: ManifestReplayDescriptorDecoder.maximumBytes + 1))
    }
    #expect(throws: ManifestReplayDescriptorDecodingError.malformed) {
      try ManifestReplayDescriptorDecoder.decode(Data())
    }
    #expect(ManifestReplayDescriptorDecoder.maximumBytes == 64 * 1_024)
    #expect(ManifestReplayDescriptorDecoder.maximumDepth == 16)
  }

  @Test
  func enforcesWithoutEscapingSlashesAndIgnoresBracketsInsideStrings() throws {
    var slash = descriptorCases()[0].dto
    slash.branches.officialVersion = "2/0"
    let canonical = try canonicalData(slash)
    let text = try #require(String(data: canonical, encoding: .utf8))
    #expect(text.contains("2/0"))
    let escaped = Data(text.replacingOccurrences(of: "/", with: "\\/").utf8)
    #expect(throws: ManifestReplayDescriptorDecodingError.nonCanonical) {
      try ManifestReplayDescriptorDecoder.decode(escaped)
    }

    var bracketed = descriptorCases()[0].dto
    let version = "v" + String(repeating: "[", count: 32)
    bracketed.branches.officialVersion = version
    _ = try ManifestReplayDescriptorDecoder.decode(try canonicalData(bracketed))
  }

  @Test
  func rejectsSevenWrongRequestAndAvailabilityShapes() throws {
    var fullWithSource = descriptorCases()[0].dto
    fullWithSource.scope.intent.sourceVersion = "1.0.0"
    var updateWithoutSource = descriptorCases()[1].dto
    updateWithoutSource.scope.intent.sourceVersion = nil
    var updateWithoutPatch = descriptorCases()[1].dto
    updateWithoutPatch.patch = nil
    var preloadWithoutSlot = descriptorCases()[2].dto
    preloadWithoutSlot.branches.preDownloadVersion = nil
    var preloadPatchWithoutPatch = descriptorCases()[3].dto
    preloadPatchWithoutPatch.patch = nil
    var staleUpToDate = descriptorCases()[4].dto
    staleUpToDate.scope.intent.sourceVersion = "1.0.0"
    var publishedPreloadMarkedMissing = descriptorCases()[5].dto
    publishedPreloadMarkedMissing.branches.preDownloadVersion = "2.1.0-pre"
    publishedPreloadMarkedMissing.target = target()

    for invalid in [
      fullWithSource, updateWithoutSource, updateWithoutPatch,
      preloadWithoutSlot, preloadPatchWithoutPatch, staleUpToDate,
      publishedPreloadMarkedMissing,
    ] {
      #expect(throws: ManifestReplayDescriptorDecodingError.invalidDescriptor) {
        try ManifestReplayDescriptorDecoder.decode(try canonicalData(invalid))
      }
    }
  }

  @Test
  func rejectsInvalidSummaryEvidenceMetadataAndObservationOrder() throws {
    var invalidSummary = descriptorCases()[0].dto
    invalidSummary.target?.game.fileCount = 0
    var invalidRevision = descriptorCases()[0].dto
    invalidRevision.evidenceMetadata.profileRevision = 0
    var invalidExpiry = descriptorCases()[0].dto
    invalidExpiry.evidenceMetadata.expiresAtUnixSeconds =
      invalidExpiry.evidenceMetadata.observedAtUnixSeconds
    var invalidBaseline = descriptorCases()[0].dto
    invalidBaseline.evidenceMetadata.schemaBaseline = "unsafe value"
    var unsortedObservations = descriptorCases()[0].dto
    unsortedObservations.observations = [
      TestObservation(code: "b", severity: "info"),
      TestObservation(code: "a", severity: "warning"),
    ]
    var unsupportedCategory = descriptorCases()[0].dto
    unsupportedCategory.scope.categories = ["game", "voice"]
    var tooManyObservations = descriptorCases()[0].dto
    tooManyObservations.observations = (0...256).map {
      TestObservation(code: String(format: "obs-%03d", $0), severity: "info")
    }
    var outOfRangeTime = descriptorCases()[0].dto
    outOfRangeTime.evidenceMetadata.observedAtUnixSeconds = 253_402_300_800

    for invalid in [
      invalidSummary, invalidRevision, invalidExpiry,
      invalidBaseline, unsortedObservations, unsupportedCategory,
      tooManyObservations, outOfRangeTime,
    ] {
      #expect(throws: ManifestReplayDescriptorDecodingError.invalidDescriptor) {
        try ManifestReplayDescriptorDecoder.decode(try canonicalData(invalid))
      }
    }
  }

  @Test
  func descriptorContainsOnlyActualRawIdentityAndNoUpstreamHashClaims() throws {
    let data = try canonicalData(descriptorCases()[6].dto)
    let text = try #require(String(data: data, encoding: .utf8)).lowercased()
    #expect(!text.contains("sha256"))
    #expect(!text.contains("artifact"))

    let descriptor = try ManifestReplayDescriptorDecoder.decode(data)
    #expect(
      descriptor.expectedArtifactKinds == [
        .branchResponse, .buildResponse, .patchResponse, .chunkManifest, .diffManifest,
      ])
    #expect(descriptor.fixtureDescriptorSHA256 == sha256(data))
    #expect(descriptor.fixtureDescriptorByteSize == UInt64(data.count))
    #expect(!isDecodable(ValidatedReplayDescriptor.self))
  }

  @Test
  func concurrentDecodingIsDeterministic() async throws {
    let data = try canonicalData(descriptorCases()[1].dto)
    let expected = try ManifestReplayDescriptorDecoder.decode(data)
    let values = try await withThrowingTaskGroup(
      of: ValidatedReplayDescriptor.self,
      returning: [ValidatedReplayDescriptor].self
    ) { group in
      for _ in 0..<16 {
        group.addTask { try ManifestReplayDescriptorDecoder.decode(data) }
      }
      var values: [ValidatedReplayDescriptor] = []
      for try await value in group { values.append(value) }
      return values
    }
    #expect(values.count == 16)
    #expect(values.allSatisfy { $0 == expected })
  }

  private func descriptorCases() -> [(
    dto: TestDescriptor, expectedKinds: [ManifestEvidenceArtifactKind]
  )] {
    let full = descriptor(
      id: "full", intent: TestIntent(kind: "full", sourceVersion: nil),
      availability: "available", official: "2.0.0", preload: nil,
      targetVersion: "2.0.0", patchSource: nil)
    let update = descriptor(
      id: "update", intent: TestIntent(kind: "update", sourceVersion: "1.0.0"),
      availability: "available", official: "2.0.0", preload: nil,
      targetVersion: "2.0.0", patchSource: "1.0.0")
    let preload = descriptor(
      id: "preload", intent: TestIntent(kind: "preDownload", sourceVersion: nil),
      availability: "available", official: "2.0.0", preload: "2.1.0-pre",
      targetVersion: "2.1.0-pre", patchSource: nil)
    let preloadPatch = descriptor(
      id: "preload-patch",
      intent: TestIntent(kind: "preDownload", sourceVersion: "2.0.0"),
      availability: "available", official: "2.0.0", preload: "2.1.0-pre",
      targetVersion: "2.1.0-pre", patchSource: "2.0.0")
    let upToDate = descriptor(
      id: "up-to-date", intent: TestIntent(kind: "update", sourceVersion: "2.0.0"),
      availability: "upToDate", official: "2.0.0", preload: nil,
      targetVersion: "2.0.0", patchSource: nil)
    let unpublished = descriptor(
      id: "unpublished", intent: TestIntent(kind: "preDownload", sourceVersion: nil),
      availability: "preDownloadNotPublished", official: "2.0.0", preload: nil,
      targetVersion: nil, patchSource: nil)
    let unavailable = descriptor(
      id: "unavailable", intent: TestIntent(kind: "update", sourceVersion: "1.0.0"),
      availability: "directPatchUnavailable", official: "2.0.0", preload: nil,
      targetVersion: "2.0.0", patchSource: nil)
    return [
      (full, [.branchResponse, .buildResponse, .chunkManifest]),
      (update, [.branchResponse, .buildResponse, .patchResponse, .chunkManifest, .diffManifest]),
      (preload, [.branchResponse, .buildResponse, .chunkManifest]),
      (
        preloadPatch,
        [.branchResponse, .buildResponse, .patchResponse, .chunkManifest, .diffManifest]
      ),
      (upToDate, [.branchResponse, .buildResponse, .chunkManifest]),
      (unpublished, [.branchResponse]),
      (
        unavailable,
        [.branchResponse, .buildResponse, .patchResponse, .chunkManifest, .diffManifest]
      ),
    ]
  }

  private func descriptor(
    id: String,
    intent: TestIntent,
    availability: String,
    official: String,
    preload: String?,
    targetVersion: String?,
    patchSource: String?
  ) -> TestDescriptor {
    TestDescriptor(
      schemaVersion: 1,
      scope: TestScope(
        fixtureID: id, release: "genshinOfficialCN",
        intent: intent, categories: ["game"]),
      availability: availability,
      branches: TestBranches(
        officialVersion: official, preDownloadVersion: preload),
      target: targetVersion.map { _ in target() },
      patch: patchSource.map { _ in patch() },
      evidenceMetadata: TestEvidence(
        profileRevision: 1, observedAtUnixSeconds: 1,
        expiresAtUnixSeconds: 2, schemaBaseline: "schema-1"),
      observations: [TestObservation(code: "safe", severity: "info")]
    )
  }

  private func target() -> TestTarget {
    TestTarget(
      game: TestChunkSummary(
        fileCount: 2, directoryCount: 1, chunkReferenceCount: 3,
        uniqueChunkObjectCount: 2, targetInstalledBytes: 1_000,
        referencedChunkCompressedBytes: 800, uniqueChunkObjectBytes: 600))
  }

  private func patch() -> TestPatch {
    TestPatch(
      game: TestDiffSummary(
        changedFileCount: 1, deletedFileCount: 1, patchReferenceCount: 1,
        uniquePatchObjectCount: 1, selectedPatchObjectBytes: 100,
        estimatedDownloadBytes: 100, confidence: "lowerBound"))
  }

  private func canonicalData<T: Encodable>(_ value: T) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return try encoder.encode(value)
  }

  private func sha256(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  private func isDecodable<T>(_ type: T.Type) -> Bool {
    type is any Decodable.Type
  }

  private var knownVectorJSON: String {
    #"{"availability":"preDownloadNotPublished","branches":{"officialVersion":"2.0.0"},"#
      + #""evidenceMetadata":{"observedAtUnixSeconds":1,"profileRevision":1,"#
      + #""schemaBaseline":"schema-1"},"observations":[],"schemaVersion":1,"#
      + #""scope":{"categories":["game"],"fixtureID":"known","#
      + #""intent":{"kind":"preDownload"},"release":"genshinOfficialCN"}}"#
  }
}

private struct TestDescriptor: Codable {
  var schemaVersion: UInt8
  var scope: TestScope
  var availability: String
  var branches: TestBranches
  var target: TestTarget?
  var patch: TestPatch?
  var evidenceMetadata: TestEvidence
  var observations: [TestObservation]
}

private struct TestScope: Codable {
  var fixtureID: String
  var release: String
  var intent: TestIntent
  var categories: [String]
}

private struct TestIntent: Codable {
  var kind: String
  var sourceVersion: String?
}

private struct TestBranches: Codable {
  var officialVersion: String
  var preDownloadVersion: String?
}

private struct TestTarget: Codable {
  var game: TestChunkSummary
}

private struct TestChunkSummary: Codable {
  var fileCount: UInt64
  var directoryCount: UInt64
  var chunkReferenceCount: UInt64
  var uniqueChunkObjectCount: UInt64
  var targetInstalledBytes: UInt64
  var referencedChunkCompressedBytes: UInt64
  var uniqueChunkObjectBytes: UInt64
}

private struct TestPatch: Codable {
  var game: TestDiffSummary
}

private struct TestDiffSummary: Codable {
  var changedFileCount: UInt64
  var deletedFileCount: UInt64
  var patchReferenceCount: UInt64
  var uniquePatchObjectCount: UInt64
  var selectedPatchObjectBytes: UInt64
  var estimatedDownloadBytes: UInt64?
  var confidence: String
}

private struct TestEvidence: Codable {
  var profileRevision: UInt64
  var observedAtUnixSeconds: Int64
  var expiresAtUnixSeconds: Int64?
  var schemaBaseline: String
}

private struct TestObservation: Codable {
  var code: String
  var severity: String
}
