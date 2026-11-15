# SVG 当前支持范围

## 阶段安排

M4 专项开发 SVG 完整支持；原 M4“迁移与稳定性”顺延为 M5。先修复解析与几何基础，再扩展样式/资源/文字/效果及往返验收。以下能力随实际实现更新，不将路线目标当作已完成能力。

## 入口

- 文件 → 导入 SVG…：选择一个或多个 SVG，各自作为新文档标签打开；原“打开…”也支持 SVG。
- 文件 → 打开…支持 `.opensketch` 和 `.svg`；打开 SVG 会新建文档标签。
- 文件 → 导入 SVG…只接受 SVG，并将内容插入当前文档当前页面。
- 行为区分：文件 → 打开…中的 SVG 仍作为新文档标签打开；文件 → 导入 SVG…把每个 SVG 作为单一可选的 SVG 容器对象插入当前页面，插入行为一次撤销，导入后的容器可在检查器中调整尺寸/对象缩放。
- 文件 → 导出 SVG…：复用当前文档的导出范围（选区/页面）与内建 SVG 插件检查。
- 检查器 → 导出 → 格式 SVG：保留原有入口。
- 含已识别降级内容的 SVG 导入后，底部显示“SVG 提示”，可查看本次导入报告（元素、来源 ID、特性、行号）。报告属于导入会话，不写入原文件，也不随原生文档持久化。

## 导出

覆盖矩形/圆角、椭圆、M/L/C/Z 路径、基础文字、分组/嵌套变换、矩形裁剪、纯色与线性渐变、透明度、描边宽度/线帽/连接。文字以 SVG text 输出，尚未完整表达原生多行排版、对齐与字体回退；不承诺像素一致或无损往返。

## 导入

当前是有限解析器：rect、circle、ellipse、line、path、text、g 的初始实现，支持基础十六进制颜色和部分 inline style。M4 首个 TDD 切片接入独立路径解析器，支持紧凑数字/科学计数、相对坐标、隐式重复以及 M/L/H/V/C/S/Q/T/A/Z。二次曲线转三次曲线，圆弧按不超过 90° 的片段近似为三次曲线，不宣称精确圆弧往返；路径按局部坐标规范化，修复重复平移。

M4 第二轮已接入坐标基础：非零 viewBox 原点、默认 xMidYMid meet、none、九种对齐与 slice 视口裁剪；transform 列表支持 translate/scale/rotate（含中心）/matrix/skewX/skewY，按 SVG 顺序应用到嵌套分组和路径。正交正向变换保留基础图形，斜切/反射图形转换为可编辑路径；修复空分组导致样式泄漏。非法 viewBox/变换参数阻止导入，候选文档通过 DocumentCodec 校验才返回。

M4 第三轮修复分组内文字归属、Unicode/实体文本、根及多级分组的基础样式继承、line 的 x1/y1 与端点零默认值、默认无描边。defs/symbol/clipPath/mask 等定义以及 metadata/title/desc 不作为可见图层导入；不支持元素的子树整体跳过，防止内部形状泄漏。tspan 暂合并文本并报告定位/样式丢失；无效路径跳过并报告，不丢弃其他有效图形。

M4 第四轮加入严格数值及绝对长度单位（px/in/cm/mm/pt/pc/Q，96 CSS px/in）、科学计数和几何百分比；百分比按 viewBox 用户视口解析，半径/描边宽度采用归一化对角线。颜色支持 3/4/6/8 位十六进制、rgb/rgba 数值/百分比及现代斜杠 alpha、常用命名色、transparent/currentColor；支持 fill-opacity/stroke-opacity、元素/分组 opacity 和基础 linecap/linejoin/miterlimit。组透明度保持组级合成，已有重叠图形像素回归。

M4 第五轮以仓库 `Resources/AppIcon/AppIcon.svg`（与用户提供的金色纸飞机一致）作为真实样例：支持本地 use 引用 path/rect/circle/ellipse/line/g/use、前向引用、实例样式继承和独立 UUID，循环/外部引用报告且不联网；支持线性渐变 objectBoundingBox/userSpaceOnUse、stop alpha、href 继承、gradientTransform 与 pad 延展。渐变填充和描边可保存重开、画布绘制和 SVG 往返；非正方形对角渐变通过 WebKit 像素对比。相等 rx/ry 圆角矩形可编辑，不相等 rx/ry 暂近似并提示。

M4 第六轮加入该样例的滤镜链：等轴 feGaussianBlur、feOffset、feFlood 和 feComposite operator=in，支持 SourceGraphic/SourceAlpha、命名结果、根/组/use 滤镜、滤镜区域裁剪及组级透明度。效果参数保留在可序列化 NodeFilter 中，底层图形仍可编辑；SVG 导出保留滤镜原语，画布/PNG/JPEG/PDF 通过有界离屏图像渲染滤镜。样例现在无降级提示并显示柔和阴影；独立阴影样例通过 WebKit alpha/颜色像素对比，不能据此宣称完整 SVG 滤镜实现或任意文件无损。

