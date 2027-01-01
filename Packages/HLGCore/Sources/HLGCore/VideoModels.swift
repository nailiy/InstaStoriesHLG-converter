import AVFoundation
import CoreGraphics
import Foundation

public enum RotationAngle: Int, CaseIterable, Codable, Equatable, Sendable {
    case deg0 = 0
    case deg90 = 90
    case deg180 = 180
    case deg270 = 270

    public func rotatedClockwise() -> RotationAngle {
        RotationAngle(rawValue: (rawValue + 90) % 360) ?? .deg0
    }

    public func rotatedCounterClockwise() -> RotationAngle {
        RotationAngle(rawValue: (rawValue + 270) % 360) ?? .deg0
    }

    public var radians: CGFloat {
        CGFloat(rawValue) * .pi / 180.0
    }

    public var isQuarterTurn: Bool {
        self == .deg90 || self == .deg270
    }
}

public enum FPSMode: String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case cap30
    case original

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .cap30: return "До 30 fps"
        case .original: return "Оригинал"
        }
    }

    public var subtitle: String {
        switch self {
        case .cap30: return "60 → 30, 24/30 как есть"
        case .original: return "Сохранить исходный FPS"
        }
    }
}

public enum BitratePreset: Int, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case standard = 10
    case optimal = 13
    case maximum = 18

    public var id: Int { rawValue }

    public var mbps: Int { rawValue }

    public var bitsPerSecond: Int { rawValue * 1_000_000 }

    public var title: String {
        switch self {
        case .standard: return "10 Мбит/с"
        case .optimal: return "13 Мбит/с"
        case .maximum: return "18 Мбит/с"
        }
    }

    public var shortLabel: String {
        switch self {
        case .standard: return "Стандарт"
        case .optimal: return "Оптимум"
        case .maximum: return "Макс."
        }
    }
}

public enum SaveDestination: String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case cameraRollOnly
    case dedicatedAlbum

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .cameraRollOnly: return "В «Фото»"
        case .dedicatedAlbum: return "В альбом «StoriesHLG»"
        }
    }
}

public struct ExportSettings: Codable, Equatable, Sendable {
    public var fpsMode: FPSMode
    public var bitrate: BitratePreset
    public var saveDestination: SaveDestination

    public init(
        fpsMode: FPSMode = .cap30,
        bitrate: BitratePreset = .optimal,
        saveDestination: SaveDestination = .dedicatedAlbum
    ) {
        self.fpsMode = fpsMode
        self.bitrate = bitrate
        self.saveDestination = saveDestination
    }
}

public struct VideoEditConfig: Codable, Equatable, Sendable {
    /// Trim start in seconds (>= 0)
    public var trimStart: Double
    /// Trim end in seconds (<= duration)
    public var trimEnd: Double
    /// User clockwise rotation applied on top of upright video
    public var rotation: RotationAngle
    /// Whether to frame/crop output to 9:16 (1080x1920)
    public var cropTo9x16: Bool
    /// Normalized pan inside the 9:16 crop frame in [-1, 1]
    public var panX: Double
    public var panY: Double
    /// Extra zoom multiplier on top of aspect-fill (>= 1.0, clamped to 1...4)
    public var zoom: Double
    /// Strip audio completely if true
    public var isMuted: Bool

    public init(
        trimStart: Double = 0,
        trimEnd: Double,
        rotation: RotationAngle = .deg0,
        cropTo9x16: Bool = true,
        panX: Double = 0,
        panY: Double = 0,
        zoom: Double = 1.0,
        isMuted: Bool = false
    ) {
        self.trimStart = max(0, trimStart)
        self.trimEnd = max(self.trimStart, trimEnd)
        self.rotation = rotation
        self.cropTo9x16 = cropTo9x16
        self.panX = min(1, max(-1, panX))
        self.panY = min(1, max(-1, panY))
        self.zoom = min(4.0, max(1.0, zoom))
        self.isMuted = isMuted
    }

    public var trimmedDuration: Double {
        max(0, trimEnd - trimStart)
    }

    public func hasModifications(originalDuration: Double) -> Bool {
        trimStart > 0.05
            || abs(trimEnd - originalDuration) > 0.05
            || rotation != .deg0
            || !cropTo9x16
            || abs(panX) > 0.01
            || abs(panY) > 0.01
            || zoom > 1.01
            || isMuted
    }
}

