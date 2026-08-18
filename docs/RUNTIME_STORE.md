# Fresh-only runtime store

`VersionedRuntimeStore` 把 managed-download runtime、`SafeArchivePlan` 和受控内容 source 组合成
一个全新的版本目录。当前只实现 fresh install；它不读取已有版本作为可信输入，也不选择或
启动 runtime。

## 目录布局

```text
runtime-root/                         # 调用方预先创建，owner，0700
  .publish.lock                      # 持久普通文件，0600，不删除
  .staging/                          # owner，0700
    <uuid>/
      payload/                       # store-owned SafeStagingExtractor 输出
      install.json                   # sorted-key RuntimeInstallRecord，0600
  versions/                          # owner，0700
    <installID-prefix>/
      <installID>/
        payload/
        install.json
```

`installID-prefix` 是小写 install ID 的前两个字符。路径不使用 URL 文件名、runtime version 或
归档内路径。

## Root 与发布锁

- root 必须已经存在；store 不创建它。
- root 必须是绝对 canonical file URL，每一级祖先都必须是真实目录而非 symlink。
- root 必须由当前用户拥有且权限严格为 `0700`；路径侧身份在事务前、rename 前和提交后复核。
- `.publish.lock` 是同卷、owner、`0600`、单链接普通文件。首次创建后 `fsync` 文件与 root。
- store 使用 `flock(LOCK_EX | LOCK_NB)`。busy 立即返回，不等待，也不会创建本次 staging wrapper。
- lock 文件是持久协调点；释放锁只 `LOCK_UN`/close，不 unlink。

## 输入预检

创建文件系统事务前先拒绝非 managed-download、未确认再分发、空许可证、无效 artifact
SHA-256/大小、不支持的 plan policy，以及 runtime 与 plan 大小错配。

`runtime.byteSize` 必须等于 `plan.archiveByteSize`。这是身份与解压膨胀比分母预检，不是新的
磁盘可用空间检查；下载/CAS 容量检查仍属于现有 capacity preflight。

## Store-owned extraction

store 在 `.staging` 下创建唯一 UUID wrapper，再把尚不存在的 `payload` URL 交给
`SafeStagingExtractor.extract`。外部调用方不能把任意已有 tree 直接交给 publish API。

extractor 返回 sealed candidate 后，store 构建 `MGBINSTALL` v1 record，并执行第一次
`SafeStagingExtractor.reverify`。失败或取消仍处于 rename 前，会清理本次唯一 wrapper；若安全
清理也失败，则同时保留 install 与 cleanup 错误。

## Receipt 与 wrapper 复验

- `install.json` 由 store 以 sorted-key `JSONEncoder` 生成，使用 `O_EXCL|O_NOFOLLOW` 和 `0600`。
- receipt 写完后 `fsync`，关闭前后复核 device/inode、类型、owner、link count、mode 和大小。
- store 从只读 FD 精确读回预期字节，并拒绝短读、额外字节或内容变化；不靠 decode 信任 JSON。
- wrapper 的精确 inventory 只能是 `install.json` 和 `payload`。
- payload root 必须匹配 extractor 交接的 device/inode；receipt 也绑定其创建时身份。
- receipt 写入后先复验 wrapper；准备 rename 前，再次完整 reverify payload 并重新读回 receipt。

这里的“canonical receipt”指本实现生成的 sorted-key 确定性字节和逐字节读回，不表示接受任意
外部 JSON 作为可信 record。

## 原子提交

目标为 `versions/<prefix>/<installID>`。`.staging`、wrapper、`versions` 和 prefix 必须位于 root
同一文件系统；跨卷直接失败。

rename 前最后核对 root、wrapper path identity 和任务取消。唯一提交点是：

```text
renameatx_np(staging, wrapper, prefix, installID, RENAME_EXCL)
```

成功后版本立即可见。store 随后 `fsync` 目标 prefix 和源 `.staging`，再从最终版本路径重新
reverify payload、逐字节检查 receipt、核对 wrapper/root 身份。

## EEXIST 与 fresh-only 语义

如果目标 install ID 已存在，当前一律返回 `versionAlreadyExists`。store 不打开目标 receipt、
不复验目标 payload、不视为 cache hit，也不覆盖或修复它。本次未提交 wrapper 会被清理，已有
目标保持不变。

可信已有版本读取与安全复用必须作为独立 API 和测试批次实现，不能借用 fresh publish 路径。

## 取消与 commit state

- rename 前：取消和普通错误都应清理本次唯一 wrapper；没有版本对外可见。
- rename 成功：版本已提交，不再清理，即使随后收到取消。
- rename 后、目录同步失败：抛出 committed error，状态为 `versionVisible`，durability 未确认。
- 目录同步成功后的非取消错误：抛出 committed error，版本可见且 durability 已确认。
- rename 后的迟到取消：返回 `InstalledRuntimeVersion`，不把成功提交伪装成未安装。

调用方必须按 commit state 决定恢复动作，不能看到 error 就删除版本目录。

## 尚未完成

- 固定版本 libarchive 和真实 ZIP/tar/7z 内容 source。
- 已有版本的可信 reopen、复验与复用。
- `current` activation record、profile 绑定、回滚和启动授权。
- 版本/失败 staging GC、保留策略和磁盘配额管理。
- Wine prefix 创建、游戏启动、登录、持续运行和性能验收。
