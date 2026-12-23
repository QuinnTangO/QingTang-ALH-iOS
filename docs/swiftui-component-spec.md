# SwiftUI 四页组件规格与 DesignTokens

> 依据：docs/ui-mapping-spec.md（已验收修订版）。样式照开源移动版 AlLHHH/ALH-Pro-Mobile 复刻，只适配 iOS，iPhone 为主。
> 用途：藤田总集成落地参考。尺寸/字号/圆角/动效数值为移动版复刻值；颜色为语义令牌，精确色值需按移动版截图取色确认（标「待取色」处不得当原版色值使用）。
> 标识：青棠 / GitHub QuinnTangO，位置见第 5 节。App 名称、图标、Bundle ID 须改名（GPL-3.0 + 商标保留）。

## 1. DesignTokens 数值表

### 1.1 间距与布局（pt）

| Token | 值 | 用途 |
|---|---|---|
| page.horizontalPadding | 16 | 主体左右边距 |
| page.maxContentWidth | 640 | 内容最大宽居中（iPad/横屏） |
| page.bottomReserve | 102 | 滚动底部预留（不含安全区，实际 = 102 + safeAreaBottom） |
| brand.horizontalPadding | 18 | 顶部品牌行左右边距 |
| brand.topPadding / bottomPadding | 7 / 8 | 品牌行上下边距（另加 safeAreaTop） |
| card.spacing | 12 | 卡片间距 |
| card.paddingH / paddingV | 16 / 14 | 卡片内边距（无标题卡 paddingV 7） |
| row.minHeight | 44 | 选项行/开关行最小点击高 |
| row.labelValueSpacing | 12 | 标签与控件间距 |
| dock.height | 64 | 悬浮胶囊底栏高 |
| dock.horizontalMargin | 14 | 底栏左右边距 |
| dock.bottomMargin | 12 | 底栏距安全区底 |
| dock.maxWidth | 420 | 底栏最大宽 |
| dock.itemIconSize | 22 | 底栏图标 |
| dock.itemSpacing | 4 | 图标与标签间距 |
| importList.maxHeight | 215 | 已选列表最高，超出内滚动 |
| importRow.thumbnail | 44×44 | 列表缩略图，圆角 10 |
| importEmpty.iconCircle | 64 | 空状态圆形浅底直径，内图标 28 |
| sheet.rowCornerRadius | 16 | 底部面板选项行圆角 |
| button.primaryHeight | 52 | 开始处理按钮高 |
| progress.height | 8 | 进度条高，圆角 4 |
| touch.minTarget | 44×44 | 所有可点元素最小点击区 |

### 1.2 圆角（pt）

| Token | 值 | 用途 |
|---|---|---|
| radius.card | 20 | 所有卡片 |
| radius.dock | 32（全胶囊） | 悬浮底栏 |
| radius.dockSelection | 26（全胶囊） | 底栏选中胶囊，高 52 |
| radius.segmented | 999（全胶囊） | 分段胶囊条与选中块 |
| radius.sheet | 28（顶部） | 底部面板 |
| radius.sheetRow | 16 | 面板选项行 |
| radius.button | 16 | 开始处理/双按钮 |
| radius.thumbnail | 10 | 缩略图 |
| radius.badge | 999 | 版本徽标/状态徽标 |

### 1.3 字号与字重（pt，支持动态字体缩放，基准值如下）

