<img src="./Resources/AppIcon/AppIcon.png"
    alt="OpenSketch 应用图标"
    title="OpenSketch"
    style="padding-right:24px;" align="right" width="24%" />

# OpenSketch

面向 macOS 的开源矢量 UI 设计软件。当前为 **0.4.0 本地 Beta 开发版**，支持本地 UI 设计、静态 SVG 编辑、Sketch 迁移、设计资源交付和文档恢复。

## 界面预览

<img src="./docs/assets/interface-preview.png"
    alt="OpenSketch 编辑器界面预览"
    title="OpenSketch 编辑器界面预览"
    width="100%" />

## 构建与运行

应用最低支持 macOS 15。构建应用包需要 Swift 6 和 macOS 26 或更新的 SDK，以保留 [Liquid Glass 工具栏](https://developer.apple.com/videos/play/wwdc2025/310/)。项目无第三方包依赖。在仓库根目录执行以下命令。

```sh
swift test
scripts/build.sh release
plutil -lint build/OpenSketch.app/Contents/Info.plist
codesign --verify --deep --strict build/OpenSketch.app
open build/OpenSketch.app
```

`scripts/build.sh debug` 构建调试包。两种配置都将产物写入 `build/OpenSketch.app`，使用本地 ad-hoc 签名，不会自动安装到 `/Applications`。更多构建、验收和限制见[项目完成进度](docs/development/2026-11-09-project-status.md)。

构建脚本从当前工具链选择 macOS SDK，并在替换应用包前检查可执行文件的 SDK 和最低系统版本。遇到 SDK 版本错误时，用 `xcrun --sdk macosx --show-sdk-version` 检查当前选择。安装了多个 Xcode 时，可通过 `DEVELOPER_DIR` 为本次构建指定版本。直接运行 `swift build` 不包含这些检查。

### 持续集成与交付

[OpenSketch macOS](.github/workflows/ci.yml) 在拉取请求、推送到 `main` 或手动运行时构建 Apple Silicon 版应用，验证安装包并串行运行 Swift 测试。通过后可在该次运行的 Artifacts 下载 ZIP、SHA-256 校验文件和一键安装脚本。测试报告与日志单独保存。

推送与应用版本一致的标签（如 `v0.4.0`）会在测试通过后创建 GitHub 预发布草稿，并附上本次验证过的文件。公开发布需人工确认。详见 [GitHub Actions 使用与验证](docs/development/2026-12-28-ci-cd.md)。

### 一键安装或替换

运行 `scripts/package-release.sh local` 后，双击 `build/releases/Install-OpenSketch.command` 即可安装至 `/Applications/OpenSketch.app`。脚本内嵌本次 Release 的 ZIP，可以单独移动，安装时无需源码、Xcode 或联网。只运行自己构建的可信脚本。本地包为临时签名，未经 Apple 公证，需要当前用户对应用程序目录有写权限。

如果旧版正在运行，请在 OpenSketch 中处理保存提示。取消退出或超过 60 秒仍未退出时，脚本停止替换。旧版会备份至 `~/Library/Application Support/OpenSketch/InstallBackups/` 的独立子目录。新版本通过校验后自动启动。若启动失败且已确认没有运行，脚本自动恢复旧版。相同构建再次执行只会打开应用。

只验证内嵌包可运行 `bash build/releases/Install-OpenSketch.command --check`。对已有的本地 ZIP 和配套校验文件，可执行 `scripts/make-local-installer.sh <ZIP路径>` 在原目录生成安装脚本。原有 `scripts/install-local.sh <ZIP路径>` 仍安装至用户的 Applications 目录，已有同名应用时停止。生产签名和公证流程见 [M5 开发记录](docs/development/2026-12-26-m5.md)。

## 当前能力

通过“文件 → 打开示例设计”可以在新标签页编辑 OpenSketch 金色纸飞机图标。展开 OpenSketch 图层组，可分别调整底板、机翼、折痕和渐变。保存示例不会修改应用图标。

- 原生 AppKit 画布、SwiftUI 面板、原生图层树，以及单窗口多文档标签。
- 页面、画板、编组、矩形、椭圆、文字和路径模型；选择、框选、移动、缩放、编组、排序、对齐、分布和容器归属调整。
- M2 初版钢笔与节点编辑：使用 `P` 连续点击创建开放路径，按 Enter 完成，双击闭合；选择工具双击路径进入节点编辑，可拖动、Shift 多选、Option 双击插入和 Delete 删除路径节点；Shift/Option 拖动控制柄可对齐/镜像，`C` 切换闭合，`R` 反向路径，按 Escape 取消。
- 图层树整行选择、多选、拖拽排序、拖入/移出容器、原位重命名、锁定与隐藏。
- 检查器参数编辑、撤销/重做、画布缩放/平移/网格、吸附、中文和 emoji 文字编辑。
- `.opensketch` 目录包保存与重开、PNG/PDF 导出，以及亮色/暗色和中英文设置。
- M3 本地 Beta：组件发布与实例覆盖、共享样式、Stack/边缘约束、切片批量交付、JPEG/SVG、离线交互 HTML 和真实素材 ZIP。
- 插件安装管理、操作计划差异预览/批准/撤销、持久化审计、本地 MCP 和自动同步的只读预览后端。

## Sketch 文件迁移

使用“文件 → 导入 Sketch…”在后台读取 .sketch，或通过“打开…”创建可编辑副本。查看状态栏的迁移报告，然后另存为 .opensketch。支持多页、基础容器、图形、文字、路径、部分样式与内嵌图片。Sketch 母版和实例可转为原生组件，支持嵌套替换、文字、可见性、单色填充与图片覆盖。支持横纵换行 Flex、旧式 Smart Layout、分层填充、内嵌图案、字重、阴影和背景模糊。玻璃效果为近似渲染，详见 [M5.8 还原度与限制](docs/development/2026-12-27-m58.md)。保留原文件，不支持写回 Sketch。详见 [M5 开发记录](docs/development/2026-12-26-m5.md)。

大型文件建议使用“导入 Sketch…”。页面、文档和位图的累计解压读取量上限为 256 MiB，单个 JSON 上限为 16 MiB，单图上限为 8 MiB。另存的原生文档 JSON 上限为 256 MiB，包含图片转为 Base64 后的体积。组件文档包含重复位图时使用 v2 资源表，旧版 OpenSketch 无法读取此类副本。

## 自动保存与恢复

每 10 秒和应用失去焦点时，OpenSketch 会为有更改的标签页写入本地恢复副本。草稿不会覆盖源文件，使用 ⌘S 才会保存到指定位置。异常退出后，再次启动会自动打开可恢复的副本。核对内容后另存即可。选择“不保存”并成功关闭会删除对应草稿。

覆盖保存已有文档后，选择“文件 → 打开上一版本副本”可以在新标签页查看上一次保存的内容。每个路径保留一版。检测到原文件被其他程序修改时，请另存并核对两份文档。

## 本地诊断

“OpenSketch → 诊断报告…”可查看、清空或另存当前进程最近 50 条操作错误。报告不含文档正文或路径，未经手动保存不会持久化，也不会自动上传。

## 开发路线

M4.1 修正 SVG 导入定位、对象缩放和离屏效果渲染。M4.2 扩展 CSS 选择器、文字编辑、混合模式与多层填充往返。M5.1 加入自动恢复和备份。M5.2–M5.5 加入大文档优化、Sketch 可编辑导入、本地诊断和安装包工具。正式分发仍需生产签名、公证和系统集成复验。详见 [M4.1 与 M5.1 验收记录](docs/development/2026-12-26-svg-recovery.md)、[SVG 支持记录](docs/development/svg-support.md) 和 [M3 交付记录](docs/development/2026-11-12-m3-beta.md)。

插件平台从 M2 开始设计并分阶段交付：

- 内置格式插件：OpenSketch、SVG、PNG；后续增加 JPG、PDF 等格式插件。
- 内置 MCP/AI 原生操作插件：通过结构化命令、事务、预览、撤销和权限边界操作文档。
- 设备同步预览插件：连接设备端 App 或显示后端，实时同步设计并支持预览/演示。
- HTML 交互与素材包插件：导出可交互 HTML、资源文件、字体/图片清单和开发交付包。

完整的阶段、插件边界、API 方向、交付顺序和验收标准见[开发路线与插件平台规划](docs/roadmap.md)。

## 文档

- [项目完成进度与验收状态](docs/development/2026-11-09-project-status.md)
- [开发路线与插件平台规划](docs/roadmap.md)
- [核心 API 与文件格式](docs/development/core-api.md)
- [源码结构](docs/source-structure.md)
- [历史验收记录](docs/development/2026-11-06-prototype-acceptance.md)
- [初期可行性评估](docs/assessment/2026-11-05-feasibility.md)

## 已知边界

尚未支持完整 SVG 互操作、组件变体/云库、自由矩形切片、外部插件代码执行、网络设备端、Sketch 无损往返和实时协作。当前构建仅供本地测试。组件、布局、HTML 和本地设备预览的首版范围见 M3 交付记录。

项目采用 MIT License；来源、系统依赖和商标说明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
