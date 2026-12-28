<img src="Resources/AppIcon/AppIcon.png" align="right" width="80" alt="">

# OpenSketch

OpenSketch 是一款开源的 macOS 矢量设计工具。你可以在本地绘制界面、编辑 SVG、导入 Sketch 设计稿，并导出图片、PDF 或交互式 HTML 原型。

**0.4.0 Beta** · macOS 15+ · [MIT 许可](LICENSE) · [第三方声明](THIRD_PARTY_NOTICES.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/interface-preview-dark.png">
  <img src="docs/assets/interface-preview.png" width="100%" alt="OpenSketch 编辑器中选中了金色纸飞机图标，左侧展开了矢量图层，右侧显示布局和样式">
</picture>

## 快速开始

使用 Swift 6 和 macOS 26 或更新版本的 SDK，在仓库根目录运行以下命令。

```sh
scripts/build.sh release
open build/OpenSketch.app
```

选择 **文件 → 打开示例设计**，展开图层组，试着修改纸飞机的机翼和渐变。也可以[导入 Sketch 文件](docs/usage.md#导入-sketch-文件)，将可编辑副本保存为 `.opensketch`，原文件保持不变。

## 文档

- [使用指南](docs/usage.md) · [SVG 支持范围](docs/development/svg-support.md)
- [构建与安装](docs/build.md) · [GitHub Actions 与发布](docs/development/2026-12-28-ci-cd.md)
- [开发路线](docs/roadmap.md) · [源码结构](docs/source-structure.md) · [核心 API 与文件格式](docs/development/core-api.md)
