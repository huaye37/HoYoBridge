import CoreFoundation
import CryptoKit
import Darwin
import Foundation

/// These two enums are also the complete component-report wire format. Never put a path or OS error in it.
struct RuntimeComponentCheck: Codable, Equatable, Sendable {
  enum Component: String, CaseIterable, Codable, Sendable {
    case receipt, wine, wineserver, wineboot, dxmt, steam, prefix

    var title: String {
      switch self {
      case .receipt: "固定版本标记"
      case .wine: "Wine"
      case .wineserver: "Wine 服务"
      case .wineboot: "Wine 初始化工具"
      case .dxmt: "DXMT"
      case .steam: "Steam 兼容组件"
      case .prefix: "Wine 配置目录"
      }
    }
  }

  enum Status: String, Codable, Sendable {
    case checked, digestVerified, missing, accessDenied, invalidPath, wrongArchitecture, mismatch, quarantinePresent
    case digestVerifiedWithQuarantine, notInspected
    var blocksUse: Bool {
      switch self {
      case .checked, .digestVerified, .quarantinePresent, .digestVerifiedWithQuarantine: false
      default: true
      }
    }
  }

  let component: Component
  let status: Status
}

struct RuntimePreflightFailure: LocalizedError, Equatable {
  let check: RuntimeComponentCheck
  var errorDescription: String? {
    let component = check.component.title
    switch check.status {
    case .accessDenied: return "无法读取、执行或写入\(component)。请检查当前用户对应用支持目录和组件的访问权限，然后重试。"
    case .wrongArchitecture: return "\(component)与所选 Wine 的架构不匹配。请在「设置 → 运行环境」选择其他版本。"
    case .invalidPath: return "\(component)不是预期的普通文件或独立目录，或路径经过符号链接。请恢复原目录结构后重试。"
    case .missing, .mismatch: return "\(component)缺失或与固定版本不符。已保留现有环境；请退出游戏和启动器，恢复已知正常的运行环境备份，或按 README 的步骤重新准备。"
    default: return "请在设置中导出本地诊断，检查\(component)。"
    }
  }
}

enum RuntimeComponentPreflight {
  typealias Check = RuntimeComponentCheck
  struct Asset {
    let component: Check.Component
    let path: String
    let expected: RuntimeAssetExpectation
    var inPrefix: Bool { component == .steam }
    var executable: Bool { [.wine, .wineserver, .wineboot].contains(component) }
    var checkArchitecture: Bool { [.wine, .wineserver].contains(component) }
  }

