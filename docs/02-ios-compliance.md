# ALH Pro iOS 版合规落地清单

> 前提：样式照开源原版、只适配 iOS 端，加上青棠标识与 GitHub 标识（QuinnTangO）。
> 上游：[AlLHHH/ALH-Pro-Mobile](https://github.com/AlLHHH/ALH-Pro-Mobile)，GPL-3.0。
> 本清单为工程合规整理，不构成法律意见；上架前建议由律师复核授权文本。

## 1. 四条分发路径

### 1.1 TestFlight

- 内部测试（自己团队成员）：可执行。仍在 TestFlight 说明与 App 内关于页放源码仓库链接与许可证声明，按分发来合规，不靠“只是测试”豁免。
- 外部测试（公开链接 / 外部人员）：本质与 App Store 相同，是经 Apple 条款与签名体系向第三方分发。GPL-3.0 第 10 条禁止对接收者施加额外限制，Apple 使用规则、DRM 与签名锁定与之有摩擦，公开源码也消除不了这一层。
- 可执行路径：开放外部 TestFlight 前，先取得原作者书面附加许可或商业双授权，文本明确覆盖 TestFlight / App Store 分发；拿不到则只做内部测试，公开分发走自签与开源仓库两条。

### 1.2 App Store

摩擦点：

- Apple 条款对复制、再分发、修改的限制 vs GPL-3.0 第 10 条“不得附加限制”
- 签名锁定 vs GPL-3.0 第 6 条安装信息要求
- 实践先例：VLC 曾因此被 App Store 下架，靠重新授权才回来

可执行路径三选一：

1. 向原作者取得商业双授权 / 书面附加许可（渠道见上游 `TRADEMARK_AND_COMMERCIAL.md`，官方 QQ 群 767832870）。授权文本须明确：允许经 App Store 条款分发、是否可闭源、商标是否可用。
2. 不使用上游 GPL 代码，只用宽松许可的模型与组件（Real-ESRGAN BSD-3、RIFE / Real-CUGAN MIT、ncnn BSD-3、LSDIR CC-BY-4.0）自研 iOS 实现；样式相近但不复制代码与官方视觉。
3. 放弃 App Store，公开分发走自签 IPA + 开源仓库。

注意：自定义 EULA 写“GPL 优先”解决不了 Apple 平台规则本身，不能作为合规依据。

### 1.3 自签（IPA 侧载）

- 可执行且 GPL 友好：IPA 与对应源码同页免费提供，附声明页，不加任何额外限制，接收者可自行再分发。
- 附构建与自签说明：Xcode 打开工程、用自己的 Apple ID 签名、Bundle ID 可改、模型文件位置与哈希，让接收者能装上自己修改的版本。
- 不要用企业证书对外分发冒充自签。

### 1.4 开源仓库发布

- 最稳妥：公开仓库保持 GPL-3.0，Release 中二进制与源码包同放，源码免费、同一地点可取。
- 每个发布版本打 tag，tag 源码与该版本二进制一一对应，构建脚本、模型获取方式与哈希齐全。

## 2. 青棠标识与改名

### 放置位置

- App 内：设置 → 关于与开源声明页顶部；首页页脚小字亦可；启动图不用原官方视觉
- 仓库：README 顶部、Release 说明

### 建议文案

> 本应用由青棠做 iOS 适配与维护，GitHub：QuinnTangO（github.com/QuinnTangO）。它是基于开源项目 ALH-Pro-Mobile（作者 AlLHHH，GPL-3.0）的第三方派生版本，非官方版，未获原作者背书。对应源码：[仓库链接]

英文版同步放置，方便审核与海外用户：

> iOS adaptation maintained by 青棠 (Qingtang), GitHub: QuinnTangO (github.com/QuinnTangO). This is a third-party derivative of the open-source project ALH-Pro-Mobile by AlLHHH, licensed under GPL-3.0. It is not an official release and is not endorsed by the original author. Corresponding source: [repository URL]

### 声明页内容

- 原项目名称、作者 AlLHHH、原仓库链接、GPL-3.0 全文或链接、本版修改说明与日期
- 模型与组件逐项：名称、作者、许可证、项目链接
  - Real-ESRGAN / ncnn / Kvazaar：BSD-3-Clause（保留版权声明，不得以作者名义背书）
  - RIFE / Real-CUGAN / SkiaSharp / .NET·MAUI：MIT（保留版权与许可文本）
  - LSDIR compact：CC-BY-4.0（署名 Philip Hofmann，注明做了 ncnn 转换）
  - ALH Frame 原生内核 / ReLinker：Apache-2.0（保留 NOTICE 与许可文本）
  - Flutter：BSD-3-Clause
- 若引入 FFmpegKit：使用 LGPL-3.0 的非 `-gpl` 变体，优先动态 framework，声明页给出 FFmpegKit / FFmpeg 源码与构建配置链接；静态链接时提供可重链接材料；避免 `-gpl` 变体（编解码器专利另行评估）
- 声明页可沿用并更新上游 `THIRD_PARTY_NOTICES.md` 与 `LICENSES/`，根目录文本见本仓库 `NOTICE` 与 `THIRD_PARTY_NOTICES.md`

### 改名避让（上游商标文件明文要求）

不得使用：

- 「ALH Pro」「ALH Pro 手机版」「ALH Pro Mobile」名称
- 黑底白字粗圆体「AP」图标、官方启动图与配套视觉
- 官方赞赏码图片（`zanshang.jpg`）与收款入口，必须移除
- Bundle ID 不得复用 `com.alhhh.alhpro`

名称方向：青棠自有品牌 + 功能词，如「青棠帧境」「青棠超分」「Qingtang FrameLab」。副标题可作事实性说明“基于 ALH-Pro-Mobile 的 iOS 适配版”，但主名称与图标必须是自己的。

图标方向：青棠叶形 / 帧格元素自绘，避免 AP 字母组合与黑底白字圆体风格。

## 3. 源码公开义务

- 仓库：公开仓库即对应源码所在地；README 写清上游、修改点、构建步骤、模型来源与哈希
- 对应源码范围：iOS 头工程、C# 服务层改动、ncnn wrapper 与 iOS 构建脚本、模型 param/bin 或可复现的获取脚本、FFmpeg / Kvazaar 的补丁与构建配置；私钥证书不公开，以自签说明替代
- 修改声明：改动文件保留原版权声明，新增青棠版权行；CHANGELOG 按版本记录修改内容与日期；整体衍生作品以 GPL-3.0 发布，不加额外限制
- 时机：二进制发出的同时源码可取，不事后补；旧版本 tag 永久保留

## 结论

内部 TestFlight、自签、开源仓库现在即可合规开工；外部 TestFlight 与 App Store 的前提是先取得作者书面授权，或改走宽松许可组件自研路线。
