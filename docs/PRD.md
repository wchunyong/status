# PRD：Status —— 状态栏系统监控 App

> 目标版本：v1.0，当前本地构建 0.1.2
> 更新：2026-12-30
> 状态：核心功能可运行，性能与发布验收待完成
> 平台：macOS 原生（Swift 6 / SwiftUI / AppKit）

---

## 1. 项目概述

### 1.1 一句话定义
**Status** 是一款常驻 macOS 菜单栏的轻量系统监控工具，实时显示**网络上下行速率、内存占用、CPU 占用**；点击图标弹出详情浮窗，可切换屏幕常亮并进入设置。

### 1.2 背景与动机
现有同类工具普遍存在：基于 Electron 导致内存高（150–300 MB）、功能臃肿、长期运行不稳定。Status 用**原生技术栈**实现：

- **极致轻量**：常驻内存 < 40 MB，空闲 CPU < 1%，采样时 < 2%。
- **长期稳定**：7×24 小时常开，不泄漏、不卡顿、不崩溃；睡眠/唤醒、网络切换后无异常。
- **拥抱新系统**：在 macOS 26（Tahoe）+ 上计划启用 **Liquid Glass（液态玻璃，R-019 待定）**，在 macOS 14（Sonoma）+ 上优雅回退。

### 1.3 核心目标（验收线）
| 维度 | 目标 |
|------|------|
| 资源占用 | 内存（RSS）稳态 < 40 MB；空闲 CPU < 1%；采样瞬时 < 2% |
| 稳定性 | 24h 连续运行内存增长 < 5 MB；唤醒风暴为「低」电量影响 |
| 兼容性 | macOS 14.0+ 全量运行；macOS 26+ 液态玻璃待定；macOS 27 回归通过 |
| 体验 | 状态栏一眼可读；菜单详情直观；设置完备；符合系统视觉语言 |

---

## 2. 目标用户

- 重度 Mac 用户（开发 / 设计 / 创作者）：需随时了解资源占用。
- 对电量与性能敏感的用户：拒绝 Electron 类工具的内存与电量消耗。
- 追求系统一致性的用户：希望状态栏小工具与 macOS 原生风格统一。

---

## 3. 设计原则

1. **原生优先**：系统框架（Mach / IOKit / SystemConfiguration / SwiftUI / AppKit），零重型三方依赖。
2. **按需工作**：单一低频采样定时器 + Timer Coalescing，最大化电量友好。
3. **零泄漏**：Mach 端口（`mach_host_self` 的 send right）、`host_processor_info` 分配、常亮电源断言、CF 对象严格配对释放；睡眠/唤醒边界专门处理。
4. **可读至上**：状态栏紧凑高对比，自动适配浅/深色与刘海屏。
5. **渐进增强**：核心监控在 macOS 14+ 全可用，新视觉按系统版本优雅启用。

---

## 4. 关键决策（速查）

> D 编号的**权威详记**在 `docs/ROADMAP.md` §7 ADR（背景 / 决策 / 备选 / 后果）。变更**先改 ROADMAP §7**，再同步本节速查，保持单一事实来源。

| # | 议题 | 结论 |
|---|------|------|
| D1 | 部署目标 | macOS 14.0+（渐进增强） |
| D2 | App 名称 | Status |
| D3 | 首发 sparkline | 不做，留 v1.1 |
| D4 | 点击交互 | 双行状态栏 + 手动定位的 NSPanel 详情浮窗 |
| D5 | 分发方式 | 官网 DMG + Developer ID 公证 |
| D6 | 构建 | SwiftPM，开发版由脚本组装 .app |
| D7 | 风扇与温度 | 正式版已移除。R-031 已在 Mac mini M4 独立验证短时定速、温控降档和原策略恢复，Status 的采集、权限和界面保持不变 |
| D8 | 网络 | 按 UP 且非环回的 en 数字接口分别求差，再合计 |
| D9 | 自启动与常亮 | 系统反馈决定登录项状态；常亮由浮窗单独控制 |

---

## 5. 功能需求

### 5.1 核心监控（MVP）