| Token | 值 | 用途 |
|---|---|---|
| font.brandTitle | 23 semibold/bold | 顶部应用名 |
| font.cardTitle | 17 semibold | 卡片标题 |
| font.rowLabel | 15 regular | 选项行/开关行标签 |
| font.rowValue | 15 regular | 行右侧值（次级色） |
| font.segmented | 14 medium | 分段胶囊文字 |
| font.dockLabel | 11.5 medium | 底栏标签 |
| font.importTitle | 17 semibold | 「选择图片/视频」「已选 N 个」 |
| font.importHint | 13 regular | 批量提示/文件大小（次级色） |
| font.buttonPrimary | 17 semibold | 开始处理 |
| font.processingStatus | 14 regular | 处理中状态文案 |
| font.processingMeta | 13 regular | 输出规格/速度（次级色） |
| font.log | 12 monospaced | 运行日志正文 |
| font.footerBrand | 15 semibold | 设置页脚「青棠」 |
| font.footerLink | 14 regular | 页脚 QuinnTangO |
| font.launchBrand | 13 regular | 启动页「青棠 · QuinnTangO」小字 |
| font.sheetTitle | 17 semibold | 底部面板标题 |
| font.sheetRow / sheetSubtitle | 15 / 13 | 面板行主标题/模型原名副标题 |

### 1.4 颜色语义令牌（待取色确认）

| Token | 浅色建议 | 深色建议 | 用途 |
|---|---|---|---|
| color.background | #F2F2F7 | #000000 | 页面底 |
| color.card | #FFFFFF | #1C1C1E | 卡片面 |
| color.cardElevated | #FFFFFF | #2C2C2E | 面板行/浮层 |
| color.primaryText | #1C1C1E | #FFFFFF | 主文字 |
| color.secondaryText | #6E6E73 | #98989F | 次级文字 |
| color.accent | 待取色 | 待取色 | 选中胶囊/开关开/主按钮/进度条 |
| color.accentSoft | accent 12% | accent 20% | 空状态图标圆底/选中行浅底 |
| color.separator | #E5E5EA | #38383A | 行分隔线 |
| color.dockSurface | 白 72% + blur | 黑 55% + blur | 液态玻璃底栏（关玻璃时用 card 实色） |
| color.dockSelection | accentSoft 或白 90% | 白 16% | 选中胶囊面（待取色） |
| color.destructive | #FF3B30 | #FF453A | 清空/停止/删除 |
| color.success | #34C759 | #30D158 | 完成状态 |
| color.warning | #FF9500 | #FF9F0A | 提示卡图标 |

说明：accent 与选中态色值必须对照移动版四页截图取色后回填本表；回填前用系统蓝占位，不得发布。

### 1.5 动效

| Token | 值 | 用途 |
|---|---|---|
| motion.cardExpand | spring(response 0.34, damping 0.86) | 卡片展开/收起，约 340ms，可关 |
| motion.segmentedSlide | spring(response 0.30, damping 0.85) | 分段选中胶囊滑动 |
| motion.dockDrag | 跟手拖动，松手 spring(response 0.32, damping 0.85) 吸附最近项 | 底栏选中胶囊拖动切换 |
| motion.sliderBounce | 滑杆端点回弹，可关 | 滑杆行 |
| motion.launch | 标记呼吸放大 1.0→1.06→淡出，总约 570ms | 启动页，不可延长 |
| motion.pageSwipe | 默认关 | 左右滑切页（设置可开） |
| motion.reduce | 系统减弱动态效果时全部降级为淡入淡出/无动画 | 玻璃、回弹、横滑、展开 |

处理中「削弱界面动效」开启时：暂停玻璃折射与回弹，只保留进度条动画。

### 1.6 阴影与描边

| Token | 值 | 用途 |
|---|---|---|
| shadow.card | y 1, blur 8, 黑 4%（浅）/ 无（深） | 卡片 |
| shadow.dock | y 8, blur 24, 黑 14% | 悬浮底栏 |
| stroke.hairline | 0.5，color.separator | 卡片/面板行描边（深色更明显） |

## 2. 全局组件规格

### 2.1 AppShell / 品牌行 + 悬浮胶囊底栏

