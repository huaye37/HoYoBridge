import BridgeCore
import Darwin
import Foundation
import ManifestSamplingCore

private struct BridgeCoreManifestBodyInspector: ManifestBodyStructurallyInspecting {
  func inspect(
    _ input: ManifestLiveBodyInspectionInput
  ) throws -> ManifestChunkStructuralEvidence {
    do {
      let evidence = try ManifestLiveChunkInspector.inspect(
        compressedData: input.data,
        compressedSHA256: input.compressedSHA256,
        compressedByteSize: input.byteSize,
        manifestID: input.manifestID,
        profileRevision: input.profileRevision,
        release: input.release,
        category: input.category,
        schemaBaseline: input.schemaBaseline
      )
      return ManifestChunkStructuralEvidence(
        decompressedBodySHA256: evidence.decompressedBodySHA256,
        decompressedByteSize: evidence.decompressedByteSize,
        wirePolicyVersion: evidence.wirePolicyVersion,
        fileCount: evidence.fileCount,
        directoryCount: evidence.directoryCount,
        chunkReferenceCount: evidence.chunkReferenceCount,
        uniqueChunkObjectCount: evidence.uniqueChunkObjectCount,
        targetInstalledBytes: evidence.targetInstalledBytes,
        referencedChunkCompressedBytes: evidence.referencedChunkCompressedBytes,
        uniqueChunkObjectBytes: evidence.uniqueChunkObjectBytes,
        wireNodeCount: evidence.wireNodeCount,
        wireStringBytes: evidence.wireStringBytes
      )
    } catch is CancellationError {
      throw CancellationError()
    } catch ManifestLiveChunkInspectionError.decompressionRejected {
      throw ManifestSamplingError.manifestDecompressionRejected
    } catch ManifestLiveChunkInspectionError.wireRejected {
      throw ManifestSamplingError.manifestWireRejected
    } catch ManifestLiveChunkInspectionError.structuralRejected {
      throw ManifestSamplingError.manifestStructuralRejected
    } catch {
      throw ManifestSamplingError.semanticShapeRejected
    }
  }
}

@main
struct BridgeManifestSampleMain {
  static func main() async {
    do {
      let output = try await ManifestSampleCommandRunner.execute(
        arguments: Array(CommandLine.arguments.dropFirst()),
        environment: ProcessInfo.processInfo.environment,
        structuralInspector: BridgeCoreManifestBodyInspector()
      )
      guard let text = String(data: output, encoding: .utf8) else {
        throw ManifestSamplingError.transportFailure
      }
      print(text)
    } catch is CancellationError {
      fputs("cancelled\n", stderr)
      exit(2)
    } catch let error as ManifestSamplingError {
      fputs(error.safeCode + "\n", stderr)
      exit(1)
    } catch {
      fputs("transport-failure\n", stderr)
      exit(1)
    }
  }
}