#### F1 网络速率
- **采集**：`sysctl(NET_RT_IFLIST2)` 读取接口索引、名称和 64 位收发累计字节。默认统计 UP、非环回且名称匹配 `^en[0-9]+$` 的接口，避免把 utun、bridge 等虚拟接口的流量再加一遍。仅有其他类型链路时显示 0，暂不支持手选。
- **速率**：同一接口索引相邻两次的差值除以单调时钟间隔，再逐方向求和。首次出现、重新接入、任一计数回退时只重建该接口基线，其余接口继续计量。
- **异常**：读取失败或数据截断时显示零并清空网络基线。恢复首帧、唤醒首帧及异常间隔不计速率，下一正常帧恢复。
- **展示**：状态栏两行分别显示 `↑ 0.3 MB/s` 和 `↓ 5.2 MB/s`。固定单位超过三位数字时，菜单栏向更高单位进位，详情仍显示原单位，避免误报 999。
- **验收**：与 `nettop` / 活动监视器误差 < 5%；唤醒后无尖峰。

#### F2 内存占用
- **采集**：`host_statistics64(HOST_VM_INFO64)` → `vm_statistics64`，结合 `getpagesize()`。
- **总量**：`ProcessInfo.processInfo.physicalMemory` 取物理内存总量。
- **口径（明确定义）**：
  - **已用** = 总量 − (free + inactive) × pagesize   （把可回收的 inactive 视为可用，与活动监视器口径对齐）
  - **明细**：Wired = `wire_count`；Compressed = `compressor_page_count`；App ≈ (`internal_page_count` − `purgeable_count`)（× pagesize，clamp 到 0）
- **展示**：状态栏 `12.4 GB`、`12/24G` 或 `52%`。
- **验收**：与活动监视器「内存」标签页数值一致（M6 校准）。

#### F3 CPU 占用
- **采集**：`host_processor_info(PROCESSOR_CPU_LOAD_INFO)` 取每核 `cpu_ticks[NUM_CPU_STATES]`（USER/SYSTEM/NICE/IDLE）。
- **总占用**：跨所有核累加两次采样差值
  - `usage% = busyΔ / totalΔ × 100`，`busyΔ = (user+system+nice)Δ`，`totalΔ = (user+system+nice+idle)Δ`
- **单核**：同公式按核计算（设置可选显示）。
- **释放**：返回的 `vm_offset_t` 数组必须 `vm_deallocate`，否则 24h 泄漏。
- **展示**：状态栏 `38%`。
- **验收**：与活动监视器 CPU 趋势一致（±2%）。

#### F4 屏幕常亮

详情浮窗提供常亮开关。通过 IOKit 断言阻止显示器空闲休眠，关闭或应用退出时释放。保存偏好并在应用启动时恢复，申请失败时按钮保持关闭。

### 5.2 设置界面（SwiftUI，五个标签页）

| 页面 | 可配置项 |
|------|----------|
| 通用 | 自启动、刷新间隔（1/2/5 秒）、外观（系统/浅色/深色） |
| 网络 | 单位（自动/KB·s⁻¹/MB·s⁻¹/Kbps/Mbps）、方向箭头显隐 |
| 内存 | 单位（自动、GB、MB）、状态栏格式（仅已用、已用 / 总量、百分比） |
| CPU | 浮窗显示逻辑核占用，默认关闭 |
| 显示 | 上下移调整顺序、各指标显隐（至少保留一项）、紧凑模式 |

设置经 `SettingsModel` 自动保存到 `UserDefaults`。编辑内存格式、单位和显隐后，状态栏立即重新测量。「已用 / 总量」按整数四舍五入，去掉空格并缩写单位，例如 `12/16G`。自动单位不同时保留两侧标记，例如 `512M/2G`。

只有安装在 `/Applications` 或 `~/Applications` 的副本才能管理登录项。登录项以系统回读为准。启动、打开设置、返回前台及操作完成后同步，只有 `.enabled` 显示开启。待审批或操作失败时显示说明和系统登录项入口。只读同步不得重新注册。设置窗口仅加载当前页，重复打开正在运行的应用可进入设置。

### 5.3 下拉浮窗详情

点击状态栏打开手动定位的 `NSPanel`。点击外部关闭，设置窗口打开时优先返回设置。浮窗绑定 `MonitorModel`，默认每秒刷新。

- 网络显示下行和上行速率。
- 内存显示已用百分比、进度条、App / Wired / 压缩三项容量。
- CPU 显示总占用与进度条。启用逐核后按逻辑核顺序每行四个，最多显示四行，更多可滚动。首次采样与唤醒首帧为零，某核计数回退只丢弃该核的差值。
- 快捷控制提供常亮开关，底部提供设置与退出。当前背景为 `.regularMaterial`。

