# OpenSketchCore API（原型 v1）

Swift 6 语言模式；macOS 15+。只有 Foundation / CoreGraphics 系统依赖。核心值模型不隔离到 MainActor，公开持久化值类型均为 Codable、Equatable、Sendable；文档、页面、节点另实现 Identifiable，标识为 UUID。UI 持有并修改文档值。

## 插件来源元数据

`PluginManifest` 支持可选字符串字段 `author`、`homepage`、`repository`、`license`、`licenseURL`。省略或使用 null 的旧清单仍可解码，包版本和 API 版本保持 1；来源类别（内建/外部）由宿主决定，不读取插件自称的来源类别。`license` 可使用 SPDX 标识或许可名称，`licenseURL` 指向许可全文。外部信息为发布者声明，不代表宿主认证。

在 `plugin.json` 的 `plugin` 对象中可添加：

```json
{
  "author": "Example contributors",
  "homepage": "https://example.com/plugin",
  "repository": "https://github.com/example/plugin",
  "license": "MIT",
  "licenseURL": "https://github.com/example/plugin/blob/main/LICENSE"
}
```

## 文档值模型

M3 增量字段：`DesignNode.componentDefinitionID` / `componentSourceID` / `sharedStyleID`、`stackLayout`、`constraints`、`prototypeLink`（目标页面 UUID 与 instant/fade 转场）、`isExportSlice`。可选字段缺失时采用旧文档默认值。`DesignDocument` 持有 `componentDefinitions` / `sharedStyles`。组件发布、覆盖重置、共享样式传播见 `DesignSystemEditing.swift`，布局事务协调见 `StackLayoutEngine.reconciling(_:from:)`。完整用户入口与范围见 [M3 交付记录](2026-11-12-m3-beta.md)。

以下是最终公开字段和初始化器（属性均为可写 var，常量另标明）。

```swift
enum NodeKind: String, Codable, CaseIterable, Sendable {
    case frame, group, rectangle, ellipse, text, path
}
enum ParagraphAlignment: String, Codable, CaseIterable, Sendable {
    case left, center, right, justified
}
struct RGBAColor: Codable, Equatable, Sendable {
    var red, green, blue, alpha: Double
    init(red: Double, green: Double, blue: Double, alpha: Double = 1)
    static let black: RGBAColor
    static let white: RGBAColor
}
struct NodeStyle: Codable, Equatable, Sendable {
    var fill: RGBAColor?
    var linearGradient: LinearGradient?
    var stroke: RGBAColor?
    var strokeWidth: Double
    var opacity: Double
    var cornerRadius: Double
    init(fill: RGBAColor? = nil, stroke: RGBAColor? = nil,
         strokeWidth: Double = 1, opacity: Double = 1, cornerRadius: Double = 0)
    static func `default`(for kind: NodeKind) -> NodeStyle
}
struct GradientStop: Codable, Equatable, Sendable {
    var position: Double
    var color: RGBAColor
}
struct LinearGradient: Codable, Equatable, Sendable {
    var start: CGPoint
    var end: CGPoint
    var stops: [GradientStop]
}
enum PathCommand: Codable, Equatable, Sendable {
    case move(to: CGPoint)
    case line(to: CGPoint)
    case cubic(control1: CGPoint, control2: CGPoint, to: CGPoint)
    case close
}
struct VectorPath: Codable, Equatable, Sendable {
    var commands: [PathCommand]
    init(commands: [PathCommand] = [])
}
struct DesignNode: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var kind: NodeKind
    var frame: CGRect
    var rotation: Double
    var isVisible: Bool
    var isLocked: Bool
    var clipsContent: Bool
    var style: NodeStyle
    var text: String
    var fontName: String
    var fontSize: Double
    var textAlignment: ParagraphAlignment
    var path: VectorPath
    var children: [DesignNode]

    init(id: UUID = UUID(), name: String = "", kind: NodeKind,
         frame: CGRect = CGRect(x: 0, y: 0, width: 100, height: 100),
         rotation: Double = 0, isVisible: Bool = true, isLocked: Bool = false,
         clipsContent: Bool = false, style: NodeStyle? = nil,
         text: String = "", fontName: String = "Helvetica Neue", fontSize: Double = 24,
         textAlignment: ParagraphAlignment = .left,
         path: VectorPath = VectorPath(), children: [DesignNode] = [])

    func cloned() -> DesignNode
}
struct DesignPage: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var size: CGSize
    var nodes: [DesignNode]
    init(id: UUID = UUID(), name: String = "页面 1",
         size: CGSize = CGSize(width: 1440, height: 900), nodes: [DesignNode] = [])
}
struct DesignDocument: Codable, Equatable, Identifiable, Sendable {
    static let formatIdentifier: String // "org.opensketch.document"
    static let currentVersion: Int     // 1
    var format: String
    var version: Int
    var id: UUID
    var name: String
    var pages: [DesignPage]
    init(id: UUID = UUID(), name: String = "未命名", pages: [DesignPage] = [DesignPage()],
         format: String = Self.formatIdentifier, version: Int = Self.currentVersion)
    static func blank() -> DesignDocument
}
```

