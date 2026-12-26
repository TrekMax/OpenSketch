# OpenSketch 开发约定

- 新功能和缺陷修复采用 TDD：先添加行为测试并运行到预期失败，再实现到通过，最后重构。编译失败不算有效的 Red；已有实现补测应注明是回归补测。
- 测试按职责维护在 `Tests/<target>/Editor`、`IO`、`UI`、`Rendering`、`Plugins`、`Integration`、`Support` 等目录；M4 SVG 测试放 `Tests/OpenSketchUITests/IO/SVG`。详见 `Tests/README.md`。
- SVG 预期来自规范、独立几何或浏览器渲染，不能仅断言实现生成了某个标签。发现旧测试固化错误语义时，记录依据后纠正。
- 验证由相关测试扩展到必要的全量回归；目录迁移后必须验证全量测试和依赖路径。覆盖率使用 `python3 scripts/test-coverage.py` 合并两个测试目标，不将测试数量等同于功能覆盖率。
- 保持未涉及的用户文件不变；构建和测试产物放忽略的 build/.build 目录。
- 每完成一个开发阶段，运行相关验证后立即单独提交该阶段的代码、测试和文档。提交信息注明阶段号和主要改动，记录未通过或未能执行的验证。未经要求不推送远端。
