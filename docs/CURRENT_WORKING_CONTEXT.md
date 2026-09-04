# MacGameBridge 当前工作上下文

更新时间：2026-09-04。后续工作从本页恢复，不再携带完整历史日志。

## 当前产品收敛（优先于下方历史记录）

- 用户要求只做原神国服启动器：首页只有安装／续传／启动、进度、错误和安装更新入口；移除通用游戏库、添加游戏、开发工具、路线图和性能基准 UI，底层安装、校验、恢复能力保留。
- 设置使用原生独立窗口，分为游戏、运行环境、实验功能。实验只保留手动启用的 120 FPS 和 Metal HUD；旧 fps144 值读取时失效为关闭，隐藏的旧详细日志设置不再影响普通启动。
- 用户随后要求去掉 GPTK：运行环境固定为 CrossOver 11.0-1 + DXMT 0.80，Steam 兼容入口保留。已移除设置导入／切换 UI、GPTK 服务实例、启动分支及早崩回退流程；旧偏好和直接传入的旧组合均按 DXMT 启动。历史报告模型、共用解帧 shim 和本地已导入文件保留，不做磁盘删除。独立 Wine 升级管理器尚未实现。
- GPTK 移除验证：构建、开发包启动、严格签名和实际运行环境页检查通过；最终全量复跑 387 项 / 50 套件通过。首次全量和单例复跑中，既有 interruptedTransferCheckpointsThenResumesWithStrict206 因未生成 partial/checkpoint 失败，后续全量复跑通过；记录为未修复的间歇性测试失败，不修改无关下载模块。未重新启动游戏。
- 新增安装／运行环境／启动／版本检查的显式错误卡；运行组件错误带失败步骤和退出码，异常退出不再直接回到就绪。
- 本轮不更换实际 Wine、DXMT、GPTK 或游戏文件，不开启实验功能、不登录账号；GitHub 公开发行的 Developer ID、公证与全新 Mac 一键安装验收仍未完成。
- 本轮验证：386 项测试 / 50 个套件通过；严格 Swift 格式与 diff 检查通过；最终开发包构建、启动与 ad-hoc 签名检查通过。已实际打开首页、游戏设置、仅两项实验设置、运行组合菜单、安装更新页，并从安装页返回首页。保留用户已有的 5120×2880、120 FPS 和 HUD 选择；全新偏好默认关闭两项实验功能的行为由隔离 UserDefaults 测试覆盖。未进行新一轮游戏启动或全新 Mac 下载验收。

## 当前结论

- 用户已实际确认：国服《原神》7.0.0 原版客户端可以打开。
- 当前成功主路径是 `CrossOver 11.0-1 + DXMT 0.80 + Steam 兼容入口`，不是此前直接加载保护驱动的 Wine/WDF 实验路径。
- 用户已进入游戏并反馈“内存占用高、画质不高但掉帧”；持续运行、画面正确性和性能仍要分别验收。
- 2026-08-22 最新验收已从原生 App 真正拉起 `wineserver`、`services.exe`、`YuanShen.exe`、`explorer.exe` 和 `rpcss.exe`；验收结束后已由启动器停止。

## 已验证运行资产

- 游戏：`~/Games/MacGameBridge/Genshin Impact/YuanShen.exe`
- 正式用户 runtime：`~/Library/Application Support/MacGameBridge/Runtimes/genshin-cn-crossover11-steam`
- 正式用户 prefix：`~/Library/Application Support/MacGameBridge/Prefixes/genshin-cn-crossover11-steam`
- 项目内 `LocalRuntimes` 只保留为开发回退，不再作为当前 App 启动主路径。
- 图形后端：DXMT 0.80
- 启动入口：prefix 内的 Steam compatibility stub
- `LocalRuntimes/` 被 git 忽略；二进制、prefix 和诊断日志不会提交。

## 原生启动器现状