### 5.4 后续规划（Post-MVP）

- 网络接口手动选择。
- 历史曲线 sparkline（**v1.1**，环形缓冲 + 折线 `NSView`）。
- 磁盘 I/O / 磁盘占用、GPU 占用。
- 电池循环 / 放电速率。
- 阈值通知（如 CPU > 90% 持续 N 秒）。
- 主题 / 自定义颜色；菜单与弹窗两种交互可选。
- Sparkle 自更新。

---

## 6. 技术架构

### 6.1 技术选型

Swift 6、SwiftPM、macOS 14+。AppKit 管理状态栏、浮窗和设置窗口，SwiftUI 构建浮窗与设置内容。无第三方依赖。详见 ROADMAP §1、D4、D6。

### 6.2 模块划分

- `StatusCore`：CPU、内存及网络快照读取器，`SystemMonitor`、`Sampler`、`Sample`、格式化器、`StatusSettings`、`SettingsStore` 和 `PowerController`。
- `Status`：`AppDelegate`、`StatusBarManager`、`StatusBarRenderer`、`StatusBarItemContent`、`DetailPanelView`、设置窗口和系统登录项。
- 测试：`StatusCoreTests` 验证算法和系统采集，`StatusTests` 验证设置联动、登录项和离屏布局。

### 6.3 数据流与并发模型

1. `Sampler` 用单一 utility 队列定时器触发 `SystemMonitor` actor，后者串行维护 CPU 和网络基线。
2. 后台生成不可变的 `Sendable Sample`，交给主线程的 `MonitorModel`。状态栏和打开的浮窗观察快照，所有 AppKit 操作都在主线程执行。
3. `SettingsModel` 发布设置并自动持久化。刷新间隔变化时更新定时器，格式变化时刷新界面。

### 6.4 稳定性与性能要点（核心）

1. **单一采样定时器**：三类指标共用，避免多定时器频繁唤醒；执行用户选定的刷新间隔。
2. **单调时钟计时**：`clock_gettime(CLOCK_MONOTONIC)`，避免系统休眠大 Δ；检测到 Δ 异常（如 > 10s）则丢弃本次差值。
3. **睡眠/唤醒**：监听 `NSWorkspace.didWakeNotification`，唤醒后丢弃下一次采样，重置 Provider 缓存。
4. **零泄漏**：
   - `mach_host_self()` 的 send right → `mach_port_deallocate`；
   - `host_processor_info` 返回的指针 → `vm_deallocate`；
   - 网络走 `sysctl` + Swift 管理的 `[UInt8]` 缓冲（旧 `getifaddrs`/`freeifaddrs` 路径已弃用，见 ROADMAP §7）；
   - 常亮断言 → `IOPMAssertionRelease`，关闭、退出与析构均有释放路径。
5. **渲染节流**：列宽由设置决定，不随每次读数变化。可见内容变化才生成一张 2× 模板图，供菜单栏复用。详情浮窗关闭后释放。
6. **接口热插拔**：网卡消失时丢弃其缓存计数，再现时重新基线；全程不崩溃。
7. **回绕保护**：网络计数回落判定为接口重置，丢弃本次 Δ。

### 6.5 渐进增强

当前全部支持版本使用普通浮窗材质和系统设置窗口。若实施 R-019，macOS 26+ 使用 `.glassEffect()`，旧系统回退 `.ultraThinMaterial`，由 `GlassMaterial` 集中封装。

---

## 7. 非功能性需求

### 7.1 性能预算
- 内存（RSS）稳态 < 40 MB；CPU 空闲 < 1% / 采样 < 2%；冷启动到图标出现 < 1s。
- 24h Energy Impact 评级「低」，无频繁唤醒。

### 7.2 稳定性
- 24h 内存增长 < 5 MB；睡眠/唤醒、网络切换、外接显示器热插拔后正常。
- 异常接口降级显示，不崩溃。

### 7.3 兼容性
- macOS 14.0+ 全量；26+ 液态玻璃待 R-019 决策；27 需完成回归。

### 7.4 权限与隐私
- 仅读取本地统计，**不收集、不上传**；首发无网络权限；无内购。

