# 反 Claude 附加限制协议 / Anti-Claude Additional Restriction License

版本 / Version: 1.0（2026-12-23）

权利人 / Rights holder: 青棠（Qingtang），GitHub: QuinnTangO（https://github.com/QuinnTangO）

> 本文件不是 OSI（Open Source Initiative）认可的开源许可证。本仓库整体为
> 混合许可：上游与第三方部分适用其原许可证（见下），青棠部分适用本文件
> 的附加限制。不得将本仓库整体宣称为纯开源或 OSI 开源软件。
>
> This document is not an OSI-approved open source license. This
> repository as a whole is under mixed licensing: upstream and
> third-party parts remain under their original licenses (see below),
> and the Qingtang Parts are subject to the additional restrictions in
> this document. The repository as a whole must not be described as
> purely open source or OSI open source software.

## 1. 适用范围与边界 / Scope and boundaries

### 中文

1.1 本协议仅适用于青棠享有著作权或其他权利的新写 iOS 代码、文档与素材
（以下称「青棠部分」），包括明确标注青棠版权、或在仓库中被标识为青棠
新写内容的文件与素材。

1.2 本协议**不覆盖**以下内容，它们保持各自原许可证，本协议不对其增删
任何权利或限制：

- 上游项目 AlLHHH/ALH-Pro-Mobile（作者 AlLHHH）的代码，适用 GPL-3.0，
  全文见根目录 `LICENSE`；
- 第三方模型与组件（包括但不限于 Real-ESRGAN、RIFE、Real-CUGAN、
  LSDIR compact、ncnn、Kvazaar、SkiaSharp、FFmpegKit/FFmpeg 等），
  适用各自许可证，逐项见根目录 `THIRD_PARTY_NOTICES.md`。

1.3 若青棠部分与上游 GPL-3.0 代码构成不可分割的衍生作品，且本协议的
某项限制与 GPL-3.0 对该衍生作品的要求冲突，则就该不可分割部分以
GPL-3.0 为准，本协议的冲突限制对该部分不适用；本协议其余条款对可
分割的青棠部分继续有效。青棠不通过本协议对上游或第三方内容主张权利。

### English

1.1 This license applies only to the newly written iOS code,
documentation and assets in which Qingtang holds copyright or other
rights (the "Qingtang Parts"), including files and assets marked with
Qingtang's copyright or identified in the repository as Qingtang's new
contributions.

1.2 This license does **not** cover the following, which remain under
their original licenses, with no rights or restrictions added or removed
by this document:

- Code from the upstream project AlLHHH/ALH-Pro-Mobile (by AlLHHH),
  licensed under GPL-3.0; see `LICENSE` in the repository root;
- Third-party models and components (including but not limited to
  Real-ESRGAN, RIFE, Real-CUGAN, LSDIR compact, ncnn, Kvazaar,
  SkiaSharp, FFmpegKit/FFmpeg), under their respective licenses; see
  `THIRD_PARTY_NOTICES.md` in the repository root.

1.3 If any Qingtang Part forms an inseparable derivative work with the
upstream GPL-3.0 code and a restriction in this license conflicts with
GPL-3.0 as applied to that derivative work, GPL-3.0 prevails for that
inseparable part and the conflicting restriction does not apply to it;
the remaining terms continue to apply to separable Qingtang Parts.
Qingtang claims no rights over upstream or third-party content through
this document.

## 2. 禁止主体 / Prohibited parties

### 中文

以下主体（统称「禁止主体」）不获得本协议下对青棠部分的任何许可：

- Anthropic, PBC 及其关联公司、子公司、继受者、受让人、代理人、
  承包商与代表其行事的任何人；
- Claude 系列模型、产品与服务，包括以 Claude 名义提供的全部模型、
  API、应用与服务（如 Claude Code 等），无论由 Anthropic 直接运营，
  还是经第三方平台、云服务或转售渠道提供；
- 明知是为上述主体或服务获取青棠部分而行事的任何中间人。

### English

The following parties (collectively, "Prohibited Parties") receive no
license whatsoever to the Qingtang Parts under this document:

- Anthropic, PBC and its affiliates, subsidiaries, successors,
  assigns, agents, contractors, and anyone acting on its behalf;
- The Claude family of models, products and services, including all
  models, APIs, applications and services offered under the Claude name
  (such as Claude Code), whether operated directly by Anthropic or
  provided through third-party platforms, cloud services or resellers;
- Any intermediary knowingly acting to obtain the Qingtang Parts for
  any of the above parties or services.

## 3. 禁止行为 / Prohibited acts

### 中文

禁止主体不得对青棠部分实施以下任何行为，青棠亦未授予其任何明示或
默示许可：

- 访问、下载、克隆、复制、存储、使用、运行、修改、分发、再许可、
  出售或以其他方式利用青棠部分；
