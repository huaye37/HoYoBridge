# 国服只读 ManifestAdapter 契约

## 目的与证据边界

本契约定义首期《原神》官方国服 ManifestAdapter。它只读取版本和资源清单元数据，
为后续下载器提供稳定领域模型，不执行下载、安装、更新或修复。

协议线索只来自 [UPSTREAM_STRATEGY.md](UPSTREAM_STRATEGY.md) 固定的 YAAGL
`0.3.18` / `ca78abc29c2fc236261d088c6907d28cab6e9476` 快照。该证据确认了
`getGameBranches -> getBuild/getPatchBuild -> zstd protobuf -> chunk/ldiff`
分层，但同时确认：YAAGL 警告 CN/BB 未测试，国服更新分支在请求 build 前直接
`assert TODO`。因此这些线索不是当前国服接口规范或可用性证明。

在取得并审核当前官方国服请求/响应样本前：

- 不在代码、fixture 或本文中猜测 CN host、URL、方法、参数名、game/launcher ID、
  header、鉴权方式或错误码。
- live transport 必须返回 `missingEndpointEvidence`；只允许离线 fixture 回放。
- 后续采样形成版本化 `ObservedEndpointProfile` 后，才能启用对应 live 请求。
- profile 只表示“与样本一致”，不表示接口由厂商公开、签名或承诺稳定。

## 本阶段范围

允许：

- 查询官方国服当前正式版本与预下载是否存在。
- 获取 `getBuild` / `getPatchBuild` 元数据和其指向的压缩 manifest。
- zstd 解压并解析 chunk / ldiff protobuf，计算清单派生大小和本地证据摘要。
- 使用私有缓存或脱敏 fixture 回放相同结果。

禁止：

- 请求任何 chunk、ldiff 补丁或游戏文件 payload。
- 读取、创建或修改游戏目录、`config.ini`、Wine prefix、运行时或系统设置。
- 执行安装、更新、预下载、修复、删除、补丁应用、启动或登录。
- 把版本查询成功写成游戏可安装、可更新或可运行。
- 支持 Bilibili 服、国际服、其他游戏，或接受调用方传入任意 base URL。

## 公开领域契约

建议首个 Swift 实现只暴露一个入口：

```swift
public protocol ManifestAdapter: Sendable {
  func inspect(_ request: ManifestInspectionRequest) async throws -> ManifestInspection
}
```

输入模型：

```swift
public struct ManifestInspectionRequest: Equatable, Sendable {
  public let release: GameRelease        // 首期只能是 .genshinOfficialCN
  public let intent: ManifestIntent
  public let categories: Set<ResourceCategory>
  public let cachePolicy: ManifestCachePolicy
}

public enum ManifestIntent: Equatable, Sendable {
  case full
  case update(from: GameVersion)
  case preDownload(from: GameVersion?)
}
```

- `GameVersion` 是有长度上限的非空 opaque string，不是 SemVer。
- `categories` 首期至少含 `.game`；语音类别只有样本确认准确 ID 后才能开放。
- request 不含 URL、密码、package ID、任意 header 或本地游戏路径。
- `.update` 必须提供来源版本；`.preDownload(nil)` 只查询预下载完整清单，提供来源版本
  时才查询其直接增量信息。

安全的公开输出：

```swift
public struct ManifestInspection: Equatable, Sendable {
  public let release: GameRelease
  public let intent: ManifestIntent
  public let availability: ManifestAvailability
  public let branches: BranchSummary
  public let target: BuildManifest?
  public let patch: PatchManifest?
  public let origin: ManifestDataOrigin
  public let evidence: ManifestEvidence
  public let observations: [ManifestObservation]
}
```

- `BranchSummary` 只含正式版和预下载版的 opaque tag，不暴露 branch、package、password。
- `BuildManifest` 含目标 tag、按类别解析的 `ChunkManifest` 和大小统计。
- `PatchManifest` 含来源/目标 tag、按类别解析的 `DiffManifest` 和大小统计。
- `ManifestAvailability` 区分 `available`、`upToDate`、
  `preDownloadNotPublished`、`directPatchUnavailable`；不静默改成另一种操作。
- `ManifestDataOrigin` 明确是 `live`、`freshCache` 或 `fixture(id)`，缓存结果不得伪装成 live。
- `ManifestEvidence` 记录 endpoint profile revision、观测时间、响应/manifest SHA-256 和
  schema baseline ID；这些是本地证据，不是官方签名。

## Sophon 操作边界

Sophon transport 是 adapter 内部依赖，不向业务层暴露 URL：

