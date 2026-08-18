# Runtime activation identity

`RuntimeActivationIdentityBuilder` 把一次经过兼容选择的 runtime/profile 决策和一个安装版本收敛
为 `RuntimeActivationRecord`。`VersionedRuntimeStore.activateFirst` 可把 generation 1 record 首次
原子写入 `current.json`；当前仍不读取、替换或 resolve current，也不执行启动或回滚。

## 输入与选择

builder 接受：

- 已有 `InstalledRuntimeVersion`。
- 已验签的 `VerifiedCatalog`。
- 包含当前游戏、系统能力、mode、preferred profile 和 acknowledgements 的
  `CompatibilityRequest`。
- 调用方提供且必须大于零的 `generation`。

builder 内部首先调用 `CompatibilitySelector.select`，而不是接受任意 profile/runtime ID。因此
目录撤销、标准/实验 tier、硬件和游戏匹配、实验模式、显式 profile 选择及风险确认仍沿用同一
选择门槛。

## 安装版本绑定

selected runtime 必须与 install record 的 runtime ID、runtime definition SHA-256 和 artifact
SHA-256 精确一致。install record 还必须满足当前 schema、plan policy、tree seal version、摘要
格式、entry/file count、总字节，以及 version URL 最后一级等于 install ID。

这些检查只验证传入模型的自洽与选择结果的匹配。builder 不打开 `versionURL`、不读取
`install.json`，也不重新哈希 payload；未来 current writer 必须从 trusted reopen 得到安装能力。

## `MGBCURRENT` v1

`activationID` 使用独立 `MGBCURRENT` domain、schema version 1、定长整数和长度 framing，绑定：

- 非零 generation。
- catalog revision、原始 payload SHA-256 和 channel。
- request selection mode。
- acknowledgement presence tag 与可选摘要。
- profile ID、revision、definition SHA-256 和 disclosure SHA-256。
- game ID、展示版本和小写 build fingerprint。
- runtime ID 和 runtime definition SHA-256。
- install ID 和 artifact SHA-256。
- plan policy version 和 canonical plan SHA-256。
- tree seal version 和 tree SHA-256。
- selected compatibility tier。

selection mode 与 tier 分别绑定：例如 request 可以处于 experimental mode，但 selector 仍可能
选中标准 profile；身份不能把两者混为一个字段。

## 标准与实验确认

标准 profile 不需要风险确认。record 的 `acknowledgementSHA256` 为 `nil`，canonical activation
digest 写入单字节 tag `0`，避免“无摘要”和其他字段拼接产生歧义。

实验 profile 必须先由 selector 找到 request 中精确的 `ProfileAcknowledgement`。builder 不直接
信任调用方提供的任意摘要，而是重新生成 required acknowledgement，再用 `MGBACK` domain、
version 1 绑定：

- catalog revision。
- catalog payload SHA-256。
- profile ID。
- profile revision。
- disclosure digest。

`MGBCURRENT` 写入 tag `1` 和该 `MGBACK` SHA-256。catalog payload、profile revision 或 disclosure
任一变化都会要求新的精确确认，并形成不同 activation identity。

## Catalog、profile 与 game

record 显式保存 catalog revision/payload/channel，便于未来 current reader 与当次可信目录对账。
profile definition digest 还绑定游戏范围、启动参数、环境和风险声明；record 另存 profile ID/
revision、disclosure digest、game ID/version/build fingerprint，提供可审计的精确身份。

这些字段不能替代目录验签、有效期或撤销检查。持久 current 在每次使用前仍必须重新加载可信
catalog，并按当前机器能力和确认状态重新授权。

## Generation

generation 必须大于零并进入 `activationID`，相同选择在不同 generation 下产生不同身份。但
当前 builder 不读取旧 current，也不保证递增或无回退；`activateFirst` 只允许 current 不存在并
固定 generation 1。后续 generation 的单调 policy 必须由 compare-and-swap current 更新实现。

## 首次落盘

`activateFirst` 与 install 共用 `.publish.lock`，先对确定性版本路径执行 receipt、inventory 和
payload full verify。`current.json` 必须严格为 `ENOENT`；任何已有 file、symlink、directory 或
其他类型都保持不变。

store 将 sorted-key record 写入 `0600` 的 `.current.<uuid>.tmp`，`fsync` 并逐字节读回。pre-commit
hook 后再次复验 installed、temp、root 和 current 缺失，再检查取消并以 `RENAME_EXCL` 提交。
成功后 `fsync(root)` 并复验最终 current 字节与 inode。

rename 前取消会清理 temp；rename 后 current 已可见，迟到取消不回滚。提交后错误通过
`currentVisible` 的 durability 标志区分 root 同步前后状态。

## 编码与信任边界

`RuntimeActivationRecord` 是 `Encodable`、`Equatable`、`Sendable`，不是 `Decodable`。编码输出
可由 `activateFirst` 首次写入 current，但不能把任意磁盘 JSON 直接恢复成可信启动能力。

当前没有：

- `current.json` 的可信读取、decode、恢复或 resolve。
- generation compare-and-swap 替换、单调递增或后续并发切换。
- 激活前的版本目录 trusted reopen 和 payload reverify。
- 失败后的文件系统、版本目录或内容寻址缓存 rollback。
- Wine prefix 切换、游戏启动、登录、持续运行或性能验收。