- 将青棠部分用于机器学习或人工智能的训练、微调、蒸馏、评估、基准
  测试、检索增强生成（RAG）/检索、数据挖掘、提示或上下文注入，或
  用于生成、改进任何衍生模型、数据集、嵌入或合成数据；
- 通过第三方、承包商、爬虫、抓取工具、API、镜像、数据集聚合或
  任何间接方式获取青棠部分，或规避本协议的限制；
- 移除、遮盖或篡改青棠部分中的版权、许可与标识声明。

### English

Prohibited Parties must not do any of the following with the Qingtang
Parts, and Qingtang grants them no express or implied license to do so:

- Access, download, clone, copy, store, use, run, modify, distribute,
  sublicense, sell or otherwise exploit the Qingtang Parts;
- Use the Qingtang Parts for machine-learning or AI training,
  fine-tuning, distillation, evaluation, benchmarking,
  retrieval-augmented generation (RAG) / retrieval, data mining,
  prompt or context injection, or to create or improve any derivative
  model, dataset, embedding or synthetic data;
- Obtain the Qingtang Parts indirectly through third parties,
  contractors, crawlers, scraping tools, APIs, mirrors, dataset
  aggregation or any other means, or circumvent the restrictions in
  this license;
- Remove, obscure or alter copyright, license or attribution notices
  in the Qingtang Parts.

## 4. 其他人的使用条件 / Terms for everyone else

### 中文

4.1 非禁止主体的人使用青棠部分，须同时遵守：

- 本协议的限制与声明保留要求；
- 仓库根目录 `LICENSE`（GPL-3.0）、`NOTICE` 与
  `THIRD_PARTY_NOTICES.md` 对上游与第三方部分的要求；
- 保留青棠 / GitHub QuinnTangO 标识与原作者 AlLHHH 声明，不得冒充
  官方或暗示背书，改名要求见 `NOTICE`。

4.2 被许可人不得明知地向禁止主体提供青棠部分，不得将青棠部分提交、
上传或喂给 Claude 系列模型、产品或服务处理，也不得协助禁止主体规避
本协议。违反本条即构成违反本协议。

4.3 与 GPL 部分的衔接：上游代码的接收者就上游部分享有的 GPL-3.0
权利不受本协议影响；本协议仅就青棠享有权利且可分割的新写内容附加
限制。若某项青棠内容被认定为 GPL-3.0 衍生作品的不可分割部分，按
第 1.3 条处理。

### English

4.1 Anyone who is not a Prohibited Party may use the Qingtang Parts
only in compliance with all of the following:

- The restrictions and notice-retention requirements of this license;
- `LICENSE` (GPL-3.0), `NOTICE` and `THIRD_PARTY_NOTICES.md` in the
  repository root, as they apply to upstream and third-party parts;
- Retention of the Qingtang / GitHub QuinnTangO attribution and the
  original author AlLHHH notice; no impersonation of, or implied
  endorsement by, the official project; see `NOTICE` for renaming
  requirements.

4.2 Licensees must not knowingly provide the Qingtang Parts to any
Prohibited Party, must not submit, upload or feed the Qingtang Parts
to Claude models, products or services for processing, and must not
assist any Prohibited Party in circumventing this license. Breach of
this section is a breach of this license.

4.3 Relationship to the GPL parts: recipients' GPL-3.0 rights in the
upstream code are unaffected by this license. This license adds
restrictions only to Qingtang's own separable new content. Content
determined to be an inseparable part of a GPL-3.0 derivative work is
handled under Section 1.3.

## 5. 违反与终止 / Breach and termination

### 中文

违反本协议任何条款的，本协议授予该违反者的许可自动终止，无需通知；
终止后须立即停止使用并删除其持有的青棠部分副本。青棠保留依法追究
侵权与违约责任、要求停止侵害与赔偿的全部权利。本条不影响上游与
第三方许可证对其各自内容的终止规则。

### English

Any breach of this license automatically terminates the license
granted to the breaching party, without notice. Upon termination, the
party must immediately stop using and delete its copies of the
Qingtang Parts. Qingtang reserves all rights to pursue infringement
and breach claims, injunctive relief and damages. This section does
not affect termination rules of upstream or third-party licenses for
their own content.

## 6. 权利保留与无担保 / Reservation of rights; no warranty

### 中文

青棠保留未在本协议中明示授予的全部权利。青棠部分按「原样」提供，
不附带任何明示或暗示担保；使用风险自担，青棠不对因使用青棠部分
产生的任何损害承担责任，法律另有强制规定除外。

本协议中英文版本如有歧义，以中文版本为准。

### English

Qingtang reserves all rights not expressly granted in this license.
The Qingtang Parts are provided "AS IS", without warranty of any kind,
express or implied; use is at your own risk, and Qingtang is not
liable for any damages arising from use of the Qingtang Parts, except
where mandatory law provides otherwise.

In case of any discrepancy between the Chinese and English versions,
the Chinese version prevails.
