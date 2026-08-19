import CryptoKit
import Foundation

/// Canonical summary metadata only. This is not replayable evidence or a registry fixture.
struct ValidatedReplayDescriptor: Equatable, Sendable {
  let schemaVersion: UInt8
  let fixtureID: ManifestFixtureID
  let expectedRequest: ManifestInspectionRequest
  let availability: ManifestAvailability
  let branches: BranchSummary
  let target: BuildManifest?
  let patch: PatchManifest?
  let profileRevision: UInt64
  let observedAt: Date
  let expiresAt: Date?
  let schemaBaseline: ManifestSchemaBaseline
  let observations: [ManifestObservation]
  let expectedArtifactKinds: [ManifestEvidenceArtifactKind]
  let fixtureDescriptorSHA256: String
  let fixtureDescriptorByteSize: UInt64

  fileprivate init(
    schemaVersion: UInt8,
    fixtureID: ManifestFixtureID,
    expectedRequest: ManifestInspectionRequest,
    availability: ManifestAvailability,
    branches: BranchSummary,
    target: BuildManifest?,
    patch: PatchManifest?,
    profileRevision: UInt64,
    observedAt: Date,
    expiresAt: Date?,
    schemaBaseline: ManifestSchemaBaseline,
    observations: [ManifestObservation],
    expectedArtifactKinds: [ManifestEvidenceArtifactKind],
    fixtureDescriptorSHA256: String,
    fixtureDescriptorByteSize: UInt64
  ) {
    self.schemaVersion = schemaVersion
    self.fixtureID = fixtureID
    self.expectedRequest = expectedRequest
    self.availability = availability
    self.branches = branches
    self.target = target
    self.patch = patch
    self.profileRevision = profileRevision
    self.observedAt = observedAt
    self.expiresAt = expiresAt
    self.schemaBaseline = schemaBaseline
    self.observations = observations
    self.expectedArtifactKinds = expectedArtifactKinds
    self.fixtureDescriptorSHA256 = fixtureDescriptorSHA256
    self.fixtureDescriptorByteSize = fixtureDescriptorByteSize
  }
}

enum ManifestReplayDescriptorDecodingError: Error, Equatable, Sendable {
  case oversized
  case malformed
  case invalidDescriptor
  case nonCanonical
}

enum ManifestReplayDescriptorDecoder {
  static let currentSchemaVersion: UInt8 = 1
  static let maximumBytes = 64 * 1_024
  static let maximumDepth = 16

  static func decode(_ data: Data) throws -> ValidatedReplayDescriptor {
    guard !data.isEmpty else { throw ManifestReplayDescriptorDecodingError.malformed }
    guard data.count <= maximumBytes else {
      throw ManifestReplayDescriptorDecodingError.oversized
    }
    guard validJSONDepth(data) else {
      throw ManifestReplayDescriptorDecodingError.malformed
    }
    let dto: ReplayDescriptorDTO
    do {
      dto = try JSONDecoder().decode(ReplayDescriptorDTO.self, from: data)
    } catch {
      throw ManifestReplayDescriptorDecodingError.malformed
    }
    do {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
      guard try encoder.encode(dto) == data else {
        throw ManifestReplayDescriptorDecodingError.nonCanonical
      }
    } catch let error as ManifestReplayDescriptorDecodingError {
      throw error
    } catch {
      throw ManifestReplayDescriptorDecodingError.malformed
    }
    do {
      return try build(dto, raw: data)
    } catch {
      throw ManifestReplayDescriptorDecodingError.invalidDescriptor
    }
  }

