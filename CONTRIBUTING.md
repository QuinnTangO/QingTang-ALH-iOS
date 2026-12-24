# 仓库规则

- 发版以本地脚本直传为主（CI macOS runner 排队受限）：运行
  `scripts/release-local.sh <版本号>` 完成构建、校验、打 tag 与 Release 上传。
  `.github/workflows/build-ipa.yml` 作为备用通道保留（打 `v*` tag 或手动触发）。
- 模型二进制不直接入 git：走 Git LFS 或 `models/download-model.sh`
  下载 + `models/SHA256SUMS` 校验。
- 青棠新写文件单独标版权行；混合许可口径见 README 首屏与
  ANTI-CLAUDE-LICENSE.md，上游 GPL-3.0 与第三方许可不覆盖。
- 最低系统 iOS 18；样式照开源移动版复刻，只适配 iOS。
