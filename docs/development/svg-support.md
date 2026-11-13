# SVG 当前支持范围

## 阶段安排

M4 专项开发 SVG 完整支持；原 M4“迁移与稳定性”顺延为 M5。先修复解析与几何基础，再扩展样式/资源/文字/效果及往返验收。以下能力随实际实现更新，不将路线目标当作已完成能力。

## 入口

- 文件 → 导入 SVG…：选择一个或多个 SVG，各自作为新文档标签打开；原“打开…”也支持 SVG。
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

已知实现缺口：嵌套 svg/symbol 视口、字体相对单位（em/ex 等）、完整命名色/HSL、描边随变换缩放、完整文字变换仍需完善；文本斜切/反射目前明确失败。根尺寸百分比采用宿主默认 1440×900 视口，font-size 百分比暂按默认 24pt 解析。径向渐变、repeat/reflect、clipPath/mask、图片、CSS 样式表、其余滤镜及动画仍未完整支持。渐变描边和滤镜效果的专用检查器控件仍待完善。报告尚非完整 SVG 特性诊断。

因此，当前导出能力明显高于导入，不能将“可以打开 SVG”视为通用兼容性；后续优先补齐解析器与降级诊断。
