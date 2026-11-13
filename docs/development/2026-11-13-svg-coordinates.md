# M4 第二轮：SVG 坐标与变换（TDD）

前一轮提交：`ddac2ff`（TDD 基线、测试目录与路径解析）。

## Red

新增 `Tests/OpenSketchUITests/IO/SVG/SVGCoordinateImportTests.swift`，以独立世界坐标预期验证非零 viewBox、meet/none/slice、对齐、嵌套变换顺序、SVG 原点/指定中心旋转、反射和斜切、空组隔离、非法参数。首次有效运行暴露位置/尺寸错误、变换忽略、样式泄漏及无效文档被接受。

## Green / Refactor

- 提取 `SVGCoordinates` 管理严格数字参数、变换列表和视口映射。
- 将仿射几何应用到图层；基础正交变换保留矩形/椭圆，路径/斜切/反射烘焙为本地路径，分组保留层级但不重复变换。
- slice 使用裁剪画板表达视口；支持 SVG 根 transform。
- 每次 g 结束都回收样式/变换栈，包含空分组。
- 导入返回前校验文档，错误不发布候选文档。
- 旧 `svgImportUsesViewBoxAndBasicTransforms` 只断言位移，固化了错误的中心旋转语义；改为独立三角函数计算 SVG 原点旋转后的中心。没有降低精度或删去旋转断言。
- 根 transform 另经一次 Red → Green，确保 viewBox 映射后再应用根变换。

## 验证

- 全量含覆盖测试 **426 项通过：Core 129 / UI 297**。
- Core 行覆盖 92.47%，UI 行覆盖 71.23%。
- Release 构建、差异空白检查通过。
- 特性边界见 [SVG 支持记录](svg-support.md)：本轮聚焦几何，描边缩放、完整文字、嵌套 svg、资源/样式仍未完成，不宣称 M4 完整支持已交付。

下一轮先为分组文字、line 端点、defs 隔离与导入诊断写失败测试，再扩展实现。
