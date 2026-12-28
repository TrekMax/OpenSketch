# OpenSketch 构建与安装

[返回首页](../README.md) · [使用指南](usage.md) · [DMG 安装包](#dmg-安装包) · [持续集成与发布](#持续集成与发布)

OpenSketch 可在 macOS 15 及以上系统运行。从源码构建应用包需要 Swift 6 和 macOS 26 或更新版本的 SDK。项目没有第三方 Swift 包依赖。以下命令均在仓库根目录执行。

## 构建与运行

```sh
scripts/build.sh release
open build/OpenSketch.app
```

调试时改用 `scripts/build.sh debug`。两种配置都会更新 `build/OpenSketch.app`，使用本地临时签名（ad-hoc），不会自动安装到 `/Applications`。

Apple Silicon Mac 默认构建 `arm64` 版，Intel Mac 默认构建 Universal 2 版。两种 Mac 都可以运行 `scripts/build.sh release universal2`。SwiftPM 一次构建包含 `arm64` 和 `x86_64` 的通用程序，脚本核对两个架构的最低系统版本、SDK 和应用签名。可用以下命令检查两种架构。

```sh
lipo -archs build/OpenSketch.app/Contents/MacOS/OpenSketch
xcrun vtool -show-build build/OpenSketch.app/Contents/MacOS/OpenSketch
```

### 检查 SDK

为保留 [Liquid Glass 工具栏](https://developer.apple.com/videos/play/wwdc2025/310/)，[构建脚本](../scripts/build.sh)会检查当前 SDK，并在替换应用包前核对可执行文件记录的 SDK 和最低系统版本。直接执行 `swift build` 会跳过这些检查和应用打包步骤。

遇到 SDK 版本错误时，先检查工具链。安装了多个 Xcode 时，可将示例路径改成目标版本的实际路径，仅为这次构建指定工具链。

```sh
swift --version
xcrun --sdk macosx --show-sdk-version
DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer" scripts/build.sh release
```

### 测试与校验

```sh
swift test --no-parallel
plutil -lint build/OpenSketch.app/Contents/Info.plist
codesign --verify --deep --strict build/OpenSketch.app
```

测试目录、可选样本和覆盖率统计见[测试开发约定](../Tests/README.md)。

## DMG 安装包

在「关于本机」中查看芯片或处理器。选择与 Mac 匹配的版本，打开映像，将 OpenSketch 拖入旁边的 Applications 文件夹，随后推出映像。替换旧版前请先保存文档并退出应用。本地打包与普通 CI 构建使用临时签名。推送版本标签后生成的发布包使用 Developer ID 签名，并附带 Apple 公证票据。

| 版本 | 文件名后缀 | 适用场景 |
| --- | --- | --- |
| **Apple Silicon（推荐）** | `-arm64.dmg` | 使用 Apple 芯片的 Mac |
| Universal 2 | `-universal2.dmg` | Intel Mac，或需要在 Intel 和 Apple Silicon Mac 之间共用安装包 |

默认打包格式为 DMG。仅构建 `arm64` 时生成一份映像。以下命令会生成两份映像和校验清单。

```sh
scripts/build.sh release universal2
scripts/package-release.sh dmg
(cd build/releases/dmg && shasum -a 256 -c SHA256SUMS)
```

脚本保留完整的 Universal 2 应用，仅提取 `arm64` 生成 Apple Silicon 版，分别签名并核对架构、最低系统版本和 SDK。每份压缩只读映像均包含应用、许可、第三方声明及指向 `/Applications` 的链接。

## 一键安装或替换

如果本地开发时需要自动备份和失败回滚，可显式选择 `local` 模式。此模式独立于 DMG 交付。请只运行来源可信的安装脚本，并确认当前用户对 `/Applications` 有写权限。

1. 完成 Release 构建后，运行以下命令生成安装包并验证内嵌文件。`--check` 不会安装应用。

   ```sh
   scripts/package-release.sh local
   bash build/releases/Install-OpenSketch.command --check
   ```

2. 在访达中双击 `build/releases/Install-OpenSketch.command`。脚本内嵌了本次构建的 ZIP，可以单独复制到其他兼容的 Mac，安装时无需源码、Xcode 或网络。
3. 若旧版正在运行，请在 OpenSketch 中处理保存提示。取消退出或 60 秒内未退出，脚本会停止替换。

安装目标为 `/Applications/OpenSketch.app`。脚本先把旧版备份到 `~/Library/Application Support/OpenSketch/InstallBackups/` 下的独立目录，再替换、校验并启动新版。如果启动失败且确认新版未在运行，脚本会恢复旧版。已安装相同构建时，脚本只打开应用。

### 使用已有 ZIP

将本地 Release ZIP 与配套的 `.zip.sha256` 文件放在同一目录。将下表的 `<ZIP路径>` 替换为实际文件路径。

| 目的 | 命令 |
| --- | --- |
| 在 ZIP 旁生成可独立运行的安装脚本 | `scripts/make-local-installer.sh "<ZIP路径>"` |
| 仅安装到 `~/Applications`，已有同名应用时停止 | `scripts/install-local.sh "<ZIP路径>"` |

## 持续集成与发布

[OpenSketch macOS 工作流](../.github/workflows/ci.yml)在拉取请求、推送到 `main` 或手动运行时构建 Universal 2 应用，分别挂载两份 DMG，检查签名及架构并运行测试。成功后可从该次运行的摘要或 **Artifacts** 单独下载 Apple Silicon（推荐）或 Universal 2 映像和 `SHA256SUMS`。测试报告与日志单独保存。

推送与应用版本匹配的标签（例如 `v0.4.0`）后，测试通过才会在 `macos-release` 环境签名、公证并验证两份 DMG。工作流将最终映像与 `SHA256SUMS` 附到 GitHub 预发布草稿，公开发布仍需人工确认。环境配置和验收步骤见 [GitHub Actions 使用说明](development/2026-12-28-ci-cd.md)。

## 开发参考

- [源码结构](source-structure.md) · [核心 API 与文件格式](development/core-api.md) · [开发路线与插件平台](roadmap.md)
- [项目进度与验收状态](development/2026-11-09-project-status.md) · [组件和资源交付](development/2026-11-12-m3-beta.md) · [SVG 编辑与文档恢复](development/2026-12-26-svg-recovery.md)
- [原型验收](development/2026-11-06-prototype-acceptance.md) · [初期可行性评估](assessment/2026-11-05-feasibility.md)
