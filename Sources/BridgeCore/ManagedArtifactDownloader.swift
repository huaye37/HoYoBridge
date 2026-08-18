import Darwin
import Foundation

public enum ManagedArtifactDownloadError: Error, Equatable, Sendable {
  case invalidRuntimeExpectation(String)
  case disallowedURL(String)
  case tooManyRedirects(Int)
  case redirectRejected(String)
  case nonHTTPResponse
  case unexpectedStatus(Int)
  case invalidContentLength(String?)
  case unsupportedContentEncoding(String)
  case sizeExceeded(expected: UInt64)
  case sizeMismatch(expected: UInt64, actual: UInt64)
}

public struct ManagedArtifactDownloader: @unchecked Sendable {
  public let downloadRootURL: URL
  public let allowedHosts: Set<String>
  public let maximumRedirects: Int

  private let configuration: URLSessionConfiguration

  public init(
    downloadRootURL: URL,
    allowedHosts: Set<String>,
    maximumRedirects: Int = 3
  ) {
    self.init(
      downloadRootURL: downloadRootURL,
      allowedHosts: allowedHosts,
      maximumRedirects: maximumRedirects,
      configuration: .ephemeral
    )
  }

  init(
    downloadRootURL: URL,
    allowedHosts: Set<String>,
    maximumRedirects: Int = 3,
    configuration: URLSessionConfiguration
  ) {
    self.downloadRootURL = downloadRootURL
    self.allowedHosts = Set(allowedHosts.map { $0.lowercased() })
    self.maximumRedirects = maximumRedirects
    self.configuration = configuration.copy() as! URLSessionConfiguration
  }

  public func download(
    runtime: RuntimeDefinition,
    into store: ContentAddressedArtifactStore
  ) async throws -> StoredArtifact {
    try Task.checkCancellation()

    guard runtime.acquisition == .managedDownload,
      let source = runtime.sourceURL,
      let sourceURL = URL(string: source),
      let expectedSize = runtime.byteSize,
      expectedSize > 0,
      expectedSize <= UInt64(Int64.max),
      let expectedHash = runtime.sha256,
      Self.isSHA256(expectedHash),
      runtime.redistributable,
      !runtime.license.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else {
      throw ManagedArtifactDownloadError.invalidRuntimeExpectation(runtime.id)
    }
    guard maximumRedirects >= 0 else {
      throw ManagedArtifactDownloadError.invalidRuntimeExpectation(runtime.id)
    }

    let policy = DownloadURLPolicy(
      allowedHosts: allowedHosts,
      maximumRedirects: maximumRedirects
    )
    try policy.validate(sourceURL)
    try Self.createPrivateDirectory(downloadRootURL)

    let partialDirectory = downloadRootURL.appendingPathComponent(".partial", isDirectory: true)
    try Self.createPrivateDirectory(partialDirectory)
    let partialURL = partialDirectory.appendingPathComponent(
      "\(expectedHash.lowercased())-\(UUID().uuidString).part"
    )
    var descriptor = try Self.openUniquePartial(at: partialURL)
    defer {
      if descriptor >= 0 { close(descriptor) }
      try? FileManager.default.removeItem(at: partialURL)
    }

    let sessionConfiguration = configuration.copy() as! URLSessionConfiguration
    sessionConfiguration.urlCache = nil
    sessionConfiguration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    sessionConfiguration.httpCookieStorage = nil
    sessionConfiguration.httpShouldSetCookies = false
    sessionConfiguration.urlCredentialStorage = nil
    sessionConfiguration.timeoutIntervalForRequest = 60
    sessionConfiguration.timeoutIntervalForResource = 24 * 60 * 60
    sessionConfiguration.waitsForConnectivity = false
    let transferDelegate = FreshDownloadDelegate(
      policy: policy,
      expectedSize: expectedSize,
      descriptor: descriptor
    )
    let delegateQueue = OperationQueue()
    delegateQueue.maxConcurrentOperationCount = 1
    delegateQueue.qualityOfService = .utility
    let session = URLSession(
      configuration: sessionConfiguration,
      delegate: transferDelegate,
      delegateQueue: delegateQueue
    )
    defer { session.invalidateAndCancel() }

    var request = URLRequest(url: sourceURL)
    request.httpMethod = "GET"
    request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
    let dataTask = session.dataTask(with: request)

    do {
      try await withTaskCancellationHandler {
        try await transferDelegate.run(dataTask)
      } onCancel: {
        dataTask.cancel()
      }
      try Task.checkCancellation()
      guard fsync(descriptor) == 0 else {
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
      }
      guard close(descriptor) == 0 else {
        descriptor = -1
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
      }
      descriptor = -1

      _ = try ArtifactVerifier.verify(fileAt: partialURL, for: runtime)
      try Task.checkCancellation()
      return try store.store(fileAt: partialURL, for: runtime)
    } catch {
      if Task.isCancelled { throw CancellationError() }
      throw error
    }
  }