`blank()` 有一个空白页面。默认填充：frame 白色、text 黑色、rectangle/ellipse/path 蓝色（0.27, 0.48, 0.95）；group 无填充。默认均无描边。`cloned()` 复制全部值并给自身和全部后代分配新 UUID。普通修改应保留 UUID。仅 frame 和 group 接受 children。

## 递归树操作

```swift
extension DesignDocument {
    func node(id: UUID) -> DesignNode?
    func pageContaining(nodeID: UUID) -> UUID?
    func parentID(of nodeID: UUID) -> UUID?
    @discardableResult
    mutating func updateNode(id: UUID, _ update: (inout DesignNode) -> Void) -> Bool
    mutating func insertNode(_ node: DesignNode, into pageID: UUID,
                             parentID: UUID? = nil, at index: Int? = nil) throws
    @discardableResult
    mutating func removeNode(id: UUID) -> DesignNode?
}
enum DocumentOperationError: Error, Equatable {
    case pageNotFound, parentNotFound, invalidParent, invalidIndex, duplicateID
}
```

children/nodes 从底到顶排序。insert 的 nil 索引表示追加到最顶；nil parentID 表示页面根节点。指定父节点必须属于目标页且为 frame/group；整个插入子树的 ID 不能与现有文档/页面/节点或自身重复。失败不改变文档。remove 返回包含全部后代的原节点。update 对首个匹配节点应用闭包，未找到返回 false；调用者负责修改值的有效性，统一在保存时验证。父查找对根节点和未找到都返回 nil，可结合 node(id:) 区分。操作本身不阻止显式修改锁定节点；UI 应用祖先锁定/可见约束。

## 图层组织与排版

```swift
enum LayerOrder: String, CaseIterable, Sendable {
    case forward, backward, front, back
}
enum LayerAlignment: String, CaseIterable, Sendable {
    case left, horizontalCenter, right, top, verticalCenter, bottom
}
enum LayerAxis: String, CaseIterable, Sendable { case horizontal, vertical }
enum LayerCommand: Equatable, Sendable {
    case group, ungroup
    case order(LayerOrder), align(LayerAlignment), distribute(LayerAxis)
}
struct LayerEditResult: Equatable, Sendable {
    var document: DesignDocument
    var selection: Set<UUID>
    init(document: DesignDocument, selection: Set<UUID>)
}
enum LayerEditError: Error, Equatable {
    case invalidSelection, differentParents, lockedOrHidden, styledGroup, invalidGeometry
}
enum LayerEditing {
    static func canApply(_ command: LayerCommand, to document: DesignDocument,
                         pageID: UUID, selection: Set<UUID>) -> Bool
    static func apply(_ command: LayerCommand, to document: DesignDocument,
                      pageID: UUID, selection: Set<UUID>) throws -> LayerEditResult
}
```

