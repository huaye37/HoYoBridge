import Foundation

enum ChunkEntryKind: Equatable, Sendable {
  case file
  case directory
}

struct SemanticChunkObject: Equatable, Sendable {
  let id: String
  let compressedBytes: UInt64
  let uncompressedBytes: UInt64
  let uncompressedMD5: String
  let compressedChecksum: String

  init(
    id: String,
    compressedBytes: UInt64,
    uncompressedBytes: UInt64,
    uncompressedMD5: String,
    compressedChecksum: String
  ) throws {
    guard Self.isOpaque(id, maximumBytes: 256), compressedBytes > 0,
      uncompressedBytes > 0, let md5 = Self.normalizedMD5(uncompressedMD5),
      Self.isOpaque(compressedChecksum, maximumBytes: 128)
    else {
      throw ManifestAdapterError.invalidManifest
    }
    self.id = id
    self.compressedBytes = compressedBytes
    self.uncompressedBytes = uncompressedBytes
    self.uncompressedMD5 = md5
    self.compressedChecksum = compressedChecksum
  }

  private static func isOpaque(_ value: String, maximumBytes: Int) -> Bool {
    !value.isEmpty && value.utf8.count <= maximumBytes
      && value == value.trimmingCharacters(in: .whitespacesAndNewlines)
      && value.utf8.elementsEqual(value.precomposedStringWithCanonicalMapping.utf8)
      && !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
  }

  static func normalizedMD5(_ value: String) -> String? {
    guard value.utf8.count == 32,
      value.utf8.allSatisfy({
        (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
      })
    else { return nil }
    return value.lowercased()
  }
}

struct SemanticChunkReference: Equatable, Sendable {
  let object: SemanticChunkObject
  let fileOffset: UInt64
}

struct SemanticChunkFile: Equatable, Sendable {
  let path: String
  let kind: ChunkEntryKind
  let installedBytes: UInt64
  let wholeMD5: String?
  let references: [SemanticChunkReference]
}

struct SemanticChunkManifest: Equatable, Sendable {
  let files: [SemanticChunkFile]
}

struct ValidatedChunkReference: Equatable, Sendable {
  let objectID: String
  let fileOffset: UInt64
}

struct ValidatedChunkFile: Equatable, Sendable {
  let path: String
  let kind: ChunkEntryKind
  let installedBytes: UInt64
  let wholeMD5: String?
  let references: [ValidatedChunkReference]
}

struct ValidatedChunkManifest: Equatable, Sendable {
  let summary: ChunkManifest
  let files: [ValidatedChunkFile]
  let objects: [SemanticChunkObject]
}

enum ChunkManifestValidator {
  private static let maximumFileCount = 100_000
  private static let maximumReferenceCount = 1_000_000

