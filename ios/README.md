# ios/ 工程骨架

SwiftUI + SPM 多模块，最低 iOS 18（模型为 iOS 18+ MLProgram，青棠定版），只适配 iOS。样式照开源移动版
AlLHHH/ALH-Pro-Mobile 复刻（规格见 `../docs/ui-mapping-spec.md`）。

```
ios/
├── Package.swift        # SPM 包：Core/Inference/Imaging/Pipeline/MediaIO/ModelStore
├── Packages/            # 各模块源码
├── App/                 # SwiftUI App（四页：图片放大/视频补帧/视频超分/设置）
└── project.yml          # XcodeGen 工程定义
```

- App 名占位 `QingTang-ALH-iOS`，Bundle ID 占位
  `com.qingtang.alh.placeholder`，图标占位（SF Symbol），待青棠定名后替换。
- 青棠标识：启动页小字、设置页底部页脚、关于卡（QuinnTangO）。
- 图片超分链路：PhotosPicker 导入 → 预处理 → tile 推理接口
  （InferenceEngine 协议，Core ML 主引擎）→ 拼接 → 滑动对比 → 导出相册。
  模型未到，当前为占位引擎（结果页已标注非超分效果）；quinn 的
  general-x4v3 .mlpackage 到后接入 CoreMLEngine。
- 视频补帧/超分两页为规格占位（RIFE 二期、逐帧管线 M3）。

## 构建

需要 Mac + Xcode 15+：

```sh
brew install xcodegen
cd ios && xcodegen generate && open QingTang-ALH-iOS.xcodeproj
```

当前集成环境为 Linux、无 Xcode/Swift 工具链，未能本地编译验证；
代码按 iOS 18 API 编写，首次在 Mac 上构建时以编译器结果为准修正。
