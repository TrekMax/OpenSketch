# 自动化测试与 TDD 约定

## 工作流程

新功能与缺陷修复采用 **Red → Green → Refactor**：

1. 从用户可观察行为、SVG 规范或独立样例确定预期；先写测试。
2. 运行最小相关测试，确认因目标行为未实现而失败。编译错误不是有效 Red。
3. 做最小实现使测试通过；不为迎合现有错误输出修改预期。
4. 重构并复跑相关测试；跨模块改动/目录调整后跑全量测试。
5. 开发记录说明失败现象、修复与验证命令。已有代码补测明确记作回归补测，不冒称测试先行。

纯间距/文案等低风险视觉调整优先构建和人工观察，不添加镜像实现的测试。

## 目录

保留两个 SwiftPM 测试 target，目录不创建新模块：

```text
Tests/
  OpenSketchCoreTests/
    Editor/{Canvas,Layers,Model,Session}/
    IO/                 # 编解码、持久化
    Plugins/            # 清单、注册、权限、执行与设备后端
    Integration/        # 跨核心领域行为
  OpenSketchUITests/
    Editor/{Layers,Workspace}/
    Rendering/          # 画布交互与视口
    IO/Export/          # 栅格、PDF、交付输出
    IO/Sketch/          # Sketch 可编辑导入和可选本地样例
    IO/SVG/             # M4 解析、导入、导出、往返
    UI/{Layers,Plugins,Settings}/
    Integration/        # 工作区、真实 HTTP、WebKit、Release 安装等跨层测试
    Support/            # 共享测试辅助；不得放业务实现
```

新增测试按功能命名，不继续使用 `M4Tests` 一类阶段汇总文件。已有 M3 综合套件保留在 Integration，不为整理目录改变测试行为。旧 ExportTests 中的基础 SVG 用例暂保留，新 SVG 行为统一进入 IO/SVG。

样例需要时放对应 target 的 `Fixtures/SVG/<功能>/`，并显式配置 SwiftPM resources，通过 Bundle.module 读取。记录样例来源和许可；手写最小样例优先。不要将个人真实文件直接加入仓库。

跨目录脚本路径通过 Support/TestPaths 查找 Package.swift，禁止依赖固定次数的 deletingLastPathComponent。

## 运行与覆盖率

```sh
swift test --filter 'SVGPathParserTests|SVGPathImportTests'
swift test
python3 scripts/test-coverage.py
```

覆盖脚本合并 **所有 `.xctest` 可执行文件** 的 llvm-cov 结果，只统计 Sources。当前 Xcode 构建后端的 `swift test --show-codecov-path` 自动 JSON 在基线运行中只包含 Core，不能据此报告整个工程覆盖率。

输出位于忽略的 `build/coverage/summary.json` 和 `merged.json`，不提交每次运行生成的原始覆盖数据。

测试数量、行覆盖率和特性验收分别报告。尤其 SVG 必须验证几何坐标、实际像素/浏览器结果、错误处理、保存重开及往返，不能仅检查字符串包含标签或节点数量。

## M4 测试缺口与顺序

1. 路径：紧凑数字、相对坐标、隐式重复、曲线反射、圆弧、非法序列及上限。
2. 坐标：viewBox 非零原点/缩放/对齐，嵌套 transform、矩阵顺序、旋转中心、反射、skew。
3. 样式与资源：继承/CSS/颜色/透明度、渐变引用、defs/use、裁剪与蒙版。
4. 文字/图片/效果：Unicode、tspan、字体回退、嵌入图片、滤镜及降级报告。
5. 工作流：菜单导入导出、失败不污染文档、可编辑模型、保存重开、往返及 WebKit 像素对比。

未实现特性列入待办，不通过永久跳过测试或降低断言制造“全绿”。每个开发切片选取相关特性先 Red，再实现到 Green。
