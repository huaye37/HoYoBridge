# MacGameBridge 当前工作上下文

更新时间：2026-08-22。后续工作从本页恢复，不再携带完整历史日志。

## 当前结论

- 用户已实际确认：国服《原神》7.0.0 原版客户端可以打开。
- 当前成功主路径是 `CrossOver 11.0-1 + DXMT 0.80 + Steam 兼容入口`，不是此前直接加载保护驱动的 Wine/WDF 实验路径。
- 用户已进入游戏并反馈“内存占用高、画质不高但掉帧”；持续运行、画面正确性和性能仍要分别验收。
- 当前游戏已按用户要求关闭，Wine server 也已等待退出。

## 已验证运行资产

- 游戏：`~/Games/MacGameBridge/Genshin Impact/YuanShen.exe`
- runtime：`LocalRuntimes/Active/genshin-cn-crossover11-steam`
- prefix：`LocalRuntimes/Prefixes/genshin-cn-7.0.0-crossover11-steam`
- 图形后端：DXMT 0.80
- 启动入口：prefix 内的 Steam compatibility stub
- `LocalRuntimes/` 被 git 忽略；二进制、prefix 和诊断日志不会提交。

## 原生启动器现状

- SwiftPM 产品和 `.app` 均已改名为 `MacGameBridge`。
- 原生游戏库默认包含《原神》国服，也可通过文件面板添加其他 Windows `.exe`。新增游戏使用 `generic-crossover11-dxmt-r1` 实验 profile，首次启动自动建立独立 Prefix；需要专用启动器、DRM 或游戏特定补丁时仍会明确报失败。
- 原神详情页已有一键启动、停止、打开游戏目录、查看诊断日志、运行状态与自动化准备检查。
- 启动器直接使用 `Foundation.Process` 调用固定 Wine/Steam 路径，不再要求用户复制终端命令。
- 每次启动前自动停止 prefix、应用设置、再启动游戏；退出或“停止游戏”通过该 prefix 的 `wineserver` 收口。
- 当前界面实测可见，默认显示“可以启动”，游戏文件、runtime、Steam 入口和语言/窗口配置四项均就绪。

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
- 原神页现会自动解析最近一次 launcher/game log，显示运行时长、峰值/平均内存、CPU 与图形兼容事件，不需要用户手工抓日志。

“安装与更新”页已从只读空间预览升级为原生任务入口：能识别已安装和未完成任务，选择安装卷后启动/继续固定国服下载，显示进度、速度、预计时间，并支持取消和查看日志。

更新中心会在已安装状态下用独立临时目录只查询一次国服 main 目标版本，不触碰实际 `config.ini`/marker，也不下载 manifest 或游戏内容。发现新版本后，现有下载器会按目标清单逐文件 MD5 复用正确文件，只补齐变化内容；当前版本也可手动执行同一路径校验修复。2026-08-22 实测目标仍为 7.0.0，两个本地状态文件前后 SHA 不变。

更新或校验已安装游戏前，`GameInstallationService` 现在必须先用 `/bin/cp -cR` 在游戏目录同一 APFS 卷创建 clone-on-write 安全备份；备份失败时下载器不会启动。界面可手动创建回滚点，也可用 `renamex_np(RENAME_SWAP)` 将当前目录和备份原子交换，刚替换下来的版本继续作为反向回滚点。小型真实 APFS 目录已经验证克隆隔离、连续双向回滚和回滚点替换；尚未对正在更新的 136 GiB 实际游戏目录执行备份或回滚。

主游戏页现在把安装、续传、运行环境准备和启动收口到同一个主按钮。开始安装时会并行准备 CrossOver/DXMT/Steam Prefix；游戏已经存在但用户运行环境缺失时，会在环境发布后自动继续启动。自定义安装目标会写入用户偏好，后续 `GameRuntimePaths` 和启动器使用同一路径。

当前开发 `.app` 已把可迁移 Python 3.11、`script/download_genshin_cn_full.py`、pinned YAAGL `ca78abc`、Protobuf/Zstandard/PycURL/psutil 与 hpatchz 打入 Resources。安装任务优先使用 bundle toolchain，日志写入用户 `Library/Logs/MacGameBridge`，离开源码目录也不要求用户安装 Python；项目内环境只作开发回退。构建已验证解释器 SHA、模块版本/import 和固定 YAAGL 文件哈希。正式发行仍需完成第三方二进制许可审计、签名和全新 Mac 真实下载验收。

