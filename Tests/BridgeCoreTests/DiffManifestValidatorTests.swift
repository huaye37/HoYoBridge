import Foundation
import Testing

@testable import BridgeCore

struct DiffManifestValidatorTests {
  @Test
  func validatesSharedObjectDeduplicationAndStablePermutation() throws {
    let source = try version("1.0.0")
    let other = try version("0.9.0")
    let target = try version("2.0.0")
    let shared = try object("shared", bytes: 100)
    let unselected = try object("other", bytes: 50)
    let first = file(
      "Data/a.bin",
      patches: [
        try patch(other, object: unselected),
        try patch(source, object: shared, originalMD5: uppercaseMD5),
      ], targetMD5: uppercaseMD5)
    let second = file("Data/b.bin", patches: [try patch(source, object: shared)])

    let validated = try available(
      source: source, target: target,
      candidate: SemanticDiffManifest(
        targetVersion: target, files: [second, first], deletedPaths: ["old/z", "old/a"]))
    let permuted = try available(
      source: source, target: target,
      candidate: SemanticDiffManifest(
        targetVersion: target,
        files: [first, second], deletedPaths: ["old/a", "old/z"]))

    #expect(validated == permuted)
    #expect(validated.files.map(\.path) == ["Data/a.bin", "Data/b.bin"])
    #expect(validated.deletedPaths == ["old/a", "old/z"])
    #expect(validated.objects.map(\.id) == ["shared"])
    #expect(validated.files[0].targetMD5 == md5)
    #expect(validated.files[0].patch.originalMD5 == md5)
    #expect(validated.summary.changedFileCount == 2)
    #expect(validated.summary.deletedFileCount == 2)
    #expect(validated.summary.patchReferenceCount == 2)
    #expect(validated.summary.uniquePatchObjectCount == 1)
    #expect(validated.summary.sizes.selectedPatchObjectBytes == 100)
    #expect(validated.summary.sizes.estimatedDownloadBytes == 100)
    #expect(validated.summary.sizes.confidence == .lowerBound)
  }

  @Test
  func selectsExactSourceAndDistinguishesMissingFromMalformed() throws {
    let source = try version("1.0.0")
    let other = try version("0.9.0")
    let target = try version("2.0.0")
    let object = try object("patch", bytes: 10)
    let missing = SemanticDiffManifest(
      targetVersion: target,
      files: [file("a", patches: [try patch(other, object: object)])],
      deletedPaths: [])
    #expect(
      try validate(source: source, target: target, candidate: missing)
        == .directPatchUnavailable)