命令是纯值变换，失败不修改输入。全部选中 ID 必须属于指定页；选中父子项时只处理最外层选中根。任一有效根或其祖先锁定/隐藏会阻止整个命令，不能静默过滤成子集。选中可编辑父容器时，其锁定/隐藏后代仍作为内容保留。

编组要求至少两个同父根；取消编组要求至少一个同父 group；重排要求至少一个同父根。对齐至少两个根、分布至少三个根，允许同页跨父容器。编组在父坐标中取旋转 frame 的包围盒，子层原点减去组原点，保留原 UUID、rotation 和子树。新组放在原最前选中层的位置，未选中项彼此顺序保持不变。取消编组将子层中心应用组的局部变换，累加旋转并保持尺寸；带 fill、stroke 或 opacity != 1 的组被拒绝，以免丢失合成外观。

叠放数组仍从底到顶。置顶/置底使用稳定分区，上移/下移让每段选中层跨过一个相邻未选中层；边缘无变化返回相同文档。对齐以所有选中根的页面轴向包围盒并集为目标；包围盒取变换后的 frame 四角，不包含描边。将页面位移通过父变换的逆矩阵换算为局部位移，因此支持旋转父容器。

分布按空间位置稳定排序，使相邻包围盒之间的间隙相等，固定排序首尾节点，允许负间隙；同坐标按原绘制顺序决胜。group 使用自身存储的 frame，本阶段没有整体缩放或子层变化后自动重算编组边界。

`canApply` 是不分配新 UUID、不编码的资格预检，检查选择、可编辑性、操作几何及编组的深度/节点数。它不保证字符串、路径或最终编码体积等全部格式限制通过。`apply` 验证输入并以 `DocumentCodec.encode` 验证结果；因此最终仍可能抛出 `DocumentCodecError`。UI 先结束活动输入，只在文档实际变化时提交一次历史事务，再应用返回的 selection；无效或无变化命令不新增文档历史。

## 框选、平移与移动吸附

```swift
struct SnapGuide: Equatable, Sendable {
    var start: CGPoint
    var end: CGPoint
    init(start: CGPoint, end: CGPoint)
}
struct MovementSnap: Equatable, Sendable {
    var translation: CGSize
    var guides: [SnapGuide]
    init(translation: CGSize, guides: [SnapGuide])
}
enum CanvasEditing {
    static func marqueeSelection(in page: DesignPage, rect: CGRect) -> Set<UUID>
    static func snapMovement(in page: DesignPage, selection: Set<UUID>,
                             translation: CGSize, tolerance: CGFloat) -> MovementSnap
    static func translating(_ document: DesignDocument, pageID: UUID,
                            selection: Set<UUID>, by delta: CGSize) throws -> DesignDocument
}
```

框选需要完整包含可见 frame 几何的页面轴向包围盒。group 是一个单位；frame 完全被包住时选容器，否则检查其孩子。隐藏/锁定祖先阻止整棵子树。祖先 clipping frame 使用实际变换后的凸四边形逐层求交，部分裁剪按剩余几何包围盒判断，完全裁剪的节点不选；group 的 clipsContent 不生效。这里使用 frame 几何，不判断 path 实际轮廓或描边。倒向拖动矩形会标准化；无效、无限或零面积框返回空。

平移使用页面坐标轴，先归一化最外层选中根，再通过父变换的逆矩阵线性部分换算局部位移。全部新原点有限且位于 ±1e9 范围后才批量应用，保留 ID、尺寸和子树；任一有效根或祖先锁定/隐藏时整体拒绝。空选择或有效零位移返回原文档；其他无效情况抛 `LayerEditError`。此接口不在每个拖动事件中编码整份文档，最终持久化仍须通过 `DocumentCodec`。

