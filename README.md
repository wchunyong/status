# Status

常驻 macOS 菜单栏的本地系统监控工具。Swift 6、AppKit 和 SwiftUI，支持 macOS 14+，无第三方依赖。默认脚本打包版本为 **0.1.2**，用于本地运行。

## 功能

- 双行菜单栏显示上行、下行、内存和 CPU。支持显隐、排序、紧凑模式及 1 / 2 / 5 秒刷新。保留至少一项，内容不变时跳过重绘。高速网络在菜单栏自动进位，详情保留所选单位。
- 内存支持仅已用、已用 / 总量（`12/16G`）、百分比三种格式，容量单位可选自动、GB 或 MB。
- 点击菜单栏打开详情浮窗。可查看网络速率、内存明细和 CPU 总占用，在 CPU 设置中打开逐核显示。超过 16 个逻辑核时可滚动。
- 浮窗中的「常亮」使用进程内 IOKit 电源断言 阻止显示器空闲休眠，重启应用时恢复偏好。
- 普通版设置分通用、网络、内存、CPU、显示五页。右键菜单栏直达设置，关闭后恢复菜单栏模式。自启动状态以系统登录项为准，待批准时提供系统设置入口。

默认按接口分别计算网络增量，统计已启用、非环回的 `en` 加数字接口。VPN 隧道、网桥等不另计，只有非匹配链路时显示零。读取失败或唤醒后，首个有效样本只建立基线。

## 本机风扇版

单风扇 Mac mini M4（Mac16,10）可单独构建 [Status 0.1.7](Experiments/FanProbe/README.md)。普通包不带风扇服务。本机版在菜单栏显示 CPU 均温和风扇实测转速，可在「设置 → 显示」中调整位置或隐藏。打开「设置 → 风扇」，先打开「风扇控制」，再选择「温度调速」或「固定转速」。首次启用需批准后台服务。使用前请退出其他风扇软件，避免同时控制。

温度调速沿用内置的 49 °C 柔和曲线，无需设温。固定转速拖动时预览，松手后生效。两种调速方式均可持续运行，支持 1350–2500 RPM，热保护优先于目标转速。设置窗口由独立的 StatusSettings 进程按需打开，关窗即退出。主应用持续调速，退出和休眠时交还系统。关掉「风扇控制」即恢复系统自动，菜单栏仍可查看读数。

## 开发与验证

使用 Xcode 26.5 / Swift 6.3.2 验证。安装本地检查工具后，在仓库根目录执行以下命令。

```bash
brew install swiftlint swiftformat
swift build
swift test
./scripts/gate.sh                 # SwiftLint、SwiftFormat、swift build、swift test
xcodebuild -scheme Status -destination 'platform=macOS' test
swift run Status                  # 菜单栏进程，不显示 Dock 图标
```

`./scripts/package.sh` 只替换 `build/Status.app`，保留其他构建产物。脚本优先使用唯一可用的 Apple Development 身份，也可用 `STATUS_SIGN_IDENTITY` 指定。没有唯一身份时回退到 ad-hoc。更新时沿用同一开发签名，以免系统拒绝旧登录项。正式分发仍需 Developer ID 签名、公证及 DMG。

## 登录时自动启动

将应用安装在 `/Applications` 或 `~/Applications`，从已安装的副本打开「通用」设置。开发目录的副本不能改登录项。系统要求批准时，使用页面里的系统设置入口。如果更新后仍无法注册，先在「登录时打开」中移除失效的 Status 条目，再回到已安装的应用开启开关。请保留其他登录项。

```bash
/Applications/Status.app/Contents/MacOS/Status --login-item-status  # 只读检查
/Applications/Status.app/Contents/MacOS/Status --enable-login-item  # 明确需要开启时执行
```

命令输出系统状态码和应用路径。1 表示已启用，0 表示未注册，2 表示待批准，3 表示未找到。只有已启用时退出码为 0。

## 代码与进度

- `Sources/StatusCore` 包含 Mach / sysctl 采集、采样调度、格式化、偏好存储和常亮控制。
- `Sources/Status` 包含 AppKit 生命周期、双行状态栏、NSPanel 详情浮窗、设置页和登录项交互。
- `Tests/StatusCoreTests` 覆盖算法、真实采集和常亮断言的申请与释放。`Tests/StatusTests` 覆盖设置联动、离屏布局和模拟登录项。Xcode 测试结果包含界面截图。

主要功能已实现，浮窗使用普通材质。液态玻璃、24 小时稳定性、真机切换与可访问性回归、英文回退和正式分发仍待完成。详见 [任务与验证记录](docs/ROADMAP.md)、[产品规格](docs/PRD.md) 和 [开发约束](CLAUDE.md)。