- SwiftPM 产品和 `.app` 均已改名为 `MacGameBridge`。
- 原生游戏库默认包含《原神》国服，也可通过文件面板添加其他 Windows `.exe`。新增游戏使用 `generic-crossover11-dxmt-r1` 实验 profile，首次启动自动建立独立 Prefix；需要专用启动器、DRM 或游戏特定补丁时仍会明确报失败。
- 原神详情页已有一键启动、停止、打开游戏目录、查看诊断日志、运行状态与自动化准备检查。
- 分辨率不再只有 4 个写死档位；启动器现在通过 CoreGraphics 汇总所有在线显示器的可用逻辑/像素模式，去重并排除短边低于 600 的内部缩略模式。当前机器实测得到 100 个可用尺寸，包含主屏 `2560×1440 / 5120×2880`、内屏 `1512×982 / 3024×1964` 和竖屏 `1440×2560 / 2880×5120`；菜单按“当前桌面、原生像素、常用窗口、其余模式”排序并标出宽高比。
- 原神详情页基准流程改为两阶段：先启动游戏并等待玩家进入大世界固定场景，再手动确认开始，稳定 10 秒后采集 60 秒 Metal HUD 逐帧数据并自动生成报告；普通启动不启用 HUD。旧的 75/30 秒数据只是启动/登录界面基准，不得当作游戏内性能结论。
- 启动器直接使用 `Foundation.Process` 调用固定 Wine/Steam 路径，不再要求用户复制终端命令。
- macOS 27 beta 上，GUI App 派生的 Rosetta Wine 从 `Documents` 开发目录启动会停在 dyld、无法生成 `wineserver`；相同命令从普通进程可成功。将 managed runtime/prefix 发布到 Application Support 后，原生 App 的 Wine 直启立即恢复。根因是开发目录/TCC 路径，不是游戏、Prefix、DXMT、环境变量或 `Process` API。
- 启动前设置不再逐条执行 `wine reg`，而是在 Wine 停止后原子更新独立 Prefix 的 `user.reg`，规避 macOS 27 GUI 子进程等待异常。
- 每次启动前自动停止 prefix、应用设置、再启动游戏；退出或“停止游戏”通过该 prefix 的 `wineserver` 收口。
- 当前界面实测可见，默认显示“可以启动”，游戏文件、runtime、Steam 入口和语言/窗口配置四项均就绪。
- 最新直启 smoke test 使用用户 runtime/prefix、DXMT 0.80、窗口 `1600 × 900`：15 秒内出现完整 Wine/原神进程链，HUD 持续输出 16.67 ms 帧记录；这是启动验收，不是已进入大世界或游戏内性能验收。

## 窗口与语言原因

当前 prefix 的原始状态已经确认：

- `Screenmanager Is Fullscreen` 为 `1`，分辨率为 `2560 × 1440`，所以此前不能小窗是配置导致，不是 Wine 强制。
- Wine Windows 区域为 `en-US`。
- 游戏文本 `deviceLanguageType=2`，对应简体中文。
- SDK 语言为 `zh-cn`。
- 语音 `deviceVoiceLanguageType=1`，对应英语。

启动器默认改为窗口 `1600 × 900`、简体中文界面、汉语语音，并将 prefix 的 Windows 区域切到 `zh-CN`。这些设置只写独立 Wine prefix，不修改 macOS 系统语言。

## 本轮性能定位

