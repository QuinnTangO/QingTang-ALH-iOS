#if os(iOS)
// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import UIKit
import Photos
import ALHCore

public enum ExportError: Error, LocalizedError {
    case permissionDenied
    case encodeFailed
    public var errorDescription: String? {
        switch self {
        case .permissionDenied: return "没有相册添加权限，请到系统设置开启"
        case .encodeFailed: return "图片编码失败"
        }
    }
}

public enum PhotoLibraryExporter {
    public static func save(_ image: UIImage, format: OutputFormat) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw ExportError.permissionDenied }
        let data: Data?
        switch format {
        case .png: data = image.pngData()
        case .jpg: data = image.jpegData(compressionQuality: 0.95)
        }
        guard let data else { throw ExportError.encodeFailed }
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, data: data, options: nil)
        }
    }
}

#endif