滤镜首版边界：只支持 userSpaceOnUse 原语坐标、等轴模糊、默认原语子区域和 none 边缘模式，filterUnits 可为 userSpaceOnUse/objectBoundingBox；不支持原语子区域、自定义混合/算术合成、滤镜继承和非等轴模糊。未支持链整体回退并报告，不执行半条滤镜链。非均匀缩放模糊或剪切等无法保持语义的变换拒绝导入。中间图像上限 4096 边长/1600 万像素/4×，更大倍率会降低滤镜栅格分辨率；滤镜区域保守用于导出边界。可设置 `OPENSKETCH_WRITE_SVG_PREVIEW=1` 运行资源测试，生成 `build/svg-preview/golden-plane-import.png` 与往返 SVG。

M4 第七轮加入 clipPath：支持 userSpaceOnUse/objectBoundingBox、rect（含椭圆圆角）/circle/ellipse/path/polygon/polyline、局部 use 和 transform；子元素区域取并集，引用的嵌套裁剪取交集，支持 clip-rule=evenodd 孔洞。根/组/图形裁剪保存为本地规范化路径，随几何变换；接入画布、命中、选区/页面边界和原生/SVG 往返。空裁剪隐藏全部内容，滤镜先执行再裁剪；缺失/循环/未支持引用明确报告。浏览器内部采样点 alpha 对比通过。

裁剪边界：裁剪内文字、g、symbol、CSS 选择器及外部引用尚未支持；布尔几何规范化可能近似曲线，未承诺保存原始 clipPath 定义结构。页面/选择框使用裁剪包围盒保守估计，选区导出使用实际路径相交；没有裁剪专用可视化编辑面板。mask 尚未实现。

M4 后续批次新增：亮度/alpha 蒙版（可保存的矢量内容，用户/包围盒单位）、径向渐变与焦点/椭圆映射、repeat/reflect、基础 CSS（类型/类/ID/组合选择器、列表、优先级、源码顺序、inline 与 !important）、虚线与偏移、独立 evenodd 填充、父字体百分比/em、HSL/HSLA、嵌套 svg/symbol 视口及嵌入 PNG/JPEG。新增特性均有失败测试后实现，蒙版亮度通过 WebKit 像素比较；保存/SVG 往返按各专项验证。

首版边界：CSS 后代/子代/伪类/@规则/变量未支持并对未识别选择器报告；渐变延展目前限制 512 个周期；蒙版离屏上限 4096 边长/1600 万像素/4×，蒙版旋转/斜切、像素级透明命中和复杂蒙版继承仍待完善。图片仅支持受限大小的 base64 PNG/JPEG，不加载外部资源，不支持图片反射/斜切。嵌套视口常用 x/y/width/height/viewBox/meet/clip 已接通，复杂视口变换与效果组合仍待专项完善。

M4 新一轮补齐 CSS 后代/子代/属性存在与等值选择器、display:none，避免 @media 内规则被错误无条件执行。文字支持 alphabetic 基线、font-family 回退、start/middle/end 锚点、常见 tspan 的单值 x/y/dx/dy 与样式字号，拆为可编辑文字段并保留 SVG 往返；WebKit 文本宽度与锚点回归通过。描边支持等比缩放、non-scaling-stroke，以及非等比变换的轮廓展开。普通 polygon/polyline 进入编辑模型。SVG/HTML 执行层增加文字布局/缺失字体/组件与布局关联降级报告，文件导出后可从状态栏查看。

仍待完成：完整逐字符坐标列表/rotate、textPath、复杂文字方向/基线、ex/rem 和完整命名色、CSS 兄弟选择器/伪类/变量/@规则、其余滤镜/动画、更多真实样例与大文档性能。tspan 在段间拆分后不保证跨段连字或复杂脚本整段塑形，重叠子段 opacity/效果仍需专项完善。导出诊断目前覆盖常见风险而非完整特性矩阵；专用效果检查器仍未完整接入。M4 尚未达到“完整支持”的退出条件。

因此，当前导出能力明显高于导入，不能将“可以打开 SVG”视为通用兼容性；后续优先补齐解析器与降级诊断。

## 最新批次：前五项专项推进

2026-11-14 已新增逐字符定位/文字路径首版、rem/ex/ch、完整命名色、基础 RTL/竖排、兄弟/结构选择器、CSS 变量及简单媒体条件、不同圆角半径、图片仿射往返、扩展滤镜及检查器操作入口。上文早期批次的“未支持”条目以 [前五项最新实施记录](2026-11-14-m4-five-priorities.md) 为准；该记录同时明确仍待完善的复杂文字、完整 CSS、几何组合及高级滤镜边界。当前不标记前五项全部完成。

效果编辑生命周期已补齐发布快照隔离、保存/导出/MCP/预览草稿过滤、取消历史清理、应用单步撤销、切页/关闭清理、失败保留和冲突检测。详见 [生命周期回归记录](2026-11-14-svg-effect-lifecycle.md)。
