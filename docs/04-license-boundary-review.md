# 合规收尾复核：LICENSES 清单、第三方声明对齐、反 Claude 与 GPL 边界

> 复核日期：2026-12-23。依据上游 AlLHHH/ALH-Pro-Mobile 的
> `THIRD_PARTY_NOTICES.md`、`TRADEMARK_AND_COMMERCIAL.md` 与 `LICENSES/`
> 实际文件逐项核对。本文件为工程合规整理，不构成法律意见。

## 1. LICENSES/ 全文清单

上游仓库 `LICENSES/` 实际只有三份：`CC-BY-4.0.txt`、`Flutter.txt`、
`ReLinker.txt`；其余许可全文散落在根目录 `LICENSE`（GPL-3.0）、
`THIRD_PARTY_NOTICES.md` 内嵌文本与 `Assets/Kvazaar-LICENSE.txt`。
本仓库汇入时补齐为：

| 文件 | 内容 | 对应组件 |
| --- | --- | --- |
| `LICENSE`（根目录） | GPL-3.0 全文 | 上游本体与整体衍生作品 |
| `ANTI-CLAUDE-LICENSE.md`（根目录） | 反 Claude 附加限制 | 青棠新写内容 |
| `LICENSES/LGPL-3.0.txt` | LGPL-3.0 全文 | FFmpegKit/FFmpeg（引入时） |
| `LICENSES/Apache-2.0.txt` | Apache-2.0 全文 | ALH Frame 内核、ReLinker |
| `LICENSES/BSD-3-Clause.txt` | BSD-3 条款 + 各组件版权行 | ncnn、Real-ESRGAN、Skia |
| `LICENSES/MIT.txt` | MIT 条款 + 各组件版权行 | RIFE、Real-CUGAN、ncnn-vulkan 封装、SkiaSharp、.NET/MAUI |
| `LICENSES/CC-BY-4.0.txt` | CC-BY-4.0 全文（取自上游） | LSDIR compact 模型 |
| `LICENSES/Flutter.txt` | Flutter BSD-3 全文（取自上游） | Flutter/Dart |
| `LICENSES/ReLinker.txt` | Apache-2.0 全文（取自上游） | ReLinker（Android 载入，iOS 通常不随包，保留备查） |
| `LICENSES/Kvazaar.txt` | Kvazaar 随包许可（取自上游 Assets） | Kvazaar HEVC 编码 |

汇入注意：BSD/MIT 两份为「条款全文 + 逐组件版权行」的合并文本，
满足保留版权与许可文本的要求；若藤田偏好一组件一文件，可按版权行拆分，
条款部分不变。

## 2. THIRD_PARTY_NOTICES 逐项对齐结果

与上游实际随包组件对照，结论如下：

- 一致：ncnn（BSD-3）、Real-ESRGAN（BSD-3）/ realesrgan-ncnn-vulkan
  （MIT）、LSDIR compact（CC-BY-4.0，署名 Philip Hofmann + 转换说明）、
  Real-CUGAN（MIT）/ realcugan-ncnn-vulkan（MIT）、RIFE 系列（MIT）、
  ALH Frame 内核（Apache-2.0）、SkiaSharp（MIT）/ Skia（BSD-3）、
  .NET/MAUI（MIT）、Flutter（BSD-3）、ReLinker（Apache-2.0）、
  Kvazaar（BSD-3，随包许可文件）。
- 模型文件口径修正：`rife413_flownet.bin` 上游声明为 5,319,056 B
  （约 5.1 MB）；v1.1.0 APK 官网标 156.2 MB。审计文档已另行更正。
- Android 版实际结构：Flutter/Dart 界面跑在 .NET MAUI 宿主上，
  原生库含 libncnn、librifewarp、libalhift、libalhhevc。
- 条件项（iOS 版引入才随包，声明中已标注「如引入」）：FFmpegKit/FFmpeg
  （LGPL-3.0 非 `-gpl` 变体，动态 framework 优先，附源码与构建配置；
  静态链接须提供可重链接材料）。上游 Android 版声明未列 FFmpegKit，
  iOS 版若改用 AVFoundation/VideoToolbox 完成容器与音频处理，可不引入，
  届时从声明中删去该项并同步删 `LICENSES/LGPL-3.0.txt` 的对应说明。
- Media3/ExoPlayer 为 Android 预览组件，iOS 版不随包，声明中未列，正确。
- 汇入后动作：iOS 工程定版依赖后，按最终 `Package.resolved` /
  NuGet / pubspec 依赖表再对一遍，新增依赖同步补声明与 LICENSES 全文，
  移除依赖同步删条目，避免声明与实际随包不一致。

## 3. 反 Claude 协议与 GPL 边界复核

复核结论：现文本边界成立，但有三条执行纪律必须守住，否则限制会被
GPL 规则架空或产生误称风险。

1. 适用对象必须可分割：限制只落在青棠享有权利的新写代码、文档、素材上。
   若青棠代码与上游 GPL 代码混写在同一文件、构成不可分割衍生作品，
   GPL-3.0 第 10 条禁止附加限制，该部分限制不成立，文本第 1.3 条已
   写明 GPL 优先。执行纪律：青棠新写文件单独成文件、标注青棠版权行，
   不与上游文件混写；对上游文件的修改只保留 GPL 声明与修改记录。
2. 不得借限制收回上游权利：上游代码与第三方模型组件的接收者权利
   不受本协议影响，文本第 1.2、4.3 条已写明。执行纪律：README 与
   发布说明不得出现「本项目禁止 Claude 使用」这类覆盖全仓库的表述，
   统一用插入段落的混合许可口径。
3. 混合许可口径一致：仓库整体不是 OSI 开源，README、NOTICE、发布页
   三处口径已统一（见 `03-license-notice-snippet.md`）。执行纪律：
   GitHub 仓库的 license 识别会显示 GPL-3.0，About 描述与 README
   首屏须同时出现混合许可说明，避免只看徽章误判为纯 GPL 开源。

其余条款复核无冲突：禁止主体含关联方、代理人与经第三方渠道提供的
Claude 服务；禁止行为含训练、蒸馏、RAG、间接获取；被许可人不得把
青棠部分喂给 Claude 处理；违反自动终止；中英文歧义以中文为准。
