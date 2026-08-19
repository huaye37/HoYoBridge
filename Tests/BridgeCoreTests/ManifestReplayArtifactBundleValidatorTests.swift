import CryptoKit
import Foundation
import Testing

@testable import BridgeCore

struct ManifestReplayArtifactBundleValidatorTests {
  @Test
  func hashesOwnedBytesAndBuildsStableFactoryEvidence() throws {
    let descriptor = try descriptor(.update)
    var inputs = artifacts(for: descriptor)
    let branchIndex = try #require(inputs.firstIndex { $0.kind == .branchResponse })
    inputs[branchIndex] = ManifestReplayArtifactData(
      kind: .branchResponse, data: Data("abc".utf8))

    let bundle = try ManifestReplayArtifactBundleValidator.validate(
      descriptor: descriptor,
      artifacts: Array(inputs.reversed())
    )

    #expect(bundle.externalArtifacts.map(\.kind) == descriptor.expectedArtifactKinds)
    #expect(
      bundle.byteEvidence.artifacts.map(\.kind) == descriptor.expectedArtifactKinds + [
        .fixtureDescriptor
      ])
    let branch = try #require(
      bundle.externalArtifacts.first { $0.kind == .branchResponse })
    #expect(
      branch.sha256.lowercaseHex
        == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    #expect(branch.byteSize == 3)
    #expect(branch.data == Data("abc".utf8))
    let descriptorEvidence = try #require(bundle.byteEvidence.artifacts.last)
    #expect(descriptorEvidence.kind == .fixtureDescriptor)
    #expect(descriptorEvidence.sha256.lowercaseHex == descriptor.fixtureDescriptorSHA256)
    #expect(descriptorEvidence.byteSize == descriptor.fixtureDescriptorByteSize)
    let externalBytes = bundle.externalArtifacts.reduce(UInt64(0)) { $0 + $1.byteSize }
    #expect(bundle.totalByteSize == descriptor.fixtureDescriptorByteSize + externalBytes)
    #expect(bundle.byteEvidence.profileRevision == descriptor.profileRevision)
    #expect(bundle.byteEvidence.schemaBaseline == descriptor.schemaBaseline)
  }

  @Test
  func snapshotsDataReferencingMutableStorageBeforeReturn() throws {
    let descriptor = try descriptor(.unpublished)
    let mutable = NSMutableData(data: Data("abc".utf8))
    let shared = Data(referencing: mutable)
    let bundle = try ManifestReplayArtifactBundleValidator.validate(
      descriptor: descriptor,
      artifacts: [ManifestReplayArtifactData(kind: .branchResponse, data: shared)]
    )

    let mutableBytes = mutable.mutableBytes.assumingMemoryBound(to: UInt8.self)
    mutableBytes[0] = 0x78
    mutableBytes[1] = 0x79
    mutableBytes[2] = 0x7A
    #expect(Data(bytes: mutable.bytes, count: mutable.length) == Data("xyz".utf8))
    let snapshot = try #require(bundle.externalArtifacts.first)
    #expect(snapshot.data == Data("abc".utf8))
    #expect(
      snapshot.sha256.lowercaseHex
        == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    #expect(
      bundle.byteEvidence.artifacts[0].sha256.lowercaseHex
        == snapshot.sha256.lowercaseHex)
  }

  @Test
  func rejectsMissingExtraDuplicateDescriptorAndEmptyArtifacts() throws {
    let unpublishedDescriptor = try descriptor(.unpublished)
    let branch = ManifestReplayArtifactData(
      kind: .branchResponse, data: Data("branch".utf8))
    let invalidInputs: [[ManifestReplayArtifactData]] = [
      [],
      [branch, ManifestReplayArtifactData(kind: .buildResponse, data: Data("build".utf8))],
      [ManifestReplayArtifactData(kind: .fixtureDescriptor, data: Data("fixture".utf8))],
      [ManifestReplayArtifactData(kind: .branchResponse, data: Data())],
    ]
    for invalid in invalidInputs {
      #expect(throws: ManifestReplayArtifactBundleValidationError.invalidBundle) {
        try ManifestReplayArtifactBundleValidator.validate(
          descriptor: unpublishedDescriptor, artifacts: invalid)
      }
    }
    let full = try descriptor(.full)
    let duplicateWithExactCount = [
      ManifestReplayArtifactData(kind: .branchResponse, data: Data("one".utf8)),
      ManifestReplayArtifactData(kind: .branchResponse, data: Data("two".utf8)),
      ManifestReplayArtifactData(kind: .chunkManifest, data: Data("chunk".utf8)),
    ]
    #expect(throws: ManifestReplayArtifactBundleValidationError.invalidBundle) {
      try ManifestReplayArtifactBundleValidator.validate(
        descriptor: full, artifacts: duplicateWithExactCount)
    }
  }

  @Test
  func enforcesKindAndTotalCapsAndRejectsLooserLimits() throws {
    let descriptor = try descriptor(.unpublished)
    let threeBytes = [
      ManifestReplayArtifactData(
        kind: .branchResponse, data: Data("abc".utf8),
      )
    ]
    let defaults = ManifestReplayArtifactBundleLimits.default
    #expect(defaults.branchResponseBytes == 1 * 1_024 * 1_024)
    #expect(defaults.buildResponseBytes == 8 * 1_024 * 1_024)
    #expect(defaults.patchResponseBytes == 8 * 1_024 * 1_024)
    #expect(defaults.chunkManifestBytes == 64 * 1_024 * 1_024)
    #expect(defaults.diffManifestBytes == 64 * 1_024 * 1_024)
    #expect(defaults.totalBytes == 128 * 1_024 * 1_024)

    #expect(throws: ManifestReplayArtifactBundleValidationError.oversized) {
      try ManifestReplayArtifactBundleValidator.validate(
        descriptor: descriptor, artifacts: threeBytes,
        limits: limits(branch: 2, total: defaults.totalBytes))
    }
    #expect(throws: ManifestReplayArtifactBundleValidationError.oversized) {
      try ManifestReplayArtifactBundleValidator.validate(
        descriptor: descriptor, artifacts: threeBytes,
        limits: limits(
          branch: 3,
          total: descriptor.fixtureDescriptorByteSize + 2))
    }
    #expect(throws: ManifestReplayArtifactBundleValidationError.invalidBundle) {
      try ManifestReplayArtifactBundleValidator.validate(
        descriptor: descriptor, artifacts: threeBytes,
        limits: limits(
          branch: defaults.branchResponseBytes + 1,
          total: defaults.totalBytes))
    }
    let exactBoundary = try ManifestReplayArtifactBundleValidator.validate(
      descriptor: descriptor, artifacts: threeBytes,
      limits: limits(
        branch: 3,
        total: descriptor.fixtureDescriptorByteSize + 3))
    #expect(exactBoundary.externalArtifacts[0].byteSize == 3)
    #expect(exactBoundary.totalByteSize == descriptor.fixtureDescriptorByteSize + 3)
  }

  @Test
  func sameSizeMutationChangesOnlyItsActualByteDigest() throws {
    let descriptor = try descriptor(.unpublished)
    let first = try ManifestReplayArtifactBundleValidator.validate(
      descriptor: descriptor,
      artifacts: [
        ManifestReplayArtifactData(
          kind: .branchResponse, data: Data("abc".utf8),
        )
      ])
    let second = try ManifestReplayArtifactBundleValidator.validate(
      descriptor: descriptor,
      artifacts: [
        ManifestReplayArtifactData(
          kind: .branchResponse, data: Data("abd".utf8),
        )
      ])

    #expect(first.externalArtifacts[0].byteSize == second.externalArtifacts[0].byteSize)
    #expect(first.externalArtifacts[0].sha256 != second.externalArtifacts[0].sha256)
    #expect(first.byteEvidence.artifacts[0].sha256 != second.byteEvidence.artifacts[0].sha256)
    #expect(first.byteEvidence.artifacts[1] == second.byteEvidence.artifacts[1])
    #expect(first.totalByteSize == second.totalByteSize)
  }

  @Test
  func crossChunkDigestMatchesCryptoKitOneShot() throws {
    let descriptor = try descriptor(.unpublished)
    let data = Data(repeating: 0xA5, count: 64 * 1_024 + 1)
    let bundle = try ManifestReplayArtifactBundleValidator.validate(
      descriptor: descriptor,
      artifacts: [ManifestReplayArtifactData(kind: .branchResponse, data: data)])
    let expected = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()

    #expect(bundle.externalArtifacts[0].data == data)
    #expect(bundle.externalArtifacts[0].sha256.lowercaseHex == expected)
    #expect(bundle.byteEvidence.artifacts[0].sha256.lowercaseHex == expected)
  }

  @Test
  func validatesRepresentativeExactKindShapes() throws {
    for shape in [DescriptorShape.unpublished, .full, .update, .directUnavailable] {
      let descriptor = try descriptor(shape)
      let bundle = try ManifestReplayArtifactBundleValidator.validate(
        descriptor: descriptor,
        artifacts: Array(artifacts(for: descriptor).reversed())
      )
      #expect(bundle.externalArtifacts.map(\.kind) == descriptor.expectedArtifactKinds)
      #expect(bundle.byteEvidence.artifacts.last?.kind == .fixtureDescriptor)
    }
  }

  @Test
  func honorsCancellationAndConcurrentValidation() async throws {
    let descriptor = try descriptor(.full)
    let inputs = artifacts(for: descriptor).map { artifact in
      ManifestReplayArtifactData(
        kind: artifact.kind,
        data: Data(repeating: 0x61, count: 128 * 1_024))
    }
    let cancelled = Task { () throws -> ValidatedReplayArtifactBundle in
      withUnsafeCurrentTask { $0?.cancel() }
      return try ManifestReplayArtifactBundleValidator.validate(
        descriptor: descriptor, artifacts: inputs)
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }

    let expected = try ManifestReplayArtifactBundleValidator.validate(
      descriptor: descriptor, artifacts: inputs)
    let values = try await withThrowingTaskGroup(
      of: ValidatedReplayArtifactBundle.self,
      returning: [ValidatedReplayArtifactBundle].self
    ) { group in
      for _ in 0..<16 {
        group.addTask {
          try ManifestReplayArtifactBundleValidator.validate(
            descriptor: descriptor, artifacts: inputs)
        }
      }
      var values: [ValidatedReplayArtifactBundle] = []
      for try await value in group { values.append(value) }
      return values
    }
    #expect(values.count == 16)
    #expect(values.allSatisfy { $0 == expected })
  }

  @Test
  func bundleSurfaceRemainsByteOnlyAndNondecodable() throws {
    let descriptor = try descriptor(.unpublished)
    let bundle = try ManifestReplayArtifactBundleValidator.validate(
      descriptor: descriptor, artifacts: artifacts(for: descriptor))
    let labels = Mirror(reflecting: bundle).children.compactMap(\.label)
      .map { $0.lowercased() }
    for forbidden in ["inspection", "registry", "materialize", "semantic"] {
      #expect(!labels.contains(where: { $0.contains(forbidden) }))
    }
    #expect(!isDecodable(ManifestReplayArtifactData.self))
    #expect(!isDecodable(ValidatedReplayArtifactData.self))
    #expect(!isDecodable(ValidatedReplayArtifactBundle.self))
  }

  @Test
  func descriptionsAndMirrorsRedactCallerAndSnapshotBytes() throws {
    let canary = "manifest-secret-canary"
    let input = ManifestReplayArtifactData(
      kind: .branchResponse, data: Data(canary.utf8))
    let descriptor = try descriptor(.unpublished)
    let bundle = try ManifestReplayArtifactBundleValidator.validate(
      descriptor: descriptor, artifacts: [input])
    let values: [Any] = [input, bundle.externalArtifacts[0], bundle]

    for value in values {
      var dumped = ""
      dump(value, to: &dumped)
      #expect(!dumped.contains(canary))
      #expect(!String(describing: value).contains(canary))
      #expect(!String(reflecting: value).contains(canary))
      #expect(Mirror(reflecting: value).children.first?.label == "redacted")
    }
  }

  private func descriptor(_ shape: DescriptorShape) throws -> ValidatedReplayDescriptor {
    let value: BundleTestDescriptor
    switch shape {
    case .unpublished:
      value = descriptorValue(
        id: "unpublished", intent: .init(kind: "preDownload", sourceVersion: nil),
        availability: "preDownloadNotPublished", target: nil, patch: nil)
    case .full:
      value = descriptorValue(
        id: "full", intent: .init(kind: "full", sourceVersion: nil),
        availability: "available", target: targetSummary(), patch: nil)
    case .update:
      value = descriptorValue(
        id: "update", intent: .init(kind: "update", sourceVersion: "1.0.0"),
        availability: "available", target: targetSummary(), patch: patchSummary())
    case .directUnavailable:
      value = descriptorValue(
        id: "direct", intent: .init(kind: "update", sourceVersion: "1.0.0"),
        availability: "directPatchUnavailable", target: targetSummary(), patch: nil)
    }
    return try ManifestReplayDescriptorDecoder.decode(try canonicalData(value))
  }

  private func descriptorValue(
    id: String,
    intent: BundleTestIntent,
    availability: String,
    target: BundleTestTarget?,
    patch: BundleTestPatch?
  ) -> BundleTestDescriptor {
    BundleTestDescriptor(
      schemaVersion: 1,
      scope: BundleTestScope(
        fixtureID: id, release: "genshinOfficialCN", intent: intent,
        categories: ["game"]),
      availability: availability,
      branches: BundleTestBranches(
        officialVersion: "2.0.0", preDownloadVersion: nil),
      target: target,
      patch: patch,
      evidenceMetadata: BundleTestEvidence(
        profileRevision: 1, observedAtUnixSeconds: 1,
        expiresAtUnixSeconds: 2, schemaBaseline: "schema-1"),
      observations: []
    )
  }

  private func targetSummary() -> BundleTestTarget {
    BundleTestTarget(
      game: BundleTestChunkSummary(
        fileCount: 2, directoryCount: 1, chunkReferenceCount: 3,
        uniqueChunkObjectCount: 2, targetInstalledBytes: 1_000,
        referencedChunkCompressedBytes: 800, uniqueChunkObjectBytes: 600))
  }

  private func patchSummary() -> BundleTestPatch {
    BundleTestPatch(
      game: BundleTestDiffSummary(
        changedFileCount: 1, deletedFileCount: 1, patchReferenceCount: 1,
        uniquePatchObjectCount: 1, selectedPatchObjectBytes: 100,
        estimatedDownloadBytes: 100, confidence: "lowerBound"))
  }

  private func artifacts(
    for descriptor: ValidatedReplayDescriptor
  ) -> [ManifestReplayArtifactData] {
    descriptor.expectedArtifactKinds.map {
      ManifestReplayArtifactData(kind: $0, data: Data($0.rawValue.utf8))
    }
  }

  private func limits(
    branch: UInt64,
    total: UInt64
  ) -> ManifestReplayArtifactBundleLimits {
    let defaults = ManifestReplayArtifactBundleLimits.default
    return ManifestReplayArtifactBundleLimits(
      branchResponseBytes: branch,
      buildResponseBytes: defaults.buildResponseBytes,
      patchResponseBytes: defaults.patchResponseBytes,
      chunkManifestBytes: defaults.chunkManifestBytes,
      diffManifestBytes: defaults.diffManifestBytes,
      totalBytes: total
    )
  }

  private func canonicalData<T: Encodable>(_ value: T) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return try encoder.encode(value)
  }

  private func isDecodable<T>(_ type: T.Type) -> Bool {
    type is any Decodable.Type
  }
}