- 结构：ZStack，底层 ScrollView 内容，顶层品牌行（随页固定，不滚动），底层悬浮 DockBar。
- 品牌行：HStack，左品牌标记 28×28（新标记）+ 应用名 font.brandTitle；右可放版本徽标（仅设置页）。避开灵动岛：顶部 = safeAreaTop + brand.topPadding。
- DockBar：高 64，左右 14，距底 safeAreaBottom + 12，最大宽 420 居中，全胶囊；液态玻璃开时半透明模糊 + 高光描边，关时实色 card 面。
- DockItem：图标 22 + 标签 11.5，选中态图标/标签 accent 色，未选 secondaryText；选中胶囊高 52 全胶囊，位于选中项下层，可按住左右拖动，松手吸附并切换页面；拖动中胶囊跟手、其余项图标轻微缩放（1.0/0.96）。
- 四项顺序固定：图片放大（photo 图标）、视频补帧（film/播放帧图标）、视频超分（sparkles/放大图标）、设置（gearshape）。图标用 SF Symbols，选中填充版、未选描边版。
- 切页：点按或拖动胶囊切换；页面横滑默认关，设置开启后 ScrollView 横向分页与底栏联动。
- 状态：当前页索引全局共享；其他工具处理中时对应 DockItem 右上角显示小圆点（accent，6pt）。

### 2.2 Card 容器

- 圆角 20，内边距横 16 纵 14，标题行 font.cardTitle；可展开卡标题右侧 chevron，展开动画 motion.cardExpand，设置「界面动画」关时无动画直切。
- 卡间距 12；页面首卡距品牌行 8。

### 2.3 SegmentedCapsule（分段胶囊条）

- 全胶囊容器，底色 accentSoft 或 separator 30%；选中块全胶囊 accent 色（或白面 + 阴影，待取色），文字选中白/主色、未选次级色；滑动动画 motion.segmentedSlide。
- 2–3 个短选项同行（标签左、胶囊右，胶囊宽随内容，最小段宽 56）；选项文字长或 4 项以上时标签在上、胶囊条整宽在下等分。
- 处理中锁定：整条禁用，透明度 0.5。

### 2.4 OptionRow + BottomSheet 选择（模型类）

- OptionRow：左标签 15，右当前值 15 次级色 + chevron；整行可点，高 ≥44。
- 点开 BottomSheet：顶部圆角 28，拖拽指示条，标题 17 semibold；选项行圆角 16，内边距横 14 纵 12，主标题 15 + 副标题 13 次级色（模型原名），选中行 accentSoft 底 + 右侧 checkmark accent；行间距 8；面板高随内容，最高屏幕 70%，超出滚动。
- 选择即关闭并回写参数，自动记住。

### 2.5 SwitchRow（开关行）

- 左标签 15，右系统 Toggle（tint accent）；整行可点切换；副标题可选 13 次级色（如后台保活说明）。
- 去重复帧卡为变体：开关在卡标题行右侧，卡体随开关展开/收起。

### 2.6 SliderRow（滑杆行）

- 左标签 15，中间滑杆，右数值 15 等宽数字（宽 56 右对齐）；步进吸附；端点回弹可关（设置「丝滑回弹」）；带重置的滑杆数值旁小重置图标。
- 滑杆轨道高 4，拇指 24 白面阴影；填充 accent。

### 2.7 ImportCard（导入卡）

- 空状态：整卡可点，高约 168；中央圆形浅底 64（accentSoft）+ 图标 28 accent；下方标题「选择图片/选择视频」17 semibold + 提示 13 次级色（批量提示文案照规格）；点按弹原生相册/文件选择。
- 读取中：图标换 ProgressView，标题「正在读取素材…」。
- 已选状态：标题行「已选 N 张图片/N 个视频」+ 右侧继续添加（plus 图标按钮）与清空（trash，destructive，二次确认）；列表最高 215 内滚动；行：缩略图 44 圆角 10 + 文件名 15 单行截断 + 大小 13 次级色 + 右侧移除 xmark 按钮；行高 56，分隔线 hairline 左缩进 60。
- 处理中锁定添加/移除/清空（透明度 0.5）。

### 2.8 StartButton（开始处理）

- 选中素材后出现在参数卡下方（无素材不渲染）；全宽，高 52，圆角 16，accent 填充，白字 17 semibold，左侧 play.fill 16；点按触感反馈；预检不通过时禁用并在上方显示原因文案 13 destructive/warning。

