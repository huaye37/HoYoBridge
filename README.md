# 星桥 HoYoBridge

星桥是一款面向 Apple Silicon Mac 的非官方游戏启动器。你可以用它安装、更新和启动原神、崩坏：星穹铁道、绝区零、崩坏 3 和星布谷地的 Windows PC 客户端。

国服和国际服可分别安装，**仅支持官服**。崩坏 3 国际服仅限欧美客户端。B 服等渠道服暂不支持。

**[下载最新版 ZIP](https://github.com/huaye37/HoYoBridge/releases/latest/download/HoYoBridge-macOS-arm64.zip)** · [SHA-256 校验文件](https://github.com/huaye37/HoYoBridge/releases/latest/download/HoYoBridge-macOS-arm64.zip.sha256) · [更新日志](https://github.com/huaye37/HoYoBridge/releases/latest) · [游戏支持情况](#游戏支持情况) · [问题反馈](#问题反馈)

> **系统要求**　Apple Silicon、macOS 26 或更新版本、Rosetta。适配范围为 macOS 26 和 27，不支持 Intel Mac。当前发行包使用 ad-hoc 签名，尚未经过 Apple 公证。首次使用请先[校验安装包](#安装与使用)。

![星桥首页，顶部列出五款游戏，原神标题旁可切换国服与国际服](docs/images/launcher-home.png)

## 游戏支持情况

截至 **2026 年 12 月 13 日**，星桥已为五款游戏的国服和国际服提供安装、更新、修复与卸载入口。下表列出各客户端实际验证到的阶段，版本号指测试过的游戏版本。**有下载入口不代表已能登录或游玩。**

| 游戏 | 国服官服 | 国际服官服 |
| --- | --- | --- |
| 原神 | **7.2.0 已有正常游玩反馈** | 已获取官方下载信息，尚未实测完整安装和启动 |
| 崩坏：星穹铁道 | **4.7.0 已有正常游玩反馈**，有 PS5 蓝牙手柄使用反馈 | 已获取官方下载信息，尚未实测完整安装和启动 |
| 绝区零 | 3.4.0 已到协议或登录界面。全新安装可能提示下载引擎需要升级 | 3.3.0 移至本机磁盘后有正常启动反馈，后续复测提示更新。新版待验证 |
| 崩坏 3 | 9.2.0 已完整下载、校验并到达协议界面。另已测试暂停、重启续传与卸载 | 欧美服 9.1.0 已完成基础安装和校验，进入游戏内资源选择，还未到登录页 |
| 星布谷地 | **1.0.0 已有 M1 玩家登录并游玩的反馈**，使用新建的 Wine 环境。原环境曾出现验证白窗，另有启动后无窗口的记录。[查看排查方法](#星布谷地国服) | 1.0.0 已完整安装，单窗口到达登录页。未开放双开 |

原神和星穹铁道国服的游玩反馈来自 2026 年 11 月 15 日。近期启动测试使用 Apple M5 Pro、macOS 27.3、CrossOver Wine 11.0-1 和 DXMT 0.80。其他芯片、系统和游戏版本的结果可能不同。目前没有针对全部客户端的持续游玩或性能结论。

[逐区服测试记录](docs/DUAL_CLIENT_CHECK_2026-12-04.md) · [0.1.23 安装与双开验证](docs/releases/v0.1.23.md) · [0.1.24 星布谷地验证](docs/releases/v0.1.24.md)

## 安装与使用

### 首次打开星桥

1. 从 [GitHub Releases](https://github.com/huaye37/HoYoBridge/releases/latest) 的 **Assets** 下载 `HoYoBridge-macOS-arm64.zip` 和同版本的 `.zip.sha256` 文件。`Source code` 是开发用的源码。
2. 在两个文件所在目录打开终端，运行下面的命令。确认输出包含 `HoYoBridge-macOS-arm64.zip: OK`。

   ```bash
   shasum -a 256 -c HoYoBridge-macOS-arm64.zip.sha256
   ```

3. 解压 ZIP，把 `HoYoBridge.app` 拖入「应用程序」并打开。若系统仅提示无法验证开发者，确认来源可信且校验通过后，可在「系统设置 → 隐私与安全性」中仅对星桥选择「仍要打开」。若摘要不符或系统提示已损坏、含恶意软件，请停止打开并重新获取安装包。无需关闭系统安全功能。[Apple 的说明](https://support.apple.com/zh-cn/102445)
4. 星桥会检查 [Rosetta](https://support.apple.com/zh-cn/102527)。按提示准备好后，即可选择游戏。无需安装 Xcode、Python、Docker 或 Steam 客户端，也无需 Steam 账号。

### 新装游戏或找回已有安装

先在顶部选择游戏，再点击游戏标题旁的**区服菜单**。星桥会记住每款游戏上次选择的区服。切换后如果显示「尚未安装」，请先确认区服和安装磁盘。

- **首次安装**　点「一键安装」，选「使用推荐位置」或「更改位置…」。下载和校验完成后，点「开始游戏」。首次启动会按需准备兼容组件，请为游戏、组件、下载缓存及更新临时文件预留空间。
- **已有完整客户端**　点「… → 重新定位游戏目录」，选择包含游戏主程序和官方配置的文件夹。若能启动却无法更新，可用「… → 关联当前目录到更新服务…」。确认关联前核对区服和目录，无需先重下整包。
- **游戏更新和修复**　用「… → 检查更新」查看版本，再选「更新游戏」。文件缺失或损坏时选「校验并修复…」。维护当前客户端期间无法启动它，其他已安装的客户端仍可启动。

**每款游戏、每个区服都有自己的 Wine 环境。** 五款游戏的国服和国际服共十套独立配置，首次启动时按需创建，之后保留配置、缓存和登录状态。下载服务按国服、国际服分别运行，与游戏的 Wine 环境分开。

国服和国际服分别保存游戏目录和任务进度。两个客户端不能共用同一目录，也不能把一个装进另一个的子目录。默认安装在 `~/Games/HoYoBridge/`，已有安装不会自动搬迁。

| 游戏 | 国服目录 | 国际服目录 |
| --- | --- | --- |
| 原神 | `Genshin Impact` | `Genshin Impact Global` |
| 崩坏：星穹铁道 | `StarRail` | `StarRail Global` |
| 绝区零 | `ZenlessZoneZero` | `ZenlessZoneZero Global` |
| 崩坏 3 | `HonkaiImpact3` | `HonkaiImpact3 Global` |
| 星布谷地 | `PetitPlanet` | `PetitPlanet Global` |

### 更新启动器

在「设置 → 应用更新 → 检查更新…」中阅读中文日志并确认安装，也可以开启自动检查。更新星桥会保留游戏和账号环境。游戏运行时可以检查和下载新版，安装前请退出游戏并暂停下载。若仍有未结束的任务，请查看对应游戏页面的提示。

## 管理游戏与存储

建议优先使用本机磁盘。使用外置 SSD 时，请保持连接并确认接口、线材和读写稳定。**不推荐从 NAS 运行绝区零**，已有网络盘运行不畅、迁至本机后能正常启动的[实测反馈](docs/ZZZ_STARTUP_DIAGNOSIS_2026-11-17.md)。网络盘上的完整迁移、断连恢复和游玩体验仍需分别验证。

| 你想做什么 | 在游戏页打开「…」 | 文件会怎样处理 |
| --- | --- | --- |
| 换盘或移动游戏 | 迁移游戏位置… | 复制并逐文件校验后切换目录。目标需容纳完整游戏并额外预留 1 GiB，原副本保留 |
| 暂时结束任务 | 结束任务，保留文件 | 保留文件和续传记录，之后回到对应区服重新连接任务 |
| 清理下错的客户端 | 取消下载并清理文件… | 仅适用于未完成的首次下载。官方服务删除的文件无法恢复，剩余文件会尽可能移入废纸篓 |
| 查看最新占用 | 重新统计占用大小 | 首页显示最近一次统计值，下载中可手动刷新 |
| 移除已安装游戏 | 卸载游戏… | 确认后永久删除目标目录中的游戏内容。先备份其中的个人文件，其他客户端与兼容环境保留 |

迁移前请退出游戏并结束维护任务。若复制完成后更新服务关联失败，点「完成迁移关联」重试。确认新位置能正常启动和更新后，再自行清理原副本。

### 打开第二客户端

**原神、绝区零、崩坏 3 和星布谷地的国服官服**提供「… → 打开第二客户端…」。星穹铁道及所有国际服暂未开放。星桥可同时管理一个主窗口和一个第二窗口，两个窗口独立登录，关闭第二窗口不影响主窗口。

首次打开会在本机创建与游戏版本对应的独立副本，不复制账号环境。同一 APFS 卷优先使用写时复制，跨盘或从 NAS 复制请在本机预留一整套游戏的空间。游戏更新后可能需要新副本，旧版本不会自动删除。副本位于 `~/Library/Application Support/MacGameBridge/` 下的 `SecondClient-*` 目录。

[双窗口测试](docs/DUAL_CLIENT_CHECK_2026-12-04.md)只确认了特定版本的窗口和退出行为，未验证同一账号同时在线或两个账号长期游玩。星布谷地国服调整启动方式后，尚未在 0.1.24 复测双开。

## 窗口、分辨率与运行环境

- **设置 → 游戏**　选择显示器、窗口或全屏模式、启动分辨率，也可以输入自定义尺寸。这些设置对所有游戏生效，下次启动时应用。若所选显示器断开，星桥会临时改用其他横屏。HiDPI 渲染像素与桌面窗口尺寸可能不同。可拖动窗口边缘缩放，或用左上角绿钮切换全屏。画质、文字和语音等选项在游戏内设置。
- **设置 → 运行环境**　星桥按需下载并校验固定版本的 Wine、DXMT 和 Steam 兼容组件。下载服务与游戏运行环境分开管理，首次准备会占用本机空间。星穹铁道国服首次安装或升级[专用启动辅助程序](docs/STARTUP_HELPER.md)时会请求管理员授权。
- **设置 → 实验功能**　「120 FPS 目标」和「显示 Metal HUD 面板」默认关闭。前者提高渲染上限，实际帧率仍受游戏和硬件限制。后者用于查看图形指标。

## 已知限制与排查

### 星布谷地国服

**能进入登录页，但点「发送」后验证窗口一片空白？** 从 [0.1.25](docs/releases/v0.1.25.md) 起，退出游戏后可在星布谷地国服主页点「… → 用备用环境启动…」，不需要先遇到退出码 5。

1. 先选「仅本次启动」。首次使用会创建备用 Wine 环境。若已用过 0.1.24 的「用独立环境重试」，会沿用那套环境。游戏文件无需重新下载，可能需要重新登录。
2. 若备用环境适合日常使用，退出游戏后再从同一入口选「设为默认并启动」。之后点「开始游戏」就会用备用环境。
3. 要恢复原来的默认设置，退出游戏后选「… → 用原环境启动… → 设为默认并启动」。两套配置都会保留，切换不影响国际服或第二客户端。

备用环境与原环境使用同一套游戏文件，单独保存 Wine 配置与登录状态。它不会在每次启动时重建，也不会另开一个游戏窗口。

[M1 玩家复测](https://github.com/huaye37/HoYoBridge/discussions/1#discussioncomment-20354750)使用星桥 0.1.24、macOS 26.6.2 和外接 APFS SSD。升级后两组均未再遇到登录前退出码 5。原环境的手机号验证窗口仍显示空白，手动新建环境后验证、登录及游玩成功。该反馈未测试新版菜单，白窗的具体原因仍未确定。

另一次 [0.1.24 本机测试](docs/releases/v0.1.24.md)使用 M5 Pro 和 macOS 27.3，8 次启动中 6 次进入登录场景，2 次在 70 秒内没有出现窗口，未操作账号登录。

- **旧版提示本地文件复核未通过**　若任务阻止星桥更新，先选「… → 结束任务，保留文件」，升级后回到原区服重新连接任务。不要删除目录或清空任务记录。已显示「已安装」的玩家可以直接启动。
- **提示暂时无法取得官方清单**　检查网络后重新连接任务。国服 1.0.0 的安装目录可能没有 `pkg_version`。星桥优先从官方引擎缓存读取本体与中文语音清单，必要时从官方 CDN 下载约 1.15 MB 清单，核对 SHA-256 后逐个检查 2,258 个文件的大小和 MD5。
- **主窗口退出，提示退出码 5**　可点「用备用环境重试」或「用原环境重试」切换到另一套配置。快捷重试不会改变默认环境。
- **长时间没有窗口**　若星桥显示「游戏运行中」，先点「退出游戏」，等按钮恢复为「开始游戏」再试。反馈时请区分无窗口和出现窗口后闪退。

### 其他常见问题

- **绝区零提示下载服务需要升级**　星桥默认使用的 1.18 引擎可能要求升级。国服 3.4.0 在独立测试中使用官网 1.20 引擎完成安装。已有完整官服客户端时，可先重新定位游戏目录。[查看验证记录](docs/releases/v0.1.23.md)
- **进入游戏后看不到鼠标**　先检查游戏菜单里是否也没有指针。可用 ⌘Tab 切到其他应用再切回，或暂时关闭「设置 → 游戏 → 启动后隐藏启动器」。启动日志中的 `MGB_INPUT` 记录窗口焦点与系统指针状态，不含按键或鼠标位置。
- **原神国服提示运行组件异常**　若仅旧版 DXMT 文件不匹配，星桥可使用校验通过的同版本独立组件，保留原玩家配置。其他文件、权限或目录异常仍会阻止启动。请先导出诊断信息，避免直接删除游戏或账号环境。

<details>
<summary>原神国服确需重建基础运行环境时</summary>

优先从已知正常的备份恢复。没有备份时，先退出游戏和星桥，将以下实际存在的目录一起移到备份位置，再重新打开星桥准备运行环境。请保留备份，不要移动游戏文件或其他客户端的目录。

- `~/Library/Application Support/MacGameBridge/Runtimes/genshin-cn-crossover11-steam`
- `~/Library/Application Support/MacGameBridge/Prefixes/genshin-cn-crossover11-steam`

</details>

游戏更新可能改变安装格式或启动条件。目前没有覆盖所有客户端的统一预下载流程，也没有在所有机型上验证全新安装、版本更新和断连恢复。

## 问题反馈

[提交问题报告](https://github.com/huaye37/HoYoBridge/issues/new?template=bug_report.yml) · [参与使用与兼容讨论](https://github.com/huaye37/HoYoBridge/discussions)

请写明**游戏和区服、游戏及星桥版本、Mac 芯片和内存、macOS 版本、磁盘类型**，并附上复现步骤、预期结果和实际表现。遇到闪退时，请补充退出码、启动到退出的耗时、最后看到的画面，以及独立重试的结果。

在「设置 → 本地诊断 → 导出诊断信息…」保存 JSON。它包含星桥和系统版本、各客户端目录状态、固定组件检查结果及最近可识别的后台事件名称。报告不会自动上传，也不含实际路径、账号、令牌或日志原文。

需要更多细节时，在游戏页的「…」中选择「查看后台诊断」或「查看启动日志」。**原始日志和截图可能包含个人信息**，请只提供检查并脱敏后的相关片段，勿上传完整转储、账号目录、密码、验证码或令牌。

## 开发与构建

星桥使用 SwiftUI 和 AppKit 构建 macOS 界面，以 Swift Package Manager 管理依赖。安装包名为 `HoYoBridge.app`，为兼容旧安装，Swift 包、可执行文件及数据目录仍使用 `MacGameBridge`。

使用包含 Swift 6.2 或更高版本工具链的 Xcode。可直接打开 [Package.swift](Package.swift)，选择 `MacGameBridge` 方案，无需创建 `.xcodeproj`。本机已通过 SwiftPM 构建和离线测试。Xcode 27.2 能识别该方案，但干净源码的 `xcodebuild` 构建曾停在插件验证步骤。遇到同样提示时，请核对 `SwiftProtobufPlugin` 的来源和[固定依赖版本](Package.resolved)。

```bash
git clone https://github.com/huaye37/HoYoBridge.git
cd HoYoBridge
bash script/check_offline.sh
```

[离线检查脚本](script/check_offline.sh)会清除外部 `PROTOC_PATH` 和实机操作开关，依次构建、校验开发目录、运行测试。首次获取 SwiftPM 依赖可能需要联网。单独构建或测试时使用 `env -u PROTOC_PATH swift build` 和 `env -u PROTOC_PATH swift test`。请保留固定的代码生成插件。[CI 参考配置](.github/ci-reference.yml) 尚未启用。

<details>
<summary>本地打包与验证</summary>

仅克隆源码可以构建 Swift 包和运行离线测试。完整打包还需要未入库的 `LocalRuntimes` 工具和固定资产，具体见[原生窗口组件构建脚本](script/build_native_window_adapter.sh)和[打包脚本](script/build_and_run.sh)。

```bash
# 仅在准备好本地资产后运行，生成轻量测试包
MGB_THIN_DISTRIBUTION=1 MGB_BUILD_CONFIGURATION=release bash script/build_and_run.sh --package
bash script/verify_release.sh --local
```

默认产物在 `dist/`。仅打包模式不会退出正在运行的启动器，也不会上传。运行 `bash script/build_and_run.sh` 则会先关闭现有星桥进程，再构建并打开开发版。

正式发行时另行指定版本号 `MGB_APP_VERSION`。每版的 [中文日志](docs/releases)用于 GitHub Release 和启动器更新弹窗。签名更新目录的生成和发布步骤见[自更新说明](docs/LAUNCHER_SELF_UPDATE.md)。`bash script/verify_release.sh --public` 会额外检查 Gatekeeper 与公证票据，当前未公证的包无法通过这一步。

</details>

## 文档与贡献

提交前请阅读[贡献指南](CONTRIBUTING.md)和[项目规则](AGENTS.md)，说明涉及的游戏、区服、复现方法和验证范围。请勿提交本机游戏文件、账号配置、日志或密钥。

- [BridgeStatus](Sources/BridgeStatus) 包含五款游戏的界面、区服管理、安装维护、兼容启动和应用更新。
- [BridgeCore](Sources/BridgeCore) 提供清单解析、校验、存储及命令执行等基础能力。
- [自动化测试](Tests) · [架构说明](docs/ARCHITECTURE.md) · [下载边界](docs/NETWORK_DOWNLOADS.md) · [安全解压](docs/SAFE_EXTRACTION.md) · [运行时存储](docs/RUNTIME_STORE.md)

## 借鉴项目与第三方组件

星桥自有代码采用 [MIT 许可证](LICENSE)。下表列出直接依赖、复用的代码和兼容性参考。各组件的许可原文、来源和待核对的分发义务见[第三方声明](THIRD_PARTY_NOTICES.md)和[许可目录](LICENSES)。

| 项目或来源 | 本项目中的用途 | 许可与说明 |
| --- | --- | --- |
| [YAAGL](https://github.com/yaagl/yet-another-anime-game-launcher) | 兼容启动参考、清单 schema、固定 sidecar 中的兼容资产 | 固定提交 `ca78abc29c2fc236261d088c6907d28cab6e9476`。YAAGL 自有代码为 MIT，sidecar 各组件须独立核对。游戏下载由后台官方引擎执行 |
| [anime-game-wine](https://github.com/yaagl/anime-game-wine)、[Wine](https://gitlab.winehq.org/wine/wine) / CodeWeavers | Wine 兼容环境来源与基础 | 固定 Wine CrossOver 11.0-1。不能将 Wine 源码许可等同于整个预编译包或商业 CrossOver 产品的授权 |
| [DXMT](https://github.com/3Shain/dxmt) | 图形转换，固定 0.80 | 完整预编译组件及其依赖的分发清单仍待核对 |
| [Jadeite](https://github.com/mkrsym1/jadeite) | 特定游戏启动兼容配置 | 4.1.0，MIT。不保证后续游戏版本兼容 |
| [genshin-fps-unlock](https://github.com/34736384/genshin-fps-unlock) | 原神帧率目标定位思路及衍生实现 | 参考 `netcore` 分支，MIT。不捆绑上游启动程序 |
| [Sparkle](https://github.com/sparkle-project/Sparkle) | 启动器自更新 | 2.9.6，MIT |
| [SwiftProtobuf](https://github.com/apple/swift-protobuf) | Protocol Buffers 编解码和固定代码生成 | 1.38.1，Apache-2.0 及其运行时例外。构建依赖另有许可 |
| [Zstandard](https://github.com/facebook/zstd) | 底层解压能力 | 1.5.7，采用仓库 BSD 许可文本 |
| [7-Zip](https://www.7-zip.org/) | 官方安装器解包 | 7zz 21.07，LGPL / unRAR 限制 / BSD，保留完整原文 |
| [Snap.Hutao 相关讨论](https://github.com/DGP-Studio/Snap.Hutao/issues/2446) / Lightczx | YAAGL 差分清单文件中记录的更早来源 | 间接来源，不是本项目对 Snap.Hutao 整体代码的直接依赖。原始归属注释保留，具体贡献授权仍需核对 |

## 非官方声明、版权与许可

- 星桥是独立项目，与米哈游、HoYoverse、Apple、CodeWeavers 及上述开源项目无官方隶属、合作或背书关系。游戏名称和商标仅用于说明对应客户端及来源。
- 游戏由后台官方引擎下载，发行包不含游戏整包。所用接口可能变化。项目按现状提供，请遵守相应游戏服务条款。使用兼容环境可能遇到启动失败或账号限制，项目不保证后续版本兼容。
- 游戏、角色、图标所参考的形象、商标、美术、音频与第三方二进制不在本项目 MIT 授权范围内。动态封面来自官方展示接口，仓库还保留部分回退图片。详见[背景记录](docs/LAUNCHER_ARTWORK.md)和[图标记录](docs/APP_ICON.md)。部分素材和预编译组件的再分发许可尚待确认，重新分发前请确认授权、替换或移除相关内容。
- 项目不提供账号或付费内容，不修改服务器数据、篡改联机结果或提升角色能力。若发现归属或授权记录有误，请通过 [Issues](https://github.com/huaye37/HoYoBridge/issues) 提供具体文件、权利依据和处理诉求。
