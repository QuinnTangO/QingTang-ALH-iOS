# 第三方开源组件与模型许可声明（Third-Party Notices）

> 本文件为 iOS 派生版的建议文本，汇入仓库时请与实际随包组件逐项核对，
> 并把各许可证全文放入 `LICENSES/` 目录。分发源码或二进制时保留本文件与 `LICENSE`、`NOTICE`。

本应用由青棠做 iOS 适配与维护（GitHub：[QuinnTangO](https://github.com/QuinnTangO)），
基于开源项目 [ALH-Pro-Mobile](https://github.com/AlLHHH/ALH-Pro-Mobile)（作者 AlLHHH），
整体依据 **GNU General Public License v3.0（GPL-3.0）** 发布（全文见 [LICENSE](LICENSE)）。
本应用为第三方派生版本，非官方版，未获原作者背书；应用名称、图标与 Bundle ID 为本版自有，
官方赞赏码已移除（见 [NOTICE](NOTICE)）。

内置或依赖的第三方组件与模型，著作权归其各自作者所有，依各自许可使用与分发。

## 1. ncnn（推理框架）

- 项目：https://github.com/Tencent/ncnn
- 许可：BSD 3-Clause
- 版权：Copyright (C) Tencent

## 2. Real-ESRGAN 与 realesrgan-ncnn-vulkan（图片/视频超分模型）

- 项目：https://github.com/xinntao/Real-ESRGAN 、https://github.com/nihui/realesrgan-ncnn-vulkan
- 随包模型：`realesrgan-x4plus`、`realesr_general_x4v3`（含 video x2 param 变体）、`realesr_animevideov3_x4`（含 x2 param 变体）
- 许可：BSD 3-Clause（Real-ESRGAN 算法与权重）/ MIT（realesrgan-ncnn-vulkan 封装与转换）
- 版权：Xintao Wang 等 / nihui

## 3. 4xLSDIRCompactR3（轻量实景超分模型）

- 项目：https://github.com/Phhofm/models
- 随包模型：`lsdir_compact_r3_x4.ncnn.{param,bin}`
- 许可：Creative Commons Attribution 4.0 International（CC-BY-4.0），https://creativecommons.org/licenses/by/4.0/
- 版权：Copyright (c) Philip Hofmann（Phhofm）
- 修改说明：上游权重转换/封装为 ncnn `.param/.bin` 以便端侧推理，未修改算法与训练权重；本声明同时作为 CC-BY-4.0 要求的修改说明。使用不代表作者认可或背书，模型按“原样”提供。

## 4. Real-CUGAN 与 realcugan-ncnn-vulkan（超分模型）

- 项目：https://github.com/bilibili/ailab/tree/main/Real-CUGAN 、https://github.com/nihui/realcugan-ncnn-vulkan
- 随包模型：`realesr_cugan_up4x_denoise3x.ncnn.{param,bin}`
- 许可：MIT（Real-CUGAN 算法与权重 / realcugan-ncnn-vulkan 封装与转换）
- 版权：Copyright (c) 2022 bilibili / Copyright (c) 2019 nihui

## 5. RIFE 与 rife-ncnn-vulkan（视频补帧模型）

- 项目：https://github.com/hzwer/Practical-RIFE 、https://github.com/nihui/rife-ncnn-vulkan 、https://github.com/TNTwise/rife-ncnn-vulkan
- 随包模型：`rife46.{param,bin}`（RIFE v4.6）、`rife413_flownet.{param,bin}`（rife-v4.13-lite）
- 许可：MIT
- 版权：Zhewei Huang 等（Megvii Inc.）/ hzwer / nihui / TNTwise

## 6. ALH Frame（光流补帧原生内核）

- 说明：移动端原生光流补帧与帧级去重内核（上游标签 alhift-5.1）
- 许可：Apache License 2.0
- 版权：ALH-Frame 作者（AlLHHH）

## 7. FFmpegKit / FFmpeg（容器与音频处理，如 iOS 版引入）

- 项目：https://github.com/arthenica/ffmpeg-kit 、https://ffmpeg.org/
- 许可：LGPL-3.0（使用非 `-gpl` 变体时）；`-gpl` 变体为 GPL-3.0，本版应避免
- 合规要点：优先动态 framework 形式；声明页给出所用 FFmpegKit / FFmpeg 版本的源码与构建配置链接；静态链接时提供可重链接材料；保留 LGPL 与 GPL 全文

## 8. Kvazaar（HEVC 软件编码）

- 项目：https://github.com/ultravideo/kvazaar
- 许可：BSD 3-Clause
- 版权：Tampere University、ITU/ISO/IEC 及项目贡献者

## 9. SkiaSharp / Skia（图像处理）

- 项目：https://github.com/mono/SkiaSharp
- 许可：MIT（SkiaSharp）/ BSD 3-Clause（Google Skia）
- 版权：Microsoft Corporation / Xamarin / Google Inc.

## 10. .NET 与 .NET MAUI（如采用 MAUI 路线）

- 项目：https://github.com/dotnet/runtime 、https://github.com/dotnet/maui
- 许可：MIT
- 版权：.NET Foundation and Contributors / Microsoft Corporation

## 11. Flutter 与 Dart（如采用 Flutter 路线）

- 项目：https://github.com/flutter/flutter
- 许可：BSD 3-Clause（全文随 Flutter SDK 提供，汇入时放入 `LICENSES/Flutter.txt`）

## 12. ReLinker（Android 原生库载入，iOS 版通常不随包）

- 项目：https://github.com/KeepSafe/ReLinker
- 许可：Apache License 2.0


## 原生推理与内核补充（v0.3.0 起随包内置）

- **ncnn**（`ncnn.framework` / 静态 `libncnn.a`）：
  - 来源：https://github.com/Tencent/ncnn （官方 20261020 iOS Vulkan 预编译包）
  - 许可证：BSD-3-Clause，版权行见 `LICENSES/ncnn-LICENSE.txt`
- **MoltenVK**（静态 `libMoltenVK.a`）：
  - 来源：https://github.com/KhronosGroup/MoltenVK （v1.4.2 `MoltenVK-all.tar`）
  - 许可证：Apache-2.0，全文见 `LICENSES/MoltenVK-LICENSE.txt`
- **ALH Frame 光流补帧内核**（静态编译 `alhift` C++ 内核，`alhift-5.1+gcca8b3c2+abi2`）：
  - 来源：https://github.com/AlLHHH/ALH-Frame （与上游 Android `libalhift.so` 同源 commit，源码构建 ID 哈希完全一致）
  - 许可证：Apache-2.0，全文见 `LICENSES/ALHFrame-LICENSE.txt`，声明见 `LICENSES/ALHFrame-NOTICE.txt`
  - 按 Apache-2.0 第 4(d) 条与 NOTICE 要求在 App「设置 → 关于」页展示：
    `Based on ALH Frame by AlLHHH — https://github.com/AlLHHH/ALH-Frame`
- **RIFE 自定义采样层 `rife.Warp`**（`rife_warp_core.c` / `rife_warp_layer.cpp`）：
  - 来源：上游 `ALH-Pro-Mobile/Native/rife_warp`（源自 TNTwise/rife-ncnn-vulkan，Copyright (c) 2020 nihui；Practical-RIFE Copyright (c) 2021 hzwer）
  - 许可证：MIT（对应算法与 Warp 部分）；RIFE 模型权重见上游第三方声明与 BSD/MIT 许可说明
- **ncnn 超分与 RIFE 模型权重**（`.param` / `.bin`）：
  - 来源：上游 `AlLHHH/ALH-Pro-Mobile` 仓库 `Assets/models/`（固定 commit `87ffb29b283654d75426374f5ff3ccbe9f964ae0`，18 个文件经 `models/SHA256SUMS` 校验）
  - 各模型许可证：Real-ESRGAN 系列 BSD-3-Clause；Real-CUGAN BSD-3-Clause（见上游 THIRD_PARTY_NOTICES）；RIFE 权重遵循 Practical-RIFE 原许可；LSDIR Compact R3 CC-BY-4.0（上游已声明）；x4plus 沿用上游随包声明，详见 `THIRD_PARTY_NOTICES.md` 与上游说明
