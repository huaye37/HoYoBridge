import Foundation

struct SemanticPatchObject: Equatable, Sendable {
  let id: String
  let objectBytes: UInt64
  let checksum: String

  init(id: String, objectBytes: UInt64, checksum: String) throws {
    guard ManifestSemanticValidation.isOpaque(id, maximumBytes: 256), objectBytes > 0,
      ManifestSemanticValidation.isOpaque(checksum, maximumBytes: 128)
    else {
      throw ManifestAdapterError.invalidManifest
    }
    self.id = id
    self.objectBytes = objectBytes
    self.checksum = checksum
  }
}

struct SemanticPatchSlice: Equatable, Sendable {
  let sourceVersion: GameVersion
  let infoTag: GameVersion
  let object: SemanticPatchObject
  let patchOffset: UInt64
  let patchLength: UInt64
  let originalBytes: UInt64
  let originalMD5: String
  let buildID: String

  init(
    sourceVersion: GameVersion,
    infoTag: GameVersion,
    object: SemanticPatchObject,
    patchOffset: UInt64,
    patchLength: UInt64,
    originalBytes: UInt64,
    originalMD5: String,
    buildID: String
  ) throws {
    guard patchLength > 0,
      let normalizedMD5 = ManifestSemanticValidation.normalizedMD5(originalMD5),
      ManifestSemanticValidation.isOpaque(buildID, maximumBytes: 256)
    else {
      throw ManifestAdapterError.invalidManifest
    }
    self.sourceVersion = sourceVersion
    self.infoTag = infoTag
    self.object = object
    self.patchOffset = patchOffset
    self.patchLength = patchLength
    self.originalBytes = originalBytes
    self.originalMD5 = normalizedMD5
    self.buildID = buildID
  }
}

struct SemanticDiffFile: Equatable, Sendable {
  let path: String
  let targetBytes: UInt64
  let targetMD5: String
  let patches: [SemanticPatchSlice]
}

struct SemanticDiffManifest: Equatable, Sendable {
  let targetVersion: GameVersion
  let files: [SemanticDiffFile]
  let deletedPaths: [String]
}

struct ValidatedPatchSlice: Equatable, Sendable {
  let objectID: String
  let patchOffset: UInt64
  let patchLength: UInt64
  let originalBytes: UInt64
  let originalMD5: String
  let buildID: String
}

struct ValidatedDiffFile: Equatable, Sendable {
  let path: String
  let targetBytes: UInt64
  let targetMD5: String
  let patch: ValidatedPatchSlice
}

struct ValidatedDiffManifest: Equatable, Sendable {
  let summary: DiffManifest
  let sourceVersion: GameVersion
  let targetVersion: GameVersion
  let files: [ValidatedDiffFile]
  let deletedPaths: [String]
  let objects: [SemanticPatchObject]
}

enum DiffManifestValidationResult: Equatable, Sendable {
  case available(ValidatedDiffManifest)
  case directPatchUnavailable
}

enum DiffManifestValidator {
  private static let maximumEntryCount = 100_000
  private static let maximumPatchCount = 1_000_000

