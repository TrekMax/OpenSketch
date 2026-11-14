# M4 前五项实施进度

## 本轮实现（均有相关 Red → Green）

1. **文字与字体**：逐字符 x/y/dx/dy/rotate 首版、局部 textPath 与 startOffset（曲线自适应折线近似，断开的子路径不连接）、常见基线、基本 RTL 锚点/竖排、rem/ex/ch 和完整 CSS 命名色。保持普通文字段的 CoreText 排版；逐字符定位/路径文字拆为可编辑字符。
2. **CSS 与颜色**：相邻/通用兄弟、first/last/only/nth-child、属性前后缀/包含/词匹配、继承变量及 var fallback/循环限制、screen/all/print 与单个 min/max width/height 媒体条件。未知规则继续诊断。
3. **几何与资源**：不同 rx/ry 的圆角转换为曲线，裁剪内 g，嵌入图片反射/斜切的仿射数据及像素往返。原图数据保留。
4. **滤镜**：非等轴高斯模糊（三次盒式卷积近似）、Merge、ColorMatrix（matrix/saturate/hueRotate/luminanceToAlpha）、Blend 常用模式、Composite out/over/atop/xor/arithmetic、滤镜 href 继承、原语子区域及 objectBoundingBox 单位。参数与图引用由 Codec 校验。
5. **编辑器入口**：统一填充/描边的线性/径向渐变、色标/延展/坐标/焦点；模糊、偏移、Flood 颜色与区域；裁剪解除/路径编辑及应用/取消；蒙版区域/类型/内容编辑与应用/取消。使用已有单事务编辑与撤销链路。

## 验证

- 全量含覆盖 **533 项通过：UI 395 / Core 138**。
- Core 行覆盖 **92.74%**，UI **74.46%**。
- Release 构建、差异空白检查通过。
- 新测试分层在 IO/SVG 和 Editor/Layers；本轮未做完整 GUI 人工验收。

## 尚不能称作前五项全部完成

- 文字路径目前拆字且不保留文字与源路径的动态关联；复杂脚本跨段塑形、完整双向算法控制、竖排标点/旋转、父子坐标列表分配和 textLength 仍需完善。
- 条件 CSS 仅静态 screen/尺寸子集；:is/:not 等伪类、媒体查询组合、@supports/@font-face、转义与完整解析错误恢复未覆盖。
- mask 像素级命中、任意旋转/斜切、全部裁剪内容与超高周期渐变仍存在边界。
- 非等轴模糊为近似；不是全部 SVG 滤镜原语/混合模式均支持，GPU 缓存/高倍率质量仍需验证。
- 效果面板具备常用编辑入口，不是完整滤镜图编辑器。裁剪/蒙版编辑通过临时图层实现，临时层的文档生命周期仍需专项验收。

本页如实记录完成范围，不能以 533 项测试替代上述缺口的实现与验收。