  static func validate(
    category: ResourceCategory,
    candidate: SemanticChunkManifest
  ) throws -> ValidatedChunkManifest {
    guard category == .game, !candidate.files.isEmpty,
      candidate.files.count <= maximumFileCount
    else {
      throw ManifestAdapterError.invalidManifest
    }
    var inputReferenceCount = 0
    for file in candidate.files {
      let (nextCount, overflow) = inputReferenceCount.addingReportingOverflow(
        file.references.count)
      guard !overflow, nextCount <= maximumReferenceCount else {
        throw ManifestAdapterError.invalidManifest
      }
      inputReferenceCount = nextCount
    }
    var canonicalPaths: [String: ChunkEntryKind] = [:]
    var normalizedFiles: [ValidatedChunkFile] = []
    var objectsByID: [String: SemanticChunkObject] = [:]
    var fileCount: UInt64 = 0
    var directoryCount: UInt64 = 0
    var referenceCount: UInt64 = 0
    var targetInstalledBytes: UInt64 = 0
    var referencedCompressedBytes: UInt64 = 0

    for file in candidate.files {
      let path = try normalizePath(file.path, kind: file.kind)
      let canonical = canonicalPath(path)
      guard canonicalPaths[canonical] == nil else {
        throw ManifestAdapterError.invalidManifest
      }
      canonicalPaths[canonical] = file.kind
      switch file.kind {
      case .directory:
        guard file.installedBytes == 0, file.wholeMD5 == nil, file.references.isEmpty else {
          throw ManifestAdapterError.invalidManifest
        }
        directoryCount = try add(directoryCount, 1)
        normalizedFiles.append(
          ValidatedChunkFile(
            path: path, kind: .directory, installedBytes: 0,
            wholeMD5: nil, references: []))
      case .file:
        guard let wholeMD5 = file.wholeMD5.flatMap(SemanticChunkObject.normalizedMD5),
          file.installedBytes == 0 || !file.references.isEmpty
        else {
          throw ManifestAdapterError.invalidManifest
        }
        var validatedReferences: [ValidatedChunkReference] = []
        var ranges: [(start: UInt64, end: UInt64)] = []
        for reference in file.references {
          let object = reference.object
          if let existing = objectsByID[object.id], existing != object {
            throw ManifestAdapterError.invalidManifest
          }
          objectsByID[object.id] = object
          let (end, overflow) = reference.fileOffset.addingReportingOverflow(
            object.uncompressedBytes)
          guard !overflow, end <= file.installedBytes else {
            throw ManifestAdapterError.invalidManifest
          }
          ranges.append((reference.fileOffset, end))
          validatedReferences.append(
            ValidatedChunkReference(
              objectID: object.id,
              fileOffset: reference.fileOffset
            ))
          referenceCount = try add(referenceCount, 1)
          referencedCompressedBytes = try add(
            referencedCompressedBytes,
            object.compressedBytes
          )
        }
        ranges.sort { $0.start < $1.start }
        if file.installedBytes == 0 {
          guard ranges.isEmpty else { throw ManifestAdapterError.invalidManifest }
        } else {
          guard ranges.first?.start == 0, ranges.last?.end == file.installedBytes else {
            throw ManifestAdapterError.invalidManifest
          }
          if ranges.count > 1 {
            for index in 1..<ranges.count where ranges[index].start != ranges[index - 1].end {
              throw ManifestAdapterError.invalidManifest
            }
          }
        }
        validatedReferences.sort { $0.fileOffset < $1.fileOffset }
        fileCount = try add(fileCount, 1)
        targetInstalledBytes = try add(targetInstalledBytes, file.installedBytes)
        normalizedFiles.append(
          ValidatedChunkFile(
            path: path, kind: .file, installedBytes: file.installedBytes,
            wholeMD5: wholeMD5, references: validatedReferences))
      }
    }

    for path in canonicalPaths.keys {
      let components = path.split(separator: "/", omittingEmptySubsequences: false)
      guard components.count > 1 else { continue }
      var ancestor = String(components[0])
      for component in components.dropFirst().dropLast() {
        if canonicalPaths[ancestor] == .file {
          throw ManifestAdapterError.invalidManifest
        }
        ancestor += "/" + component
      }
      if canonicalPaths[ancestor] == .file {
        throw ManifestAdapterError.invalidManifest
      }
    }
    var uniqueCompressedBytes: UInt64 = 0
    for object in objectsByID.values {
      uniqueCompressedBytes = try add(uniqueCompressedBytes, object.compressedBytes)
    }
    guard let uniqueCount = UInt64(exactly: objectsByID.count) else {
      throw ManifestAdapterError.invalidManifest
    }
    let sizes = try ManifestInspectionFactory.makeChunkSizeSummary(
      targetInstalledBytes: targetInstalledBytes,
      referencedChunkCompressedBytes: referencedCompressedBytes,
      uniqueChunkObjectBytes: uniqueCompressedBytes
    )
    let summary = try ManifestInspectionFactory.makeChunkManifest(
      fileCount: fileCount,
      directoryCount: directoryCount,
      chunkReferenceCount: referenceCount,
      uniqueChunkObjectCount: uniqueCount,
      sizes: sizes
    )
    normalizedFiles.sort { utf8Less($0.path, $1.path) }
    let objects = objectsByID.values.sorted { utf8Less($0.id, $1.id) }
    return ValidatedChunkManifest(summary: summary, files: normalizedFiles, objects: objects)
  }

  private static func normalizePath(_ raw: String, kind: ChunkEntryKind) throws -> String {
    guard !raw.isEmpty, raw == raw.trimmingCharacters(in: .whitespacesAndNewlines),
      !raw.hasPrefix("/"), !raw.hasPrefix("~"), !raw.contains("\\"), !raw.contains(":"),
      !raw.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    else {
      throw ManifestAdapterError.invalidManifest
    }
    var path = raw
    if path.hasSuffix("/") {
      guard kind == .directory else { throw ManifestAdapterError.invalidManifest }
      path.removeLast()
    }
    let components = path.split(separator: "/", omittingEmptySubsequences: false)
    guard !components.isEmpty, components.count <= 32 else {
      throw ManifestAdapterError.invalidManifest
    }
    var normalizedComponents: [String] = []
    normalizedComponents.reserveCapacity(components.count)
    for rawComponent in components {
      let component = String(rawComponent)
      let normalized = component.precomposedStringWithCanonicalMapping
      guard !component.isEmpty, component != ".", component != "..",
        component == component.trimmingCharacters(in: .whitespacesAndNewlines),
        !component.hasSuffix("."), normalized.utf8.count <= 255
      else {
        throw ManifestAdapterError.invalidManifest
      }
      normalizedComponents.append(normalized)
    }
    let normalizedPath = normalizedComponents.joined(separator: "/")
    guard normalizedPath.utf8.count <= 1_024 else {
      throw ManifestAdapterError.invalidManifest
    }
    return normalizedPath
  }

  private static func canonicalPath(_ path: String) -> String {
    path.folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
  }

  private static func add(_ left: UInt64, _ right: UInt64) throws -> UInt64 {
    let (result, overflow) = left.addingReportingOverflow(right)
    guard !overflow else { throw ManifestAdapterError.invalidManifest }
    return result
  }

  private static func utf8Less(_ left: String, _ right: String) -> Bool {
    left.utf8.lexicographicallyPrecedes(right.utf8)
  }
}
