# 托管产物网络下载

## 当前切片

`ManagedArtifactDownloader` 只实现新的托管产物全量下载。它不负责游戏资源协议、断点续传、
限速、解压或安装；这些能力在各自边界验证后再接入。

流程为：

```text
签名 RuntimeDefinition
  -> HTTPS fresh GET
  -> 唯一 0600 partial
  -> 实际大小与 SHA-256
  -> ContentAddressedArtifactStore 原子发布
```

## 网络边界

- 初始 URL 和每个重定向都必须是 HTTPS、无 userinfo、默认 443 端口，并命中调用方显式
  提供的 host allowlist。
- 单标签主机、`localhost`、`.localhost`、`.local` 和 IP literal 被拒绝。生产 allowlist
  仍必须只包含项目内置的公开下载域名；本层不把签名目录中的任意 host 自动视为可信。
- 重定向数量有限；被拒绝的 URL 错误只记录 scheme/host/port，不记录可能含令牌的路径或查询。
- 使用 ephemeral `URLSession`，关闭 cookie、URL cache 和 credential storage。请求声明
  `Accept-Encoding: identity`，响应若仍带其他 `Content-Encoding` 则拒绝。
- 单次请求无进展超时为 60 秒，整个全量传输最多 24 小时；本层不会无限等待网络恢复。
- 不实现 TLS challenge 放行逻辑，证书与主机名继续使用系统默认信任验证。

## 文件与提交边界

- 下载根与 `.partial` 必须由当前用户拥有且严格为 `0700`；partial 使用随机本地名称、
  `O_EXCL | O_NOFOLLOW` 和 `0600`，远端文件名不进入路径。
- 响应必须是 HTTP 200 且 `Content-Length` 精确等于签名目录中的预期大小。
- 读取过程中始终执行硬字节上限，结束时再次要求精确大小，并由 `ArtifactVerifier` 做完整
  SHA-256 校验。
- 失败或取消删除本次唯一 partial；成功后仍需由 `ContentAddressedArtifactStore` 再次复制、
  校验并以 `RENAME_EXCL` 原子发布。本层不会把下载文件直接当成已安装运行时。

## 后续切片

断点续传将使用显式 Range，而不是不可审计的 opaque `resumeData`。需要持久化并原子绑定
source/final URL、预期大小、SHA-256、strong ETag 或 Last-Modified；只接受严格匹配的 206
和 Content-Range。还需加入磁盘双 staging 容量预检、速率限制、active lease、partial GC
和真实 HTTPS 集成测试。
