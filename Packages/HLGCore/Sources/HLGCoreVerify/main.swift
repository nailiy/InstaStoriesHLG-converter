import AVFoundation
import CoreGraphics
import Foundation
import HLGCore

func expect(_ condition: Bool, _ message: String) {
    if !condition {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

func expectClose(_ a: CGFloat, _ b: CGFloat, eps: CGFloat = 0.5, _ message: String) {
    expect(abs(a - b) <= eps, "\(message): got \(a), expected \(b)")
}

@main
struct HLGCoreVerifyMain {
    static func main() async {
        // 1. Portrait 4K iPhone -> 1080x1920
        do {
            let natural = CGSize(width: 3840, height: 2160)
            let pref = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 2160, ty: 0)
            let geom = TransformCalculator.computeGeometry(
                naturalSize: natural,
                preferredTransform: pref,
                edit: VideoEditConfig(trimStart: 0, trimEnd: 15, rotation: .deg0, cropTo9x16: true)
            )
            expect(geom.renderSize == CGSize(width: 1080, height: 1920), "Portrait renderSize")
            let mapped = CGRect(origin: .zero, size: natural).applying(geom.layerTransform)
            expectClose(mapped.minX, 0, "Portrait minX")
            expectClose(mapped.minY, 0, "Portrait minY")
            expectClose(mapped.width, 1080, "Portrait width")
            expectClose(mapped.height, 1920, "Portrait height")
        }

        // 2. Landscape 4K crop to 9:16 + pan bounds
        do {
            let natural = CGSize(width: 3840, height: 2160)
            let leftGeom = TransformCalculator.computeGeometry(
                naturalSize: natural,
                preferredTransform: .identity,
                edit: VideoEditConfig(trimStart: 0, trimEnd: 10, rotation: .deg0, cropTo9x16: true, panX: 1.0, panY: 0, zoom: 1.0)
            )
            let leftMapped = CGRect(origin: .zero, size: natural).applying(leftGeom.layerTransform)
            expectClose(leftMapped.minX, 0, "Landscape left pan minX")

            let rightGeom = TransformCalculator.computeGeometry(
                naturalSize: natural,
                preferredTransform: .identity,
                edit: VideoEditConfig(trimStart: 0, trimEnd: 10, rotation: .deg0, cropTo9x16: true, panX: -1.0, panY: 0, zoom: 1.0)
            )
            let rightMapped = CGRect(origin: .zero, size: natural).applying(rightGeom.layerTransform)
            expectClose(rightMapped.maxX, 1080, "Landscape right pan maxX")
        }

        // 3. Landscape rotated 90/270 -> exact 1080x1920 without cropping
        do {
            let natural = CGSize(width: 3840, height: 2160)
            for rot in [RotationAngle.deg90, RotationAngle.deg270] {
                let geom = TransformCalculator.computeGeometry(
                    naturalSize: natural,
                    preferredTransform: .identity,
                    edit: VideoEditConfig(trimStart: 0, trimEnd: 10, rotation: rot, cropTo9x16: true)
                )
                expect(geom.renderSize == CGSize(width: 1080, height: 1920), "Rotated landscape renderSize")
                expectClose(geom.maxPanOffsetX, 0, eps: 0.01, "Rotated landscape no horizontal crop")
                let mapped = CGRect(origin: .zero, size: natural).applying(geom.layerTransform)
                expectClose(mapped.minX, 0, "Rotated minX")
                expectClose(mapped.minY, 0, "Rotated minY")
                expectClose(mapped.width, 1080, "Rotated width")
                expectClose(mapped.height, 1920, "Rotated height")
            }
        }

        // 4. Landscape without crop -> 1920x1080
        do {
            let geom = TransformCalculator.computeGeometry(
                naturalSize: CGSize(width: 3840, height: 2160),
                preferredTransform: .identity,
                edit: VideoEditConfig(trimStart: 0, trimEnd: 10, rotation: .deg0, cropTo9x16: false)
            )
            expect(geom.renderSize == CGSize(width: 1920, height: 1080), "Landscape uncropped 1920x1080")
        }

        // 5. FPS rules
        do {
            let cap60 = TransformCalculator.resolveFrameRate(sourceFPS: 59.94, mode: .cap30)
            expect(abs(cap60.targetFPS - 29.97) < 0.1, "Cap 60 -> 29.97")
            let cap24 = TransformCalculator.resolveFrameRate(sourceFPS: 23.976, mode: .cap30)
            expect(abs(cap24.targetFPS - 23.976) < 0.1, "Keep 24 under cap30")
            let orig60 = TransformCalculator.resolveFrameRate(sourceFPS: 60.0, mode: .original)
            expect(abs(orig60.targetFPS - 59.94) < 0.1, "Keep 60 under original")
        }

        // 6. Output naming & ISO6709 parsing
        do {
            expect(OutputNaming.hlgFilename(for: "IMG_4823.MOV") == "IMG_4823_1080HLG.mov", "Naming with ext")
            expect(OutputNaming.hlgFilename(for: "IMG_4823") == "IMG_4823_1080HLG.mov", "Naming without ext")
            expect(OutputNaming.hlgFilename(for: "IMG_4823_1080HLG.mov") == "IMG_4823_1080HLG.mov", "Avoid double suffix")
            let coords = OutputNaming.parseISO6709("+07.9789+098.2779+001.865/")
            expect(coords != nil, "Parse ISO6709")
            expect(abs((coords?.latitude ?? 0) - 7.9789) < 0.0001, "Latitude")
            expect(abs((coords?.longitude ?? 0) - 98.2779) < 0.0001, "Longitude")
            expect(abs((coords?.altitude ?? 0) - 1.865) < 0.001, "Altitude")
        }

        print("ALL GEOMETRY, FPS & NAMING TESTS PASSED")

        // 7. Optional end-to-end real HLG export test if a sample video path is passed via CLI
        if CommandLine.arguments.count > 1 {
            let samplePath = CommandLine.arguments[1]
            let inURL = URL(fileURLWithPath: samplePath)
            let outFilename = OutputNaming.hlgFilename(for: inURL.lastPathComponent)
            let outURL = FileManager.default.temporaryDirectory.appendingPathComponent(outFilename)
            let engine = HLGExportEngine()
            do {
                let meta = try await engine.inspect(url: inURL)
                print("Inspected: \(meta.resolutionLabel) \(meta.colorTag) \(meta.fpsLabel) dur=\(String(format: "%.2f", meta.duration))s date=\(String(describing: meta.creationDate)) loc=\(meta.locationISO6709 ?? "nil") cam=\(meta.cameraMake ?? "") \(meta.cameraModel ?? "") lens=\(meta.lensModel ?? "nil")")
                expect(meta.isHDR, "Sample should be HDR")

                // Export 2-second trimmed + muted test to verify entire pipeline quickly
                let edit = VideoEditConfig(
                    trimStart: 6.0,
                    trimEnd: min(meta.duration, 8.0),
                    rotation: .deg0,
                    cropTo9x16: true,
                    panX: 0,
                    panY: 0,
                    zoom: 1.0,
                    isMuted: true
                )
                let settings = ExportSettings(fpsMode: .cap30, bitrate: .optimal, saveDestination: .dedicatedAlbum)
                _ = try await engine.export(inputURL: inURL, outputURL: outURL, edit: edit, settings: settings)
                let outMeta = try await engine.inspect(url: outURL)
                print("Exported (\(outURL.lastPathComponent)): \(outMeta.displaySize) codec=\(outMeta.codecFourCC) color=\(outMeta.colorTag) bits=\(outMeta.bitsPerComponent) audio=\(outMeta.hasAudio) dur=\(String(format: "%.2f", outMeta.duration))s date=\(String(describing: outMeta.creationDate)) loc=\(outMeta.locationISO6709 ?? "nil") cam=\(outMeta.cameraMake ?? "") \(outMeta.cameraModel ?? "") lens=\(outMeta.lensModel ?? "nil")")
                expect(outMeta.displaySize == CGSize(width: 1080, height: 1920), "Output 1080x1920")
                expect(outMeta.codecFourCC == "hvc1", "Output HEVC")
                expect(outMeta.colorTag == "HLG", "Output HLG")
                expect(outMeta.bitsPerComponent == 10, "Output 10-bit")
                expect(!outMeta.hasAudio, "Muted output must have no audio")
                expect(abs(outMeta.duration - 2.0) < 0.2, "Trimmed duration ~2.0s")
                expect(outMeta.creationDate != nil, "Creation date must be preserved")
                expect(outMeta.locationISO6709 == meta.locationISO6709, "Location ISO6709 must be preserved")
                expect(outMeta.cameraMake == meta.cameraMake, "Camera make must be preserved")
                expect(outMeta.cameraModel == meta.cameraModel, "Camera model must be preserved")
                expect(outMeta.lensModel == meta.lensModel, "Lens model must be preserved")
                try? FileManager.default.removeItem(at: outURL)
                print("END-TO-END HLG + CAMERA/LENS METADATA EXPORT TEST PASSED")

                // 8. Mid-export cancellation test (with audio enabled to exercise both video+audio queues)
                let cancelURL = FileManager.default.temporaryDirectory.appendingPathComponent("cancel_test_1080HLG.mov")
                let cancelEdit = VideoEditConfig(
                    trimStart: 0.0,
                    trimEnd: min(meta.duration, 15.0),
                    rotation: .deg0,
                    cropTo9x16: true,
                    isMuted: false
                )
                let cancelStart = Date()
                let cancelTask = Task {
                    try await engine.export(inputURL: inURL, outputURL: cancelURL, edit: cancelEdit, settings: settings)
                }
                try? await Task.sleep(nanoseconds: 150_000_000) // 0.15s into render
                cancelTask.cancel()
                var gotCancelledError = false
                do {
                    _ = try await cancelTask.value
                } catch is CancellationError {
                    gotCancelledError = true
                } catch let e as HLGExportError {
                    if case .cancelled = e { gotCancelledError = true }
                }
                let elapsed = Date().timeIntervalSince(cancelStart)
                print("Cancel test returned in \(String(format: "%.2f", elapsed))s, cancelled=\(gotCancelledError)")
                expect(gotCancelledError, "Cancellation must throw HLGExportError.cancelled")
                expect(elapsed < 2.0, "Cancellation must finish promptly without deadlock")
                expect(!FileManager.default.fileExists(atPath: cancelURL.path), "Partial file must be cleaned up on cancel")
                print("MID-EXPORT CANCELLATION TEST PASSED")
            } catch {
                fputs("E2E FAIL: \(error)\n", stderr)
                exit(1)
            }
        }
    }
}