  static func validate(
    category: ResourceCategory,
    sourceVersion: GameVersion,
    targetVersion: GameVersion,
    candidate: SemanticDiffManifest
  ) throws -> DiffManifestValidationResult {
    let (entryCount, entryOverflow) = candidate.files.count.addingReportingOverflow(
      candidate.deletedPaths.count)
    guard category == .game, sourceVersion != targetVersion,
      candidate.targetVersion == targetVersion, !entryOverflow,
      entryCount > 0, entryCount <= maximumEntryCount
    else {
      throw ManifestAdapterError.invalidManifest
    }
    var inputPatchCount = 0
    for file in candidate.files {
      let (nextCount, overflow) = inputPatchCount.addingReportingOverflow(file.patches.count)
      guard !overflow, nextCount <= maximumPatchCount else {
        throw ManifestAdapterError.invalidManifest
      }
      inputPatchCount = nextCount
    }

    var canonicalPaths = Set<String>()
    var allObjectsByID: [String: SemanticPatchObject] = [:]
    var selectedObjectsByID: [String: SemanticPatchObject] = [:]
    var validatedFiles: [ValidatedDiffFile] = []
    var normalizedDeletedPaths: [String] = []
    var missingRequestedSource = false

    for file in candidate.files {
      let path = try normalizedUniquePath(file.path, in: &canonicalPaths)
      guard let targetMD5 = ManifestSemanticValidation.normalizedMD5(file.targetMD5) else {
        throw ManifestAdapterError.invalidManifest
      }
      var selectedPatch: SemanticPatchSlice?
      var sourceVersions = Set<GameVersion>()
      for patch in file.patches {
        guard patch.patchLength > 0, patch.sourceVersion != targetVersion,
          sourceVersions.insert(patch.sourceVersion).inserted,
          patch.infoTag == patch.sourceVersion,
          ManifestSemanticValidation.normalizedMD5(patch.originalMD5) == patch.originalMD5
        else {
          throw ManifestAdapterError.invalidManifest
        }
        let end = try ManifestSemanticValidation.checkedAdd(patch.patchOffset, patch.patchLength)
        guard end <= patch.object.objectBytes else {
          throw ManifestAdapterError.invalidManifest
        }
        if let existing = allObjectsByID[patch.object.id], existing != patch.object {
          throw ManifestAdapterError.invalidManifest
        }
        allObjectsByID[patch.object.id] = patch.object
        if patch.sourceVersion == sourceVersion {
          guard selectedPatch == nil else {
            throw ManifestAdapterError.invalidManifest
          }
          selectedPatch = patch
        }
      }
      guard let selectedPatch else {
        missingRequestedSource = true
        continue
      }
      selectedObjectsByID[selectedPatch.object.id] = selectedPatch.object
      validatedFiles.append(
        ValidatedDiffFile(
          path: path,
          targetBytes: file.targetBytes,
          targetMD5: targetMD5,
          patch: ValidatedPatchSlice(
            objectID: selectedPatch.object.id,
            patchOffset: selectedPatch.patchOffset,
            patchLength: selectedPatch.patchLength,
            originalBytes: selectedPatch.originalBytes,
            originalMD5: selectedPatch.originalMD5,
            buildID: selectedPatch.buildID
          )
        ))
    }

    for deletedPath in candidate.deletedPaths {
      normalizedDeletedPaths.append(
        try normalizedUniquePath(deletedPath, in: &canonicalPaths))
    }
    try rejectFileAncestors(canonicalPaths)
    var selectedObjectBytes: UInt64 = 0
    for object in selectedObjectsByID.values {
      selectedObjectBytes = try ManifestSemanticValidation.checkedAdd(
        selectedObjectBytes, object.objectBytes)
    }
    if missingRequestedSource {
      return .directPatchUnavailable
    }

    guard let changedFileCount = UInt64(exactly: validatedFiles.count),
      let deletedFileCount = UInt64(exactly: normalizedDeletedPaths.count),
      let uniqueObjectCount = UInt64(exactly: selectedObjectsByID.count)
    else {
      throw ManifestAdapterError.invalidManifest
    }
    let patchReferenceCount = changedFileCount
    let sizes: DiffSizeSummary
    if changedFileCount == 0 {
      sizes = try ManifestInspectionFactory.makeDiffSizeSummary(
        selectedPatchObjectBytes: 0,
        estimatedDownloadBytes: 0,
        confidence: .exact
      )
    } else {
      sizes = try ManifestInspectionFactory.makeDiffSizeSummary(
        selectedPatchObjectBytes: selectedObjectBytes,
        estimatedDownloadBytes: selectedObjectBytes,
        confidence: .lowerBound
      )
    }
    let summary = try ManifestInspectionFactory.makeDiffManifest(
      changedFileCount: changedFileCount,
      deletedFileCount: deletedFileCount,
      patchReferenceCount: patchReferenceCount,
      uniquePatchObjectCount: uniqueObjectCount,
      sizes: sizes
    )
    validatedFiles.sort { ManifestSemanticValidation.utf8Less($0.path, $1.path) }
    normalizedDeletedPaths.sort(by: ManifestSemanticValidation.utf8Less)
    let objects = selectedObjectsByID.values.sorted {
      ManifestSemanticValidation.utf8Less($0.id, $1.id)
    }
    return .available(
      ValidatedDiffManifest(
        summary: summary,
        sourceVersion: sourceVersion,
        targetVersion: targetVersion,
        files: validatedFiles,
        deletedPaths: normalizedDeletedPaths,
        objects: objects
      ))
  }

  private static func normalizedUniquePath(
    _ rawPath: String,
    in canonicalPaths: inout Set<String>
  ) throws -> String {
    let path = try ManifestSemanticValidation.normalizeArchivePath(rawPath, kind: .file)
    let canonical = ManifestSemanticValidation.canonicalPath(path)
    guard canonicalPaths.insert(canonical).inserted else {
      throw ManifestAdapterError.invalidManifest
    }
    return path
  }

  private static func rejectFileAncestors(_ paths: Set<String>) throws {
    for path in paths {
      let components = path.split(separator: "/", omittingEmptySubsequences: false)
      guard components.count > 1 else { continue }
      var ancestor = String(components[0])
      for component in components.dropFirst().dropLast() {
        if paths.contains(ancestor) { throw ManifestAdapterError.invalidManifest }
        ancestor += "/" + component
      }
      if paths.contains(ancestor) { throw ManifestAdapterError.invalidManifest }
    }
  }
}
