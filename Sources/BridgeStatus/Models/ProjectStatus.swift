import Foundation

enum StatusSection: String, CaseIterable, Identifiable {
  case overview
  case downloadPlan
  case environment
  case roadmap

  var id: Self { self }

  var title: String {
    switch self {
    case .overview: "项目概览"
    case .downloadPlan: "下载计划"
    case .environment: "本机环境"
    case .roadmap: "路线图"
    }
  }

  var subtitle: String {
    switch self {
    case .overview: "已有成果与边界"
    case .downloadPlan: "空间预检与明细"
    case .environment: "只读兼容性检测"
    case .roadmap: "距离能玩还有多远"
    }
  }

  var systemImage: String {
    switch self {
    case .overview: "rectangle.grid.2x2"
    case .downloadPlan: "arrow.down.circle"
    case .environment: "macbook.and.iphone"
    case .roadmap: "point.topleft.down.to.point.bottomright.curvepath"
    }
  }
}

struct ObservedManifestSnapshot: Equatable, Sendable {
  let observedAt: Date
  let fileCount: UInt64
  let chunkReferenceCount: UInt64
  let uniqueChunkObjectCount: UInt64
  let uniqueChunkObjectBytes: UInt64
  let targetInstalledBytes: UInt64
  let compressedManifestBytes: UInt64
  let decompressedManifestBytes: UInt64

  static let genshinOfficialCN = Self(
    observedAt: Date(timeIntervalSince1970: 1_787_137_904),
    fileCount: 2_673,
    chunkReferenceCount: 107_480,
    uniqueChunkObjectCount: 107_325,
    uniqueChunkObjectBytes: 121_185_381_917,
    targetInstalledBytes: 124_827_264_431,
    compressedManifestBytes: 8_521_303,
    decompressedManifestBytes: 15_913_977
  )
}

struct VerifiedChunkProbeSnapshot: Equatable, Sendable {
  let observedAt: Date
  let compressedBytes: UInt64
  let sha256: String
  let cacheRelativePath: String
  let requestCount: UInt8
  let compressedMD5Verified: Bool
  let uncompressedMD5Verified: Bool

  static let genshinOfficialCN = Self(
    observedAt: Date(timeIntervalSince1970: 1_787_217_671),
    compressedBytes: 21,
    sha256: "8a1c5ac944823490b4879b551f5862fe3718e96738f7f4e29490c280391b5391",
    cacheRelativePath:
      "objects/sha256/8a/8a1c5ac944823490b4879b551f5862fe3718e96738f7f4e29490c280391b5391",
    requestCount: 4,
    compressedMD5Verified: true,
    uncompressedMD5Verified: true
  )
}

enum DeliveryState: String, Equatable, Sendable {
  case verified
  case foundation
  case notStarted

  var title: String {
    switch self {
    case .verified: "已验证"
    case .foundation: "已有基础"
    case .notStarted: "未完成"
    }
  }

  var systemImage: String {
    switch self {
    case .verified: "checkmark.circle.fill"
    case .foundation: "hammer.circle.fill"
    case .notStarted: "circle.dashed"
    }
  }
}

struct DeliveryMilestone: Identifiable, Equatable, Sendable {
  let id: String
  let title: String
  let detail: String
  let state: DeliveryState
}

enum StatusDemoData {
  static let milestones = [
    DeliveryMilestone(
      id: "manifest",
      title: "国服资源清单",
      detail: "已完整解压、解析并校验一份受控观测快照。",
      state: .verified
    ),
    DeliveryMilestone(
      id: "runtime",
      title: "安全下载与运行时管理",
      detail: "已有校验、续传、缓存、回滚等底层能力，还未接入真实游戏资源。",
      state: .foundation
    ),
    DeliveryMilestone(
      id: "download",
      title: "真实资源获取（单分块）",
      detail: "已下载并完整校验 1 个最小 chunk；整套游戏资源仍未开始下载。",
      state: .foundation
    ),
    DeliveryMilestone(
      id: "launch",
      title: "安装、登录与启动",
      detail: "尚未完成真实运行时集成，也没有宣称当前版本可玩。",
      state: .notStarted
    ),
  ]
}
