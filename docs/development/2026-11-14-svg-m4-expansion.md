# M4 扩展批次：蒙版、渐变、样式、视口与图片

本轮在尚未提交的 clipPath 基础上继续开发，未改动用户 `.vscode/` 文件。

## TDD 进度

- SVGMaskImportTests：先验证黑色在亮度/alpha 模式的差异、半透明、包围盒、空/循环引用、往返、WebKit 亮度比较；再实现可持久化 NodeMask 与离屏合成。
- SVGExtendedGradientTests：先验证非正方形径向渐变、焦点、repeat/reflect、原生/SVG 往返，再扩展渐变模型/渲染。
- SVGCSSImportTests：先验证 specificity、inline、!important、源码顺序、列表和后置 style，再实现基础选择器级联；不支持的复杂选择器和 at-rule 报告。
- SVGStrokeImportTests：虚线数组/偏移/奇数重复、非法值、evenodd；后续追加 Red 揭示直接归一化填充会改变开放描边，改为独立填充规则字段，原始路径不变。
- SVGFontAndColorTests：父字号百分比/em 与继承只计算一次，HSL 色相单位和 alpha。
- SVGViewportImportTests：嵌套 SVG 坐标映射/溢出裁剪、symbol use 独立尺寸与继承颜色。
- SVGImageImportTests：嵌入 PNG、默认 meet/none、保存/SVG 往返与外部图片诊断。
- NodeMaskTests：克隆与组件发布的蒙版内部 UUID、覆盖保留、无效区域/内容验证。组件发布按无 UUID 的内容比较，再分配新 ID，避免定义/实例重复身份。
- 追加根滤镜+蒙版顺序 Red → Green：同一 SourceGraphic 先过滤后蒙版，不能将已蒙版内容当作滤镜输入。

## 验证结果

- 全量含覆盖测试 **495 项通过：UI 357 / Core 138**。
- Core 行覆盖 **92.66%**，UI **73.87%**。
- Release 构建、差异空白检查通过。
- 测试继续按 IO/SVG、Editor/Model 分层，无新增阶段汇总测试类。

## 仍待验收/实现

本轮不是 M4 全部完成：复杂 CSS、文本/tspan/textPath、完整图片/视口变换、stroke 仿射规则、其余滤镜、专用检查器、导出诊断及大规模视觉样例仍有缺口。渐变周期限制和离屏分辨率上限见 SVG 支持矩阵。后续应继续测试驱动，不能将“已解析”当作“无损渲染”。