### 2.9 ProcessingCard（处理中卡）

- 标题行：工具名 17 semibold，右输出规格 + 速度 13 次级色（如「60 fps · 1.2×」）。
- 正文：状态文案 14（如「正在处理第 2/5 个…」）+ 进度条高 8 圆角 4 accent 填充 + 百分比 13 等宽。
- 按钮行：暂停/继续（次按钮，separator 底）与停止（destructive 描边/浅底）双按钮等宽，高 44，圆角 16，间距 12；停止二次确认。
- 完成态：状态文案换成功色 + checkmark，按钮行隐藏，显示「已保存到相册」与查看入口（如有）。

### 2.10 LogCard（运行日志卡）

- 标题「运行日志」+ 右「查看日志」按钮；正文 12 monospaced 次级色，最多显示 6 行可选中复制；查看日志推入二级页全文 + 分享/导出。

### 2.11 OtherTaskBanner（其他工具处理中提示卡）

- 本页顶部，accentSoft 底圆角 20，左 progress 小圈 + 文案「视频补帧正在处理中」15 + 右 chevron；整卡可点跳回运行页。

### 2.12 二级页导航

- 主题和样式、日志、协议、开源许可、更新详情：NavigationStack 推入，标题居中 17 semibold，左返回 chevron + 上级名；内容同样卡片流（边距 16，最大宽 640）。

## 3. 四页组件组装

### 3.1 图片放大页

顺序：OtherTaskBanner（条件）→ ImportCard（图片）→ Card「图片放大」→ Card「画面增强」（可展开）→ Card「输出」→ StartButton → ProcessingCard（条件）→ LogCard（条件）。

- Card「图片放大」行序：放大倍率 SegmentedCapsule（2×/3×/4×）；超分模型 OptionRow+BottomSheet（五模型，副标题原名）；模糊图智能修复 SegmentedCapsule（自动/固定缩放/关）；修复预缩比例 SegmentedCapsule（25%/50%/75%，仅固定缩放显示，展开动画）。
- Card「画面增强」行序：降噪 SegmentedCapsule（关闭/轻度/中度/强度，标签在上整宽）；清晰度/锐化/反锐化遮罩/去雾/细节/去模糊各 SliderRow 0–100。
- Card「输出」：输出格式 SegmentedCapsule（PNG/JPG）。

### 3.2 视频补帧页

顺序：OtherTaskBanner → ImportCard（视频）→ Card「视频补帧」→ Card「去重复帧」（标题开关）→ Card「输出」→ StartButton → ProcessingCard → LogCard。

- Card「视频补帧」行序：补帧倍率 SegmentedCapsule（2×/3×/4×）；补帧算法 SegmentedCapsule（RIFE/ALH Frame，可用时显示）；质量/模型 OptionRow 或 SegmentedCapsule（按算法切换，带说明弹窗 info 图标）；转场判定 SwitchRow；转场阈值 SliderRow 0–100（开启展开）。
- Card「去重复帧」：检测模式 SegmentedCapsule（智能检测/动漫模式/手动模式，标签在上）；智能→检测策略 SegmentedCapsule（均衡/激进/保守）；动漫→动漫节奏 OptionRow+BottomSheet（五档）；手动→手动算法 OptionRow+BottomSheet（四算法）+ 对应参数行（内容帧率 SliderRow 1–120 步进 0.1 / 帧差阈值+相似度+微动防线 SwitchRow / 变化判线+相似判线+重复比例 / 变化阈值）；相位自动对齐 SwitchRow（动漫或内容帧率采样时显示）。
- Card「输出」：导出质量 SegmentedCapsule（低/中/高/极高）。

### 3.3 视频超分页

顺序：OtherTaskBanner → ImportCard（视频）→ Card「视频超分」→ Card「输出」→ StartButton → ProcessingCard → LogCard。

