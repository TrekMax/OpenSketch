# M4 第五轮：金色纸飞机 SVG 资源回归

## 样例与 TDD

用户提供的 SVG 与 `Resources/AppIcon/AppIcon.svg` 一致，沿用仓库 MIT 原创素材，不额外复制来源不明文件。测试位于 `Tests/OpenSketchUITests/IO/SVG/SVGResourceImportTests.swift`，通过 TestPaths 定位样例。

先添加失败测试：完整可见面数量、圆角、use 前向引用/独立 ID、渐变填充和描边像素、文档/SVG 往返、循环引用诊断。新类型仅在测试 Red 后加入实现。

## 实现

- 新增有界 XML 资源索引、局部引用展开，限制解析深度、节点数及 use 展开预算；不读取外部资源。
- 本地 use 生成可编辑实例图层，保留调用点变换、样式和透明度。
- 引入可选 `LinearGradient.usesUserSpace` 与 `NodeStyle.strokeGradient`，兼容旧文档解码；接入 Codec 校验、渲染、命中、导出范围和 SVG 输出。
- 线性渐变支持 stops/alpha、href 继承、用户坐标与包围盒坐标、gradientTransform。非均匀变换通过梯度协向量映射保持投影方向，避免只变换端点造成斜向渐变错误。
- 对角渐变增加 WebKit canvas 的 sRGB 字节比较；NSColor.colorAt 的校准颜色转换与浏览器原始字节不同，改用同色域原始像素比较，未放宽阈值规避差异。
- 相等圆角半径接入模型，滤镜仍明确报告。

## 验证

- 全量含覆盖测试 **451 项通过：UI 321 / Core 130**。
- 行覆盖 Core **92.45%**，UI **71.80%**。
- 后续预览生成和命中断言专项回归通过。
- 已查看 256px 导入预览：纸飞机形状、渐变和底板可见；模糊阴影尚未支持，不能声明无损。
- 可选生成命令：`OPENSKETCH_WRITE_SVG_PREVIEW=1 swift test --filter SVGResourceImportTests`。

下一步为该样例的 feGaussianBlur、feOffset、feFlood、feComposite 建立独立滤镜/像素测试，再实现可持久化效果模型和导出往返；避免将浏览器光栅图冒充可编辑矢量。
