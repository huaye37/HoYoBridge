# Staging 写入事务

`SafeStagingExtractor` 消费已经由 `SafeArchivePlanner` 生成的计划，以及绑定同一已验证 CAS
产物的内容 source。它不解析 ZIP/tar/7z，也不发布 runtime current 指针。

## 身份边界

- source 必须声明与调用方一致的 artifact SHA-256 和 entry 总数。
- 每个计划条目按原始路径 SHA-256 重新取得 descriptor，并复核 raw path digest、类型、声明
  大小、原权限和 linkTarget；目录不会请求内容 reader，普通文件恰好请求一次。
- source 在全部条目后必须通过 `finish()`，未来 libarchive adapter 用它拒绝额外或遗漏 entry。

## 文件系统边界

- staging root 必须是已存在、当前用户拥有且严格 `0700` 的父目录下一个尚不存在的直接子项；
  调用方必须传入已规范化且祖先不含 symlink 的绝对路径，返回值使用同一规范路径。
- “规范化”包含真实文件系统路径：macOS 的 `/var` 是 `/private/var` 的 symlink 别名，调用方
  使用系统临时目录时必须先经 `realpath` 得到 `/private/var/...`；只用 URL/string
  standardization 仍会被拒绝。
- root、隐式目录和显式目录全部通过持有的 dirfd 使用 `mkdirat/openat(O_NOFOLLOW)` 创建并复验；
  文件使用 `O_CREAT|O_EXCL|O_NOFOLLOW` 和 `0600`，不覆盖任何已有对象。
- reader 固定分块读取；每次写盘前同时检查条目剩余字节和计划总字节，EOF 必须精确等于声明。
- 文件完成顺序为实际大小复核、`fchmod` 到 `0600/0700`、`fsync`、关闭；随后自底向上同步
  目录树和 staging 父目录。
- 当前批次只返回完整 staging tree，不执行最终 runtime rename 或 current 切换。

## 失败与取消

取消、source 错误、短/长内容、身份不符、路径冲突或写盘错误都会进入同一清理路径。清理只从
已持有的 parent/root dirfd 递归，目录使用 `O_NOFOLLOW`，symlink 只删除链接本身，跨设备目录、
未知文件类型或硬链接异常会使清理失败并保留现场。若提取和清理同时失败，错误同时保留两者，
不能宣称 staging 已清理。

真实固定版本 libarchive 后端、恶意归档 corpus、最终 runtime 原子发布、失败回滚和游戏启动
仍是独立后续门槛；当前测试 source 通过不代表真实 ZIP/tar/7z 已可用。