1. `getGameBranches(BranchLookup)` 返回所有候选及其 `main` / `pre_download` slot。
   每个 slot 可暂存 tag、branch、package ID、password，但后三者只能存在于敏感内部类型。
2. 不采用 YAAGL 的无条件 `[0]`。首期必须按已采样的国服身份规则得到唯一候选；零个或
   多个匹配均失败关闭。
3. `getBuild(BuildLookup)` 只接收上一步选中的同一 slot 凭据，返回目标 tag 和
   `data.manifests` 描述符；用于 full，以及所有操作的目标 chunk 清单。
4. `getPatchBuild(PatchBuildLookup)` 只用于带来源版本的 update/pre-download，返回 ldiff
   描述符。来源版本用于本地精确选择 `Patch.key`，不得擅自编码成未采样的网络参数。
5. manifest fetch 只允许请求描述符指向的 manifest object；随后立即停止，绝不继续请求
   `chunk_download` 或 `diff_download` payload。

完整调用序列：

| 意图 | slot | 必需调用 | 结果 |
|---|---|---|---|
| `full` | `main` | branches -> getBuild -> chunk manifest | 正式版完整清单 |
| `update(from)` | `main` | branches -> getBuild -> chunk manifest -> getPatchBuild -> ldiff manifest | 指定来源到正式版的直接增量信息 |
| `preDownload(nil)` | `pre_download` | branches -> getBuild -> chunk manifest | 预下载完整清单 |
| `preDownload(from)` | `pre_download` | 与 update 相同 | 指定来源到预下载版的直接增量信息 |

`pre_download` 不存在是正常的 `preDownloadNotPublished`。来源 tag 与目标 tag 相同是
`upToDate`。ldiff 中没有来源 tag 是 `directPatchUnavailable`；不得猜测多跳升级链，也不得
自动承诺回退到完整下载。

## JSON 与 manifest 描述符

JSON decoder 只把已采样并列入 profile 的字段映射到领域模型。至少验证：

- HTTP 状态、content type、响应大小上限和 API envelope 与样本一致。
- branch slot 的 tag 和内部凭据非空，目标 slot 唯一。
- build 返回的 tag 与 slot tag 完全相等。
- 每个请求类别精确匹配且恰好一个；禁止 YAAGL 式模糊类别匹配。
- manifest ID、压缩方式和 URL 组合方式与 profile 一致，最终 HTTPS host 在 allowlist 内。
- 重定向默认拒绝；若 profile 允许有限重定向，每一跳都重新验证 scheme、host 和上限。

内部 `SensitiveRemoteReference` 可保存请求所需 URL，但不可 `Codable`、不可默认打印，也
不可进入公开输出或持久缓存索引。

## chunk protobuf 模型

固定证据中的 `Manifest` 映射为：

- `ChunkFile.path` <- `filename`，必须是唯一、安全的相对游戏路径。
- `ChunkFile.kind` <- `flags`；仅接受已观察的 `0` 文件和 `64` 目录，其他值视为漂移。
- `ChunkFile.installedBytes` <- `size`；负数拒绝，转为 `UInt64` 时检查溢出。
- `ChunkFile.md5` <- 整文件 `md5`。
- `ChunkObject.id` <- `chunk_id`，ID 是 opaque string，不猜测其哈希算法。
- chunk `md5` 校验解压后字节；`xxhash` 校验压缩字节，二者都不是供应链签名。
- `offset`、`compressed_size`、`uncompressed_size` 均为字节；检查范围溢出、越界、重叠，
  同 ID 的大小/校验字段必须一致。

## ldiff protobuf 模型

固定证据中的 `DiffManifest` 映射为：

- `DiffFile.targetBytes` / `targetMD5` 是补丁完成后的文件大小与 MD5。
- 只精确选择 `Patch.key == requested sourceVersion` 的项；`Patch.info.tag` 必须与 key 一致。
- `patch_id` 是 opaque 远端对象 ID；`patch_size` 是整个补丁对象的传输字节数。
- `patch_offset` / `patch_length` 是共享补丁对象内的切片，范围必须落在 `patch_size` 内。
- `original_size` / `original_hash` 描述补丁前文件；`build_id` 保持 opaque，不推断身份语义。
- `files_delete` 仅作为未来更新计划的描述性数据返回；本阶段绝不删除对应文件。

复制或生成 protobuf 定义时必须保留 `UPSTREAM_STRATEGY.md` 所述来源、原路径、提交、
版权和 MIT 许可声明。

## 版本、大小与哈希语义

- 版本只做精确相等比较；不排序、不补零、不把 `x.y.z` 当作可证明的 SemVer。
- 展示 tag 不是不可变 build fingerprint。不得仅凭 tag 生成兼容 profile；本阶段只提供
  manifest/响应证据摘要。
