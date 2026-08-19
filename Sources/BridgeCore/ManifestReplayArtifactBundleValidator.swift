import CryptoKit
import Foundation

struct ManifestReplayArtifactData: Sendable {
  let kind: ManifestEvidenceArtifactKind
  let data: Data
}

extension ManifestReplayArtifactData: CustomStringConvertible,
  CustomDebugStringConvertible, CustomReflectable
{
  var description: String { "<redacted>" }
  var debugDescription: String { "<redacted>" }
  var customMirror: Mirror {
    Mirror(self, children: ["redacted": true], displayStyle: .struct)
  }
}

struct ManifestReplayArtifactBundleLimits: Equatable, Sendable {
  static let `default` = ManifestReplayArtifactBundleLimits(
    branchResponseBytes: 1 * 1_024 * 1_024,
    buildResponseBytes: 8 * 1_024 * 1_024,
    patchResponseBytes: 8 * 1_024 * 1_024,
    chunkManifestBytes: 64 * 1_024 * 1_024,
    diffManifestBytes: 64 * 1_024 * 1_024,
    totalBytes: 128 * 1_024 * 1_024
  )

  let branchResponseBytes: UInt64
  let buildResponseBytes: UInt64
  let patchResponseBytes: UInt64
  let chunkManifestBytes: UInt64
  let diffManifestBytes: UInt64
  let totalBytes: UInt64

  init(
    branchResponseBytes: UInt64,
    buildResponseBytes: UInt64,
    patchResponseBytes: UInt64,
    chunkManifestBytes: UInt64,
    diffManifestBytes: UInt64,
    totalBytes: UInt64
  ) {
    self.branchResponseBytes = branchResponseBytes
    self.buildResponseBytes = buildResponseBytes
    self.patchResponseBytes = patchResponseBytes
    self.chunkManifestBytes = chunkManifestBytes
    self.diffManifestBytes = diffManifestBytes
    self.totalBytes = totalBytes
  }

  fileprivate func maximumBytes(for kind: ManifestEvidenceArtifactKind) -> UInt64? {
    switch kind {
    case .branchResponse: branchResponseBytes
    case .buildResponse: buildResponseBytes
    case .patchResponse: patchResponseBytes
    case .chunkManifest: chunkManifestBytes
    case .diffManifest: diffManifestBytes
    case .fixtureDescriptor: nil
    }
  }

  fileprivate var doesNotExceedDefault: Bool {
    let defaults = Self.default
    return branchResponseBytes <= defaults.branchResponseBytes
      && buildResponseBytes <= defaults.buildResponseBytes
      && patchResponseBytes <= defaults.patchResponseBytes
      && chunkManifestBytes <= defaults.chunkManifestBytes
      && diffManifestBytes <= defaults.diffManifestBytes
      && totalBytes <= defaults.totalBytes
  }
}

struct ValidatedReplayArtifactData: Equatable, Sendable {
  let kind: ManifestEvidenceArtifactKind
  let data: Data
  let sha256: ManifestSHA256
  let byteSize: UInt64

  fileprivate init(
    kind: ManifestEvidenceArtifactKind,
    data: Data,
    sha256: ManifestSHA256,
    byteSize: UInt64
  ) {
    self.kind = kind
    self.data = data
    self.sha256 = sha256
    self.byteSize = byteSize
  }
}

extension ValidatedReplayArtifactData: CustomStringConvertible,
  CustomDebugStringConvertible, CustomReflectable
{
  var description: String { "<redacted>" }
  var debugDescription: String { "<redacted>" }
  var customMirror: Mirror {
    Mirror(self, children: ["redacted": true], displayStyle: .struct)
  }
}

/// Actual byte identity only. It does not prove semantic derivation or authorize replay.
struct ValidatedReplayArtifactBundle: Equatable, Sendable {
  let descriptor: ValidatedReplayDescriptor
  let externalArtifacts: [ValidatedReplayArtifactData]
  let byteEvidence: ManifestEvidence
  let totalByteSize: UInt64

  fileprivate init(
    descriptor: ValidatedReplayDescriptor,
    externalArtifacts: [ValidatedReplayArtifactData],
    byteEvidence: ManifestEvidence,
    totalByteSize: UInt64
  ) {
    self.descriptor = descriptor
    self.externalArtifacts = externalArtifacts
    self.byteEvidence = byteEvidence
    self.totalByteSize = totalByteSize
  }
}

extension ValidatedReplayArtifactBundle: CustomStringConvertible,
  CustomDebugStringConvertible, CustomReflectable
{
  var description: String { "<redacted>" }
  var debugDescription: String { "<redacted>" }
  var customMirror: Mirror {
    Mirror(self, children: ["redacted": true], displayStyle: .struct)
  }
}

enum ManifestReplayArtifactBundleValidationError: Error, Equatable, Sendable {
  case invalidBundle
  case oversized
}

enum ManifestReplayArtifactBundleValidator {
  private static let hashChunkBytes = 64 * 1_024