public struct VideoMetadata: Equatable, Sendable {
    public let duration: Double
    public let naturalSize: CGSize
    public let preferredTransform: CGAffineTransform
    public let displaySize: CGSize
    public let nominalFrameRate: Float
    public let estimatedBitrateBps: Float
    public let fileSizeBytes: Int64
    public let codecFourCC: String
    public let colorPrimaries: String?
    public let transferFunction: String?
    public let bitsPerComponent: Int
    public let hasAudio: Bool
    public let creationDate: Date?
    public let locationISO6709: String?
    public let cameraMake: String?
    public let cameraModel: String?
    public let lensModel: String?

    public var isHDR: Bool {
        let tf = (transferFunction ?? "").uppercased()
        return tf.contains("HLG") || tf.contains("2100") || tf.contains("PQ") || tf.contains("2084") || bitsPerComponent >= 10
    }

    public var isLandscape: Bool {
        displaySize.width > displaySize.height
    }

    public var resolutionLabel: String {
        let shortSide = Int(round(min(displaySize.width, displaySize.height)))
        if shortSide >= 2100 { return "4K" }
        if shortSide >= 1050 { return "1080p" }
        if shortSide >= 700 { return "720p" }
        return "\(Int(round(displaySize.width)))×\(Int(round(displaySize.height)))"
    }

    public var colorTag: String {
        let tf = (transferFunction ?? "").uppercased()
        if tf.contains("HLG") { return "HLG" }
        if tf.contains("PQ") || tf.contains("2084") { return "HDR PQ" }
        if bitsPerComponent >= 10 { return "HDR 10-bit" }
        return "SDR"
    }

    public var fpsLabel: String {
        "\(Int(round(nominalFrameRate)))fps"
    }

    public var bitrateMbps: Double {
        Double(estimatedBitrateBps) / 1_000_000.0
    }
}

public enum OutputNaming {
    /// Produces `<original_base>_1080HLG.mov` from an original filename or base name.
    /// Uses `.mov` (QuickTime, natively supported by Instagram & iPhone) so full Apple camera/lens/GPS metadata is preserved.
    public static func hlgFilename(for originalName: String) -> String {
        let strippedExt = URL(fileURLWithPath: originalName).deletingPathExtension().lastPathComponent
        let cleaned = strippedExt
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        let base = cleaned.isEmpty ? "Video" : cleaned
        if base.hasSuffix("_1080HLG") {
            return "\(base).mov"
        }
        return "\(base)_1080HLG.mov"
    }

    /// Parses an ISO 6709 string such as "+07.9789+098.2779+001.865/" into (lat, lon, alt?).
    public static func parseISO6709(_ iso: String) -> (latitude: Double, longitude: Double, altitude: Double?)? {
        let trimmed = iso.trimmingCharacters(in: CharacterSet(charactersIn: "/ \n\r\t"))
        let pattern = #"^([+-]\d+(?:\.\d+)?)([+-]\d+(?:\.\d+)?)([+-]\d+(?:\.\d+)?)?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
              let latRange = Range(match.range(at: 1), in: trimmed),
              let lonRange = Range(match.range(at: 2), in: trimmed),
              let lat = Double(trimmed[latRange]),
              let lon = Double(trimmed[lonRange]) else {
            return nil
        }
        var alt: Double? = nil
        if match.range(at: 3).location != NSNotFound,
           let altRange = Range(match.range(at: 3), in: trimmed) {
            alt = Double(trimmed[altRange])
        }
        return (lat, lon, alt)
    }
}

public enum HLGExportError: LocalizedError {
    case noVideoTrack
    case invalidTrimRange
    case readerStartFailed(String)
    case writerStartFailed(String)
    case exportFailed(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .noVideoTrack:
            return "В файле не найдена видеодорожка."
        case .invalidTrimRange:
            return "Слишком короткий или некорректный интервал обрезки."
        case .readerStartFailed(let msg):
            return "Не удалось открыть видео для чтения: \(msg)"
        case .writerStartFailed(let msg):
            return "Не удалось инициализировать экспорт HLG: \(msg)"
        case .exportFailed(let msg):
            return "Ошибка кодирования видео: \(msg)"
        case .cancelled:
            return "Экспорт отменён."
        }
    }
}
