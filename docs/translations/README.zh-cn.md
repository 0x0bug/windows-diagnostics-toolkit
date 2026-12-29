# Windows Diagnostics Toolkit (WDT) — Windows 诊断工具

[English](../../README.md) · [Русский](README.ru.md) · [Deutsch](README.de.md) · [Español](README.es.md) · [Français](README.fr.md) · [Português (Brasil)](README.pt-br.md) · **简体中文** · [日本語](README.ja.md)

[![PowerShell Validation](https://github.com/0x0bug/windows-diagnostics-toolkit/actions/workflows/powershell-validation.yml/badge.svg)](https://github.com/0x0bug/windows-diagnostics-toolkit/actions/workflows/powershell-validation.yml)
[![Release](https://img.shields.io/badge/release-v0.2.0--beta.4-orange)](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/tag/v0.2.0-beta.4)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](../../LICENSE)

> 仅对文档进行本地化。工具本身的界面、参数和报告标签仍为英文。新增的译文不包含在发布版 ZIP 中。

Windows Diagnostics Toolkit (WDT) 是一款适用于 Windows 10 和 11 的免费、开源、只读 PowerShell 诊断工具。它将系统健康状况、性能、网络、安全、事件日志和崩溃证据汇总为一份本地 Windows 支持报告，提供诊断发现摘要和可选的隐私模式。

面向 IT 支持人员、服务台和系统管理员，帮助他们在更改系统设置前排查 Windows 问题。无需安装或第三方运行时依赖，不收集遥测数据，也不上传报告。

[官方网站](https://wdt.digital/zh-cn/) · [故障排除指南](https://wdt.digital/zh-cn/cases/) · [Windows 支持报告示例（英文）](https://wdt.digital/sample-report/) · [报告问题](https://github.com/0x0bug/windows-diagnostics-toolkit/issues/new/choose)

## 快速开始

需要 Windows 10/11 和 Windows PowerShell 5.1 或 PowerShell 7+。无需第三方模块；管理员权限为可选项。

```powershell
irm https://wdt.digital/run.ps1 | iex
```

启动脚本下载固定发布版 `v0.2.0-beta.4`，验证 ZIP 文件的 SHA-256，并从临时文件夹启动工具，无需安装。

**信任边界：** SHA-256 验证保护的是已下载的发布版 ZIP，而不是 `run.ps1` 本身。在敏感系统上，请先检查启动脚本；参见[安装与源码审查](../usage.md#installation)（英文）。

**手动下载与验证：** [下载 ZIP](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/download/v0.2.0-beta.4/windows-diagnostics-toolkit-v0.2.0-beta.4.zip) · [SHA-256 校验和](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/download/v0.2.0-beta.4/windows-diagnostics-toolkit-v0.2.0-beta.4.zip.sha256) · [发布说明](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/tag/v0.2.0-beta.4)。解压前先将归档文件的 SHA-256 与已公布的校验和进行比较，然后从解压目录运行 `Invoke-WindowsDiagnostics.ps1`。参见[手动下载与验证](../usage.md#manual-download-and-verification)（英文）。

在终端支持交互输入的情况下，不带参数启动会打开交互式终端界面（TUI）。推荐诊断项目、隐私模式和 Markdown 导出默认启用。

## 诊断范围

| 模块 | 收集的数据 |
| --- | --- |
| System | Windows、硬件、GPU 驱动程序信息、设备问题、内存和运行时长 |
| Security | Defender、防火墙、安全启动（Secure Boot）、TPM 和 BitLocker |
| Performance | CPU、内存、分页文件和进程活动 |
| Network | 网络适配器、DNS、路由、代理和连通性 |
| Time | 时钟、时区及 Windows 时间服务的时间源和状态 |
| Disk | 存储状态、可靠性计数器和可用空间 |
| Crashes | 应用程序故障、无响应、BugCheck 和转储文件元数据 |
| Events | 分组汇总的系统及应用程序事件 |
| Services | 服务、启动项和计划任务 |
| Updates | 已安装的更新、更新失败和重启指示 |

使用 TXT 格式生成报告，并可选择导出 Markdown。高级流程包括 [JSON 快照与离线比较](../usage.md#structured-snapshots-and-offline-comparison)以及[事件时间线调查](../usage.md#incident-investigation-by-symptom-and-time)（英文）。

![WDT 交互式诊断面板](https://wdt.digital/assets/tui-wide-real.png)

## 命令行模式

从解压的发布版或[本地源码副本](../usage.md#installation)（英文）运行：

```powershell
.\Invoke-WindowsDiagnostics.ps1 -All -PrivacyMode -ExportMarkdown
.\Invoke-WindowsDiagnostics.ps1 -Module System,Network -NoExternalNetworkTests -OutputDirectory .\reports
```

使用 Windows 自带的 Windows PowerShell（包括脚本执行被禁用的情况）：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass `
  -File .\Invoke-WindowsDiagnostics.ps1 -All -PrivacyMode -ExportMarkdown
```

执行策略的绕过仅对该进程生效。TUI 报告默认保存到 `.\WindowsDiagnosticsReports`，CLI 报告默认保存到当前目录。使用 `-OutputDirectory` 选择其他文件夹。

## 隐私与安全

WDT 只写入本地报告，不更改 Windows 配置。不会自动修复问题、收集遥测数据或上传报告。网络检查可能进行 DNS、TCP 和 ICMP 探测；可使用 `-NoExternalNetworkTests` 禁用外部探测。

隐私模式会隐去汇总报告中的常见标识符。单独运行模块产生的原始输出不会经过脱敏。共享报告前请仔细检查：事件日志消息中任意的敏感文本可能仍然存在。

诊断发现与数据收集状态相互独立：出现警告不等于执行失败，数据缺失也不能证明系统健康。参见[诊断发现与退出代码](../usage.md#findings-and-exit-codes)（英文）。

## 文档（英文）

| 指南 | 内容 |
| --- | --- |
| [使用指南](../usage.md) | TUI 操作、选项、模块参考及故障排除 |
| [报告示例](../report-example.md) | 本地 TXT 和 Markdown 报告的匿名化节选 |
| [内置模块开发](../module-authoring.md) | 模块清单、数据契约及安全检查 |
| [参与贡献](../../CONTRIBUTING.md) | 开发、验证及 Pull Request |
| [安全策略](../../SECURITY.md) | 信任边界、隐私及漏洞报告 |
| [发布验证](../release-verification.md) | 打包、分发及客户端兼容性检查清单 |
| [行为准则](../../CODE_OF_CONDUCT.md) | 社区规范 |