吸附将所选根的完整世界 frame 包围盒合并，再加输入 translation；参考节点使用裁剪后的可见 bounds，允许锁定可见参考，排除所选根、后代和全部祖先。两轴分别比较 min/mid/max 锚点，选绝对修正最小且不超过 tolerance 的匹配；同距按场景绘制顺序、参考锚点顺序、移动锚点顺序决胜。返回修正后的位移和最多两条页面坐标参考线，无匹配不生成线。无效参数或选择返回原 translation 与空 guides。

调用方必须传入手势起始页面及相对该快照的原始位移，避免累计误差；UI 用 `6 / zoom` 将屏幕点阈值转换为页面距离。Core 不持有吸附开关、视口、历史或临时选择状态。

## 画板拖放归属

```swift
enum ContainerEditing {
    static func dropTarget(in page: DesignPage, selection: Set<UUID>, at point: CGPoint) -> UUID?
    static func reparenting(_ document: DesignDocument, pageID: UUID,
                            selection: Set<UUID>, to targetID: UUID?) throws -> DesignDocument
}
```

`dropTarget` 返回指针所在的可编辑 frame。重叠时最上层子树优先，再查找最深 frame；测试真实变换后的矩形和祖先 frame 的裁剪，隐藏/锁定祖先阻断，所选根及后代不能成为目标。普通前景图形不会遮挡其容器资格。无效选择/点返回 nil；nil 也表示页面根，由调用方判定是否允许 drop。

`reparenting` 验证显式 ID 同页并归一化最外选中根。根及祖先必须可编辑；目标为同页 frame 或 nil，不能位于所选子树。每根最近的 frame 祖先等于目标时保持原父亲（包括 nil==nil），避免组内普通移动拆组；选择包含 frame 根时自动归属不执行。跨画板的根按原绘制顺序追加到目标最上方或页面根。

改归属以当前世界变换乘目标世界逆变换得到新局部旋转和中心，保持世界几何、尺寸、UUID 和子树。只修改值副本，完整结果通过 `DocumentCodec` 后返回，失败原子拒绝；错误复用 `LayerEditError` 及格式校验错误。调用方只在鼠标移动后的释放阶段调用，以最后成功应用位移的拖动点确定目标，并与位移共用一次历史；键盘微调、点击、创建和调整尺寸不调用此接口。

## 坐标与命中

```swift
enum SceneGeometry {
    static func localTransform(for node: DesignNode) -> CGAffineTransform
    static func worldTransform(id: UUID, in page: DesignPage) -> CGAffineTransform?
    static func hitTest(_ point: CGPoint, in page: DesignPage) -> UUID?
    static func traversal(in page: DesignPage) -> [DesignNode]
    static func cgPath(for path: VectorPath) -> CGPath
}
enum PathPointRole: String, Codable, CaseIterable, Sendable {
    case destination, control1, control2
}
enum PathHandleMode: String, Codable, CaseIterable, Sendable {
    case free, aligned, mirrored
}
struct PathPointReference: Equatable, Sendable {
    var commandIndex: Int
    var role: PathPointRole
}
struct PathGeometry: Equatable, Sendable {
    var frame: CGRect
    var path: VectorPath
}
enum PathEditing {
    static func geometry(points: [CGPoint], closed: Bool = false) throws -> PathGeometry
    static func makeNode(name: String, points: [CGPoint], closed: Bool = false,
                         style: NodeStyle? = nil) throws -> DesignNode
    static func appendLine(to point: CGPoint, in path: VectorPath) throws -> VectorPath
    static func insertLine(after commandIndex: Int, to point: CGPoint,
                           in path: VectorPath) throws -> VectorPath
    static func close(_ path: VectorPath) throws -> VectorPath
    static func replaceLineWithCubic(at index: Int, control1: CGPoint, control2: CGPoint,
                                     in path: VectorPath) throws -> VectorPath
    static func moveHandle(_ reference: PathPointReference, to point: CGPoint,
                           mode: PathHandleMode, in path: VectorPath) throws -> VectorPath
    static func togglingClosed(_ path: VectorPath) throws -> VectorPath
    static func reversed(_ path: VectorPath) throws -> VectorPath
    static func movePoint(_ reference: PathPointReference, to point: CGPoint,
                          in path: VectorPath) throws -> VectorPath
    static func removeCommand(at index: Int, from path: VectorPath) throws -> VectorPath
    static func removeCommands(at indices: Set<Int>, from path: VectorPath) throws -> VectorPath
    static func validate(_ path: VectorPath) throws
}
enum BooleanOperation: String, Codable, CaseIterable, Sendable {
    case union, intersection, subtraction, exclusion
}
enum BooleanEditing {
    static func combine(_ paths: [VectorPath], operation: BooleanOperation) throws -> VectorPath
}
enum BooleanLayerEditing {
    static func canApply(_ operation: BooleanOperation, to document: DesignDocument,
                         pageID: UUID, selection: Set<UUID>) -> Bool
    static func apply(_ operation: BooleanOperation, to document: DesignDocument,
                      pageID: UUID, selection: Set<UUID>) throws -> LayerEditResult
}
```