  // Installed members of the two SHA-256-pinned distribution archives; not hashes of the local installation.
  static let assets: [Asset] = {
    func asset(_ component: Check.Component, _ path: String, _ size: UInt64, _ digest: String) -> Asset {
      Asset(component: component, path: path, expected: .init(byteSize: size, sha256: digest))
    }
    let stubs = RuntimeAssetExpectations.pinned
    return [
      asset(.wine, "wine/bin/wine", 31920, "38632e7c86c171a6a6221bd585b4c502d3744d91d7913e49fcb980371490cbcc"),
      asset(.wineserver, "wine/bin/wineserver", 702176, "66fbeff4f723ec9d807c418deae2159288044aa20dfbba2212eeadb8e4c89bba"),
      asset(.wineboot, "wine/bin/wineboot", 53, "3ef7f1d0da37b1d7ef6526657f1c099b9c38669a6d12b2bc93c0c7115724a07f"),
      asset(.dxmt, "wine/lib/wine/x86_64-unix/winemetal.so", 31805040, "3d50d7f39c64778c71d0af2fce1cde818d09ffbce7c4f7b8ae24ae1df567c0ca"),
      asset(.dxmt, "wine/lib/wine/x86_64-windows/d3d10core.dll", 1531476, "833d26971abc8661efc8b5cc18548c70ce8e482e4ea4b1d3f69a367612264d26"),
      asset(.dxmt, "wine/lib/wine/x86_64-windows/d3d11.dll", 5350886, "7ca382af0eb32d8a432f6efb14d594fefb45673663be1f7e6682254bff885c47"),
      asset(.dxmt, "wine/lib/wine/x86_64-windows/dxgi.dll", 1890058, "fc58aae0aba511a1ec4d2417e5bba6adb888bb14315d0f59cccdfd27f670d544"),
      asset(.dxmt, "wine/lib/wine/x86_64-windows/winemetal.dll", 73478, "514245d533c750599614311a792c45ed600aef52948571d98c0fc70fd3df16e0"),
      asset(.dxmt, "wine/lib/wine/x86_64-windows/nvngx.dll", 1579890, "18d5847ee524ba6eeb2eee656817ddc00a45c46759a753854335a765e997e5fe"),
      asset(.dxmt, "wine/lib/wine/i386-windows/d3d10core.dll", 1506849, "c5a26310d14a30c3e1700a4d0c9865be28a11351a5c4dc5b83ab1bd8fcf7662f"),
      asset(.dxmt, "wine/lib/wine/i386-windows/d3d11.dll", 5689830, "9afc2b3419818618c4c87274435a28935b0df002caa4b9a8d3a88d3dc846b17d"),
      asset(.dxmt, "wine/lib/wine/i386-windows/dxgi.dll", 1901340, "7df8cdf66e12a108410002abc77b01f70aa59b8a36a70fa0bc6ae3b056841319"),
      asset(.dxmt, "wine/lib/wine/i386-windows/winemetal.dll", 69299, "20a6865facebdaac92b6c06fadf37d2efb5a242b22ca1c349bb57d7ad43df8e3"),
      Asset(component: .steam, path: "drive_c/windows/system32/steam.exe", expected: stubs.steam64),
      Asset(component: .steam, path: "drive_c/windows/system32/lsteamclient.dll", expected: stubs.lsteamclient64),
      Asset(component: .steam, path: "drive_c/windows/syswow64/steam.exe", expected: stubs.steam32),
      Asset(component: .steam, path: "drive_c/windows/syswow64/lsteamclient.dll", expected: stubs.lsteamclient32),
    ]
  }()

  /// Reports cover the installed base pair, never a source checkout, environment override, or game prefix log.
  static func currentChecks() -> [Check] {
    managedChecks(under: GameRuntimePaths.userStorageRoot, volumes: .current())
  }

  static func managedChecks(under root: URL, volumes: DiagnosticVolumes) -> [Check] {
    func all(_ status: Check.Status) -> [Check] { Check.Component.allCases.map { Check(component: $0, status: status) } }
    // No network-volume probe and no symbolic-link traversal in the ancestors of Application Support.
    guard volumes.volumeIssue(for: root) == nil else { return all(.notInspected) }
    switch volumes.access(at: root) {
    case .missing: return all(.missing)
    case .invalidPath: return all(.invalidPath)
    case .writable, .notWritable: break
    default: return all(.notInspected)
    }
    let paths = GameRuntimePaths.managedPaths(under: root, gameExecutable: root) // executable is never consulted here
    guard [paths.runtimeRoot, paths.prefix].allSatisfy({ volumes.volumeIssue(for: $0) == nil }) else {
      return all(.notInspected)
    }
    return inspect(paths, managed: true, verifyDigests: true, volumes: volumes)
  }

