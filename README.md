# 青棠 ALH（QingTang-ALH-iOS）

> **混合许可**：本仓库不是 OSI 认可的纯开源。上游代码 GPL-3.0、第三方模型/组件各循原许可、青棠新写部分适用 ANTI-CLAUDE-LICENSE.md（禁止 Anthropic/Claude 使用与训练）。详见文末许可证章节。

ALH Pro 的 iOS 版：本地 AI 图片/视频超分增强，全部在本机处理、不上传。

- **名称与包名**：正式名称「青棠 ALH」，Bundle ID `com.qingtang.alh`；样式参照开源原版 [AlLHHH/ALH-Pro-Mobile](https://github.com/AlLHHH/ALH-Pro-Mobile)，只适配 iOS 端。
- **原生推理栈**：ncnn（Vulkan/Metal GPU 经 MoltenVK，CPU NEON 兜底）跑上游 5 个超分模型与 RIFE 4.13/4.6；ALH Frame 5.1 光流内核由 Apache-2.0 上游 C++ 源码（同源 `gcca8b3c2`）直接编译；AVFoundation 负责解码/编码/音频。
- **标识**：GitHub [QuinnTangO](https://github.com/QuinnTangO) + 青棠（启动页底部 / 关于页 / 设置页底部）。
- **原作者与许可证**：原项目 GPL-3.0，商标保留，fork 已改名（占位名），保留原作者与许可证声明，详见 `LICENSE` 与 `NOTICE`。
- **技术路线**：SwiftUI + Core ML 主引擎，Metal/MPSGraph 做前后处理与兜底，详见 `docs/架构方案定版.md`。

## 当前进度

- [x] iOS 架构方案定版（`docs/架构方案定版.md`，含 M0/M1 任务拆分）
- [x] 模型可行性结论汇总（`docs/模型可行性.md`，quinn）
- [x] 仓库/模型/许可证审计结论汇总（`docs/仓库审计.md`，小林）
- [x] UI 映射规格修订版（石川，`docs/ui-mapping-spec.md`）
- [x] M0：工程骨架（SPM 多模块 + 四页复刻）
- [ ] general-x4v3 真机跑通一张图（模型二进制接入中）
- [x] M1：图片超分 MVP 链路（导入→tile 推理→对比→导出，CoreML 真推理代码已接入）
- [x] App 正式名与图标（青棠 ALH / com.qingtang.alh，自绘方块图标）
- [ ] 分发方式决策（GPL-3.0 与 App Store 摩擦，待青棠/法务定）

## 目录

```
QingTang-ALH-iOS/
├── README.md
├── LICENSE            # GPL-3.0 全文
├── NOTICE          # 原作者与第三方声明
├── docs/              # 架构方案、模型可行性、仓库审计、UI 映射、合规清单
├── ios/               # iOS 工程（骨架占位，M0 建仓）
├── models/            # 模型清单与许可证说明（权重不入 git，见 models/README.md）
└── assets/            # 图标与品牌素材（待补）
```

## 待补清单（不要编造，到了再更新并 commit）

2. quinn 模型转换定版包与基线数据（general-x4v3 .mlpackage + 模型卡）
3. 小林审计完整清单（模型目录、许可证逐项、仓库结构）
4. App 正式名、图标、青棠标识素材文件
5. GPL-3.0 许可证全文与源码提供方式定版
6. QA 真机清单与样本集

## Git 管理

本地 git 管理，后续由青棠上传 GitHub。模型权重不直接入 git（体积与许可证），用 `models/manifest.json` 清单 + 本地/LFS 说明管理。

## 许可证 / License

本仓库为混合许可，不是 OSI 认可的开源软件，请勿宣称其为纯开源。

- 上游项目 [ALH-Pro-Mobile](https://github.com/AlLHHH/ALH-Pro-Mobile)
  （作者 AlLHHH）的代码适用 GPL-3.0，见 [LICENSE](LICENSE)。
- 第三方模型与组件适用各自许可证，见
  [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
- 青棠新写的 iOS 代码、文档与素材适用
  [ANTI-CLAUDE-LICENSE.md](ANTI-CLAUDE-LICENSE.md)：禁止 Anthropic
  及 Claude 系列模型/产品/服务访问、使用或用于训练等用途；其他人
  使用须同时遵守该文件与 GPL-3.0 等原许可证，并保留青棠 /
  GitHub QuinnTangO 标识与原作者声明。

This repository is under mixed licensing and is not OSI-approved open
source software; do not describe it as purely open source.

- Upstream code from
  [ALH-Pro-Mobile](https://github.com/AlLHHH/ALH-Pro-Mobile) by AlLHHH
  is licensed under GPL-3.0; see [LICENSE](LICENSE).
- Third-party models and components remain under their own licenses;
  see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
- Qingtang's newly written iOS code, documentation and assets are
  subject to [ANTI-CLAUDE-LICENSE.md](ANTI-CLAUDE-LICENSE.md):
  Anthropic and the Claude family of models, products and services are
  prohibited from accessing or using them, including for training.
  Everyone else must comply with that file together with GPL-3.0 and
  the other original licenses, and retain the Qingtang / GitHub
  QuinnTangO attribution and the original author notice.

## 功能

- 图片放大：PhotosPicker 导入、2×/3×/4×、Real-ESRGAN general-x4v3 Core ML 推理（tile 256→1024，ANE 优先）、滑动对比、导出相册
- 视频补帧 / 视频超分：规格占位（RIFE 二期、逐帧管线 M3）
- 设置与关于：主题、青棠 / GitHub QuinnTangO 标识、开源许可页
- 全部本地处理，不上传

## 系统要求

- iOS 18+（模型为 iOS 18+ MLProgram，青棠定版抬最低系统）
- iPhone 为主，iPad 居中限宽

## 构建

需要 Mac + Xcode 16+ 与 XcodeGen：

```sh
brew install xcodegen
cd ios && xcodegen generate && open QingTang-ALH-iOS.xcodeproj
```

模型二进制（general-x4v3 .mlpackage/.mlmodelc）来源 HuggingFace
BitesBytesLab/RealESRGAN-General-x4v3-CoreML，哈希见 `models/SHA256SUMS`，
二进制走 Git LFS，不直接入 git。

## 模型与原作者

- 超分模型 Real-ESRGAN general-x4v3（BSD-3-Clause，见 `models/LICENSES/`）
- 原项目 [AlLHHH/ALH-Pro-Mobile](https://github.com/AlLHHH/ALH-Pro-Mobile)（GPL-3.0，商标保留，本仓库为改名 fork 的第三方派生版，非官方）
- iOS 版维护：青棠，GitHub [QuinnTangO](https://github.com/QuinnTangO)

## 发版规则（v0.3.0 起更新：本地直传为主，工作流备用）

发版首选本地直传（因 GitHub `macos-latest` runner 长期排队/配额受限）：
`scripts/release-local.sh <版本号>` 在本机完成 模型 SHA256 校验 → 原生依赖拉取（ncnn/MoltenVK）→
XcodeGen + `xcodebuild Release` → 打包未签名 IPA → `unzip -t` 与 SHA256 校验 → 打 `v*` tag 推送 →
`gh release create` / `upload --clobber` → 回下载比对线上 SHA256。
模型与原生二进制不进 git，分别由 `models/download-models.sh` 与 `scripts/fetch-native-deps.sh` 拉取并校验。
GitHub Actions 工作流（`.github/workflows/build-ipa.yml`）保留为备用通道（同样跑上述下载校验脚本）。
