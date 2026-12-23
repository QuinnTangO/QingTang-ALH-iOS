// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import SwiftUI
import PhotosUI
import ALHCore
import ALHPipeline
import ALHMediaIO

struct ImageUpscaleView: View {
    @State private var pickerItem: PhotosPickerItem?
    @State private var sourceImage: UIImage?
    @State private var resultImage: UIImage?
    @State private var scale: UpscaleScale = .x2
    @State private var format: OutputFormat = .png
    @State private var job: JobState = .idle
    @State private var compareFraction: Double = 0.5
    @State private var task: Task<Void, Never>?

    var body: some View {
        ScrollView {
            VStack(spacing: DesignTokens.cardSpacing) {
                importCard
                parameterCard
                if sourceImage != nil { startButton }
                if case .running(let progress, let status) = job {
                    progressCard(progress: progress, status: status)
                }
                if let sourceImage, let resultImage {
                    compareCard(source: sourceImage, result: resultImage)
                }
                if case .failed(let message) = job {
                    Text(message).foregroundStyle(.red).font(.footnote)
                }
            }
            .padding(.horizontal, DesignTokens.pagePadding)
            .padding(.bottom, 102)
        }
        .onChange(of: pickerItem) { _, item in
            Task { await load(item) }
        }
    }

    private var importCard: some View {
        PhotosPicker(selection: $pickerItem, matching: .images) {
            VStack(spacing: 10) {
                if let sourceImage {
                    Image(uiImage: sourceImage)
                        .resizable().scaledToFit()
                        .frame(maxHeight: 215)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    Text("已选 1 张图片，点击更换").font(.footnote).foregroundStyle(.secondary)
                } else {
                    Image(systemName: "photo.badge.plus")
                        .font(.system(size: DesignTokens.importIconSize))
                        .frame(width: DesignTokens.importIconCircle, height: DesignTokens.importIconCircle)
                        .background(DesignTokens.accentSoft, in: Circle())
                    Text("选择图片").font(.headline)
                    Text("批量多选后续接入").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, DesignTokens.cardPaddingV)
        }
        .buttonStyle(.plain)
        .cardStyle()
    }

    private var parameterCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("图片放大").font(.system(size: DesignTokens.cardTitleSize, weight: .bold))
            HStack {
                Text("放大倍率").font(.system(size: DesignTokens.labelSize))
                Spacer()
                Picker("放大倍率", selection: $scale) {
                    ForEach(UpscaleScale.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 180)
            }
            HStack {
                Text("超分模型").font(.system(size: DesignTokens.labelSize))
                Spacer()
                Text("Real-ESRGAN general-x4v3 · Core ML")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            HStack {
                Text("输出格式").font(.system(size: DesignTokens.labelSize))
                Spacer()
                Picker("输出格式", selection: $format) {
                    ForEach(OutputFormat.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 140)
            }
        }
        .cardStyle()
    }

    private var startButton: some View {
        Button {
            start()
        } label: {
            Label("开始处理", systemImage: "play.fill")
                .frame(maxWidth: .infinity)
                .frame(height: DesignTokens.primaryButtonHeight)
        }
        .buttonStyle(.borderedProminent)
        .disabled(isRunning)
    }

    private var isRunning: Bool {
        if case .running = job { return true }
        return false
    }

    private func progressCard(progress: Double, status: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("图片放大").font(.system(size: DesignTokens.cardTitleSize, weight: .bold))
            Text(status).font(.footnote).foregroundStyle(.secondary)
            ProgressView(value: progress)
            Button("停止", role: .destructive) { task?.cancel(); job = .idle }
        }
        .cardStyle()
    }

    private func compareCard(source: UIImage, result: UIImage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("结果对比（左原图 / 右 \(scale.label)）")
                .font(.system(size: DesignTokens.cardTitleSize, weight: .bold))
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Image(uiImage: result).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height).clipped()
                    Image(uiImage: source).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height).clipped()
                        .mask(alignment: .leading) {
                            Rectangle().frame(width: geo.size.width * compareFraction)
                        }
                    Rectangle().fill(Color.white)
                        .frame(width: 2)
                        .offset(x: geo.size.width * compareFraction - 1)
                }
                .gesture(DragGesture().onChanged { value in
                    compareFraction = min(max(value.location.x / geo.size.width, 0), 1)
                })
            }
            .aspectRatio(source.size.width / max(source.size.height, 1), contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            Button {
                Task { await export(result) }
            } label: {
                Label("导出到相册", systemImage: "square.and.arrow.down")
                    .frame(maxWidth: .infinity).padding(.vertical, 10)
            }
            .buttonStyle(.bordered)
        }
        .cardStyle()
    }

    private func load(_ item: PhotosPickerItem?) async {
        guard let item, let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else { return }
        sourceImage = image
        resultImage = nil
        job = .idle
    }

    private func start() {
        guard let sourceImage else { return }
        job = .running(progress: 0, status: "准备")
        let request = ImageUpscaleRequest(scale: scale, format: format)
        task = Task {
            do {
                let pipeline = ImageUpscalePipeline()
                let result = try await pipeline.run(image: sourceImage, request: request) { progress, status in
                    Task { @MainActor in job = .running(progress: progress, status: status) }
                }
                resultImage = result
                job = .finished
            } catch is CancellationError {
                job = .idle
            } catch {
                job = .failed(message: error.localizedDescription)
            }
        }
    }

    private func export(_ image: UIImage) async {
        do {
            try await PhotoLibraryExporter.save(image, format: format)
            job = .finished
        } catch {
            job = .failed(message: error.localizedDescription)
        }
    }
}

extension View {
    func cardStyle() -> some View {
        self
            .padding(.horizontal, DesignTokens.cardPaddingH)
            .padding(.vertical, DesignTokens.cardPaddingV)
            .background(Color(.secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: DesignTokens.cardRadius))
    }
}
