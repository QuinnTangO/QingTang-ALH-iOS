# 可选档与二期

## Real-ESRGAN x4plus（Pro 高质量可选档）
- RRDBNet 16.7M 参数，CoreML FP16 34.11MB，BSD-3-Clause
- 来源：https://huggingface.co/BitesBytesLab/RealESRGAN-x4plus-CoreML
- 公开实测 iPhone17Pro：99.81% ANE，128->512 tile 37.4ms
- 建议：可内置或按需下载，默认关；tile 128，overlap 16-32
- 哈希：下载定版后填 SHA256SUMS

## RIFE v4（二期插帧）
- MIT，CoreML FP16 iOS18+，960x544/544x960 输入，t=0.5，x4 递归
- 来源：https://huggingface.co/singletonstudio/RIFE-CoreML
- 未定版：无公开 ANE 驻留/速度基准，grid_sample 回退风险；二期先真机基准再定规格（定位离线 2x）