开发 `.app` 现已内置六个固定运行时资产：CrossOver 11.0-1、DXMT 0.80 以及 32/64 位 Steam/lsteamclient。安装中心可校验大小和 SHA-256，在 staging 中解包并覆盖 DXMT，调用 `wineboot` 创建独立 Prefix，再发布到 `~/Library/Application Support/MacGameBridge`。启动路径优先使用这一用户安装，项目内 `LocalRuntimes` 只作为开发兼容回退。

GPTK 4 试验路径也已接通：应用已经真实导入 Apple 官方 `Game Porting Toolkit 4.0 beta 2` DMG，只读挂载内层 Evaluation image，拷贝 `redist/lib`，去隔离属性后复验 D3DMetal 签名并记录关键 SHA-256。启动 GPTK 时会克隆当前 CrossOver runtime 和 Prefix，仅在独立副本中覆盖 D3DMetal 模块；原 DXMT 运行时仍是默认且不受修改。

2026-08-22 已定位此前 GPTK 早崩的具体调用：Wine `+seh,+unwind` 栈和静态调用点共同指向 `ID3D11Device` vtable 偏移 `0xf0`，即 slot 30 的 `CheckMultisampleQualityLevels`。调整 Metal 版本、feature level、Unity threading、GPU ID 和 VRAM 报告均不能改变崩溃，已排除显卡身份与 38 GB VRAM 报告是根因。

应用现内置一个由本项目维护的 64 位 Windows `version.dll` 兼容 shim。它在游戏主模块中拦截 `D3D11CreateDevice`，保留 GPTK 返回的其余 42 个 device 方法，只把 slot 30 替换为保守的 MSAA 能力查询：sample count 1 返回可用，其余返回 0。原 `version.dll` 的 16 个 API 全部转发到准备阶段自动改名的 Wine builtin `versi0n.dll`，不要求用户安装 Zig、编辑注册表或复制 DLL。

隔离运行时 marker 已升级到 `schema=2 / genshin-cn-gptk4-v2`，记录 shim SHA-256。应用会自动安装 `version.dll`/`versi0n.dll`，缓存命中时重新校验 shim 和转发模块；文件缺失或被修改会重建独立 GPTK runtime/prefix。此前手工试验留下的 `d3x11`、AppInit 和备份 DLL 已通过这次重建清除。

最终打包 shim 和应用自动生成的纯净环境分别连续运行 60 秒，均没有再次出现 `0xc0000005`、VERSION API 缺失或进程退出。Unity 日志到达 `Home LoadScene`、`LoginMainPageContext`、`CNRELWin7.0.0`、资源校验、shader warm-up 和 `AfterOnBundleLoadFinish`；这证明 GPTK 4 已达到原神国服登录页启动 smoke gate，但还不是持续游戏或性能验收。启动器的 GPTK 早崩自动回退仍保留，DXMT 仍为已验证默认后端。

真实一键回退已在 2026-08-22 验证：GPTK launcher 写入 `MGB_FALLBACK reason=gptk_early_d3d11_crash target=dxmt`，约 16 秒后 DXMT launcher 自动启动；DXMT 游戏日志继续到 `LoginMainPageContext`、shader warm-up 和音频加载，证明不是只生成了一个 Wine 进程。

2026-08-22 又完成一轮 GPTK 4.0b2 / DXMT 0.80 同配置自动启动稳态对比。两边的游戏设置块 SHA 完全一致，均为窗口 `1600 × 900`；启动约 75 秒后各采约 30 秒 Metal HUD 帧数据和每秒进程资源。DXMT 平均 59.97 FPS、1% Low 60.0 FPS、CPU 195.6%；GPTK 平均 60.37 FPS，但 1% Low 仅 40.0 FPS、CPU 252.8%。GPTK 的帧时间在 8.33/16.67/25 ms 之间摆动，DXMT 1,768 帧中有 1,767 帧保持 16.67 ms。GPTK 的整套 Wine RSS 只少约 14 MB，GPU 时间反而更高。静态稳态结果支持继续以 DXMT 为默认，GPTK 保持实验选项；这还不是实际跑图和画面正确性验收。详见 `docs/PERFORMANCE_GPTK4_VS_DXMT_2026-08-22.md`。

## 下一步

1. 由用户在 GPTK 4 后端完成登录和进入固定测试场景；按首轮报告的同一口径与 DXMT 各跑至少 60 秒，比较帧时间、平均帧率、1% Low、内存、画面正确性和 shader 卡顿，特别检查禁用 MSAA 暴露后的画面边缘质量。
2. 通用游戏 profile r1 已能自动准备独立 Prefix 并直接启动 `.exe`；下一步是按游戏积累专用参数和可修订 profile。
3. 用下一次真实游戏更新验收 APFS 回滚点的创建耗时、增量空间和一键回滚，但不要在当前下载过程中强行切换目录。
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
