# ALH Pro iOS models/ 模型清单建议

| 模型 | 用途 | 大小 | 许可证 | 来源 | 随包内置 |
|---|---|---|---|---|---|
| Real-ESRGAN general-x4v3 (SRVGGNetCompact, CoreML FP16) | 4x超分（一期主力） | 2.50MB/预设（3预设7.5MB） | BSD-3-Clause | https://huggingface.co/BitesBytesLab/RealESRGAN-General-x4v3-CoreML （上游 xinntao/Real-ESRGAN） | 是，内置 |
| Real-ESRGAN x4plus (RRDBNet, CoreML FP16) | 4x超分高质量档（Pro可选） | 34.11MB | BSD-3-Clause | https://huggingface.co/BitesBytesLab/RealESRGAN-x4plus-CoreML | 可内置；或按需下载，默认关 |
| RIFE v4 (IFNet, CoreML FP16) | 插帧2x（二期，离线导出） | 约10-21MB（fp16约减半，以实际转换包为准） | MIT | https://huggingface.co/singletonstudio/RIFE-CoreML （上游 hzwer/Practical-RIFE） | 二期再定；先真机测ANE驻留/速度 |

## 目录建议
```
models/
  README.md          # 本清单 + 许可声明汇总
  LICENSES/
    Real-ESRGAN-BSD-3-Clause.txt
    RIFE-MIT.txt
  realesr-general-x4v3/   # .mlpackage/.mlmodelc（或 .gitkeep + 下载脚本，二进制建议 Git LFS）
  realesrgan-x4plus/
  rife-v4/
```
注意：模型二进制进 Git 建议 Git LFS；App 内置合计 <60MB，无需 ODR。保留各模型版权声明，App 内设第三方许可页。
