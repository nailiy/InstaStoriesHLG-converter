import AVFoundation
import CoreGraphics
import XCTest
@testable import HLGCore

final class HLGCoreTests: XCTestCase {

    func testPortrait4KiPhoneTo1080x1920() {
        // Typical iPhone portrait: raw 3840x2160 with 90 deg CW preferredTransform
        let natural = CGSize(width: 3840, height: 2160)
        let pref = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 2160, ty: 0)
        let edit = VideoEditConfig(trimStart: 0, trimEnd: 15, rotation: .deg0, cropTo9x16: true)

        let geom = TransformCalculator.computeGeometry(
            naturalSize: natural,
            preferredTransform: pref,
            edit: edit
        )

        XCTAssertEqual(geom.renderSize, CGSize(width: 1080, height: 1920))
        XCTAssertEqual(geom.effectiveScale, 0.5, accuracy: 0.0001)
        XCTAssertEqual(geom.maxPanOffsetX, 0, accuracy: 0.001)
        XCTAssertEqual(geom.maxPanOffsetY, 0, accuracy: 0.001)

        // Verify all 4 corners of raw video map exactly onto [0, 1080] x [0, 1920]
        let mapped = CGRect(origin: .zero, size: natural).applying(geom.layerTransform)
        XCTAssertEqual(mapped.minX, 0, accuracy: 0.5)
        XCTAssertEqual(mapped.minY, 0, accuracy: 0.5)
        XCTAssertEqual(mapped.width, 1080, accuracy: 0.5)
        XCTAssertEqual(mapped.height, 1920, accuracy: 0.5)
    }

    func testLandscape4KCropTo9x16WithPan() {
        let natural = CGSize(width: 3840, height: 2160)
        let pref = CGAffineTransform.identity

        // Centered crop
        let centered = TransformCalculator.computeGeometry(
            naturalSize: natural,
            preferredTransform: pref,
            edit: VideoEditConfig(trimStart: 0, trimEnd: 10, rotation: .deg0, cropTo9x16: true, panX: 0, panY: 0, zoom: 1.0)
        )
        XCTAssertEqual(centered.renderSize, CGSize(width: 1080, height: 1920))
        // Height 2160 must fill 1920 -> scale = 1920/2160 = 0.8888...
        XCTAssertEqual(centered.effectiveScale, 1920.0 / 2160.0, accuracy: 0.0001)
        XCTAssertGreaterThan(centered.maxPanOffsetX, 1000) // plenty of horizontal pan slack
        XCTAssertEqual(centered.maxPanOffsetY, 0, accuracy: 0.001)

        // Pan all the way left (panX = +1 moves image right so left edge hits 0)
        let leftEdge = TransformCalculator.computeGeometry(
            naturalSize: natural,
            preferredTransform: pref,
            edit: VideoEditConfig(trimStart: 0, trimEnd: 10, rotation: .deg0, cropTo9x16: true, panX: 1.0, panY: 0, zoom: 1.0)
        )
        let leftMapped = CGRect(origin: .zero, size: natural).applying(leftEdge.layerTransform)
        XCTAssertEqual(leftMapped.minX, 0, accuracy: 0.5)

        // Pan all the way right (panX = -1 moves image left so right edge hits 1080)
        let rightEdge = TransformCalculator.computeGeometry(
            naturalSize: natural,
            preferredTransform: pref,
            edit: VideoEditConfig(trimStart: 0, trimEnd: 10, rotation: .deg0, cropTo9x16: true, panX: -1.0, panY: 0, zoom: 1.0)
        )
        let rightMapped = CGRect(origin: .zero, size: natural).applying(rightEdge.layerTransform)
        XCTAssertEqual(rightMapped.maxX, 1080, accuracy: 0.5)
    }

    func testLandscapeRotated90BecomesFull9x16NoCrop() {
        let natural = CGSize(width: 3840, height: 2160)
        let pref = CGAffineTransform.identity

        for rot in [RotationAngle.deg90, RotationAngle.deg270] {
            let geom = TransformCalculator.computeGeometry(
                naturalSize: natural,
                preferredTransform: pref,
                edit: VideoEditConfig(trimStart: 0, trimEnd: 10, rotation: rot, cropTo9x16: true)
            )
            XCTAssertEqual(geom.renderSize, CGSize(width: 1080, height: 1920))
            XCTAssertEqual(geom.maxPanOffsetX, 0, accuracy: 0.001)
            XCTAssertEqual(geom.maxPanOffsetY, 0, accuracy: 0.001)
            let mapped = CGRect(origin: .zero, size: natural).applying(geom.layerTransform)
            XCTAssertEqual(mapped.minX, 0, accuracy: 0.5)
            XCTAssertEqual(mapped.minY, 0, accuracy: 0.5)
            XCTAssertEqual(mapped.width, 1080, accuracy: 0.5)
            XCTAssertEqual(mapped.height, 1920, accuracy: 0.5)
        }
    }

    func testLandscapeWithoutCropKeeps1920x1080() {
        let natural = CGSize(width: 3840, height: 2160)
        let geom = TransformCalculator.computeGeometry(
            naturalSize: natural,
            preferredTransform: .identity,
            edit: VideoEditConfig(trimStart: 0, trimEnd: 10, rotation: .deg0, cropTo9x16: false)
        )
        XCTAssertEqual(geom.renderSize, CGSize(width: 1920, height: 1080))
    }

    func testRotation180MapsCleanlyOntoFrame() {
        let natural = CGSize(width: 3840, height: 2160)
        let pref = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 2160, ty: 0)
        let geom = TransformCalculator.computeGeometry(
            naturalSize: natural,
            preferredTransform: pref,
            edit: VideoEditConfig(trimStart: 0, trimEnd: 10, rotation: .deg180, cropTo9x16: true)
        )
        let mapped = CGRect(origin: .zero, size: natural).applying(geom.layerTransform)
        XCTAssertEqual(mapped.minX, 0, accuracy: 0.5)
        XCTAssertEqual(mapped.minY, 0, accuracy: 0.5)
        XCTAssertEqual(mapped.width, 1080, accuracy: 0.5)
        XCTAssertEqual(mapped.height, 1920, accuracy: 0.5)
    }

    func testFPSResolution() {
        let cap60 = TransformCalculator.resolveFrameRate(sourceFPS: 59.94, mode: .cap30)
        XCTAssertEqual(cap60.targetFPS, 29.97, accuracy: 0.1)

        let cap24 = TransformCalculator.resolveFrameRate(sourceFPS: 23.976, mode: .cap30)
        XCTAssertEqual(cap24.targetFPS, 23.976, accuracy: 0.1)

        let orig60 = TransformCalculator.resolveFrameRate(sourceFPS: 60.0, mode: .original)
        XCTAssertEqual(orig60.targetFPS, 59.94, accuracy: 0.1)
    }

    func testOutputNamingAndISO6709() {
        XCTAssertEqual(OutputNaming.hlgFilename(for: "IMG_4823.MOV"), "IMG_4823_1080HLG.mov")
        XCTAssertEqual(OutputNaming.hlgFilename(for: "IMG_4823"), "IMG_4823_1080HLG.mov")
        XCTAssertEqual(OutputNaming.hlgFilename(for: "IMG_4823_1080HLG.mov"), "IMG_4823_1080HLG.mov")

        let coords = OutputNaming.parseISO6709("+07.9789+098.2779+001.865/")
        XCTAssertNotNil(coords)
        XCTAssertEqual(coords?.latitude ?? 0, 7.9789, accuracy: 0.0001)
        XCTAssertEqual(coords?.longitude ?? 0, 98.2779, accuracy: 0.0001)
        XCTAssertEqual(coords?.altitude ?? 0, 1.865, accuracy: 0.001)
    }
}
