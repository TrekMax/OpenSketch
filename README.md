<img src="Resources/AppIcon/AppIcon.png"
    alt="OpenSketch 应用图标"
    title="OpenSketch"
    align="right" width="160" />

# OpenSketch

OpenSketch 是一款开源的 macOS 矢量设计工具。你可以在本地绘制界面、编辑 SVG、复用组件，并导出图片、PDF 或交互式 HTML 原型。

**0.8.0 Beta** · [本版更新](docs/releases/v0.8.0.md) · macOS 15+ · [MIT 许可](LICENSE) · [第三方声明](THIRD_PARTY_NOTICES.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/interface-preview-dark.png">
  <img src="docs/assets/interface-preview.png" width="100%" alt="OpenSketch 编辑器中选中了金色纸飞机图标，左侧展开了矢量图层，右侧显示布局和样式">
</picture>

## 主要特性

| 特性 | 可以做什么 |
| --- | --- |
| [SVG 编辑](docs/development/svg-support.md) | 导入静态 SVG，调整路径节点、文字和渐变，再导出为 SVG |
| [画布与图层](docs/usage.md#画布与图层) | 使用标尺、辅助线和布局网格对齐元素，搜索图层并批量重命名 |
| 组件与布局 | 切换组件变体、保留实例覆盖，拖动图层调整 Stack 排列和嵌套 |
| 图片与主题 | 双击图片裁剪或调色，用颜色和数值变量切换设计主题，导出 JSON 和 CSS |
| 矢量绘图 | 用钢笔绘制曲线，编辑贝塞尔控制柄，叠加多层填充和阴影 |
| 导出与交付 | 导出 PNG、JPEG、SVG、PDF，批量打包切片，生成离线交互式 HTML 原型 |
| [文档恢复](docs/usage.md#保存与恢复) | 自动保留本地草稿，异常退出后恢复编辑，也可打开上一次保存的副本 |
| [本地 MCP](docs/usage.md#插件与本地预览) | 预览操作计划与修改差异，批准后执行，支持一次撤销整组修改 |

也可[导入部分 `.sketch` 文件](docs/usage.md#导入-sketch-文件)，将可编辑副本另存为 `.opensketch`，原稿保持不变。

## 系统运行要求

OpenSketch 支持 **macOS 15.0 或更高版本**，运行时无需安装 Xcode。

**Apple 芯片的 Mac 推荐下载 Apple Silicon 版（`arm64.dmg`）**。Intel Mac 请选择 **Universal 2 版（`universal2.dmg`）**，该版本也可在 Apple 芯片的 Mac 上原生运行。

## 快速开始

从 [Releases](https://github.com/TrekMax/OpenSketch/releases) 选择已通过 Apple 公证的 [DMG 安装包](docs/build.md#dmg-安装包)。打开映像，将 OpenSketch 拖到 Applications 文件夹。若尚无公开版本，可从 [GitHub Actions](https://github.com/TrekMax/OpenSketch/actions/workflows/ci.yml) 下载测试包，普通构建未经公证。

从源码构建需要 **Swift 6** 和 **macOS SDK 26 或更高版本**。在仓库根目录运行以下命令。

```sh
scripts/build.sh release
open build/OpenSketch.app
```

启动后选择 **文件 → 打开示例设计**，展开图层组，试着修改纸飞机的机翼和渐变。

## 文档

- [使用指南](docs/usage.md) · [SVG 支持范围](docs/development/svg-support.md)
- [构建与安装](docs/build.md) · [GitHub Actions 与发布](docs/development/2026-12-28-ci-cd.md)
- [开发路线](docs/roadmap.md) · [源码结构](docs/source-structure.md) · [核心 API 与文件格式](docs/development/core-api.md)
