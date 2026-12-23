# 定版：Real-ESRGAN general-x4v3 Core ML

- 用途：一期 4x 超分主力（图片/视频帧离线导出）
- 架构：SRVGGNetCompact，1.21M 参数，34x 3x3 Conv + PReLU + PixelShuffle(4)
- 来源转换：https://huggingface.co/BitesBytesLab/RealESRGAN-General-x4v3-CoreML （iOS18+ MLProgram，纯 FP16）
- 上游权重：xinntao/Real-ESRGAN realesr-general-x4v3.pth / realesr-general-wdn-x4v3.pth (v0.2.5.0)，DNI 预设 dn=1.0/0.5/0.0，默认 dn=0.5
- 大小：2.50MB/预设，3 预设共 7.50MB，随包内置
- 哈希：待下载定版文件后计算 SHA-256 填入 SHA256SUMS（未下载前不臆测）
- 许可证：BSD-3-Clause（见 LICENSES/Real-ESRGAN-BSD-3-Clause.txt，保留版权声明）

## Tile 规格
- 固定输入 256x256 RGB -> 输出 1024x1024，ImageType 零拷贝
- 大图分 tile + overlap（建议 overlap 16-32px 输入域），边缘反射填充，接缝羽化混合
- computeUnits 优先 .cpuAndNeuralEngine，实测与 .all 对比后定版；低内存机型减小 tile 并发

## ANE 驻留与速度基准（公开实测，非本机复测）
- iPhone 17 Pro (A19 Pro)：71/71 ops ANE（100%），16.8ms/tile warm，缓存重载 12.7-13.8ms
- 本机无 iOS 真机，未复测；定版前需在最低支持机型用 MLComputePlan 复测驻留率与 ms/tile、峰值内存、持续发热降频

## 精度
- 纯 FP16，首/末层缩放折叠保精度；不做 INT8 量化（无速度收益、掉精度）