  private static func build(
    _ dto: ReplayDescriptorDTO,
    raw: Data
  ) throws -> ValidatedReplayDescriptor {
    guard dto.schemaVersion == currentSchemaVersion,
      dto.scope.release == "genshinOfficialCN",
      dto.scope.categories == ["game"],
      dto.evidenceMetadata.profileRevision > 0,
      dto.observations.count <= 256,
      let byteSize = UInt64(exactly: raw.count)
    else {
      throw ManifestReplayDescriptorDecodingError.invalidDescriptor
    }
    let fixtureID = try ManifestFixtureID(dto.scope.fixtureID)
    let intent = try makeIntent(dto.scope.intent)
    let request = try ManifestInspectionRequest(
      release: .genshinOfficialCN,
      intent: intent,
      categories: [.game],
      cachePolicy: .fixtureOnly(id: fixtureID)
    )
    let availability = try makeAvailability(dto.availability)
    let branches = ManifestInspectionFactory.makeBranchSummary(
      officialVersion: try GameVersion(dto.branches.officialVersion),
      preDownloadVersion: try dto.branches.preDownloadVersion.map(GameVersion.init)
    )
    let slotTargetVersion = targetVersion(for: intent, branches: branches)
    let target = try dto.target.map { value in
      guard let slotTargetVersion else {
        throw ManifestReplayDescriptorDecodingError.invalidDescriptor
      }
      return try makeTarget(value, targetVersion: slotTargetVersion)
    }
    let patch = try dto.patch.map { value in
      guard let sourceVersion = sourceVersion(intent), let slotTargetVersion else {
        throw ManifestReplayDescriptorDecodingError.invalidDescriptor
      }
      return try makePatch(
        value,
        sourceVersion: sourceVersion,
        targetVersion: slotTargetVersion
      )
    }
    let observations = try dto.observations.map(makeObservation)
    try ManifestInspectionFactory.validateInspectionShape(
      request: request,
      availability: availability,
      branches: branches,
      target: target,
      patch: patch,
      observations: observations
    )
    let observedAt = try makeDate(dto.evidenceMetadata.observedAtUnixSeconds)
    let expiresAt = try dto.evidenceMetadata.expiresAtUnixSeconds.map(makeDate)
    guard expiresAt.map({ $0 > observedAt }) != false else {
      throw ManifestReplayDescriptorDecodingError.invalidDescriptor
    }
    let expectedKinds = ManifestInspectionFactory.expectedEvidenceArtifactKinds(
      availability: availability,
      target: target,
      patch: patch,
      includesFixtureDescriptor: false
    )
    return ValidatedReplayDescriptor(
      schemaVersion: dto.schemaVersion,
      fixtureID: fixtureID,
      expectedRequest: request,
      availability: availability,
      branches: branches,
      target: target,
      patch: patch,
      profileRevision: dto.evidenceMetadata.profileRevision,
      observedAt: observedAt,
      expiresAt: expiresAt,
      schemaBaseline: try ManifestSchemaBaseline(dto.evidenceMetadata.schemaBaseline),
      observations: observations,
      expectedArtifactKinds: expectedKinds,
      fixtureDescriptorSHA256: sha256(raw),
      fixtureDescriptorByteSize: byteSize
    )
  }

  private static func makeIntent(_ dto: ReplayIntentDTO) throws -> ManifestIntent {
    switch dto.kind {
    case "full":
      guard dto.sourceVersion == nil else {
        throw ManifestReplayDescriptorDecodingError.invalidDescriptor
      }
      return .full
    case "update":
      guard let sourceVersion = dto.sourceVersion else {
        throw ManifestReplayDescriptorDecodingError.invalidDescriptor
      }
      return try .update(from: GameVersion(sourceVersion))
    case "preDownload":
      return try .preDownload(from: dto.sourceVersion.map(GameVersion.init))
    default:
      throw ManifestReplayDescriptorDecodingError.invalidDescriptor
    }
  }

  private static func makeAvailability(_ value: String) throws -> ManifestAvailability {
    guard let availability = ManifestAvailability(rawValue: value) else {
      throw ManifestReplayDescriptorDecodingError.invalidDescriptor
    }
    return availability
  }

  private static func makeTarget(
    _ dto: ReplayTargetDTO,
    targetVersion: GameVersion
  ) throws -> BuildManifest {
    let sizes = try ManifestInspectionFactory.makeChunkSizeSummary(
      targetInstalledBytes: dto.game.targetInstalledBytes,
      referencedChunkCompressedBytes: dto.game.referencedChunkCompressedBytes,
      uniqueChunkObjectBytes: dto.game.uniqueChunkObjectBytes
    )
    let game = try ManifestInspectionFactory.makeChunkManifest(
      fileCount: dto.game.fileCount,
      directoryCount: dto.game.directoryCount,
      chunkReferenceCount: dto.game.chunkReferenceCount,
      uniqueChunkObjectCount: dto.game.uniqueChunkObjectCount,
      sizes: sizes
    )
    return try ManifestInspectionFactory.makeBuildManifest(
      targetVersion: targetVersion,
      categories: [.game: game]
    )
  }

  private static func makePatch(
    _ dto: ReplayPatchDTO,
    sourceVersion: GameVersion,
    targetVersion: GameVersion
  ) throws -> PatchManifest {
    let confidence: SizeConfidence
    switch dto.game.confidence {
    case "exact": confidence = .exact
    case "lowerBound": confidence = .lowerBound
    case "unknown": confidence = .unknown
    default: throw ManifestReplayDescriptorDecodingError.invalidDescriptor
    }
    let sizes = try ManifestInspectionFactory.makeDiffSizeSummary(
      selectedPatchObjectBytes: dto.game.selectedPatchObjectBytes,
      estimatedDownloadBytes: dto.game.estimatedDownloadBytes,
      confidence: confidence
    )
    let game = try ManifestInspectionFactory.makeDiffManifest(
      changedFileCount: dto.game.changedFileCount,
      deletedFileCount: dto.game.deletedFileCount,
      patchReferenceCount: dto.game.patchReferenceCount,
      uniquePatchObjectCount: dto.game.uniquePatchObjectCount,
      sizes: sizes
    )
    return try ManifestInspectionFactory.makePatchManifest(
      sourceVersion: sourceVersion,
      targetVersion: targetVersion,
      categories: [.game: game]
    )
  }

