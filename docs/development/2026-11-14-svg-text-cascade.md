# M4：CSS 级联、文字基线与描边变换

## TDD

- SVGCascadeTests：后代/子代/属性选择器、display:none 和 @media 隔离先 Red，再重构选择器与顶层块扫描。
- SVGTextImportTests：基线像素、middle/end 锚点、font-family、tspan 字号/颜色/位置/游标、尾部空白、子段透明度、等比缩放、效果归属及保存/SVG 往返先失败后修复。WebKit getBBox 对比字体宽度与中点。
- SVGStrokeTransformTests：等比缩放与 non-scaling-stroke、非等比轮廓像素、polygon/polyline 关闭规则。旧 ExportTests 的“不缩放描边”断言纠正为变换后轮廓的独立坐标预期。
- SVGExportDiagnosticTests：风险文字导出返回节点级提示，受支持纯矢量不误报；实际文件导出保留报告供查看。

## 实现

- CSS 选择器从祖先链匹配，保持优先级/顺序/important；不支持的 @块整体跳过而非泄漏内部规则。
- SVGTextBuilder 计算文本段 advance、alphabetic baseline 与锚点，使用 CoreText 绘制；新增可选 textBaseline 字段保持旧模型兼容。
- 常见 tspan 拆分可编辑文字节点；原文本容器的透明度/裁剪/滤镜/蒙版保留。单值定位支持，列表/文字路径等仍待实现。
- 等比变换同步描边和虚线；非等比描边展开成填充路径，不以单一 strokeWidth 冒充正确仿射结果。
- SVG 导出保留基线、空白和 vector-effect，增加结构化降级信息并显示状态栏报告。

## 验证

- 全量含覆盖 **509 项通过：UI 371 / Core 138**。
- 行覆盖 Core **92.68%**，UI **74.16%**。
- Release 构建和差异空白检查通过。
- M4 尚有 textPath、逐字符定位/方向、完整 CSS/滤镜与视觉验收等缺口，不标记完整支持已完成。
