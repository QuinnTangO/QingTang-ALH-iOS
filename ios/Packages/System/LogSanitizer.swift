// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import Foundation
import ALHCore

/// 1:1 port of upstream `ALHProMobile/Services/LogPrivacy.cs`.
/// Upstream privacy policy rejects ENTIRE sensitive lines (it never emits inline `<路径>`/`token=***` masks).
public enum LogSanitizer {
    public static let maxLineCharacters = 8192

    private static let fileOrAddress = try? NSRegularExpression(
        pattern: #"://|\\|%(?:2f|5c|3a|40|25)|(?:^|[\s:：="'(\[])/[^\s/]|/(?:data|storage|sdcard|mnt|home|users|tmp|private|system|proc|var|cache|files)/|(?:content|file|mailto|tel|sms|https?):[^\s]|[\w.+-]@[\w-]+\.|\.(?:mp4|m4v|mkv|webm|avi|mov|mpe?g|mp3|aac|m4a|wav|3gp|flv|wmv|m2?ts|gif|jpe?g|png|heif|heic|webp|img|avif|dng|tiff?|bmp|raw|log|txt|zip|json)(?![a-z0-9])"#,
        options: [.caseInsensitive]
    )

    private static let privateField = try? NSRegularExpression(
        pattern: #"(?:文件名|文件路径|路径|输入文件|输出文件|日志文件|设备|开始处理|作业开始|作业完成|作业取消|作业已取消|已清理未完成的输出|图片失败|退回系统解码)\s*[:：=]|(?:没能加入队列|读取视频信息失败)\(|\[作业\].*·\s*输入\s|·\s*输入\s.+\s·|(?:姓名|昵称|手机号?|电话|邮箱|身份证|账号|用户名|序列号|设备名|设备标识|口令|密钥|密码|令牌|微信号?|QQ号?)["']?\s*[:：=]|wxid_[a-z0-9]+|(?:authorization|bearer|cookie|token|passw(?:or)?d|api[_-]?key|secret|signature|android[_ -]?id|device[_ -]?(?:id|name)|ssid|imei|imsi|serial(?:number)?|user[_-]?(?:name|id)?|file[_-]?name|path|email|phone|full[_-]?name|display[_-]?name)(?:["']?\s*[:=：]|\s+\S+)"#,
        options: [.caseInsensitive]
    )

    private static let identifier = try? NSRegularExpression(
        pattern: #"(?:\d{1,3}\.){3}\d{1,3}|(?:[0-9a-f]{2}[:-]){5}[0-9a-f]{2}|(?:[0-9a-f]{1,4}:){4,}|[0-9a-f]{1,4}::[0-9a-f:]|(?:\d[ -]?){11}|[0-9a-f]{24}|[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}"#,
        options: [.caseInsensitive]
    )

    /// Equivalent to C# `LogPrivacy.IsSafe`.
    public static func isSafe(_ text: String) -> Bool {
        if text.isEmpty || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        if text.utf16.count > maxLineCharacters { return false }
        for unit in text.utf16 where unit == 10 || unit == 13 || unit == 0 { return false }
        let range = NSRange(text.startIndex..., in: text)
        for re in [fileOrAddress, privateField, identifier] {
            guard let re else { return false }
            if re.firstMatch(in: text, options: [], range: range) != nil { return false }
        }
        return true
    }

    /// Equivalent to C# `LogPrivacy.IsStoredRecord` (framed timestamp / startup / rotation header only).
    public static func isStoredRecord(_ line: String) -> Bool {
        let u = Array(line.utf16)
        let framed = u.count > 10 && u[0] == 91 && u[3] == 58 && u[6] == 58 &&
            (u[9] == 93 || (u.count > 13 && u[9] == 46 && u[13] == 93))
        let special = line.hasPrefix("===== 应用启动 ") || line.hasPrefix("[日志轮转]")
        return (framed || special) && isSafe(line)
    }

    /// Equivalent to C# `LogPrivacy.FilterText` — keeps safe lines, drops whole private lines, trims trailing whitespace.
    public static func sanitize(_ text: String) -> String {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let kept = normalized.components(separatedBy: "\n").filter { isSafe($0) }
        var result = kept.joined(separator: "\n")
        while let last = result.last, last.isWhitespace { result.removeLast() }
        return result
    }

    /// Equivalent to C# `LogPrivacy.Export` streaming loop: only newline-terminated `IsStoredRecord` lines, UTF-8 no BOM.
    public static func filterStoredExport(_ text: String) -> String {
        var out = ""
        var row = String()
        var rowLength = 0
        var overflow = false
        for scalar in text.unicodeScalars {
            if scalar == "\n" {
                if !overflow {
                    var line = row
                    while line.hasSuffix("\r") { line.removeLast() }
                    if isStoredRecord(line) {
                        out.append(line)
                        out.append("\n")
                    }
                }
                row.removeAll(keepingCapacity: true)
                rowLength = 0
                overflow = false
            } else if !overflow {
                if rowLength < maxLineCharacters {
                    row.unicodeScalars.append(scalar)
                    rowLength += scalar.value > 0xFFFF ? 2 : 1
                } else {
                    overflow = true
                }
            }
        }
        // Unterminated trailing partial line is intentionally dropped (upstream concurrent-write guard).
        return out
    }
}

public enum LogExporter {
    /// 分享日志用：脱敏后的副本文件（.log 后缀，仅含安全成帧记录）。
    public static func writeSanitizedCopy() throws -> URL {
        let snapshot = LogStore.shared.fullTextSnapshot()
        let terminated = snapshot.isEmpty ? "" : snapshot + "\n"
        let filtered = LogSanitizer.filterStoredExport(terminated)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("alh-share-\(UUID().uuidString).log")
        try (filtered.data(using: .utf8) ?? Data()).write(to: url, options: .atomic)
        return url
    }

    /// 导出日志用：完整日志文本副本（未脱敏，由用户主动导出保存）。
    public static func writeFullExportCopy() throws -> URL {
        let full = LogStore.shared.fullTextSnapshot()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("alh-full-export-\(UUID().uuidString).log")
        try (full.data(using: .utf8) ?? Data()).write(to: url, options: .atomic)
        return url
    }
}