private enum DescriptorShape {
  case unpublished
  case full
  case update
  case directUnavailable
}

private struct BundleTestDescriptor: Encodable {
  let schemaVersion: UInt8
  let scope: BundleTestScope
  let availability: String
  let branches: BundleTestBranches
  let target: BundleTestTarget?
  let patch: BundleTestPatch?
  let evidenceMetadata: BundleTestEvidence
  let observations: [BundleTestObservation]
}

private struct BundleTestScope: Encodable {
  let fixtureID: String
  let release: String
  let intent: BundleTestIntent
  let categories: [String]
}

private struct BundleTestIntent: Encodable {
  let kind: String
  let sourceVersion: String?
}

private struct BundleTestBranches: Encodable {
  let officialVersion: String
  let preDownloadVersion: String?
}

private struct BundleTestTarget: Encodable {
  let game: BundleTestChunkSummary
}

private struct BundleTestChunkSummary: Encodable {
  let fileCount: UInt64
  let directoryCount: UInt64
  let chunkReferenceCount: UInt64
  let uniqueChunkObjectCount: UInt64
  let targetInstalledBytes: UInt64
  let referencedChunkCompressedBytes: UInt64
  let uniqueChunkObjectBytes: UInt64
}

private struct BundleTestPatch: Encodable {
  let game: BundleTestDiffSummary
}

private struct BundleTestDiffSummary: Encodable {
  let changedFileCount: UInt64
  let deletedFileCount: UInt64
  let patchReferenceCount: UInt64
  let uniquePatchObjectCount: UInt64
  let selectedPatchObjectBytes: UInt64
  let estimatedDownloadBytes: UInt64?
  let confidence: String
}

private struct BundleTestEvidence: Encodable {
  let profileRevision: UInt64
  let observedAtUnixSeconds: Int64
  let expiresAtUnixSeconds: Int64?
  let schemaBaseline: String
}

private struct BundleTestObservation: Encodable {
  let code: String
  let severity: String
}