- 最新两次游戏日志确认 DXMT 0.80 DLL 已正确加载，不是 WineD3D 回退。
- DXMT 持久 shader cache 默认开启且已有约 72 MB 本地数据；不能简单归因为“没开缓存”。
- 原 prefix 是 `1600 × 900` 输出，但 `graphicsData` 仍使用最高内部渲染值 8，阴影/视觉/SFX/环境为高档，雾、反射、Bloom 和高人群也在开启；这解释了“输出看起来不高，实际显存/统一内存负载很高”。
- 游戏 VSync 和 DXMT 60 FPS Metal 帧率控制同时开启，且进入场景后仍持续出现 shader load；这是当前帧时间尖峰的主要假设。
- 启动器新增默认“平衡性能”档：60 FPS、1.0 内部渲染、中等环境/特效、低阴影，关闭游戏 VSync/雾/反射/动态模糊；仍可选“保留游戏设置”回退。
- 每 2 秒采集该 runtime 的 RSS、CPU 和进程数，界面显示当前/峰值内存，同时以 `MGB_PERF` 写入 launcher 诊断日志。
- 2026-08-22 的首轮平衡档实测产生 525 个采样点，约 17.5 分钟；峰值 RSS 5,900,636,160 bytes，结束前约 3.04 GB。游戏日志仍有 shader load，launcher 日志有 2 次 DXMT stream-output 警告。
- 原神页现会在后台解析最近一次 launcher log，显示运行时长、峰值/平均内存、CPU、逐帧统计与图形兼容事件，不需要用户手工抓日志。诊断统一写入 `~/Library/Application Support/MacGameBridge/LocalRuntimes/Diagnostics`，不再枚举受 macOS 26 访问控制影响的源码目录或开发 Prefix。

“安装与更新”页已从只读空间预览升级为原生任务入口：能识别已安装和未完成任务，选择安装卷后启动/继续固定国服下载，显示进度、速度、预计时间，并支持取消和查看日志。

更新中心会在已安装状态下用独立临时目录只查询一次国服 main 目标版本，不触碰实际 `config.ini`/marker，也不下载 manifest 或游戏内容。发现新版本后，现有下载器会按目标清单逐文件 MD5 复用正确文件，只补齐变化内容；当前版本也可手动执行同一路径校验修复。2026-08-22 实测目标仍为 7.0.0，两个本地状态文件前后 SHA 不变。

更新或校验已安装游戏前，`GameInstallationService` 现在必须先用 `/bin/cp -cR` 在游戏目录同一 APFS 卷创建 clone-on-write 安全备份；备份失败时下载器不会启动。界面可手动创建回滚点，也可用 `renamex_np(RENAME_SWAP)` 将当前目录和备份原子交换，刚替换下来的版本继续作为反向回滚点。小型真实 APFS 目录已经验证克隆隔离、连续双向回滚和回滚点替换；尚未对正在更新的 136 GiB 实际游戏目录执行备份或回滚。

主游戏页现在把安装、续传、运行环境准备和启动收口到同一个主按钮。开始安装时会并行准备 CrossOver/DXMT/Steam Prefix；游戏已经存在但用户运行环境缺失时，会在环境发布后自动继续启动。自定义安装目标会写入用户偏好，后续 `GameRuntimePaths` 和启动器使用同一路径。

当前开发 `.app` 已把可迁移 Python 3.11、`script/download_genshin_cn_full.py`、pinned YAAGL `ca78abc`、Protobuf/Zstandard/PycURL/psutil 与 hpatchz 打入 Resources。安装任务优先使用 bundle toolchain，日志写入用户 `Library/Logs/MacGameBridge`，离开源码目录也不要求用户安装 Python；项目内环境只作开发回退。构建已验证解释器 SHA、模块版本/import 和固定 YAAGL 文件哈希。正式发行仍需完成第三方二进制许可审计、签名和全新 Mac 真实下载验收。

开发 `.app` 现已内置六个固定运行时资产：CrossOver 11.0-1、DXMT 0.80 以及 32/64 位 Steam/lsteamclient。安装中心可校验大小和 SHA-256，在 staging 中解包并覆盖 DXMT，调用 `wineboot` 创建独立 Prefix，再发布到 `~/Library/Application Support/MacGameBridge`。启动路径优先使用这一用户安装，项目内 `LocalRuntimes` 只作为开发兼容回退。

