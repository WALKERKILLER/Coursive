<a id="readme-top"></a>

<div align="right">
<a href="README.md">English</a> | <strong>简体中文</strong>
</div>

<div align="center">

<h1>Coursive</h1>

<p><strong>本地优先的录播课学习应用</strong><br />
<sub>文字稿、课件、笔记和助手放在同一张画布上，文件都在你自己的设备里</sub></p>

<p>
<a href="https://github.com/WALKERKILLER/Coursive/stargazers"><img height="22" src="https://m3-markdown-badges.vercel.app/stars/3/3/WALKERKILLER/Coursive" alt="Stars" /></a>
&nbsp;
<a href="https://flutter.dev"><img height="22" src="https://ziadoua.github.io/m3-Markdown-Badges/badges/Flutter/flutter3.svg" alt="Flutter" /></a>
&nbsp;
<a href="https://go.dev"><img height="22" src="https://ziadoua.github.io/m3-Markdown-Badges/badges/Go/go3.svg" alt="Go" /></a>
&nbsp;
<a href="https://nodejs.org"><img height="22" src="https://ziadoua.github.io/m3-Markdown-Badges/badges/NodeJS/nodejs3.svg" alt="Node.js" /></a>
&nbsp;
<a href="LICENSE"><img height="22" src=".github/badges/licence-agplv3.svg" alt="AGPL-3.0" /></a>
</p>

<p>
<img height="22" src="https://ziadoua.github.io/m3-Markdown-Badges/badges/Linux/linux3.svg" alt="Linux" />
&nbsp;
<img height="22" src="https://ziadoua.github.io/m3-Markdown-Badges/badges/Windows/windows3.svg" alt="Windows" />
&nbsp;
<img height="22" src="https://ziadoua.github.io/m3-Markdown-Badges/badges/macOS/macos3.svg" alt="macOS" />
&nbsp;
<img height="22" src="https://ziadoua.github.io/m3-Markdown-Badges/badges/Android/android3.svg" alt="Android" />
</p>

<a href="assets/brand/social/coursive-social-1280x640.png?v=3604f8dd">
<img src="assets/brand/social/coursive-social-1280x640.png?v=3604f8dd" alt="Coursive 预览" width="92%" />
</a>

<p>
<sub><em>访问<a href="https://co.ryusel.com/zh-cn/">官网</a> · 阅读<a href="docs/overview.md">文档</a> · 浏览<a href="https://github.com/WALKERKILLER/coursive-plugins">插件</a> · 参与<a href="https://github.com/WALKERKILLER/Coursive/discussions">讨论</a></em></sub>
</p>
<br />

</div>

## 名字的由来

**Coursive** 是 **course**（课程）和 **cursive**（连笔字）的组合。一门课会留下录播、文字稿、课件和笔记，Coursive 把它们连在一起，就像连笔字把字母连在一起。

## Coursive 是什么

Coursive 把课程保存在你自己的设备上，让它们可以搜索，并提供一张画布和一个助手来帮你学习：

- **本地课程库**：把课程视频和课件导入你自己的文件夹。索引可以随时重建，所有内容都能搜索，不需要账号。
- **文字稿**：语音识别可以用云端服务，也可以完全在本机运行，文字稿与视频对齐。校对建议要你接受才会生效。
- **课件与画面**：课件上的文字可以搜索，视频按关键帧采样，能看到任意时刻屏幕上的内容。
- **学习画布**：在无限画布上手写、用触控笔书写、放卡片和摘录。每张卡片都连回对应的时间点、课件页或笔记。
- **会标出处的助手**：根据课程内容对话、写提纲、整理笔记、出练习题，每一点都标了出处编号。它做的改动可以撤销，哪些操作要先问你由你决定。
- **插件**：视图、工具、技能和课程来源从插件市场安装。下载时自动选最快的 GitHub 镜像，并校验每个文件。
- **导出与同步**：可以导出为 Markdown、备份，或通过你选择的存储在多台设备之间同步课程文件夹。

## 安装

### 下载

