import Foundation
import Testing

@testable import BridgeCore

struct ManifestReplayAdapterTests {
  @Test
  func replaysAllFourAvailabilityStatesExactly() async throws {
    let source = try GameVersion("1.0.0")
    let target = try GameVersion("2.0.0")
    let availableRequest = try fixtureRequest("available", intent: .update(from: source))
    let upToDateRequest = try fixtureRequest("up-to-date", intent: .update(from: target))
    let unpublishedRequest = try fixtureRequest(
      "preload-unpublished", intent: .preDownload(from: nil))
    let unavailableRequest = try fixtureRequest(
      "ldiff-unavailable", intent: .update(from: source))
    let fixtures = try [
      makeFixture(
        request: availableRequest,
        candidate: makeInspection(
          request: availableRequest, availability: .available,
          officialVersion: target, target: makeBuild(target),
          selectedLdiff: makeLdiff(source: source, target: target),
          artifactKinds: [
            .branchResponse, .buildResponse, .patchResponse, .chunkManifest, .diffManifest,
            .fixtureDescriptor,
          ])),
      makeFixture(
        request: upToDateRequest,
        candidate: makeInspection(
          request: upToDateRequest, availability: .upToDate,
          officialVersion: target, target: makeBuild(target), selectedLdiff: nil,
          artifactKinds: [
            .branchResponse, .buildResponse, .chunkManifest, .fixtureDescriptor,
          ])),
      makeFixture(
        request: unpublishedRequest,
        candidate: makeInspection(
          request: unpublishedRequest, availability: .preDownloadNotPublished,
          officialVersion: target, target: nil, selectedLdiff: nil,
          artifactKinds: [.branchResponse, .fixtureDescriptor])),
      makeFixture(
        request: unavailableRequest,
        candidate: makeInspection(
          request: unavailableRequest, availability: .directLdiffUnavailable,
          officialVersion: target, target: makeBuild(target), selectedLdiff: nil,
          artifactKinds: [
            .branchResponse, .buildResponse, .patchResponse, .chunkManifest,
            .fixtureDescriptor,
          ])),
    ]
    let adapter = ManifestReplayAdapter(registry: try ManifestReplayRegistry(fixtures))

    var availabilities: [ManifestAvailability] = []
    for fixture in fixtures {
      let inspection = try await adapter.inspect(fixture.expectedRequest)
      #expect(inspection == fixture.inspection)
      availabilities.append(inspection.availability)
    }
    #expect(
      availabilities == [
        .available, .upToDate, .preDownloadNotPublished, .directLdiffUnavailable,
      ])
  }

  @Test
  func replaysAvailablePreDownloadWithoutSource() async throws {
    let official = try GameVersion("2.0.0")
    let target = try GameVersion("2.1.0-pre")
    let request = try fixtureRequest("preload-full", intent: .preDownload(from: nil))
    let fixture = try makeFixture(
      request: request,
      candidate: makeInspection(
        request: request, availability: .available,
        officialVersion: official, preDownloadVersion: target,
        target: makeBuild(target), selectedLdiff: nil,
        artifactKinds: [.branchResponse, .buildResponse, .chunkManifest, .fixtureDescriptor]))
    let adapter = ManifestReplayAdapter(registry: try ManifestReplayRegistry([fixture]))

    let result = try await adapter.inspect(request)
    #expect(result == fixture.inspection)
    #expect(result.branches.preDownloadVersion == target)
    #expect(result.target?.targetVersion == target)
    #expect(result.selectedLdiff == nil)
  }

  @Test
  func replaysAvailablePreDownloadWithExactSourceLdiff() async throws {
    let source = try GameVersion("2.0.0")
    let target = try GameVersion("2.1.0-pre")
    let request = try fixtureRequest(
      "preload-patch", intent: .preDownload(from: source))
    let fixture = try makeFixture(
      request: request,
      candidate: makeInspection(
        request: request, availability: .available,
        officialVersion: source, preDownloadVersion: target,
        target: makeBuild(target), selectedLdiff: makeLdiff(source: source, target: target),
        artifactKinds: [
          .branchResponse, .buildResponse, .patchResponse, .chunkManifest, .diffManifest,
          .fixtureDescriptor,
        ]))
    let adapter = ManifestReplayAdapter(registry: try ManifestReplayRegistry([fixture]))

    let result = try await adapter.inspect(request)
    #expect(result == fixture.inspection)
    #expect(result.branches.preDownloadVersion == target)
    #expect(result.selectedLdiff?.sourceVersion == source)
    #expect(result.selectedLdiff?.targetVersion == target)
  }

  @Test
  func enforcesExactScopeUnknownDuplicateAndNonfixturePolicies() async throws {
    let id = try ManifestFixtureID("scope")
    let target = try GameVersion("2.0.0")
    let exact = try ManifestInspectionRequest(
      release: .genshinOfficialCN, intent: .full, categories: [.game],
      cachePolicy: .fixtureOnly(id: id))
    let candidate = try makeInspection(
      request: exact, availability: .available,
      officialVersion: target, target: makeBuild(target), selectedLdiff: nil,
      artifactKinds: [.branchResponse, .buildResponse, .chunkManifest, .fixtureDescriptor])
    let fixture = try ManifestReplayFixture.make(
      fixtureID: id, expectedRequest: exact, candidate: candidate)
    let registry = try ManifestReplayRegistry([fixture])
    let adapter = ManifestReplayAdapter(registry: registry)

    let canary = "request-secret-canary"
    let mismatched = try ManifestInspectionRequest(
      release: .genshinOfficialCN,
      intent: .update(from: GameVersion(canary)), categories: [.game],
      cachePolicy: .fixtureOnly(id: id))
    do {
      _ = try await adapter.inspect(mismatched)
      Issue.record("Expected exact request mismatch to fail")
    } catch {
      #expect(error as? ManifestAdapterError == .fixtureUnavailable(id))
      #expect(!String(reflecting: error).contains(canary))
    }

    let unknownID = try ManifestFixtureID("unknown")
    let unknown = try ManifestInspectionRequest(
      release: .genshinOfficialCN, intent: .full, categories: [.game],
      cachePolicy: .fixtureOnly(id: unknownID))
    await #expect(throws: ManifestAdapterError.fixtureUnavailable(unknownID)) {
      try await adapter.inspect(unknown)
    }
    #expect(throws: ManifestAdapterError.invalidManifest) {
      try ManifestReplayRegistry([fixture, fixture])
    }
    #expect(throws: ManifestAdapterError.invalidManifest) {
      try ManifestReplayFixture.make(
        fixtureID: unknownID, expectedRequest: exact, candidate: candidate)
    }

    for policy in [
      ManifestCachePolicy.freshCache(maxAgeSeconds: 60),
      .reloadIgnoringCache,
    ] {
      let request = try ManifestInspectionRequest(
        release: .genshinOfficialCN, intent: .full, categories: [.game],
        cachePolicy: policy)
      await #expect(throws: ManifestAdapterError.missingEndpointEvidence) {
        try await adapter.inspect(request)
      }
    }
  }

  @Test
  func deeplyRevalidatesSummariesIdentityAndArtifactOrder() throws {
    let id = try ManifestFixtureID("deep-validation")
    let targetVersion = try GameVersion("2.0.0")
    let request = try fixtureRequest(id.value, intent: .full)
    let candidate = try makeInspection(
      request: request, availability: .available,
      officialVersion: targetVersion, target: makeBuild(targetVersion), selectedLdiff: nil,
      artifactKinds: [.branchResponse, .buildResponse, .chunkManifest, .fixtureDescriptor])

    let validSummary = try #require(candidate.target?.categories[.game])
    let forgedSummary = ChunkManifest(
      fileCount: 0,
      directoryCount: validSummary.directoryCount,
      chunkReferenceCount: validSummary.chunkReferenceCount,
      uniqueChunkObjectCount: validSummary.uniqueChunkObjectCount,
      sizes: validSummary.sizes)
    let forgedTarget = BuildManifest(
      targetVersion: targetVersion, categories: [.game: forgedSummary])
    let forgedInspection = ManifestInspection(
      release: candidate.release, intent: candidate.intent,
      availability: candidate.availability, branches: candidate.branches,
      target: forgedTarget, selectedLdiff: candidate.selectedLdiff, origin: candidate.origin,
      evidence: candidate.evidence, observations: candidate.observations)
    #expect(throws: ManifestAdapterError.invalidManifest) {
      try ManifestReplayFixture.make(
        fixtureID: id, expectedRequest: request, candidate: forgedInspection)
    }

    let unsortedEvidence = ManifestEvidence(
      release: candidate.evidence.release,
      profileRevision: candidate.evidence.profileRevision,
      observedAt: candidate.evidence.observedAt,
      expiresAt: candidate.evidence.expiresAt,
      schemaBaseline: candidate.evidence.schemaBaseline,
      artifacts: Array(candidate.evidence.artifacts.reversed()))
    let unsorted = ManifestInspection(
      release: candidate.release, intent: candidate.intent,
      availability: candidate.availability, branches: candidate.branches,
      target: candidate.target, selectedLdiff: candidate.selectedLdiff,
      origin: candidate.origin,
      evidence: unsortedEvidence, observations: candidate.observations)
    #expect(throws: ManifestAdapterError.invalidManifest) {
      try ManifestReplayFixture.make(
        fixtureID: id, expectedRequest: request, candidate: unsorted)
    }

    let wrongIntent = ManifestInspection(
      release: candidate.release,
      intent: .preDownload(from: nil),
      availability: candidate.availability,
      branches: candidate.branches, target: candidate.target,
      selectedLdiff: candidate.selectedLdiff,
      origin: candidate.origin, evidence: candidate.evidence,
      observations: candidate.observations)
    #expect(throws: ManifestAdapterError.invalidManifest) {
      try ManifestReplayFixture.make(
        fixtureID: id, expectedRequest: request, candidate: wrongIntent)
    }
  }

  @Test
  func rejectsDirectUnavailableExtraDiffEvidence() throws {
    let id = try ManifestFixtureID("unavailable-extra-diff")
    let source = try GameVersion("1.0.0")
    let target = try GameVersion("2.0.0")
    let request = try fixtureRequest(id.value, intent: .update(from: source))
    let current = try makeInspection(
      request: request, availability: .directLdiffUnavailable,
      officialVersion: target, target: makeBuild(target), selectedLdiff: nil,
      artifactKinds: [
        .branchResponse, .buildResponse, .patchResponse, .chunkManifest,
        .fixtureDescriptor,
      ])
    let extraDiff = ManifestInspection(
      release: current.release, intent: current.intent,
      availability: current.availability, branches: current.branches,
      target: current.target, selectedLdiff: current.selectedLdiff, origin: current.origin,
      evidence: try evidence([
        .branchResponse, .buildResponse, .patchResponse, .chunkManifest, .diffManifest,
        .fixtureDescriptor,
      ]), observations: current.observations)

    #expect(throws: ManifestAdapterError.invalidManifest) {
      try ManifestReplayFixture.make(
        fixtureID: id, expectedRequest: request, candidate: extraDiff)
    }
  }

  @Test
  func honorsCancellationAndSupportsDeterministicConcurrentReads() async throws {
    let target = try GameVersion("2.0.0")
    let request = try fixtureRequest("concurrent", intent: .full)
    let fixture = try makeFixture(
      request: request,
      candidate: makeInspection(
        request: request, availability: .available,
        officialVersion: target, target: makeBuild(target), selectedLdiff: nil,
        artifactKinds: [.branchResponse, .buildResponse, .chunkManifest, .fixtureDescriptor]))
    let adapter = ManifestReplayAdapter(registry: try ManifestReplayRegistry([fixture]))

    let cancelled = Task { () throws -> ManifestInspection in
      withUnsafeCurrentTask { $0?.cancel() }
      return try await adapter.inspect(request)
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }

    let results = try await withThrowingTaskGroup(
      of: ManifestInspection.self,
      returning: [ManifestInspection].self
    ) { group in
      for _ in 0..<16 {
        group.addTask { try await adapter.inspect(request) }
      }
      var values: [ManifestInspection] = []
      for try await value in group { values.append(value) }
      return values
    }
    #expect(results.count == 16)
    #expect(results.allSatisfy { $0 == fixture.inspection })
  }

  @Test
  func replayTypesExposeNoSensitiveOrDecodableSurface() throws {
    let target = try GameVersion("2.0.0")
    let request = try fixtureRequest("surface", intent: .full)
    let fixture = try makeFixture(
      request: request,
      candidate: makeInspection(
        request: request, availability: .available,
        officialVersion: target, target: makeBuild(target), selectedLdiff: nil,
        artifactKinds: [.branchResponse, .buildResponse, .chunkManifest, .fixtureDescriptor]))
    let registry = try ManifestReplayRegistry([fixture])
    let adapter = ManifestReplayAdapter(registry: registry)
    let labels = [fixture, registry, adapter].flatMap {
      Mirror(reflecting: $0).children.compactMap(\.label)
    }.map { $0.lowercased() }
    for forbidden in [
      "url", "path", "token", "password", "package", "header", "cookie", "transport",
      "session", "filemanager",
    ] {
      #expect(!labels.contains(where: { $0.contains(forbidden) }))
    }
    #expect(!isDecodable(ManifestReplayFixture.self))
    #expect(!isDecodable(ManifestReplayRegistry.self))
    #expect(!isDecodable(ManifestReplayAdapter.self))
  }

  private func fixtureRequest(
    _ id: String,
    intent: ManifestIntent
  ) throws -> ManifestInspectionRequest {
    try ManifestInspectionRequest(
      release: .genshinOfficialCN,
      intent: intent,
      categories: [.game],
      cachePolicy: .fixtureOnly(id: ManifestFixtureID(id))
    )
  }

  private func makeFixture(
    request: ManifestInspectionRequest,
    candidate: ManifestInspection
  ) throws -> ManifestReplayFixture {
    guard case .fixtureOnly(let id) = request.cachePolicy else {
      throw ManifestAdapterError.invalidManifest
    }
    return try ManifestReplayFixture.make(
      fixtureID: id,
      expectedRequest: request,
      candidate: candidate
    )
  }

  private func makeInspection(
    request: ManifestInspectionRequest,
    availability: ManifestAvailability,
    officialVersion: GameVersion,
    preDownloadVersion: GameVersion? = nil,
    target: BuildManifest?,
    selectedLdiff: LdiffSelection?,
    artifactKinds: [ManifestEvidenceArtifactKind]
  ) throws -> ManifestInspection {
    guard case .fixtureOnly(let id) = request.cachePolicy else {
      throw ManifestAdapterError.invalidManifest
    }
    let branch = ManifestInspectionFactory.makeBranchSummary(
      officialVersion: officialVersion,
      preDownloadVersion: preDownloadVersion
    )
    return try ManifestInspectionFactory.makeInspection(
      request: request,
      availability: availability,
      branches: branch,
      target: target,
      selectedLdiff: selectedLdiff,
      origin: .fixture(id),
      evidence: evidence(artifactKinds),
      observations: []
    )
  }

  private func makeBuild(_ target: GameVersion) throws -> BuildManifest {
    let sizes = try ManifestInspectionFactory.makeChunkSizeSummary(
      targetInstalledBytes: 1_000,
      referencedChunkCompressedBytes: 800,
      uniqueChunkObjectBytes: 600
    )
    let game = try ManifestInspectionFactory.makeChunkManifest(
      fileCount: 2, directoryCount: 1, chunkReferenceCount: 3,
      uniqueChunkObjectCount: 2, sizes: sizes)
    return try ManifestInspectionFactory.makeBuildManifest(
      targetVersion: target, categories: [.game: game])
  }

  private func makeLdiff(
    source: GameVersion,
    target: GameVersion
  ) throws -> LdiffSelection {
    let game = try ManifestInspectionFactory.makeLdiffSelectionSummary(
      manifestFileRecordCount: 2, selectedPatchFileCount: 1,
      fileRecordsWithoutSelectedPatchCount: 1, selectedDeletionCount: 1,
      uniquePatchObjectCount: 1, selectedPatchObjectBytes: 100)
    return try ManifestInspectionFactory.makeLdiffSelection(
      sourceVersion: source, targetVersion: target, categories: [.game: game])
  }

  private func evidence(
    _ kinds: [ManifestEvidenceArtifactKind]
  ) throws -> ManifestEvidence {
    let artifacts = try kinds.enumerated().map { index, kind in
      try ManifestInspectionFactory.makeEvidenceArtifact(
        kind: kind,
        sha256: String(repeating: String(format: "%x", index % 16), count: 64),
        byteSize: UInt64(index + 1)
      )
    }
    return try ManifestInspectionFactory.makeEvidence(
      release: .genshinOfficialCN,
      profileRevision: 1,
      observedAt: Date(timeIntervalSince1970: 1),
      expiresAt: Date(timeIntervalSince1970: 2),
      schemaBaseline: "schema-1",
      artifacts: artifacts
    )
  }

  private func isDecodable<T>(_ type: T.Type) -> Bool {
    type is any Decodable.Type
  }
}
