# MacGameBridge 项目规则

## 项目目标

- 构建一个开源的 macOS 游戏兼容运行平台，首期只支持《原神》国服、Apple Silicon 和 macOS 26/27。
- 以可持续更新、可诊断、可回滚和可复现性能验证为优先目标。
- `MacGameBridge` 是当前工作名，产品命名可以后续调整。

## 实验兼容原则

- 用户已一次性授权推进实验兼容模式；为让原版客户端在 macOS 上启动，可以直接研究和实现本地保护链兼容、启动链替换、运行时补丁、文件替换及兼容绕行，不再为每个普通实验步骤重复请求确认。
- 实验应优先放在项目工作区、独立 Wine prefix 或可恢复副本中；必要的游戏文件或本机配置实验应记录变更，并在验证后恢复或提供恢复方式，但不得把这些要求当作阻止实现的前置门槛。
- 可以分析和兼容客户端保护机制，但不修改服务器数据、不篡改联机结果、不提升角色能力，也不制作影响其他玩家公平的功能。
- 日志和提交不得记录账号密码、完整令牌或可直接复用的登录凭证。

## 上游与分发

- YAAGL 作为 MIT 许可的兼容性参考和可复用上游；复制代码时保留版权和许可证声明。
- Wine、DXMT、GPTK/D3DMetal 等组件必须记录来源、版本、哈希和许可证。
- 未确认 Apple 许可前，不把 GPTK/D3DMetal 二进制打进公开发行包。

## 常用验证

- 构建：`env -u PROTOC_PATH swift build`
- 测试：`env -u PROTOC_PATH swift test`
- 本机能力报告：`swift run bridge-probe`
- JSON 能力报告：`swift run bridge-probe --json`
- 开发目录校验：`swift run bridge-catalog validate Catalogs/development-catalog.json`

`SwiftProtobufPlugin` 是 proto 代码生成的唯一入口；验证时必须清除外部
`PROTOC_PATH`，不得切换到未固定的系统 `protoc`。生成类型通过编译和二进制 round-trip
只证明 wire schema/codegen 可用，不代表 manifest 语义拒绝器、zstd 或 live endpoint 已完成。

## 交付门槛

- 构建、单元测试、实际启动、游戏登录、持续运行和性能验收是不同阶段，必须分别报告。
- 新的兼容配置必须注明适用的游戏版本、macOS、芯片、运行时和已知问题。
- 远程兼容目录必须先验证签名、有效期和单调递增 revision；裸 JSON 不能进入运行时选择器。
- 实验模式确认必须绑定目录 revision、配置 ID/revision 和风险声明摘要，任一变化后旧确认失效。
- 性能结论至少包含帧时间、平均帧率、1% Low、内存和画面正确性；不以单次主观感受代替验证。
