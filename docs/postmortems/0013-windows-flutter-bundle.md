# Windows 原位升级遗漏 Flutter 界面

Artifact-Version: 1

## Executive summary

Windows 启动程序显示新构建号，Daemon 和小 C 也正常响应，已安装的 Flutter 界面仍来自上一构建。CMake 把界面产物写到了另一个安装前缀。发布检查需要直接比对编译器输出和交付目录里的界面文件。

## Summary

原位安装脚本从 Flutter 报告的 Release 目录枚举文件。该目录只含启动程序。比对安装包与实际安装目录时发现缺少引擎和资源，再对比 Dart AOT 文件，确认已安装界面落后。

## Timeline

- 2026-12-03，本地构建修改了 Windows 启动程序版本并通过启动检查。
- 同日，交付检查发现 AOT 摘要不一致，按构建清单定位到 CMake 的实际安装前缀。

## Root cause

启动程序、Dart AOT 和 Daemon 分别构建。启动程序包含的版本信息与 Daemon 健康状态都不能证明界面资源来自同一次构建。原位复制又保留了目标中已有的运行库，使缺少文件的包仍能借旧资源运行。

## Guardrails

[发布工作流](../../.github/workflows/build.yml)在打包前执行[界面资源校验](../../scripts/desktop/verify-windows-bundle.ps1)。脚本逐一比对 Flutter 生成的 AOT、资源清单、引擎和 ICU 数据。原位交付可以对安装目录运行同一检查。
