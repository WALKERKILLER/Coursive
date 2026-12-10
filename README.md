<a id="readme-top"></a>

<div align="right">
<strong>English</strong> | <a href="README.zh-CN.md">简体中文</a>
</div>

<div align="center">

<h1>Coursive</h1>

<p><strong>A local-first study app for recorded lectures</strong><br />
<sub>Transcripts, slides, notes and an assistant on one canvas, with your files on your own device</sub></p>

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
<img src="assets/brand/social/coursive-social-1280x640.png?v=3604f8dd" alt="Coursive Preview" width="92%" />
</a>

<p>
<sub><em>Visit the <a href="https://co.ryusel.com/">Website</a> · Read the <a href="docs/overview.md">Docs</a> · Browse the <a href="https://github.com/WALKERKILLER/coursive-plugins">Plugins</a> · Join the <a href="https://github.com/WALKERKILLER/Coursive/discussions">Discussions</a></em></sub>
</p>
<br />

</div>

### About the name

**Coursive** is **course** + **cursive**. A course leaves behind recordings, transcripts, slides and notes; Coursive joins them up the way cursive handwriting joins letters.

## What is Coursive

Coursive keeps your courses on your own device, makes them searchable and gives you a canvas and an assistant to study with:

- **Local library**: import lecture videos and slides into folders you own. A rebuildable index makes them searchable, and no account is needed.
- **Transcripts**: speech recognition in the cloud or entirely on your device, aligned to the video. Suggested corrections apply only when you accept them.
- **Slides and frames**: text on slides is searchable, and sampled key frames show what was on screen at any moment.
- **Study canvas**: handwriting, stylus ink, cards and excerpts on an infinite canvas. Each card links back to its timestamp, slide or note.
- **An assistant that cites**: chat, outlines, notes and quizzes based on your course, with a numbered source for each point. Its changes can be undone, and you choose which actions need your approval.
- **Plugins**: views, tools, skills and course sources from a marketplace that downloads through the fastest GitHub mirror and verifies every file.
- **Export and sync**: export to Markdown, back up, or sync course folders between devices through storage you choose.

## Installation

### Download

The [website](https://co.ryusel.com/) offers the right package for your system and picks the fastest download route. Every release and pre-release also has its packages on [Releases](https://github.com/WALKERKILLER/Coursive/releases), and the `latest` release keeps copies of the current ones under fixed names, such as `releases/download/latest/coursive-windows-x64-setup.exe` ([release policy](docs/release-policy.md#the-latest-channel)).

- **Linux**: AppImage, deb, rpm, Arch package and tarball, for x64 and arm64. Installing a deb, rpm or Arch package registers the `coursive-app://` handler through its desktop entry. A plain tarball or an AppImage without desktop integration requires manual registration.
- **Windows**: installer and portable zip.
- **macOS**: dmg and zip. The app is not notarized: the first time, right-click it and choose Open.
- **Android**: one APK per ABI (arm64-v8a, x86_64).

### From Source

```bash
git clone https://github.com/WALKERKILLER/Coursive.git
cd Coursive
# Linux: needs Go 1.27, Node.js 22+, Flutter 3.47.7, ffmpeg and the GTK 3 and libmpv headers
(cd daemon && go build -trimpath -o bin/coursive-daemon ./cmd/coursive-daemon)
(cd agent && npm ci)
(cd app && flutter build linux --release)
./app/build/linux/x64/release/bundle/coursive
```

Toolchains, the other platforms and the test commands are in [docs/development.md](docs/development.md) and [AGENTS.md](AGENTS.md#commands). The website builds with `cd site && npm ci && npm run build`.

## Directory Structure

```text
Coursive/
├── .agents/skills/     # review, decision and governance workflows for contributors and agents
├── .github/            # CI, issue and pull request templates
├── .repo-seed/         # governance manifest
├── agent/              # assistant host (Node.js)
├── app/                # Flutter app for desktop and Android
├── assets/brand/       # logo master and every exported icon
├── daemon/             # local daemon (Go): library, jobs, vault, plugins and sources
├── docs/
│   ├── decisions/      # architecture and process decisions (MADR)
│   ├── postmortems/    # incident write-ups linked to guardrails
│   └── specs/          # change contracts: Draft → Approved → Implemented
├── scripts/            # governance gates, release scripts and the brand export script
└── site/               # website (Astro), published to GitHub Pages
```

[docs/architecture.md](docs/architecture.md) shows how the app, the daemon and the assistant host fit together.

## Plugins & Sign-in

Coursive has no built-in account and no built-in sign-in; it opens straight into your local library.

Anything that talks to an external course platform is a **source plugin**: install one and its sign-in, course list and downloads appear; remove it and they disappear while your library stays. The daemon seals the credentials a source needs and they never leave your device ([contract](docs/specs/0024-source-provider-plugins.md)).

The index, the mirror list and the official plugins live in [coursive-plugins](https://github.com/WALKERKILLER/coursive-plugins). Coursive speed-tests the available GitHub mirrors and downloads through the fastest one, checking every file against the signed index, so a mirror can make a download faster but never change it ([contract](docs/specs/0025-plugin-marketplace.md)).

## Contributing

Read [CONTRIBUTING.md](CONTRIBUTING.md) and [AGENTS.md](AGENTS.md) first; human and AI contributors follow the same rules, and every commit runs `node scripts/run-gates.mjs`. Plugin authors start in [coursive-plugins](https://github.com/WALKERKILLER/coursive-plugins).

## Community

**Feedback:**

- Report bugs and suggest features in [Issues](https://github.com/WALKERKILLER/Coursive/issues/new/choose).
- Ask questions and share setups in [Discussions](https://github.com/WALKERKILLER/Coursive/discussions).
- Report vulnerabilities privately as described in [SECURITY.md](SECURITY.md).

**Thanks:**

- Everyone whose commits travel with the migrated history.

**Built With:**

- [Flutter](https://flutter.dev), [Go](https://go.dev) and [Node.js](https://nodejs.org).
- [Pi](https://github.com/earendil-works/pi) for the assistant runtime and [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) for local speech recognition.

## License

Coursive is released under the [GNU Affero General Public License, version 3 only](LICENSE) (`AGPL-3.0-only`).

For commercial use or proprietary distribution outside AGPLv3, a separate commercial license is available via `walker_killer@163.com`.

By submitting a contribution, you grant the maintainers a perpetual, worldwide, non-exclusive, royalty-free, irrevocable license to use, relicense, and distribute your contribution under dual licensing terms and across platforms including the App Store.

---

<div align="right">
<a href="#readme-top">↑ Back to top</a>
</div>
