# M5.74 当前页图层检索与批量命名

## 操作

- 按 ⌘F 定位侧栏原生搜索框。查询用空白分词，每个词都要匹配图层名或文字内容。可叠加画板、编组、形状、文字、图像、组件实例、切片、锁定或隐藏过滤。
- 匹配节点显示祖先路径，自动展开。清空恢复之前折叠和选中状态。点击「选中结果」只选直接命中项。搜索时禁用拖放排序，避免不完整的兄弟顺序影响真实层级。
- 多选后按 ⇧⌘R、图层列表回车或点「批量重命名」。按侧栏从上至下编号，支持查找原名和字面替换、{name} 原名、{n} 至 {nnn} 编号、起始值和倒序，最多展示前 6 项实时预览。替换后的名字不会二次展开模板。
- 沿用单层元数据重命名规则，可改隐藏与锁定图层的名称，不改图形或层级。提交前复核文档、页面、顺序、选区、原名并验证全部结果。单次撤销还原整批。

## 范围与验证

检索限当前页面，隐藏与锁定按本层属性过滤，不做跨页检索或正则替换。模板和查找替换输入各限 1024 字节，超长批量展开会保守拒绝。

先用 NSHostingView 加载真实侧栏，旧实现编译通过后因找不到 NSSearchField 失败。接入搜索后，搜索交互、文字和类型过滤、折叠恢复、回车启动批量改名、错误原子性、一次撤销及已有选择和树交互共 4 套 31 项通过，筛选式为 LayerSearchTests|SidebarRenameTests|SidebarSelectionTests|NativeLayerTreeTests/(nativeTree|selectionRefresh|nativeDelete|collapsedGroups|nativeInline|nativeCell|expandedChildren)。

扩展运行完整 NativeLayerTreeTests 时有 4 个原生拖放用例失败，均从写系统粘贴板失败开始。独立 AppKit 探针使用 NSPasteboard.withUniqueName，写入单一测试项返回 false，读取 0 项。当前沙箱无法验证系统拖放，原有用例保持不变。