- `targetInstalledBytes` 是目标普通文件 `size` 的溢出安全求和，不含目录。
- `referencedChunkCompressedBytes` 是所有 chunk 引用的压缩大小之和。
- `uniqueChunkObjectBytes` 按一致的 chunk ID 去重后求和，更接近空缓存传输量。
- `selectedPatchObjectBytes` 仅对所选来源版本的 patch ID 去重；同一对象被多个文件切片
  复用时不能重复累计。
- manifest JSON、压缩 protobuf 本身的字节数单列，不混入游戏 payload 大小。
- 未读取本地安装状态时，不能知道缺失/损坏文件或 fallback chunk，故 update 总下载量默认
  标为 `lowerBound` 或 `unknown`；只有样本和规则能完整证明时才标 `exact`。
- MD5/xxHash 只保留协议含义；缓存的每份原始响应、压缩 manifest 和解压 protobuf 另外
  计算 SHA-256。SHA-256 证明本地字节未变，不证明服务端真实性。

## 缓存与回放 fixture

运行时缓存根必须由调用方注入，目录为 `0700`、文件为 `0600`，临时写入后原子提交：

- 含 password、签名 URL 或完整请求的 branch/build JSON 只做内存缓存，不落盘。
- manifest blob 以本地 SHA-256 内容寻址，读取时重新校验。
- 磁盘只保存脱敏 `ManifestInspection`、证据摘要、profile revision、获取/过期时间。
- cache key 包含 release、intent、来源版本、类别和 endpoint profile revision。
- TTL 由明确策略提供；过期或损坏缓存失败关闭，不静默 stale-if-error。

回放 fixture 建议结构：

```text
Fixtures/ManifestAdapter/<id>/
  fixture.json
  getGameBranches.redacted.json
  getBuild.redacted.json
  getPatchBuild.redacted.json       # 仅增量样本
  manifests/<sha256>.pb.zst
  expected-inspection.json
```

`fixture.json` 记录 fixture schema、采样时间、scope、profile revision、请求模板摘要、原始
body SHA-256、脱敏 body SHA-256 和 redaction 清单。真实 password/token/cookie/header/完整
URL 永不进入仓库；以确定性占位符维持字段关系。ReplayTransport 必须硬性禁网，并按逻辑
operation 匹配 fixture，不按含凭据的完整 URL 匹配。

## 接口漂移检测

每个 `ObservedEndpointProfile` 绑定一组已审核 fixture 和 schema baseline。检测分两层：

- 结构漂移：必填 JSON pointer 缺失/改名/类型变化、envelope 变化、未知 protobuf wire type、
  zstd 或 content type 变化，返回 `schemaDrift`。
- 语义漂移：tag 不一致、候选不唯一、类别重复、未知 flags、非法路径/hash/大小、重复对象
  元数据冲突、patch 切片越界，返回具体但脱敏的 `invalidManifest`。

新增 JSON 字段可记录为 additive observation，但不得改变既有解释；未知 protobuf 字段需记录
消息类型和 field number。任何会影响版本、大小、对象定位或哈希语义的变化都必须失败关闭，
保存脱敏样本并发布新的 profile revision 后才能恢复 live 查询。

## 脱敏与日志

视为敏感：password、package ID、cookie、authorization、所有 query value、带签名路径或参数
的 URL、原始响应 body。日志只允许 operation、profile revision、allowlisted host、HTTP 状态、
字节数、耗时、SHA-256 和无值 JSON pointer；错误不得拼接响应 body。

内部 secret wrapper 的 `description` 固定为 `<redacted>`，不可自动编码。单元测试必须覆盖
正常、错误、cache 和 fixture 录制路径，并扫描产物不含已知 canary secret。

## 最小实现与验收顺序

1. 先实现领域模型、错误类型、ReplayTransport、JSON/protobuf decoder 和大小聚合；全程离线。
2. 用合成 fixture 覆盖 full、无/有 preload、直接 patch 不可用、patch ID 去重、版本/类别
   不一致、非法大小/哈希/路径、cache 损坏、schema 漂移和 secret canary。
3. 获得当前官方国服脱敏样本后，评审并新增首个 `ObservedEndpointProfile`；不能直接修改
   默认 URL 常量，因为在此之前不存在可用 live 默认值。
4. live 集成测试必须证明网络请求只到 branches/build/patch-build/manifest 元数据，未触及
   chunk/diff payload；同时证明游戏目录和系统状态零改动。
5. `swift test` 通过只证明 adapter 契约和 fixture；真实版本查询、下载、安装、启动、登录、
   持续运行和性能仍是彼此独立的后续验收门槛。
