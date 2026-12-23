# 仓库规则

- 发版走工作流打包（青棠定版）：每次发版用 GitHub Actions
  `.github/workflows/build-ipa.yml` 构建未签名 IPA 附到 Release，
  不手工打包。打 `v*` tag 触发。
- 模型二进制不直接入 git：走 Git LFS 或 `models/download-model.sh`
  下载 + `models/SHA256SUMS` 校验。
- 青棠新写文件单独标版权行；混合许可口径见 README 首屏与
  ANTI-CLAUDE-LICENSE.md，上游 GPL-3.0 与第三方许可不覆盖。
- 最低系统 iOS 18；样式照开源移动版复刻，只适配 iOS。