    let duplicate = file(
      "a", patches: [try patch(source, object: object), try patch(source, object: object)])
    #expect(throws: ManifestAdapterError.invalidManifest) {
      try validate(
        source: source, target: target,
        candidate: SemanticDiffManifest(
          targetVersion: target, files: [duplicate], deletedPaths: []))
    }
    let duplicateOtherSource = file(
      "a",
      patches: [
        try patch(source, object: object),
        try patch(other, object: object),
        try patch(other, object: object),
      ])
    #expect(throws: ManifestAdapterError.invalidManifest) {
      try validate(
        source: source, target: target,
        candidate: SemanticDiffManifest(
          targetVersion: target, files: [duplicateOtherSource], deletedPaths: []))
    }

    let badTag = try patch(other, infoTag: source, object: object)
    #expect(throws: ManifestAdapterError.invalidManifest) {
      try validate(
        source: source, target: target,
        candidate: SemanticDiffManifest(
          targetVersion: target,
          files: [file("a", patches: []), file("b", patches: [badTag])],
          deletedPaths: []))
    }
    #expect(throws: ManifestAdapterError.invalidManifest) {
      try validate(
        source: source, target: target,
        candidate: SemanticDiffManifest(
          targetVersion: target,
          files: [file("a", patches: [try patch(target, object: object)])],
          deletedPaths: []))
    }
    #expect(throws: ManifestAdapterError.invalidManifest) {
      try validate(
        source: source, target: target,
        candidate: SemanticDiffManifest(
          targetVersion: other,
          files: [file("a", patches: [try patch(source, object: object)])],
          deletedPaths: []))
    }
  }

  @Test
  func rejectsSliceOverflowOutOfBoundsAndInvalidIntrinsicValues() throws {
    let source = try version("1.0.0")
    let target = try version("2.0.0")
    let maximum = try object("maximum", bytes: .max)
    let bounded = try object("bounded", bytes: 10)
    for invalidPatch in [
      try patch(source, object: maximum, offset: .max, length: 1),
      try patch(source, object: bounded, offset: 5, length: 6),
    ] {
      #expect(throws: ManifestAdapterError.invalidManifest) {
        try validate(
          source: source, target: target,
          candidate: SemanticDiffManifest(
            targetVersion: target,
            files: [file("a", patches: [invalidPatch])], deletedPaths: []))
      }
    }
    #expect(throws: ManifestAdapterError.invalidManifest) {
      try patch(source, object: bounded, length: 0)
    }
    #expect(throws: ManifestAdapterError.invalidManifest) {
      try patch(source, object: bounded, originalMD5: "bad")
    }
    #expect(throws: ManifestAdapterError.invalidManifest) {
      try SemanticPatchSlice(
        sourceVersion: source, infoTag: source, object: bounded,
        patchOffset: 0, patchLength: 1, originalBytes: 1,
        originalMD5: md5, buildID: " bad")
    }
    #expect(throws: ManifestAdapterError.invalidManifest) {
      try validate(
        source: source, target: target,
        candidate: SemanticDiffManifest(
          targetVersion: target,
          files: [
            SemanticDiffFile(
              path: "a", targetBytes: 1, targetMD5: "bad",
              patches: [try patch(source, object: bounded)])
          ],
          deletedPaths: []))
    }
  }

  @Test
  func rejectsConflictingPatchObjectMetadata() throws {
    let source = try version("1.0.0")
    let target = try version("2.0.0")
    let first = try object("same", bytes: 10, checksum: "one")
    let conflict = try object("same", bytes: 11, checksum: "two")
    #expect(throws: ManifestAdapterError.invalidManifest) {
      try validate(
        source: source, target: target,
        candidate: SemanticDiffManifest(
          targetVersion: target,
          files: [
            file("a", patches: [try patch(source, object: first)]),
            file("b", patches: [try patch(source, object: conflict)]),
          ], deletedPaths: []))
    }
  }

  @Test
  func rejectsUnsafeCollidingAndAncestorPathsAcrossUnion() throws {
    let source = try version("1.0.0")
    let target = try version("2.0.0")
    let patch = try patch(source, object: object("patch", bytes: 10))
    for path in [
      "/absolute", "../escape", "a/../b", "a//b", "~user", "a\\b", "a:b",
      " leading", "trailing ", "trailing.", String(repeating: "a", count: 256),
      Array(repeating: "a", count: 33).joined(separator: "/"),
    ] {
      #expect(throws: ManifestAdapterError.invalidManifest) {
        try validate(
          source: source, target: target,
          candidate: SemanticDiffManifest(
            targetVersion: target, files: [file(path, patches: [patch])],
            deletedPaths: []))
      }
    }
    for candidate in [
      SemanticDiffManifest(
        targetVersion: target, files: [file("Data/A", patches: [patch])],
        deletedPaths: ["data/a"]),
      SemanticDiffManifest(
        targetVersion: target, files: [file("a/b", patches: [patch])],
        deletedPaths: ["a"]),
      SemanticDiffManifest(
        targetVersion: target,
        files: [
          file("a", patches: [patch]), file("a/b", patches: [patch]),
        ], deletedPaths: []),
      SemanticDiffManifest(
        targetVersion: target, files: [file("e\u{301}/a", patches: [patch])],
        deletedPaths: ["\u{00e9}/a"]),
    ] {
      #expect(throws: ManifestAdapterError.invalidManifest) {
        try validate(source: source, target: target, candidate: candidate)
      }
    }

    let implicitDirectories = try available(
      source: source, target: target,
      candidate: SemanticDiffManifest(
        targetVersion: target, files: [file("a/b", patches: [patch])],
        deletedPaths: ["c/d"]))
    #expect(implicitDirectories.files.map(\.path) == ["a/b"])
  }

  @Test
  func validatesDeleteOnlyAndRejectsEmptyManifest() throws {
    let source = try version("1.0.0")
    let target = try version("2.0.0")
    let validated = try available(
      source: source, target: target,
      candidate: SemanticDiffManifest(
        targetVersion: target, files: [], deletedPaths: ["old/b", "old/a"]))
    #expect(validated.files.isEmpty)
    #expect(validated.deletedPaths == ["old/a", "old/b"])
    #expect(validated.objects.isEmpty)
    #expect(validated.summary.changedFileCount == 0)
    #expect(validated.summary.deletedFileCount == 2)
    #expect(validated.summary.patchReferenceCount == 0)
    #expect(validated.summary.uniquePatchObjectCount == 0)
    #expect(validated.summary.sizes.selectedPatchObjectBytes == 0)
    #expect(validated.summary.sizes.estimatedDownloadBytes == 0)
    #expect(validated.summary.sizes.confidence == .exact)

    #expect(throws: ManifestAdapterError.invalidManifest) {
      try validate(
        source: source, target: target,
        candidate: SemanticDiffManifest(
          targetVersion: target, files: [], deletedPaths: []))
    }
  }

  @Test
  func rejectsSelectedObjectByteOverflowAndEntryCap() throws {
    let source = try version("1.0.0")
    let target = try version("2.0.0")
    let huge = try object("huge", bytes: .max)
    let one = try object("one", bytes: 1)
    #expect(throws: ManifestAdapterError.invalidManifest) {
      try validate(
        source: source, target: target,
        candidate: SemanticDiffManifest(
          targetVersion: target,
          files: [
            file("a", patches: [try patch(source, object: huge, length: 1)]),
            file("b", patches: [try patch(source, object: one)]),
            file("missing", patches: []),
          ], deletedPaths: []))
    }
    #expect(throws: ManifestAdapterError.invalidManifest) {
      try validate(
        source: source, target: target,
        candidate: SemanticDiffManifest(
          targetVersion: target, files: [],
          deletedPaths: Array(repeating: "same", count: 100_001)))
    }
  }

  @Test
  func validatesOpaqueObjectFieldsAndKeepsPublicSummaryLeafFree() throws {
    for id in [
      "", " leading", "trailing ", "e\u{301}", "line\n",
      String(repeating: "a", count: 257),
    ] {
      #expect(throws: ManifestAdapterError.invalidManifest) {
        try SemanticPatchObject(id: id, objectBytes: 1, checksum: "sum")
      }
    }
    #expect(throws: ManifestAdapterError.invalidManifest) {
      try SemanticPatchObject(id: "id", objectBytes: 0, checksum: "sum")
    }
    #expect(throws: ManifestAdapterError.invalidManifest) {
      try SemanticPatchObject(id: "id", objectBytes: 1, checksum: " bad")
    }

    let source = try version("1.0.0")
    let target = try version("2.0.0")
    let validated = try available(
      source: source, target: target,
      candidate: SemanticDiffManifest(
        targetVersion: target,
        files: [
          file(
            "Data/file",
            patches: [
              try patch(
                source, object: object("object", bytes: 10))
            ])
        ],
        deletedPaths: []))
    let values: [Any] = [validated.summary, validated.summary.sizes]
    let labels = values.flatMap { Mirror(reflecting: $0).children.compactMap(\.label) }
      .map { $0.lowercased() }
    for forbidden in ["path", "objectid", "md5", "checksum", "buildid"] {
      #expect(!labels.contains(where: { $0.contains(forbidden) }))
    }
  }

  private var md5: String { String(repeating: "a", count: 32) }
  private var uppercaseMD5: String { String(repeating: "A", count: 32) }

  private func version(_ value: String) throws -> GameVersion {
    try GameVersion(value)
  }

  private func object(
    _ id: String,
    bytes: UInt64,
    checksum: String? = nil
  ) throws -> SemanticPatchObject {
    try SemanticPatchObject(
      id: id, objectBytes: bytes, checksum: checksum ?? "checksum-\(id)")
  }

  private func patch(
    _ source: GameVersion,
    infoTag: GameVersion? = nil,
    object: SemanticPatchObject,
    offset: UInt64 = 0,
    length: UInt64? = nil,
    originalMD5: String? = nil
  ) throws -> SemanticPatchSlice {
    try SemanticPatchSlice(
      sourceVersion: source,
      infoTag: infoTag ?? source,
      object: object,
      patchOffset: offset,
      patchLength: length ?? object.objectBytes,
      originalBytes: 1,
      originalMD5: originalMD5 ?? md5,
      buildID: "build-\(source.value)"
    )
  }

  private func file(
    _ path: String,
    patches: [SemanticPatchSlice],
    targetMD5: String? = nil
  ) -> SemanticDiffFile {
    SemanticDiffFile(
      path: path, targetBytes: 10,
      targetMD5: targetMD5 ?? md5, patches: patches)
  }

  private func validate(
    source: GameVersion,
    target: GameVersion,
    candidate: SemanticDiffManifest
  ) throws -> DiffManifestValidationResult {
    try DiffManifestValidator.validate(
      category: .game,
      sourceVersion: source,
      targetVersion: target,
      candidate: candidate
    )
  }

  private func available(
    source: GameVersion,
    target: GameVersion,
    candidate: SemanticDiffManifest
  ) throws -> ValidatedDiffManifest {
    let result = try validate(source: source, target: target, candidate: candidate)
    let manifest: ValidatedDiffManifest?
    if case .available(let value) = result {
      manifest = value
    } else {
      manifest = nil
    }
    return try #require(manifest)
  }
}