  fileprivate static func validate(
    response: URLResponse,
    policy: DownloadURLPolicy,
    expectedSize: UInt64
  ) throws {
    guard let httpResponse = response as? HTTPURLResponse else {
      throw ManagedArtifactDownloadError.nonHTTPResponse
    }
    if let finalURL = httpResponse.url {
      try policy.validate(finalURL)
    } else {
      throw ManagedArtifactDownloadError.nonHTTPResponse
    }
    guard httpResponse.statusCode == 200 else {
      throw ManagedArtifactDownloadError.unexpectedStatus(httpResponse.statusCode)
    }
    if let encoding = httpResponse.value(forHTTPHeaderField: "Content-Encoding"),
      encoding.caseInsensitiveCompare("identity") != .orderedSame
    {
      throw ManagedArtifactDownloadError.unsupportedContentEncoding(encoding)
    }
    let contentLength = httpResponse.value(forHTTPHeaderField: "Content-Length")
    guard let contentLength,
      contentLength.utf8.allSatisfy({ (48...57).contains($0) }),
      let parsedLength = UInt64(contentLength),
      parsedLength == expectedSize
    else {
      throw ManagedArtifactDownloadError.invalidContentLength(contentLength)
    }
  }

  private static func openUniquePartial(at url: URL) throws -> Int32 {
    let descriptor = open(
      url.path,
      O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,
      S_IRUSR | S_IWUSR
    )
    guard descriptor >= 0 else {
      throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
    var metadata = stat()
    guard fstat(descriptor, &metadata) == 0,
      metadata.st_mode & S_IFMT == S_IFREG,
      metadata.st_uid == geteuid(),
      metadata.st_mode & 0o777 == 0o600
    else {
      let savedError = errno
      close(descriptor)
      throw POSIXError(POSIXErrorCode(rawValue: savedError) ?? .EIO)
    }
    return descriptor
  }

  fileprivate static func writeAll(_ data: Data, to descriptor: Int32) throws {
    var written = 0
    while written < data.count {
      let count = data.withUnsafeBytes { buffer in
        write(descriptor, buffer.baseAddress?.advanced(by: written), data.count - written)
      }
      if count < 0 {
        if errno == EINTR { continue }
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
      }
      guard count > 0 else { throw POSIXError(.EIO) }
      written += count
    }
  }

  private static func createPrivateDirectory(_ url: URL) throws {
    let result = url.path.withCString { mkdir($0, S_IRWXU) }
    if result != 0 {
      let creationError = errno
      guard creationError == EEXIST else {
        throw POSIXError(POSIXErrorCode(rawValue: creationError) ?? .EIO)
      }
    }
    var metadata = stat()
    guard lstat(url.path, &metadata) == 0,
      metadata.st_mode & S_IFMT == S_IFDIR,
      metadata.st_uid == geteuid(),
      metadata.st_mode & 0o777 == 0o700
    else {
      throw ArtifactStoreError.unsafeCacheDirectory(url.path)
    }
  }

  private static func isSHA256(_ value: String) -> Bool {
    value.count == 64
      && value.utf8.allSatisfy { byte in
        (48...57).contains(byte) || (65...70).contains(byte) || (97...102).contains(byte)
      }
  }
}

struct DownloadURLPolicy: Sendable {
  let allowedHosts: Set<String>
  let maximumRedirects: Int

  func validate(_ url: URL) throws {
    let host = url.host?.lowercased()
    guard url.scheme?.lowercased() == "https",
      url.user == nil,
      url.password == nil,
      url.fragment == nil,
      url.port == nil || url.port == 443,
      let host,
      allowedHosts.contains(host),
      isPublicDNSName(host)
    else {
      throw ManagedArtifactDownloadError.disallowedURL(Self.redactedOrigin(url))
    }
  }

  func validateRedirect(_ url: URL, number: Int) throws {
    guard number <= maximumRedirects else {
      throw ManagedArtifactDownloadError.tooManyRedirects(maximumRedirects)
    }
    do {
      try validate(url)
    } catch {
      throw ManagedArtifactDownloadError.redirectRejected(Self.redactedOrigin(url))
    }
  }

  private func isPublicDNSName(_ host: String) -> Bool {
    guard host.contains("."),
      !host.hasSuffix("."),
      host != "localhost",
      !host.hasSuffix(".localhost"),
      !host.hasSuffix(".local")
    else {
      return false
    }

    var ipv4 = in_addr()
    if host.withCString({ inet_aton($0, &ipv4) }) == 1 { return false }
    var ipv6 = in6_addr()
    if host.withCString({ inet_pton(AF_INET6, $0, &ipv6) }) == 1 { return false }
    return true
  }

  static func redactedOrigin(_ url: URL) -> String {
    let scheme = url.scheme?.lowercased() ?? "unknown"
    let host = url.host?.lowercased() ?? "unknown"
    return "\(scheme)://\(host)\(url.port.map { ":\($0)" } ?? "")"
  }
}

struct DownloadByteCounter: Sendable {
  let expectedSize: UInt64
  private(set) var actualSize: UInt64 = 0

