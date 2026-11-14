# M4 SVG 退出矩阵（当前）

状态：**接近退出，仍有明确 P0/P1 缺口，不能标记完全完成。**

| 能力 | 当前状态 | 证据/边界 |
|---|---|---|
| 路径与基础几何 | 支持常用子集 | M/L/H/V/C/S/Q/T/A/Z、圆角、polygon/polyline；弧为 cubic 近似 |
| viewBox/嵌套视口 | 支持常用子集 | meet/slice/none、常用 symbol；复杂嵌套视口仍 P1 |
| 变换 | 支持常用子集 | translate/scale/rotate/matrix/skew；极端效果组合可能拒绝/降级 |
| 样式/CSS/颜色 | 支持静态子集 | 级联、变量、媒体子集、HSL/命名色；复杂 CSS 仍 P1 |
| 渐变/描边 | 支持常用子集 | 线性/径向、focus、repeat/reflect、dash/non-scaling；完整 stroke 语义仍 P1 |
| clipPath/mask | 支持常用子集 | 几何、use、并交、evenodd、alpha/luminance；复杂继承/变换仍 P1 |
| 滤镜 | 支持有限子集 | blur/offset/flood/composite/merge/colorMatrix/blend/morphology/transfer |
| 文字/图片 | 支持常用子集 | baseline/tspan/textPath/em、内嵌 PNG/JPEG；复杂 shaping/textPath 仍 P0 |
| 诊断/往返/安全 | 支持首版 | 诊断、WebKit 对比、保存往返、资源预算；完整特性矩阵仍需补齐 |

当前自动化证据：全量 **573 项通过（UI 434 / Core 139）**；Core 行覆盖 92.87%，UI 75.34%；Release、签名、输入限制及纸飞机真实样例通过。

## 退出前 P0

1. 文字动态关联与复杂 shaping 明确支持或结构化降级。
2. 已声明效果的导出诊断及 primitive region、mask/clip 顺序完整验证。
3. 至少一组完整真实样例完成导入→编辑→保存→导出→再导入，并有浏览器/native 对比。
4. 菜单、报告、效果检查器、主题、窄窗口、撤销/取消完成真实 GUI 验收。

P0 全部通过后才把 M4 标记完成；动画、脚本、foreignObject 和完整 SVG 原语列入 M5/后续。
