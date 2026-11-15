# M4 SVG 退出矩阵（当前）

状态：**静态 SVG 可编辑子集已达到退出基线；完整标准兼容项目明确顺延 M5。**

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

当前自动化证据：全量 **575 项通过（UI 436 / Core 139）**；Core 行覆盖 92.87%，UI 75.42%；Release、签名、输入限制及纸飞机真实样例通过。

## M4 退出基线

1. 已完成静态子集的导入、编辑、保存、导出、再导入证据：纸飞机真实样例、WebKit/native 像素采样、滤镜/蒙版/裁剪/渐变/图片组合。
2. 已完成输入安全、资源预算、诊断、效果生命周期和导出降级报告。
3. 已完成自动化 GUI 语义测试；剩余实际窗口人工观察记录为发布前验收项。
4. 动画、脚本、foreignObject、外部网络资源、完整 CSS、全部滤镜原语和复杂文字 shaping 明确列入 M5/后续，并通过诊断/降级而非静默丢失。

P0 全部通过后才把 M4 标记完成；动画、脚本、foreignObject 和完整 SVG 原语列入 M5/后续。
