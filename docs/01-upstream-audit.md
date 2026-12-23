# ALH Pro 上游仓库审计清单

> 审计对象：[AlLHHH/ALH-Pro-Mobile](https://github.com/AlLHHH/ALH-Pro-Mobile)
> 注意：仓库所有者是 **AlLHHH**（Al，小写 L），不是 AiLHHH；后者为 404。
> 核对版本：v1.1.0 / main（2026-12-23）

## 1. 技术栈

- 主应用：C# / .NET 8 MAUI，只配置了 `net8.0-android`，SkiaSharp 做图像处理
- 可选 UI：Flutter/Dart（`flutter_ui/`，只有 `android/` 和 `lib/`，没有 `ios/`）
- 原生层：C++，推理引擎为腾讯 ncnn，CPU + Vulkan 两条后端；自写 `ncnn_wrapper.cpp` 编成 Android `.so`，C# 经 `NcnnNative` 调用
- Android 7.0+（minSdk 24，targetSdk 34），单个 APK 含 ARM64 / ARMv7 / x86_64，v1.1.0 的 APK 为 149 MB
- 语言占比（GitHub 统计）：C# 约 90.6%，C++ 约 4.4%，Dart 约 0.7%

## 2. 模型

### 图片超分（`Assets/models/upx/`）

- Real-ESRGAN x4plus（大模型，v1.1.0 新增）
- Real-ESRGAN general x4 v3
- Real-ESRGAN animevideov3 x4
- Real-CUGAN up4x denoise3x
- LSDIR compact r3 x4（4xLSDIRCompactR3）

### 视频超分

复用上套模型逐帧处理，输出 2×，分块推理（分块大小自动 / 128–512 px，内存不足时自动缩小分块）。general / animevideov3 有 x2 的 param 变体，共用同一权重。

### 视频补帧（`Assets/models/video/`）

- RIFE 4.6
- ALH Frame 5.1：底层为 RIFE 4.13 flownet（rife-v4.13-lite），加项目自己的去重复帧与时间戳逻辑；ALH Frame 原生内核为纯 CPU 光流补帧

## 3. 许可证

- 仓库本体：**GPL-3.0**。可以商用和再分发，但必须遵守 copyleft：衍生作品同样以 GPL 发布并提供对应源码
- 模型与组件（以仓库 `THIRD_PARTY_NOTICES.md` 与 `LICENSES/` 为准）：
  - Real-ESRGAN 模型/算法、ncnn、Kvazaar：BSD-3-Clause
  - realesrgan-ncnn-vulkan / realcugan-ncnn-vulkan / rife-ncnn-vulkan 封装、RIFE、Real-CUGAN、SkiaSharp、.NET/MAUI：MIT
  - LSDIR compact 模型：**CC-BY-4.0**（作者 Philip Hofmann，须署名并注明转换）
  - ALH Frame 原生内核、ReLinker：Apache-2.0
  - Flutter：BSD-3-Clause
  - 若 iOS 版引入 FFmpegKit/FFmpeg：LGPL-3.0（非 `-gpl` 变体）；`-gpl` 变体为 GPL-3.0
- 商标单独限制（`TRADEMARK_AND_COMMERCIAL.md`）：「ALH Pro」「ALH Pro 手机版」「ALH Pro Mobile」名称、黑底白字粗圆体「AP」图标、官方启动图与视觉、官方赞赏码图片与收款入口均保留；fork 再分发必须改名、换图标、换包名（不得复用 `com.alhhh.alhpro`）、移除官方赞赏码，不得冒充官方或暗示背书
- 作者另提供商业 / 闭源双授权渠道（官方 QQ 群 767832870）
- iOS 特别注意：GPL-3.0 与 App Store 分发条款有已知摩擦，详见 `02-ios-compliance.md`

## 4. 模型文件大小（.bin 权重）

| 文件 | 大小 |
| --- | --- |
| realesrgan-x4plus.bin | 33.8 MB |
| realesr_general_x4v3.ncnn.bin | 2.32 MB |
| realesr_animevideov3_x4.ncnn.bin | 1.19 MB |
| realesr_cugan_up4x_denoise3x.ncnn.bin | 2.69 MB |
| lsdir_compact_r3_x4.ncnn.bin | 2.37 MB |
| rife46.bin | 10.1 MB |
| rife413_flownet.bin | 9.44 MB |

合计约 62 MB，与 149 MB 的多架构 APK 对得上。

## 5. Android 端实现方式

- 模型为 ncnn 的 `.param` + `.bin` 成对文件，随 APK assets 打包，首次运行复制到应用数据目录再加载
- 推理链路：C# 服务层 → 原生桥（`NcnnNative`）→ C++ ncnn wrapper（CPU/Vulkan），分块推理带重叠；自动模式校验 GPU 输出，失败回退 CPU
- 长任务跑 Android 前台服务，有进度通知，可暂停/停止
- 视频：`Android.Media` 硬件编解码；硬件撑不住目标尺寸时用 Kvazaar 软件 HEVC 兜底；容器与音频处理（AAC 直通、MP3/Opus/Vorbis 转 AAC、MKV/WebM）；Media3/ExoPlayer 预览；保留 VFR 时间戳，音频可保留或静音
- 补帧支持去重复帧后补帧、按容器时长指定输出帧率

## 6. iOS 复用与重写

### 可直接复用

- ncnn 模型文件（`.param`/`.bin`）本身
- 选模型、分块、去重复帧等算法逻辑
- 大量 C# 服务层逻辑
- Dart UI 代码（如走 Flutter 路线）

### 需要重写 / 重建

- 现在没有 iOS 目标：MAUI 工程只配 `net8.0-android`，`flutter_ui` 没有 `ios/`，两条路线都要新建 iOS 头
- 原生 `.so` 为 Android 构建，ncnn 与 wrapper 要为 iOS 重编；iOS 无 Vulkan，需改 ncnn 的 Metal 后端或 MoltenVK，GPU 路径性能重新验证
- Android 平台服务全部换 iOS 等价物：编解码与预览换 AVFoundation/VideoToolbox；前台服务、通知、存储权限按 iOS 规则重做；FFmpegKit 需换 iOS 构建（注意 LGPL 链接方式）
- 许可证与商标：GPL-3.0、改名要求、App Store 分发问题须在开工前定下来，见 `02-ios-compliance.md`
