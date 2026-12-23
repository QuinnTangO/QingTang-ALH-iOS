# ALH Pro iOS 模型转换可行性（2026-12-23）

## 结论先行
先做 **Real-ESRGAN general-x4v3（SRVGGNetCompact）图片/视频帧超分** 最稳妥：已有公开 CoreML 转换、100% ANE 实测、2.5MB、FP16 精度损失小、BSD-3。RIFE 第二期：已有 CoreML 转换但无公开 ANE 驻留/速度基准，grid_sample 是主要风险，需真机验证后再承诺实时。

## Real-ESRGAN
- general-x4v3：1.21M 参数，34×3x3 Conv+PReLU+PixelShuffle4。公开转换（iOS18+ MLProgram FP16）iPhone17Pro 71/71 ops ANE，256→1024 tile 16.8ms/张，2.50MB/预设。来源 huggingface.co/BitesBytesLab/RealESRGAN-General-x4v3-CoreML
- x4plus（RRDBNet）：16.7M 参数，351 conv，99.81% ANE（1026/1028），128→512 tile 37.4ms，34.11MB FP16；INT8/LUT8 无速度收益且掉 7-15dB，不建议量化。来源 huggingface.co/BitesBytesLab/RealESRGAN-x4plus-CoreML
- 大图必须分 tile+overlap 防接缝/内存；固定输入形状保 ANE。M3Pro 实测 1024x768→4x：compact 0.46s，x4plus 3.45s（CPU+ANE）。
- 精度：纯 FP16 PSNR 约 56dB（对 FP32），视觉无损级；注意首层权重 outlier 需折叠缩放保精度/ANE。
- 许可 BSD-3-Clause，保留版权声明可商用。

## RIFE
- 已有 RIFE v4 CoreML（MLProgram FP16 iOS18+，MIT）：输入 544x960/960x544 枚举形状，输出 t=0.5 中间帧，x4 需递归 3 次。grid_sample 网格重建是转换关键。来源 huggingface.co/singletonstudio/RIFE-CoreML
- 无公开 ANE 驻留率/真机速度基准——这是最大未知。grid_sample/warp 类算子历史上易回退 GPU/CPU，回退会带来设备切换开销与发热。模型约 21MB（ONNX fp32 参考）/fp16 约减半。
- 1080p 实时插帧在 iPhone 上不能先承诺；建议定位离线导出（720p/960x544 输入，2x），真机测 MLComputePlan 驻留+ms/帧后再定规格。
- 许可 MIT（权重同 MIT），保留声明。

## ANE 通用约束
- 卷积/PixelShuffle/PReLU 友好；gather/scatter、dilated conv、>2x upsample、自定义层易回退。固定形状、FP16、BN 折叠、ImageType 零拷贝是保 ANE 的常规手段。
- 必须用 MLComputePlan/Xcode Performance 在目标机型（最低支持机型）实测驻留率，不能只看转换成功。

## App Store 审核/体积
- 两模型合计 <40MB（compact+RIFE）或 <60MB（含 x4plus），远低于 200MB 蜂窝下载提示与 4GB 包上限，可直接内置，无需 ODR（且 ODR iOS27 已弃用）。
- 审核风险低：端侧推理、无远程代码、模型为数据文件。注意：隐私标签如实填（本地处理不收集）、第三方许可声明页、AI 生成内容如实描述功能不夸大、首次编译/加载别卡主线程（懒加载+预热）、低内存机型给降级档（小 tile/低分辨率/关功能）。
- 若后续下载模型：走 Background Assets/自有 CDN + 完整性校验，且不能下发可执行代码改变 App 功能边界。

## 推荐路线
1. 一期：general-x4v3 超分（图片+视频离线导出），iOS18+，固定 256 tile。
2. 二期：RIFE 离线 2x 插帧（先真机基准），与超分串联时先插帧后超分或按分辨率取舍。
3. x4plus 作为 Pro 高质量档可选下载/内置，默认关。