GPTK 4 试验路径也已接通：应用已经真实导入 Apple 官方 `Game Porting Toolkit 4.0 beta 2` DMG，只读挂载内层 Evaluation image，拷贝 `redist/lib`，去隔离属性后复验 D3DMetal 签名并记录关键 SHA-256。启动 GPTK 时会克隆当前 CrossOver runtime 和 Prefix，仅在独立副本中覆盖 D3DMetal 模块；原 DXMT 运行时仍是默认且不受修改。

2026-08-22 已定位此前 GPTK 早崩的具体调用：Wine `+seh,+unwind` 栈和静态调用点共同指向 `ID3D11Device` vtable 偏移 `0xf0`，即 slot 30 的 `CheckMultisampleQualityLevels`。调整 Metal 版本、feature level、Unity threading、GPU ID 和 VRAM 报告均不能改变崩溃，已排除显卡身份与 38 GB VRAM 报告是根因。

应用现内置一个由本项目维护的 64 位 Windows `version.dll` 兼容 shim。它在游戏主模块中拦截 `D3D11CreateDevice`，保留 GPTK 返回的其余 42 个 device 方法，只把 slot 30 替换为保守的 MSAA 能力查询：sample count 1 返回可用，其余返回 0。原 `version.dll` 的 16 个 API 全部转发到准备阶段自动改名的 Wine builtin `versi0n.dll`，不要求用户安装 Zig、编辑注册表或复制 DLL。

隔离运行时 marker 已升级到 `schema=3 / genshin-cn-gptk4-v3`，记录 shim SHA-256。应用会自动安装 `version.dll`/`versi0n.dll`，缓存命中时重新校验 shim 和转发模块；文件缺失或被修改会重建独立 GPTK runtime/prefix。此前手工试验留下的 `d3x11`、AppInit 和备份 DLL 已通过这次重建清除。

最终打包 shim 和应用自动生成的纯净环境分别连续运行 60 秒，均没有再次出现 `0xc0000005`、VERSION API 缺失或进程退出。Unity 日志到达 `Home LoadScene`、`LoginMainPageContext`、`CNRELWin7.0.0`、资源校验、shader warm-up 和 `AfterOnBundleLoadFinish`；这证明 GPTK 4 已达到原神国服登录页启动 smoke gate，但还不是持续游戏或性能验收。启动器的 GPTK 早崩自动回退仍保留，DXMT 仍为已验证默认后端。

真实一键回退已在 2026-08-22 验证：GPTK launcher 写入 `MGB_FALLBACK reason=gptk_early_d3d11_crash target=dxmt`，约 16 秒后 DXMT launcher 自动启动；DXMT 游戏日志继续到 `LoginMainPageContext`、shader warm-up 和音频加载，证明不是只生成了一个 Wine 进程。

2026-08-22 已通过原生按钮分别完成 GPTK 4.0b2 / DXMT 0.80 同配置启动/登录界面采样。两边均为窗口 `1600 × 900`、平衡档，启动 75 秒后各采 30 秒并自动关闭。DXMT 1,830 帧：平均 60.0 FPS、1% Low 60.0 FPS、P99 16.67 ms、CPU 162%、峰值 RSS 约 2.3 GB；GPTK 1,831 帧：平均 60.4 FPS、1% Low 40.0 FPS、P99 25.00 ms、CPU 253%、峰值 RSS 约 2.3 GB。这些数据不是游戏内性能证据；已从游戏内后端对比卡中排除。

随后由用户分别确认已进入同一游戏场景，启动器各采集约 60 秒真实游戏内数据。DXMT 3,567 帧：平均 57.40 FPS、P99 16.67 ms、27 个大于 33.34 ms 的慢帧、最大帧时间 516.66 ms、采样窗口平均/峰值 RSS 约 4.51/4.64 GiB；GPTK 3,164 帧：平均 53.45 FPS、P99 91.67 ms、103 个慢帧、最大帧时间 425 ms、平均/峰值 RSS 约 5.87/6.16 GiB。GPTK 慢帧数约为 DXMT 的 3.8 倍且多占约 1.2 GiB 内存，因此 DXMT 已恢复为默认。用户场景由用户口头确认，Wine 窗口未暴露 Accessibility，画面正确性仍需用户反馈。详见 `docs/PERFORMANCE_GPTK4_VS_DXMT_2026-08-22.md`。