  mutating func consume(count: UInt64 = 1) throws {
    guard actualSize <= expectedSize, count <= expectedSize - actualSize else {
      throw ManagedArtifactDownloadError.sizeExceeded(expected: expectedSize)
    }
    actualSize += count
  }

  func finish() throws {
    guard actualSize == expectedSize else {
      throw ManagedArtifactDownloadError.sizeMismatch(
        expected: expectedSize,
        actual: actualSize
      )
    }
  }
}

final class RedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
  private let policy: DownloadURLPolicy
  private let lock = NSLock()
  private var redirectCount = 0
  private var storedRejection: ManagedArtifactDownloadError?

  init(policy: DownloadURLPolicy) {
    self.policy = policy
  }

  var rejection: ManagedArtifactDownloadError? {
    lock.lock()
    defer { lock.unlock() }
    return storedRejection
  }

  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    let decision: Result<URLRequest, ManagedArtifactDownloadError>
    lock.lock()
    redirectCount += 1
    let currentCount = redirectCount
    lock.unlock()

    if let url = request.url {
      do {
        try policy.validateRedirect(url, number: currentCount)
        var sanitizedRequest = request
        sanitizedRequest.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        decision = .success(sanitizedRequest)
      } catch let error as ManagedArtifactDownloadError {
        decision = .failure(error)
      } catch {
        decision = .failure(.redirectRejected(DownloadURLPolicy.redactedOrigin(url)))
      }
    } else {
      decision = .failure(.redirectRejected("unknown://unknown"))
    }

    switch decision {
    case .success(let request):
      completionHandler(request)
    case .failure(let error):
      lock.lock()
      if storedRejection == nil { storedRejection = error }
      lock.unlock()
      completionHandler(nil)
    }
  }
}

private final class FreshDownloadDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  private let policy: DownloadURLPolicy
  private let expectedSize: UInt64
  private let descriptor: Int32
  private let redirectDelegate: RedirectDelegate
  private let stateLock = NSLock()

  private var byteCounter: DownloadByteCounter
  private var terminalError: (any Error)?
  private var continuation: CheckedContinuation<Void, any Error>?
  private var completionResult: Result<Void, any Error>?
  private var completed = false

  init(policy: DownloadURLPolicy, expectedSize: UInt64, descriptor: Int32) {
    self.policy = policy
    self.expectedSize = expectedSize
    self.descriptor = descriptor
    redirectDelegate = RedirectDelegate(policy: policy)
    byteCounter = DownloadByteCounter(expectedSize: expectedSize)
  }

  func run(_ task: URLSessionDataTask) async throws {
    try await withCheckedThrowingContinuation { continuation in
      stateLock.lock()
      precondition(self.continuation == nil)
      if let completionResult {
        stateLock.unlock()
        continuation.resume(with: completionResult)
        return
      }
      self.continuation = continuation
      stateLock.unlock()
      task.resume()
    }
  }

  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    redirectDelegate.urlSession(
      session,
      task: task,
      willPerformHTTPRedirection: response,
      newRequest: request,
      completionHandler: completionHandler
    )
  }

  func urlSession(
    _ session: URLSession,
    dataTask: URLSessionDataTask,
    didReceive response: URLResponse,
    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
  ) {
    do {
      if let redirectError = redirectDelegate.rejection { throw redirectError }
      try ManagedArtifactDownloader.validate(
        response: response,
        policy: policy,
        expectedSize: expectedSize
      )
      completionHandler(.allow)
    } catch {
      recordTerminalError(error)
      completionHandler(.cancel)
    }
  }

  func urlSession(
    _ session: URLSession,
    dataTask: URLSessionDataTask,
    didReceive data: Data
  ) {
    guard terminalError == nil else { return }
    do {
      try byteCounter.consume(count: UInt64(data.count))
      try ManagedArtifactDownloader.writeAll(data, to: descriptor)
    } catch {
      recordTerminalError(error)
      dataTask.cancel()
    }
  }

  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    didCompleteWithError error: (any Error)?
  ) {
    if let redirectError = redirectDelegate.rejection {
      finish(.failure(redirectError))
      return
    }
    if let terminalError {
      finish(.failure(terminalError))
      return
    }
    if let error {
      if (error as? URLError)?.code == .cancelled {
        finish(.failure(CancellationError()))
      } else {
        finish(.failure(error))
      }
      return
    }
    do {
      try byteCounter.finish()
      finish(.success(()))
    } catch {
      finish(.failure(error))
    }
  }

  private func recordTerminalError(_ error: any Error) {
    if terminalError == nil { terminalError = error }
  }

  private func finish(_ result: Result<Void, any Error>) {
    stateLock.lock()
    guard !completed else {
      stateLock.unlock()
      return
    }
    completed = true
    let continuation = continuation
    self.continuation = nil
    if continuation == nil { completionResult = result }
    stateLock.unlock()
    continuation?.resume(with: result)
  }
}