frame.origin 是父坐标中的位置，frame.size 是本地宽高。本地原点为 (0,0)。rotation 是角度制，向下为正的画布中正角度顺时针。变换是 `T(frame.origin) × T(center) × R(rotation) × T(-center)`；CoreGraphics 合成时子变换使用 `local.concatenating(parentWorld)`。绘制、导出、命中需使用这一规则；视图缩放和平移在世界坐标外单独处理。

traversal 是父先于孩子、每层从底到顶的完整绘制顺序，保留隐藏和锁定节点供图层面板使用。渲染时仍需按树维持祖先变换、可见性、透明度及裁剪。worldTransform 查找忽略可见/锁定状态，未找到返回 nil。

hitTest 输入页面世界坐标，从顶到底检查子树、孩子先于父节点，返回最深可选 UUID。隐藏或锁定祖先阻断整棵子树。clipsContent 仅在 frame 上生效，按 frame 本地矩形边界裁剪；不裁剪的父节点外仍可命中孩子。ellipse 按椭圆、rectangle 按圆角轮廓、path 按非零绕数填充和实际描边命中；路径描边可超出 frame。frame/group/text 按本地矩形命中。透明度与颜色 alpha 不作为编辑命中的可见性开关。描边使用 butt 端点、miter 连接与 miterLimit 10，UI 共享此设置。

## 历史与保存状态

```swift
struct DocumentHistory: Sendable {
    init(document: DesignDocument)
    var canUndo: Bool { get }
    var canRedo: Bool { get }
    var isEditing: Bool { get }
    mutating func begin(document: DesignDocument)
    @discardableResult mutating func commit(document: DesignDocument) -> Bool
    mutating func cancel() -> DesignDocument?
    mutating func undo(current: DesignDocument) -> DesignDocument?
    mutating func redo(current: DesignDocument) -> DesignDocument?
    mutating func markSaved(document: DesignDocument)
    func isDirty(_ document: DesignDocument) -> Bool
}
```

每次拖动/文本编辑开始时 begin，过程中直接改文档，结束 commit；一个事务形成一个撤销条目。重复 begin 保留首次起点。取消必须把 cancel 返回的原文档赋回 UI。无变化的 commit 返回 false 并保留 redo；有变化提交清空 redo。无事务的 commit 返回 false。活动事务期间 canUndo/canRedo 为 false，undo/redo 返回 nil；UI 应先结束或取消活动编辑。