  static func inspect(_ paths: GameRuntimePaths, managed: Bool, verifyDigests: Bool,
    volumes: DiagnosticVolumes? = nil) -> [Check] {
    let root = paths.projectRoot
    var checks: [Check] = []
    if managed {
      let receipt = Data(RuntimeAssetInstaller.markerContents.utf8)
      let results: [Check.Status] = [paths.runtimeRoot, paths.prefix].map { parent in
        let url = parent.appending(path: RuntimeAssetInstaller.markerName)
        if volumes?.volumeIssue(for: url) != nil { return .notInspected }
        let result = entry(at: url, under: root, directory: false, size: UInt64(receipt.count))
        guard !result.blocksUse else { return result }
        return (try? Data(contentsOf: url)) == receipt ? result : .mismatch
      }
      checks.append(.init(component: .receipt, status: summarize(results)))
    }
    checks.append(.init(component: .prefix, status: entry(at: paths.prefix, under: root, directory: true, writable: true)))
    for component: Check.Component in [.wine, .wineserver, .wineboot, .dxmt, .steam] {
      let statuses = assets.filter { $0.component == component }.map { asset -> Check.Status in
        let url = (asset.inPrefix ? paths.prefix : paths.runtimeRoot).appending(path: asset.path)
        if volumes?.volumeIssue(for: url) != nil { return .notInspected }
        return checkAsset(url, under: root, asset: asset, verifyDigest: verifyDigests)
      }
      checks.append(.init(component: component, status: summarize(statuses)))
    }
    return checks
  }

  static func checkAsset(_ url: URL, under root: URL, asset: Asset, verifyDigest: Bool, arm64: Bool = false) -> Check.Status {
    let result = entry(at: url, under: root, directory: false, executable: asset.executable)
    guard !result.blocksUse else { return result }
    if asset.checkArchitecture {
      let types = CFBundleCopyExecutableArchitecturesForURL(url as CFURL) as? [NSNumber]
      let required = arm64 ? kCFBundleExecutableArchitectureARM64 : kCFBundleExecutableArchitectureX86_64
      guard types?.contains(NSNumber(value: required)) == true else { return .wrongArchitecture }
    }
    var st = stat()
    guard lstat(url.path, &st) == 0, st.st_size == Int64(asset.expected.byteSize) else { return .mismatch }
    if verifyDigest {
      do { try RuntimeAssetInstaller.verify(url, expectation: asset.expected) }
      catch is RuntimeAssetInstallerError { return .mismatch }
      catch { return .accessDenied }
    }
    if verifyDigest { return result == .quarantinePresent ? .digestVerifiedWithQuarantine : .digestVerified }
    return result
  }

  private static func summarize(_ statuses: [Check.Status]) -> Check.Status {
    if let failure = statuses.first(where: \.blocksUse) { return failure }
    if statuses.contains(.quarantinePresent) { return .quarantinePresent }
    if statuses.contains(.digestVerifiedWithQuarantine) { return .digestVerifiedWithQuarantine }
    return statuses.allSatisfy { $0 == .digestVerified } ? .digestVerified : .checked
  }

  /// Inspect only fixed descendants of the chosen root. lstat includes dangling links and special files.
  static func entry(at url: URL, under root: URL, directory: Bool, executable: Bool = false,
    writable: Bool = false, size: UInt64? = nil) -> Check.Status {
    let base = root.pathComponents
    let path = url.pathComponents
    guard root.isFileURL, url.isFileURL, path.starts(with: base),
      !path.contains(".."), !path.contains(".") else { return .invalidPath }
    var cursor = root
    var chain = [root]
    for piece in path.dropFirst(base.count) { cursor.appendPathComponent(piece); chain.append(cursor) }
    var quarantined = false
    for (index, node) in chain.enumerated() {
      var st = stat()
      guard lstat(node.path, &st) == 0 else {
        return errno == ENOENT ? .missing : (errno == ENOTDIR || errno == ELOOP ? .invalidPath : .accessDenied)
      }
      let final = index == chain.count - 1
      let expectsDirectory = !final || directory
      guard (st.st_mode & S_IFMT) == (expectsDirectory ? S_IFDIR : S_IFREG) else { return .invalidPath }
      let mode = expectsDirectory ? X_OK : R_OK
      guard access(node.path, mode | (final && executable ? X_OK : 0) | (final && writable ? W_OK : 0)) == 0
      else { return .accessDenied }
      if final, let size, st.st_size != Int64(size) { return .mismatch }
      if getxattr(node.path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW) >= 0 { quarantined = true }
    }
    // Quarantine is metadata, not a Gatekeeper decision. Never remove it, or block a permitted app solely for it.
    return quarantined ? .quarantinePresent : .checked
  }
}