### 7.5 可访问性
- 状态栏文本支持系统「加大文本」；深/浅色自动；对比度满足 WCAG AA。
- 本地化：**简体中文优先，英文回退**（菜单栏中文占位更宽，紧凑模式需验证）。

---

## 8. UI / UX 设计

### 8.1 双行状态栏（示意）

```
↑   8 KB/s     12/16G     42%
↓ 1.5 MB/s      MEM       CPU
```

网络上下行以较宽的一行作为整组宽度，组内左对齐、整组居中。隐藏箭头时收回相应占位。CPU 和内存上下两行分别居中。列宽随设置调整，刷新时保持稳定。默认模式下，单数字 KB/s 和两位百分比的两处可见间距之差应在 1 pt 内。

内存默认显示已用 / 总量。百分比、紧凑模式和隐藏指标可节约菜单栏空间。

### 8.2 浮窗与设置

浮窗参见 §5.3，设置参见 §5.2。逐核显示只影响浮窗高度，状态栏仍为加权总占用。

---

## 9. 里程碑

| 阶段 | 内容 | 产出 |
|------|------|------|
| **M0：PRD** | 需求定稿（本文） | PRD v1.0 ✅ |
| **M1：骨架** | SwiftPM 工程、`NSStatusItem` 占位、SMAppService、唤醒监听 | 状态栏显示静态文字 |
| **M2：采集核心** | 三 Provider + Sampler + Sample + 防泄漏 + 单测 | 数据准确 |
| **M3：状态栏显示** | `StatusBarItemContent` + Formatter，三项实时显示 | 状态栏实时刷新 |
| **M4：设置界面** | SwiftUI 设置窗口 + SettingsModel 联动 | 全部设置可用 |
| **M5：浮窗详情** | NSPanel + SwiftUI | 已支持交互，玻璃待 R-019 |
| **M6：性能与稳定性** | 内存/CPU/电量压测、24h 老化、唤醒/切换回归 | 达成性能预算 |
| **M7：打磨与发布** | 图标、可访问性、本地化、DMG + 公证（Notarize） | 可分发 v1.0 |

---

## 10. 风险与对策

| 风险 | 影响 | 对策 |
|------|------|------|
| Mach 指针未释放 → 24h 泄漏 | 内存上涨 | 封装 + `defer` + 单测；自动化老化测试（Instruments Allocations） |
| 睡眠唤醒后速率尖峰 | 数据失真 | 单调时钟 + 唤醒通知 + 异常 Δ 丢弃 |
| macOS 27 API 变更 | 兼容性 | 仅依赖稳定 Mach/C API；新特性做版本判断，持续回归 |
| 刘海机状态栏宽度不足 | 文字被截断 | 紧凑模式 / 自适应缩短 / 动态宽度 |
| 内存口径与活动监视器细微差异 | 用户困惑 | M6 校准；口径见 §5.1 |
| 公证/签名配置错误 | 无法分发 | M7 流水线化 `codesign → notarytool → staple`，提前验证 |

---

## 11. 开放议题（仍可讨论，非阻塞）

1. 详情浮窗是否继续引入液态玻璃（R-019）？
2. 是否在 v1.1 引入自动更新？需评估 B6。
3. 手选接口应提供哪些候选，如何明确标记重复流量风险？

---

## 附录 A：关键实现

- [系统采集](../Sources/StatusCore/Monitoring/SystemReaders.swift) 负责 Mach 资源释放、接口消息边界校验及筛选。
- [网络速率](../Sources/StatusCore/Monitoring/NetworkCounters.swift) 和 [CPU 占用](../Sources/StatusCore/Monitoring/CPUTicks.swift) 负责差值及异常处理。
- [内存统计](../Sources/StatusCore/Monitoring/MemoryStats.swift) 和 [格式化](../Sources/StatusCore/Formatting/Formatters.swift) 实现 §5.1 口径。
- [统一采样](../Sources/StatusCore/Monitoring/SystemMonitor.swift) 管理单调时钟与唤醒重置。

---

## 附录 B：术语

- **Liquid Glass / 液态玻璃**：macOS 26（Tahoe）引入的系统级材质，比传统毛玻璃更具折射与层次。
- **Mach API**：Darwin 内核用户态接口，读取 CPU/内存统计的最廉价路径。
- **RSS**：Resident Set Size，进程实际占用的物理内存，用于评估「轻量」。
- **SMAppService**：macOS 13+ 的登录项注册 API，替代已废弃的旧登录项方式。