  private static func targetVersion(
    for intent: ManifestIntent,
    branches: BranchSummary
  ) -> GameVersion? {
    switch intent {
    case .full, .update: branches.officialVersion
    case .preDownload: branches.preDownloadVersion
    }
  }

  private static func sourceVersion(_ intent: ManifestIntent) -> GameVersion? {
    switch intent {
    case .full: nil
    case .update(let source), .preDownload(from: .some(let source)): source
    case .preDownload(from: nil): nil
    }
  }

  private static func makeObservation(_ dto: ReplayObservationDTO) throws -> ManifestObservation {
    let severity: ManifestObservationSeverity
    switch dto.severity {
    case "info": severity = .info
    case "warning": severity = .warning
    case "error": severity = .error
    default: throw ManifestReplayDescriptorDecodingError.invalidDescriptor
    }
    return try ManifestInspectionFactory.makeObservation(code: dto.code, severity: severity)
  }

  private static func makeDate(_ seconds: Int64) throws -> Date {
    let maximumUnixSeconds: Int64 = 253_402_300_799
    guard seconds >= 0, seconds <= maximumUnixSeconds else {
      throw ManifestReplayDescriptorDecodingError.invalidDescriptor
    }
    let value = TimeInterval(seconds)
    guard value.isFinite else {
      throw ManifestReplayDescriptorDecodingError.invalidDescriptor
    }
    return Date(timeIntervalSince1970: value)
  }

  private static func validJSONDepth(_ data: Data) -> Bool {
    var depth = 0
    var inString = false
    var escaped = false
    for byte in data {
      if inString {
        if escaped {
          escaped = false
        } else if byte == 92 {
          escaped = true
        } else if byte == 34 {
          inString = false
        }
      } else if byte == 34 {
        inString = true
      } else if byte == 123 || byte == 91 {
        depth += 1
        if depth > maximumDepth { return false }
      } else if byte == 125 || byte == 93 {
        depth -= 1
        if depth < 0 { return false }
      }
    }
    return depth == 0 && !inString
  }

  private static func sha256(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
}

private struct ReplayDescriptorDTO: Codable {
  let schemaVersion: UInt8
  let scope: ReplayScopeDTO
  let availability: String
  let branches: ReplayBranchesDTO
  let target: ReplayTargetDTO?
  let patch: ReplayPatchDTO?
  let evidenceMetadata: ReplayEvidenceMetadataDTO
  let observations: [ReplayObservationDTO]
}

private struct ReplayScopeDTO: Codable {
  let fixtureID: String
  let release: String
  let intent: ReplayIntentDTO
  let categories: [String]
}

private struct ReplayIntentDTO: Codable {
  let kind: String
  let sourceVersion: String?
}

private struct ReplayBranchesDTO: Codable {
  let officialVersion: String
  let preDownloadVersion: String?
}

private struct ReplayTargetDTO: Codable {
  let game: ReplayChunkSummaryDTO
}

private struct ReplayChunkSummaryDTO: Codable {
  let fileCount: UInt64
  let directoryCount: UInt64
  let chunkReferenceCount: UInt64
  let uniqueChunkObjectCount: UInt64
  let targetInstalledBytes: UInt64
  let referencedChunkCompressedBytes: UInt64
  let uniqueChunkObjectBytes: UInt64
}

private struct ReplayPatchDTO: Codable {
  let game: ReplayDiffSummaryDTO
}

private struct ReplayDiffSummaryDTO: Codable {
  let changedFileCount: UInt64
  let deletedFileCount: UInt64
  let patchReferenceCount: UInt64
  let uniquePatchObjectCount: UInt64
  let selectedPatchObjectBytes: UInt64
  let estimatedDownloadBytes: UInt64?
  let confidence: String
}

private struct ReplayEvidenceMetadataDTO: Codable {
  let profileRevision: UInt64
  let observedAtUnixSeconds: Int64
  let expiresAtUnixSeconds: Int64?
  let schemaBaseline: String
}

private struct ReplayObservationDTO: Codable {
  let code: String
  let severity: String
}
