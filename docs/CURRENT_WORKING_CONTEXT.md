# MacGameBridge 当前工作上下文

更新时间：2026-08-21。用途：后续调试从这里恢复，不再把整段会话和完整日志反复放进模型上下文。

## 当前目标

让国服《原神》7.0.0 原版客户端在 Apple Silicon / macOS 27 上通过 Wine 11.8 + DXMT 0.80 启动。当前属于实验兼容阶段；尚未确认游戏窗口、登录或可玩。

## 已完成基础

- 完整客户端位于 `~/Games/MacGameBridge/Genshin Impact`：2,673 个清单文件，清单安装字节数 124,827,264,431，磁盘约 119 GiB，逐文件校验已完成。
- 已固定并验证 YAAGL Wine 11.0、Dawn Wine 11.4、YAAGL Wine 11.8 和 DXMT 0.80；三版 Wine 的初始共同阻塞是缺少 `WDFLDR.SYS`。
- 已从 Wine 11.8 源码和 Dawn/macports-wine 补丁构建本地 `wdfldr.sys`，驱动要求 KMDF 1.9.7600、396 个函数。
- 游戏文件、网络、hosts 和临时 YAAGL 文件调整均已恢复；实验主要位于 `LocalRuntimes/` 的独立 runtime/prefix 中。

## 当前实验运行时

- runtime：`LocalRuntimes/Active/genshin-cn-wine11.8-dxmt080-kernelcompat`
- prefix：`LocalRuntimes/Prefixes/genshin-cn-7.0.0-wine11.8-wdfldr`
- 本地 Wine 源码：`LocalRuntimes/Build/wine-11.8-wdfldr/source`
- 关键日志：`LocalRuntimes/Logs/genshin-cn-kernelcompat/`
- `LocalRuntimes/` 被 git 忽略；其中二进制和日志不是已提交产品能力。

## 已确认的保护驱动推进

1. WDF loader 补齐后，`HoYoKProtect.sys` 能绑定 WDF，但最初返回 `c0000355`。
2. 已用窄 VEH 把驱动对 `KUSER_SHARED_DATA` 的内核别名访问映射到 Wine 用户别名；确认读取 SystemTime 与 TickCount。
3. 驱动会用 `ZwQuerySystemInformation(SystemModuleInformation)` 定位 `ntoskrnl!PsGetVersion` 所属模块。仅扩充模块列表不能解决失败，此假设已排除。
4. 通过驱动 IAT 包装 `PsGetVersion` 后，实际返回值为 Windows `10.0.19045`；包装同时避开了 Wine `ntoskrnl` 映像身份检查，驱动得以继续初始化。
5. 驱动随后执行 `mov cr3` 读取真实 Windows 页表。Wine 没有对应内核页表，当前实验在内存中让该探测返回不支持，避免陷入特权指令异常路径。
6. Wine 11.8 缺少 `ExEnterCriticalRegionAndAcquireResourceExclusive` 与 `ExReleaseResourceAndLeaveCriticalRegion`。已按 Microsoft 定义和 ReactOS 参考在本地 `ntoskrnl.exe` 中实现，并叠加 Dawn 的 17 个 ntoskrnl 兼容补丁；现有有效导出未减少。
7. 驱动已经创建 `\\Device\\HoYoProtect`、`\\DosDevices\\HoYoProtect`，并安装 create、close、device-control 分发函数。尾段仍返回 `c0000142`，实验暂时保留设备/符号链接并把最终状态改为成功。
8. Wine 原先不能把 Section handle 映射成内核对象。增加内部 Section object type 后，独立 Windows 探针 `CreateFileW(L"\\\\.\\HoYoProtect")` 已从 `ERROR_FILE_NOT_FOUND` 推进到成功，并真实进入驱动 create/close 分发函数。

## 当前真实状态

- 保护驱动设备现在可由用户态成功打开，这是已验证的新里程碑。
- 游戏进程能初始化 MoltenVK 并识别 Apple M5 Pro，但仍会以 `NtRaiseHardError(0x50000018)` 结束；尚未观察到可确认的游戏窗口。
- 当前驱动尾段原生失败仍为 `c0000142`，设备成功依赖实验性保留与最终状态覆盖；这不是最终实现。
- Section 映射仍会出现 `set_object_reference failed: 0xc0000008`，但对象包装已足以让 create 分发继续。下一步要观察游戏自己的首个 create/IOCTL 与返回状态，而不是继续增加无关下载或 manifest 代码。

## 下一步

1. 在不运行额外探针的情况下，记录游戏进程对 `\\.\\HoYoProtect` 的首次 create 和 device-control；只截取对应分发日志。
2. 若游戏未打开设备，检查用户态启动器在发起驱动握手前的判断；若已发 IOCTL，记录控制码、输入/输出长度和驱动返回值，不记录载荷内容。
3. 根据第一个真实失败补最窄的 Wine 内核对象/IRP 语义；避免继续用“保留已清理对象”作为长期方案。
4. 出现稳定窗口后才进入图形正确性、登录和持续运行验证，三者分别报告。