原神启动设置新增可折叠的“实验功能”，通过 `@AppStorage` 自动保存：关闭/120/144 FPS 解锁、详细 Wine 诊断日志、Metal 性能 HUD、GPTK 已知早崩时自动回退 DXMT。解帧默认关闭；正常启动默认使用 `WINEDEBUG=-all` 减少日志开销；基准测试仍强制记录隐藏的 Metal HUD 帧数据。Steam 兼容入口是当前成功链的必要条件，仅显示状态，不提供已知会破坏启动的开关。

YAAGL `ca78abc / 0.3.18` 虽有“不解锁、120、144”的持久设置 UI，但全仓只有设置定义与保存，原神启动流程没有读取 `fpsUnlock`；其官方 FAQ 也说明超过 60 需要修改游戏且可能触发异常行为检测。因此实现参考 MIT 项目 `34736384/genshin-fps-unlock`，由已有 `version.dll` 代理在游戏进程内扫描 `il2cpp`并写入目标帧率。当前 7.0.0 `YuanShen.exe` 静态扫描有 22 个原始特征、2 个上游过滤命中，最终去重到唯一可写目标。DLL 增加映像边界、页保护和唯一目标校验；更新后不匹配时只写失败状态并保持默认帧率。DXMT/GPTK 的自动安装、环境隔离和 UI 状态提示已完成，但尚未在登录账号上启用进行真实运行/帧时间验收。

开发包现在在复制完全部资源后执行 ad-hoc 深度签名和严格校验。内置 Python 禁止写 `.pyc`，打包时移除 `__pycache__`；实际启动后再次执行 `codesign --verify --deep --strict` 仍通过。Developer ID 签名、公证和全新 Mac Gatekeeper 验收仍是正式分发门槛。

本轮代码验证为：`swift format lint --recursive --strict Sources Tests` 通过；完整 `swift test` 共 379 项通过，其中新增 DXMT 解帧代理安装、原运行时不变、GPTK 环境隔离、状态解析和显示器特定分辨率覆盖。Windows shim 交叉编译为只依赖 `KERNEL32.dll` 的 13,312-byte x86-64 PE DLL，16 个 VERSION 导出完整。`./script/build_and_run.sh --verify` 与包级 `codesign --verify --deep --strict` 均通过，打包资产 SHA-256 复验通过；打包后的原生界面已实际展开并核对 100 个分辨率选项及其排序。

## 下一步

1. DXMT 与 GPTK 4 的首轮游戏内对比已完成，DXMT 明显更稳且更省内存；下一轮只需补充同一路线视频/截图和用户画面正确性反馈，特别检查 GPTK shim 禁用 MSAA 后的边缘质量。
2. 通用游戏 profile r1 已能自动准备独立 Prefix 并直接启动 `.exe`；下一步是按游戏积累专用参数和可修订 profile。
3. 用下一次真实游戏更新记录官方预下载的增量元数据，并验收 APFS 回滚点的创建耗时、增量空间和一键回滚；当前版本不凭空模拟预下载协议。
4. 在一台没有源码目录和开发 Python 的全新 Mac 上验收应用内下载、续传、运行环境准备与启动全链。

具体优先级见 [PRODUCT_TODO.md](PRODUCT_TODO.md)。

## 常用验证

```bash
./script/build_and_run.sh
./script/build_and_run.sh --verify
env -u PROTOC_PATH swift build --product MacGameBridge
env -u PROTOC_PATH swift test
swift format lint --recursive --strict Sources Tests
```

构建通过、应用窗口打开、游戏窗口打开、登录成功、持续运行和性能验收是不同阶段，必须分别报告。