  static func validate(
    descriptor: ValidatedReplayDescriptor,
    artifacts: [ManifestReplayArtifactData],
    limits: ManifestReplayArtifactBundleLimits = .default
  ) throws -> ValidatedReplayArtifactBundle {
    try Task.checkCancellation()
    let preflight = try preflight(
      descriptor: descriptor,
      artifacts: artifacts,
      limits: limits
    )
    var validated: [ValidatedReplayArtifactData] = []
    var evidenceArtifacts: [ManifestEvidenceArtifact] = []
    validated.reserveCapacity(preflight.ordered.count)
    evidenceArtifacts.reserveCapacity(preflight.ordered.count + 1)
    for item in preflight.ordered {
      try Task.checkCancellation()
      let snapshot = try ownedSnapshotAndSHA256(
        item.artifact.data,
        expectedCount: item.byteCount
      )
      let evidence = try ManifestInspectionFactory.makeEvidenceArtifact(
        kind: item.artifact.kind,
        sha256: snapshot.sha256,
        byteSize: item.byteSize
      )
      validated.append(
        ValidatedReplayArtifactData(
          kind: item.artifact.kind,
          data: snapshot.data,
          sha256: evidence.sha256,
          byteSize: item.byteSize
        ))
      evidenceArtifacts.append(evidence)
    }
    try Task.checkCancellation()
    evidenceArtifacts.append(
      try ManifestInspectionFactory.makeEvidenceArtifact(
        kind: .fixtureDescriptor,
        sha256: descriptor.fixtureDescriptorSHA256,
        byteSize: descriptor.fixtureDescriptorByteSize
      ))
    let byteEvidence = try ManifestInspectionFactory.makeEvidence(
      release: descriptor.expectedRequest.release,
      profileRevision: descriptor.profileRevision,
      observedAt: descriptor.observedAt,
      expiresAt: descriptor.expiresAt,
      schemaBaseline: descriptor.schemaBaseline.value,
      artifacts: evidenceArtifacts
    )
    try Task.checkCancellation()
    return ValidatedReplayArtifactBundle(
      descriptor: descriptor,
      externalArtifacts: validated,
      byteEvidence: byteEvidence,
      totalByteSize: preflight.totalByteSize
    )
  }

  private static func preflight(
    descriptor: ValidatedReplayDescriptor,
    artifacts: [ManifestReplayArtifactData],
    limits: ManifestReplayArtifactBundleLimits
  ) throws -> BundlePreflight {
    guard limits.doesNotExceedDefault,
      descriptor.fixtureDescriptorByteSize > 0,
      descriptor.fixtureDescriptorByteSize <= UInt64(ManifestReplayDescriptorDecoder.maximumBytes)
    else {
      throw ManifestReplayArtifactBundleValidationError.invalidBundle
    }
    let expectedKinds = ManifestInspectionFactory.expectedEvidenceArtifactKinds(
      availability: descriptor.availability,
      target: descriptor.target,
      selectedLdiff: descriptor.selectedLdiff,
      includesFixtureDescriptor: false
    )
    guard descriptor.expectedArtifactKinds == expectedKinds,
      !expectedKinds.contains(.fixtureDescriptor),
      Set(expectedKinds).count == expectedKinds.count,
      artifacts.count == expectedKinds.count
    else {
      throw ManifestReplayArtifactBundleValidationError.invalidBundle
    }
    var byKind: [ManifestEvidenceArtifactKind: ManifestReplayArtifactData] = [:]
    var byteCounts: [ManifestEvidenceArtifactKind: Int] = [:]
    var total = descriptor.fixtureDescriptorByteSize
    for artifact in artifacts {
      guard artifact.kind != .fixtureDescriptor, byKind[artifact.kind] == nil,
        expectedKinds.contains(artifact.kind), !artifact.data.isEmpty,
        let byteSize = UInt64(exactly: artifact.data.count),
        let maximumBytes = limits.maximumBytes(for: artifact.kind)
      else {
        throw ManifestReplayArtifactBundleValidationError.invalidBundle
      }
      guard byteSize <= maximumBytes else {
        throw ManifestReplayArtifactBundleValidationError.oversized
      }
      let (nextTotal, overflow) = total.addingReportingOverflow(byteSize)
      guard !overflow, nextTotal <= limits.totalBytes else {
        throw ManifestReplayArtifactBundleValidationError.oversized
      }
      total = nextTotal
      byKind[artifact.kind] = artifact
      byteCounts[artifact.kind] = artifact.data.count
    }
    let ordered = try expectedKinds.map { kind -> PreflightArtifact in
      guard let artifact = byKind[kind], let byteCount = byteCounts[kind],
        let byteSize = UInt64(exactly: byteCount)
      else {
        throw ManifestReplayArtifactBundleValidationError.invalidBundle
      }
      return PreflightArtifact(
        artifact: artifact,
        byteCount: byteCount,
        byteSize: byteSize
      )
    }
    return BundlePreflight(ordered: ordered, totalByteSize: total)
  }

  private static func ownedSnapshotAndSHA256(
    _ source: Data,
    expectedCount: Int
  ) throws -> (data: Data, sha256: String) {
    guard source.count == expectedCount else {
      throw ManifestReplayArtifactBundleValidationError.invalidBundle
    }
    var snapshot = Data()
    snapshot.reserveCapacity(expectedCount)
    var hasher = SHA256()
    var offset = 0
    while offset < expectedCount {
      try Task.checkCancellation()
      let end = min(offset + hashChunkBytes, expectedCount)
      let startIndex = source.index(source.startIndex, offsetBy: offset)
      let endIndex = source.index(source.startIndex, offsetBy: end)
      let ownedChunk = source.subdata(in: startIndex..<endIndex)
      snapshot.append(ownedChunk)
      hasher.update(data: ownedChunk)
      offset = end
    }
    guard snapshot.count == expectedCount else {
      throw ManifestReplayArtifactBundleValidationError.invalidBundle
    }
    let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
    return (snapshot, digest)
  }
}

private struct PreflightArtifact {
  let artifact: ManifestReplayArtifactData
  let byteCount: Int
  let byteSize: UInt64
}

private struct BundlePreflight {
  let ordered: [PreflightArtifact]
  let totalByteSize: UInt64
}