[官网](https://co.ryusel.com/zh-cn/)会按你的系统给出对应的安装包，并选最快的下载线路。每个正式版和预发布版的安装包也都在 [Releases](https://github.com/WALKERKILLER/Coursive/releases) 页面；`latest` 版本以固定文件名保存当前版本的安装包，例如 `releases/download/latest/coursive-windows-x64-setup.exe`（见[发布规则](docs/release-policy.md#the-latest-channel)）。

- **Linux**：AppImage、deb、rpm、Arch 软件包和 tar 包，支持 x64 和 arm64。
- **Windows**：安装程序和免安装 zip 包。
- **macOS**：dmg 和 zip 包。应用未经公证，首次打开时请右键点按应用并选择「打开」。
- **Android**：每种 ABI 一个 APK（arm64-v8a、x86_64）。

### 从源码构建

```bash
git clone https://github.com/WALKERKILLER/Coursive.git
cd Coursive
# Linux：需要 Go 1.27、Node.js 22+、Flutter 3.47.7、ffmpeg 以及 GTK 3 和 libmpv 开发包
(cd daemon && go build -trimpath -o bin/coursive-daemon ./cmd/coursive-daemon)
(cd agent && npm ci)
(cd app && flutter build linux --release)
./app/build/linux/x64/release/bundle/coursive
```

工具链、其他平台和测试命令见 [docs/development.md](docs/development.md) 与 [AGENTS.md](AGENTS.md#commands)。官网用 `cd site && npm ci && npm run build` 构建。

## 目录结构

```text
Coursive/
├── .agents/skills/     # 供贡献者和智能体使用的审查、决策与治理流程
├── .github/            # CI、Issue 模板和 Pull Request 模板
├── .repo-seed/         # 治理清单
├── agent/              # 助手宿主（Node.js）
├── app/                # 桌面端与 Android 的 Flutter 应用
├── assets/brand/       # Logo 原图和全部导出图标
├── daemon/             # 本机守护进程（Go）：课程库、任务、凭据库、插件与来源
├── docs/
│   ├── decisions/      # 架构与流程决策（MADR）
│   ├── postmortems/    # 事故复盘，每篇都连到防护措施
│   └── specs/          # 变更契约：Draft → Approved → Implemented
├── scripts/            # 治理检查、发布脚本和品牌素材导出脚本
└── site/               # 官网（Astro），发布到 GitHub Pages
```

应用、守护进程和助手宿主三者的关系见 [docs/architecture.md](docs/architecture.md)。

## 插件与登录

Coursive 没有内置账号，也没有内置登录，启动后直接进入本地课程库。

所有连接外部课程平台的功能都由**来源插件**提供。安装后，它的登录页、课程列表和下载功能才会出现；卸载后这些功能随之消失，课程库中的内容保持不变。来源插件需要的凭据由守护进程加密保存，不会离开你的设备（[契约](docs/specs/0024-source-provider-plugins.md)）。

插件索引、镜像列表和官方插件维护在 [coursive-plugins](https://github.com/WALKERKILLER/coursive-plugins) 仓库。Coursive 会测量可用 GitHub 镜像的速度，通过最快的镜像下载，并对照签名索引校验每个文件。镜像只能让下载变快，无法改变下载的内容（[契约](docs/specs/0025-plugin-marketplace.md)）。

## 参与贡献

请先阅读 [CONTRIBUTING.md](CONTRIBUTING.md) 和 [AGENTS.md](AGENTS.md)。人类贡献者和 AI 遵循同一套规则，每次提交前都要运行 `node scripts/run-gates.mjs`。插件作者请从 [coursive-plugins](https://github.com/WALKERKILLER/coursive-plugins) 开始。

## 社区

**反馈**：

- 在 [Issues](https://github.com/WALKERKILLER/Coursive/issues/new/choose) 报告问题、提出建议。
- 在 [Discussions](https://github.com/WALKERKILLER/Coursive/discussions) 提问、分享用法。
- 安全漏洞请按 [SECURITY.md](SECURITY.md) 私下报告。

**致谢**：

- 感谢每一位提交随迁移历史一同保留的贡献者。

**技术栈**：

- [Flutter](https://flutter.dev)、[Go](https://go.dev) 和 [Node.js](https://nodejs.org)。
- 助手运行时使用 [Pi](https://github.com/earendil-works/pi)，本地语音识别使用 [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx)。

## 许可证

Coursive 采用 [GNU Affero 通用公共许可证第 3 版（仅此版本）](LICENSE)（`AGPL-3.0-only`）。商业许可联系方式和贡献者授权条款见[英文 README](README.md#license)。

---

<div align="right">
<a href="#readme-top">↑ 回到顶部</a>
</div>