init 将初始文档作为已保存快照。新建未命名空文档初始为干净；UI 如需提示未命名状态应单独管理 URL。只在 DocumentCodec.save 成功后调用 markSaved；保存不清空 undo。isDirty 比较当前完整值与最近成功保存快照，包含未提交的编辑；撤销回保存内容变干净，重做离开又变脏。即使手势中保存再取消，也依据实际已保存内容判断。没有条目时 undo/redo 返回 nil。快照使用 Swift 值语义/COW，目前没有历史长度上限。

## 原生包与验证

```swift
enum DocumentCodec {
    static let maximumDataBytes: Int       // 256 MiB，原生 document.json
    package static let maximumInputBytes: Int // 16 MiB，单个外部 JSON、SVG 或剪贴板输入
    static let maximumNodeCount: Int       // 50,000（全部页面合计，组件模板另有同额上限）
    static let maximumDepth: Int           // 64 (根节点深度 1)
    static let maximumPathCommands: Int    // 200,000 (全部节点合计)
    static let maximumPageCount: Int       // 128
    static let maximumStringBytes: Int     // 每个字符串 1 MiB UTF-8
    static func encode(_ document: DesignDocument) throws -> Data
    static func decode(_ data: Data) throws -> DesignDocument
    static func save(_ document: DesignDocument, to url: URL) throws
    static func load(from url: URL) throws -> DesignDocument
}
enum DocumentCodecError: Error, Equatable {
    case unsupportedFormat
    case unsupportedVersion(Int)
    case invalidContent(String)
    case limitExceeded(String)
}
```

`.opensketch` 为目录包，仅存 `document.json`（JSONEncoder，prettyPrinted + sortedKeys）。编码前验证全部值；解码先验证字节量及 JSON 嵌套上限（208，忽略字符串中的括号），再解码并验证树。保存先完成验证/编码，随后用 Foundation FileWrapper `.atomic` 写包替换，支持首次创建和覆盖。加载拒绝包/JSON 符号链接，先检查文件大小，再按 64 KiB 有界读取。错误由上述枚举、JSONDecoder 或 Foundation 文件错误抛出，UI 应呈现本地化错误。

拒绝未知格式、未知存储版本、空页面列表、重复 UUID（文档/页面/全部节点统一空间）、非法枚举/缺字段、叶节点 children、非法路径顺序、非有限数字。位置/路径坐标限定 ±1e9；节点宽高 0...1e7；页面宽高 0.1...1e7；旋转 ±1e9 度；字号 0.1...1e5；描边宽 0...1e5；圆角 0...1e7；颜色/透明度 0...1。路径非空时必须以 move 开始，close 后的新段须另起 move。

M5.6.1 保持内存模型 v1。含组件定义且存在重复位图的文档由 DocumentCodec 写出存储版本 2，顶层 imageResources 数组按首次出现顺序保存 Base64，图片 data 为从零开始的资源索引。读取时检查索引并还原值模型。其它文档仍写 v1。旧版应用不能读 v2，请保留原件。两种格式都限制为 256 MiB，位图按引用展开后的累计字节不超过 1 GiB，路径命令预算和 UUID 唯一性仍跨所有模板及页面共享。

## Sketch 元数据

```swift
struct SketchMetadata: Codable, Equatable, Sendable {
    var version: Int
    var appVersion: String
    var build: Int
    var compatibilityVersion: Int
    static func decode(_ data: Data) throws -> SketchMetadata
}
```

decode 只接受原始 `meta.json` 数据，最大 1 MiB；四个字段必须分别存在，数值为非负整数，appVersion 非空且最多 256 UTF-8 字节。额外字段忽略。此 API 不解压 ZIP、不导入可编辑图层；UI 必须明确标记“仅元数据检查”。

## 验证命令

```sh
swift test
```

自动测试验证核心状态、树操作、变换、命中、持久化及元数据。macOS 15 是部署目标；测试运行在当前 Apple silicon Mac，不代表已在 macOS 15 系统实机验收。
