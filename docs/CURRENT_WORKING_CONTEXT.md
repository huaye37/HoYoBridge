# MacGameBridge 当前工作上下文

更新时间：2026-08-21。用途：后续调试从这里恢复，不再把整段会话和完整日志反复放进模型上下文。

## 当前目标

让国服《原神》7.0.0 原版客户端在 Apple Silicon / macOS 27 上通过 Wine 11.8 + DXMT 0.80 启动。当前属于实验兼容阶段；尚未确认游戏窗口、登录或可玩。

当前修改的是 Wine 对 Windows 内核驱动/WDF/IRP/IOCTL 的兼容层，不是逐版本修改游戏资源。普通客户端资源更新不应重做这些实现；若保护驱动协议或结构变化，最多新增由版本/哈希自动选择的窄兼容配置，不能把人工逐版本改文件作为产品方案。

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
7. 驱动已经创建 `\\Device\\HoYoProtect`、`\\DosDevices\\HoYoProtect`，并安装 create、close、device-control 分发函数。尾段原生仍返回 `c0000142`；当前实验保留设备/符号链接，并绕过初始化末尾的状态清理析构。
8. Wine 原先不能把 Section handle 映射成内核对象。增加内部 Section object type 后，独立 Windows 探针 `CreateFileW(L"\\\\.\\HoYoProtect")` 已从 `ERROR_FILE_NOT_FOUND` 推进到成功，并真实进入驱动 create/close 分发函数。
9. 游戏已经真实发送一次 `0x81004000` 和四次 `0x0022c400` IOCTL。驱动在完成路径返回 `STATUS_NOT_FOUND (c0000225)`；现有实验钩子虽然把状态改成成功，但五次调用的输出缓冲区都与输入逐字节相同，证明这是“假成功”，没有执行有效的处理器。
10. 初始化阶段保存下来的 53 个 RVA/hash 条目已用一次性入口断点完整观察；从初始化、五次 IOCTL 到最终退出没有一个入口被调用。该表更像待清理的临时描述符，不能再当作已经注册成功的运行时回调表。
11. 用户态保护 VM 随后故意把返回后的栈指针当作错误 security-cookie 值传入检查，最终触发 `NtRaiseHardError(0x50000018)` / `c0000409`。直接跳过 cookie 检查只会继续落入 VM 的 `int3`/访问异常，因此 cookie 不是根因，错误的 IOCTL 回复才是上游问题。

## 当前真实状态

- 保护驱动设备现在可由用户态成功打开，这是已验证的新里程碑。
- 游戏进程能初始化 MoltenVK 并识别 Apple M5 Pro，但仍会以 `NtRaiseHardError(0x50000018)` 结束；尚未观察到可确认的游戏窗口。
- 当前驱动尾段原生失败仍为 `c0000142`，设备成功依赖实验性保留与初始化清理绕过；这不是最终实现。
- 当前主阻塞已从“设备不存在”收窄为“真实 device-control 分发没有找到/调用处理器”：`c0000225` 是真实失败，五个返回缓冲区完全未改。不能再以修改完成状态掩盖它。
- 53 条初始化状态记录在后续没有任何执行命中；下一步应追踪 device-control 内部从请求码/缓冲区到处理器表的真实查找与注册关系，而不是继续修改客户端崩溃点。

## 下一步

1. 撤掉一次性的 53 入口断点和 caller-byte dump，恢复不受诊断断点影响的实验运行时。
2. 从 device-control 分发入口开始追踪 `c0000225` 第一次出现的位置，记录实际查找键、表地址和失败分支；禁止再把失败状态伪装成成功。
3. 根据查找失败补最窄且可复用的 Wine/WDF 注册或对象语义，并验证至少一个 IOCTL 的输出缓冲区发生由驱动产生的、可重复的有效变化。
4. 只有真实握手回复成立后才重新看 cookie/hard-error；出现稳定窗口后再分别验证图形正确性、登录、持续运行与性能。
