import CoreGraphics
import CoreMedia
import Foundation

public struct CompositionGeometry: Equatable, Sendable {
    public let renderSize: CGSize
    public let layerTransform: CGAffineTransform
    public let rotatedSourceSize: CGSize
    public let baseAspectFillScale: CGFloat
    public let effectiveScale: CGFloat
    public let maxPanOffsetX: CGFloat
    public let maxPanOffsetY: CGFloat
}

public enum TransformCalculator {
    public static let storiesWidth: CGFloat = 1080
    public static let storiesHeight: CGFloat = 1920
    public static let targetShortSide: CGFloat = 1080

    public static func roundToEven(_ value: CGFloat) -> CGFloat {
        max(2, (value / 2.0).rounded() * 2.0)
    }

    /// Computes upright display size after applying AVAssetTrack.preferredTransform.
    public static func uprightSize(naturalSize: CGSize, preferredTransform: CGAffineTransform) -> CGSize {
        let rect = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        return CGSize(width: abs(rect.width), height: abs(rect.height))
    }

    /// Computes rotated size after applying user clockwise rotation to the upright video.
    public static func rotatedSize(uprightSize: CGSize, rotation: RotationAngle) -> CGSize {
        if rotation.isQuarterTurn {
            return CGSize(width: uprightSize.height, height: uprightSize.width)
        }
        return uprightSize
    }

    /// Computes exact AVVideoComposition renderSize and layerTransform.
    /// Coordinate space matches AVFoundation video composition (top-left origin, Y-down, +pi/2 = 90 deg CW).
    public static func computeGeometry(
        naturalSize: CGSize,
        preferredTransform: CGAffineTransform,
        edit: VideoEditConfig
    ) -> CompositionGeometry {
        // 1. Apply track's preferredTransform and normalize top-left to (0, 0)
        let orientedRect = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        let uprightW = abs(orientedRect.width)
        let uprightH = abs(orientedRect.height)

        var transform = preferredTransform.concatenating(
            CGAffineTransform(translationX: -orientedRect.origin.x, y: -orientedRect.origin.y)
        )

        // 2. Apply user clockwise rotation and normalize top-left back to (0, 0)
        let rotSize: CGSize
        switch edit.rotation {
        case .deg0:
            rotSize = CGSize(width: uprightW, height: uprightH)
        case .deg90:
            // (x, y) -> (-y + uprightH, x)
            transform = transform
                .concatenating(CGAffineTransform(rotationAngle: .pi / 2))
                .concatenating(CGAffineTransform(translationX: uprightH, y: 0))
            rotSize = CGSize(width: uprightH, height: uprightW)
        case .deg180:
            // (x, y) -> (-x + uprightW, -y + uprightH)
            transform = transform
                .concatenating(CGAffineTransform(rotationAngle: .pi))
                .concatenating(CGAffineTransform(translationX: uprightW, y: uprightH))
            rotSize = CGSize(width: uprightW, height: uprightH)
        case .deg270:
            // (x, y) -> (y, -x + uprightW)
            transform = transform
                .concatenating(CGAffineTransform(rotationAngle: -.pi / 2))
                .concatenating(CGAffineTransform(translationX: 0, y: uprightW))
            rotSize = CGSize(width: uprightH, height: uprightW)
        }

        // 3. Target renderSize and scale + pan
        let renderSize: CGSize
        let baseScale: CGFloat
        let effectiveScale: CGFloat
        let maxPanX: CGFloat
        let maxPanY: CGFloat
        let tx: CGFloat
        let ty: CGFloat

        if edit.cropTo9x16 {
            renderSize = CGSize(width: storiesWidth, height: storiesHeight)
            baseScale = max(renderSize.width / rotSize.width, renderSize.height / rotSize.height)
            let clampedZoom = CGFloat(min(4.0, max(1.0, edit.zoom)))
            effectiveScale = baseScale * clampedZoom

            let scaledW = rotSize.width * effectiveScale
            let scaledH = rotSize.height * effectiveScale
            maxPanX = max(0, (scaledW - renderSize.width) / 2.0)
            maxPanY = max(0, (scaledH - renderSize.height) / 2.0)

            let clampedPanX = CGFloat(min(1.0, max(-1.0, edit.panX)))
            let clampedPanY = CGFloat(min(1.0, max(-1.0, edit.panY)))

            tx = (renderSize.width - scaledW) / 2.0 + clampedPanX * maxPanX
            ty = (renderSize.height - scaledH) / 2.0 + clampedPanY * maxPanY
        } else {
            let shortSide = min(rotSize.width, rotSize.height)
            let rawScale = shortSide > targetShortSide ? (targetShortSide / shortSide) : 1.0
            let outW = roundToEven(rotSize.width * rawScale)
            let outH = roundToEven(rotSize.height * rawScale)
            renderSize = CGSize(width: outW, height: outH)
            baseScale = max(outW / rotSize.width, outH / rotSize.height)
            effectiveScale = baseScale
            maxPanX = 0
            maxPanY = 0
            tx = (outW - rotSize.width * effectiveScale) / 2.0
            ty = (outH - rotSize.height * effectiveScale) / 2.0
        }

        transform = transform
            .concatenating(CGAffineTransform(scaleX: effectiveScale, y: effectiveScale))
            .concatenating(CGAffineTransform(translationX: tx, y: ty))

        return CompositionGeometry(
            renderSize: renderSize,
            layerTransform: transform,
            rotatedSourceSize: rotSize,
            baseAspectFillScale: baseScale,
            effectiveScale: effectiveScale,
            maxPanOffsetX: maxPanX,
            maxPanOffsetY: maxPanY
        )
    }

    /// Resolves output frameDuration and integer nominal FPS according to Instagram-safe rules.
    public static func resolveFrameRate(sourceFPS: Float, mode: FPSMode) -> (frameDuration: CMTime, targetFPS: Double) {
        let clampedSource = max(23.0, min(60.0, Double(sourceFPS > 1 ? sourceFPS : 30.0)))

        switch mode {
        case .cap30:
            if clampedSource > 32.0 {
                // 50/60fps -> 29.97fps
                return (CMTime(value: 1001, timescale: 30000), 29.97)
            } else if clampedSource < 24.5 {
                return (CMTime(value: 1001, timescale: 24000), 23.976)
            } else if clampedSource < 26.5 {
                return (CMTime(value: 1, timescale: 25), 25.0)
            } else {
                return (CMTime(value: 1001, timescale: 30000), 29.97)
            }
        case .original:
            if clampedSource >= 55.0 {
                return (CMTime(value: 1001, timescale: 60000), 59.94)
            } else if clampedSource >= 45.0 {
                return (CMTime(value: 1, timescale: 50), 50.0)
            } else if clampedSource < 24.5 {
                return (CMTime(value: 1001, timescale: 24000), 23.976)
            } else if clampedSource < 26.5 {
                return (CMTime(value: 1, timescale: 25), 25.0)
            } else {
                return (CMTime(value: 1001, timescale: 30000), 29.97)
            }
        }
    }

    /// Estimates output file size in megabytes for UI preview.
    public static func estimatedFileSizeMB(duration: Double, bitrate: BitratePreset, isMuted: Bool) -> Double {
        let videoBitsPerSec = Double(bitrate.bitsPerSecond)
        let audioBitsPerSec = isMuted ? 0.0 : 192_000.0
        let totalBytes = ((videoBitsPerSec + audioBitsPerSec) / 8.0) * max(0, duration)
        return totalBytes / (1024.0 * 1024.0)
    }
}
