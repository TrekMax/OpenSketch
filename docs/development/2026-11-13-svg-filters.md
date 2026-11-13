# M4 第六轮：纸飞机模糊和阴影滤镜

## TDD 与验证

先新增 SVGFilterImportTests 的失败像素断言，再实现 NodeFilter/SVGFilters/FilterRenderer；补充根滤镜与裁剪 Red → Green、组件效果传播与禁止丢失效果的解组 Red → Green。

覆盖：高斯模糊向外扩散、SourceAlpha、正向 dy、颜色填充及 alpha、in 合成、命名结果、分组重叠透明度、use 平移、区域裁剪、2× 输出、原生文档与 SVG 往返、非法/未知链整体回退。独立阴影与 WebKit 比较，alpha 容差 12/255（容纳高斯核差异），颜色通道 5/255。

## 实现

- 可选 NodeFilter 保留本地图层坐标下的滤镜区域、原语输入/结果和颜色空间，旧文档兼容；Codec 校验图引用和数值/区域限制。
- 仅等轴 GaussianBlur、Offset、Flood、Composite in；支持 sRGB/linearRGB。过滤输入本次限定在区域内，逐步输出也裁剪到区域。
- 通过 CoreImage 计算有界离屏图像，在矢量节点变换之后绘制；节点/组 opacity 在过滤输出上应用一次。
- SVG 导出保留原语而非将节点替换为光栅资源。保存/重新打开保留可编辑底层图形。
- 滤镜区域计入画布和选区导出边界；组件发布传播效果；带滤镜组不能直接解组丢弃效果。
- 通用滤镜、异轴 blur、复杂 primitiveUnits/子区域与剪切变换未实现，详见支持矩阵。

## 深文档回归发现

新增模型字段后，全量测试暴露 Swift Testing 工作线程中深层 JSONEncoder 栈溢出（SIGBUS）。先让解码深度测试使用独立 JSON 构造输入，再发现合法深度的图层编辑编码也会溢出。通过间接值类型降低节点体积，并显式编码 children 数组避免通用数组编码的递归开销；未降低最大深度或跳过测试，已有合法/非法深度测试全部通过，序列化键保持不变。

## 结果

- 全量含覆盖测试 **462 项通过（UI 329 / Core 133）**。
- Core 行覆盖 **92.59%**，UI **72.38%**。
- Release 构建及差异空白检查通过。
- 已生成并查看 `build/svg-preview/golden-plane-import.png`：底板与纸飞机均呈现柔和阴影，本样例导入诊断为零。
- 原语预算和离屏分辨率有界；缓存、GPU 性能/大文档实时编辑仍待后续优化。