- Card「视频超分」行序：放大倍率 SegmentedCapsule（2×/3×/4×）；超分模型 SegmentedCapsule（通用/动漫）；分块大小 OptionRow+BottomSheet（自动/128/256/384/512，副标题 px 方块）。
- Card「输出」：导出质量 SegmentedCapsule（低/中/高/极高）；保留音频 SwitchRow。

### 3.4 设置页

顺序：Card「支持开发者」（待定：改青棠标识卡或删除；原官方赞赏码必须移除）→ Card「后台保活」（仅通知权限 SwitchRow，iOS 降级）→ OptionRow「主题和样式」→ Card「处理设置」→ Card「存储与日志」→ Card「关于」→ 页脚青棠标识。

- 主题和样式二级页：主题 SegmentedCapsule（跟随系统/浅色/深色，标签在上）；界面动画/液态玻璃/丝滑回弹/左右滑动切换页面/显示运行日志/处理时削弱界面动效各 SwitchRow；系统减弱动态效果时回弹行置灰并注原因。
- Card「处理设置」：性能模式 SegmentedCapsule（保守/均衡/全速，标签在上）；推理设备 SegmentedCapsule（自动/GPU/CPU，只显示可用项）；处理时保持亮屏 SwitchRow。
- Card「存储与日志」：缓存占用只读行（标签+值）；清理缓存行（destructive，二次确认，任务中禁用）；查看/分享/导出日志行。
- Card「关于」行序：版本徽标行；检查更新行；不再提示更新 SwitchRow；更新详情行；官方Q群/官方网站/查看原仓库行（保留与否待定，保留须标注原作者出处）；iOS 版维护行（见第 5 节）；使用协议行；开源许可行；恢复默认设置行（destructive，二次确认，任务中禁用）。

## 4. 状态与交互通则

- 单任务模型：同时只跑一项；运行页参数与导入锁定，其他页可准备；DockItem 处理中圆点 + OtherTaskBanner 双提示。
- 参数自动记住（UserDefaults/AppStorage），恢复默认设置清参数但保留更新提醒选择与已导出文件。
- 所有开关/分段/选择即时生效并保存，无确认按钮；性能模式即时生效，推理设备下一次任务生效（行下小字说明）。
- 触感：分段切换/开关/底栏吸附轻触感，开始处理中触感，停止/清空警告触感。
- 无障碍：每行合并 VoiceOver 标签（名称+当前值），滑杆可调，底栏四项标签完整；动态字体放大时行高自适应、分段胶囊可换行或横滚。
- 深浅主题：跟随系统/浅色/深色三档，全部令牌双值，切换无闪烁。

## 5. 青棠标识组件（按规格三处）

1. LaunchView：居中新品牌标记 76 + 下方 12pt 间距小字「青棠 · QuinnTangO」font.launchBrand 次级色，不可点；动画 motion.launch 总约 570ms 不延长。
2. SettingsFooter：设置页关于卡之后居中，上下间距 20/8；第一行「青棠」font.footerBrand；第二行 GitHub 图标 18 单色 +「QuinnTangO」font.footerLink，整行可点跳 github.com/QuinnTangO；下方 8pt 间距小字 12 次级色原作者与 GPL-3.0 许可声明，与标识并列不覆盖。
3. AboutRow「iOS 版维护」：左标签「iOS 版维护：青棠」15，右值「QuinnTangO」15 次级色 + chevron，可点跳 GitHub；与原项目出处行分开。
- 工具页参数区、导入卡、底栏、处理中卡不加标识。GitHub 图标官方标记单色版 18–20pt，深浅自动反色，不作 App 图标/主视觉。

## 6. 待确认（落地前回填）

1. color.accent、选中胶囊面、深浅配色精确色值：按移动版截图取色回填 1.4。
2. 原生层默认值：图片超分模型、补帧算法/模型/质量、视频超分模型、性能模式、推理设备、保持亮屏、显示运行日志。
3. App 新名称、新图标、Bundle ID；支持开发者卡去留；官方链接保留与否；检查更新形态。
4. 底栏四项 SF Symbols 最终选型与移动版图标对照确认。
