import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

public final class HLGExportEngine: Sendable {
    public init() {}

    /// Reads essential metadata from a local video file.
    public func inspect(url: URL) async throws -> VideoMetadata {
        let asset = AVURLAsset(url: url)
        let durationCM = try await asset.load(.duration)
        let duration = CMTimeGetSeconds(durationCM)

        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let videoTrack = videoTracks.first else {
            throw HLGExportError.noVideoTrack
        }

        let naturalSize = try await videoTrack.load(.naturalSize)
        let preferredTransform = try await videoTrack.load(.preferredTransform)
        let nominalFPS = try await videoTrack.load(.nominalFrameRate)
        let estimatedBitrate = try await videoTrack.load(.estimatedDataRate)
        let formatDescriptions = try await videoTrack.load(.formatDescriptions)

        let displaySize = TransformCalculator.uprightSize(
            naturalSize: naturalSize,
            preferredTransform: preferredTransform
        )

        var codecFourCC = "unknown"
        var primaries: String?
        var transfer: String?
        var bits = 8

        if let fd = formatDescriptions.first {
            let sub = CMFormatDescriptionGetMediaSubType(fd)
            let bytes: [UInt8] = [
                UInt8((sub >> 24) & 0xff),
                UInt8((sub >> 16) & 0xff),
                UInt8((sub >> 8) & 0xff),
                UInt8(sub & 0xff)
            ]
            codecFourCC = String(bytes: bytes, encoding: .ascii) ?? "\(sub)"

            if let ext = CMFormatDescriptionGetExtensions(fd) as? [String: Any] {
                primaries = ext["CVImageBufferColorPrimaries"] as? String
                transfer = ext["CVImageBufferTransferFunction"] as? String
                if let b = ext["BitsPerComponent"] as? Int {
                    bits = b
                }
            }
        }

        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0

        let containerMeta = await Self.extractStandardMetadata(from: asset)

        return VideoMetadata(
            duration: duration.isFinite ? max(0, duration) : 0,
            naturalSize: naturalSize,
            preferredTransform: preferredTransform,
            displaySize: displaySize,
            nominalFrameRate: nominalFPS,
            estimatedBitrateBps: estimatedBitrate,
            fileSizeBytes: fileSize,
            codecFourCC: codecFourCC,
            colorPrimaries: primaries,
            transferFunction: transfer,
            bitsPerComponent: bits,
            hasAudio: !audioTracks.isEmpty,
            creationDate: containerMeta.creationDate,
            locationISO6709: containerMeta.locationISO6709,
            cameraMake: containerMeta.make,
            cameraModel: containerMeta.model
        )
    }

    private struct ExtractedContainerMetadata {
        var creationDate: Date?
        var locationISO6709: String?
        var locationAccuracy: String?
        var make: String?
        var model: String?
        var software: String?
        var writerItems: [AVMetadataItem] = []
    }

    private static func extractStandardMetadata(from asset: AVAsset) async -> ExtractedContainerMetadata {
        var result = ExtractedContainerMetadata()

        if let creationItem = try? await asset.load(.creationDate),
           let d = try? await creationItem.load(.dateValue) {
            result.creationDate = d
        }

        let allMetadata = (try? await asset.load(.metadata)) ?? []
        let commonMetadata = (try? await asset.load(.commonMetadata)) ?? []
        let combined = allMetadata + commonMetadata

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoFormatterBasic = ISO8601DateFormatter()
        isoFormatterBasic.formatOptions = [.withInternetDateTime]

        for item in combined {
            let id = item.identifier
            let commonKey = item.commonKey
            let strVal = (try? await item.load(.stringValue))?.trimmingCharacters(in: .whitespacesAndNewlines)

            if result.creationDate == nil,
               id == .quickTimeMetadataCreationDate || commonKey == .commonKeyCreationDate {
                if let d = try? await item.load(.dateValue) {
                    result.creationDate = d
                } else if let s = strVal {
                    result.creationDate = isoFormatter.date(from: s) ?? isoFormatterBasic.date(from: s)
                }
            } else if result.locationISO6709 == nil,
                      id == .quickTimeMetadataLocationISO6709 || commonKey == .commonKeyLocation,
                      let s = strVal, !s.isEmpty {
                result.locationISO6709 = s
            } else if result.make == nil,
                      id == .quickTimeMetadataMake || commonKey == .commonKeyMake,
                      let s = strVal, !s.isEmpty {
                result.make = s
            } else if result.model == nil,
                      id == .quickTimeMetadataModel || commonKey == .commonKeyModel,
                      let s = strVal, !s.isEmpty {
                result.model = s
            } else if result.software == nil,
                      id == .quickTimeMetadataSoftware || commonKey == .commonKeySoftware,
                      let s = strVal, !s.isEmpty {
                result.software = s
            }
        }

        // Build clean, MP4-compatible metadata items (standard common keys + QuickTime keys)
        var writerItems: [AVMetadataItem] = []

        if let date = result.creationDate {
            let isoString = isoFormatterBasic.string(from: date)
            let item = AVMutableMetadataItem()
            item.identifier = .commonIdentifierCreationDate
            item.value = isoString as NSString
            item.dataType = kCMMetadataBaseDataType_UTF8 as String
            writerItems.append(item)
        }
        if let loc = result.locationISO6709 {
            let item = AVMutableMetadataItem()
            item.identifier = .commonIdentifierLocation
            item.value = loc as NSString
            item.dataType = kCMMetadataBaseDataType_UTF8 as String
            writerItems.append(item)
        }
        if let make = result.make {
            let item = AVMutableMetadataItem()
            item.identifier = .quickTimeMetadataMake
            item.value = make as NSString
            item.dataType = kCMMetadataBaseDataType_UTF8 as String
            writerItems.append(item)
        }
        if let model = result.model {
            let item = AVMutableMetadataItem()
            item.identifier = .quickTimeMetadataModel
            item.value = model as NSString
            item.dataType = kCMMetadataBaseDataType_UTF8 as String
            writerItems.append(item)
        }
        if let sw = result.software {
            let item = AVMutableMetadataItem()
            item.identifier = .quickTimeMetadataSoftware
            item.value = sw as NSString
            item.dataType = kCMMetadataBaseDataType_UTF8 as String
            writerItems.append(item)
        }

        result.writerItems = writerItems
        return result
    }

    /// Exports a video directly to clean 1080p 10-bit HEVC Rec.2020 HLG (.mp4 with faststart).
    public func export(
        inputURL: URL,
        outputURL: URL,
        edit: VideoEditConfig,
        settings: ExportSettings,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> URL {
        let sourceAsset = AVURLAsset(url: inputURL)
        let totalDurationCM = try await sourceAsset.load(.duration)
        let totalDuration = CMTimeGetSeconds(totalDurationCM)

        let videoTracks = try await sourceAsset.loadTracks(withMediaType: .video)
        guard let srcVideoTrack = videoTracks.first else {
            throw HLGExportError.noVideoTrack
        }

        let clampedStart = max(0, min(edit.trimStart, totalDuration))
        let clampedEnd = max(clampedStart, min(edit.trimEnd, totalDuration))
        let trimmedSeconds = clampedEnd - clampedStart
        guard trimmedSeconds >= 0.2 else {
            throw HLGExportError.invalidTrimRange
        }

        let naturalSize = try await srcVideoTrack.load(.naturalSize)
        let preferredTransform = try await srcVideoTrack.load(.preferredTransform)
        let sourceFPS = try await srcVideoTrack.load(.nominalFrameRate)

        let audioTracks = try await sourceAsset.loadTracks(withMediaType: .audio)
        var selectedAudioTrack: AVAssetTrack? = nil
        if !edit.isMuted && !audioTracks.isEmpty {
            // Prefer standard AAC track over Apple Spatial Audio (apac)
            for track in audioTracks {
                let descs = try await track.load(.formatDescriptions)
                if let fd = descs.first,
                   CMFormatDescriptionGetMediaSubType(fd) == kAudioFormatMPEG4AAC {
                    selectedAudioTrack = track
                    break
                }
            }
            if selectedAudioTrack == nil {
                selectedAudioTrack = audioTracks.first
            }
        }

        // 1. Build trimmed composition starting cleanly at t = 0
        let trimStartCM = CMTime(seconds: clampedStart, preferredTimescale: 600)
        let trimDurationCM = CMTime(seconds: trimmedSeconds, preferredTimescale: 600)
        let trimRange = CMTimeRange(start: trimStartCM, duration: trimDurationCM)

        let composition = AVMutableComposition()
        guard let compVideoTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw HLGExportError.exportFailed("Не удалось создать видеодорожку композиции.")
        }
        try compVideoTrack.insertTimeRange(trimRange, of: srcVideoTrack, at: .zero)
        compVideoTrack.preferredTransform = preferredTransform

        var compAudioTrack: AVMutableCompositionTrack? = nil
        if let srcAudio = selectedAudioTrack,
           let cAudio = composition.addMutableTrack(
               withMediaType: .audio,
               preferredTrackID: kCMPersistentTrackID_Invalid
           ) {
            let audioTimeRange = try await srcAudio.load(.timeRange)
            let safeAudioRange = audioTimeRange.intersection(trimRange)
            if safeAudioRange.duration.seconds > 0.05 {
                try cAudio.insertTimeRange(safeAudioRange, of: srcAudio, at: .zero)
                compAudioTrack = cAudio
            }
        }

        // 2. Compute exact geometry & FPS
        let geometry = TransformCalculator.computeGeometry(
            naturalSize: naturalSize,
            preferredTransform: preferredTransform,
            edit: edit
        )
        let (frameDuration, targetFPS) = TransformCalculator.resolveFrameRate(
            sourceFPS: sourceFPS,
            mode: settings.fpsMode
        )

        // 3. Configure pure 10-bit Rec.2020 HLG video composition
        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = geometry.renderSize
        videoComposition.frameDuration = frameDuration
        videoComposition.colorPrimaries = AVVideoColorPrimaries_ITU_R_2020
        videoComposition.colorTransferFunction = AVVideoTransferFunction_ITU_R_2100_HLG
        videoComposition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_2020

        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: composition.duration)
        let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: compVideoTrack)
        layerInstruction.setTransform(geometry.layerTransform, at: .zero)
        instruction.layerInstructions = [layerInstruction]
        videoComposition.instructions = [instruction]

        // 4. Prepare Reader & Writer
        try? FileManager.default.removeItem(at: outputURL)

        let reader = try AVAssetReader(asset: composition)
        let videoReaderOutput = AVAssetReaderVideoCompositionOutput(
            videoTracks: [compVideoTrack],
            videoSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            ]
        )
        videoReaderOutput.videoComposition = videoComposition
        videoReaderOutput.alwaysCopiesSampleData = false
        reader.add(videoReaderOutput)

        var audioReaderOutput: AVAssetReaderTrackOutput? = nil
        if let cAudio = compAudioTrack {
            let aOut = AVAssetReaderTrackOutput(
                track: cAudio,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsNonInterleaved: false
                ]
            )
            aOut.alwaysCopiesSampleData = false
            reader.add(aOut)
            audioReaderOutput = aOut
        }

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true

        // Preserve standard container metadata (creation date, GPS location, camera make/model)
        let preservedMeta = await Self.extractStandardMetadata(from: sourceAsset)
        if !preservedMeta.writerItems.isEmpty {
            writer.metadata = preservedMeta.writerItems
        }

        let gopFrames = max(24, Int(round(targetFPS * 2.0)))
        let videoWriterInput = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.hevc,
                AVVideoWidthKey: Int(geometry.renderSize.width),
                AVVideoHeightKey: Int(geometry.renderSize.height),
                AVVideoColorPropertiesKey: [
                    AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                    AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020
                ],
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: settings.bitrate.bitsPerSecond,
                    AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel as String,
                    AVVideoMaxKeyFrameIntervalKey: gopFrames,
                    AVVideoExpectedSourceFrameRateKey: Int(round(targetFPS)),
                    AVVideoAllowFrameReorderingKey: true
                ]
            ]
        )
        videoWriterInput.expectsMediaDataInRealTime = false
        writer.add(videoWriterInput)

        var audioWriterInput: AVAssetWriterInput? = nil
        if audioReaderOutput != nil {
            let aIn = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVNumberOfChannelsKey: 2,
                    AVSampleRateKey: 48000,
                    AVEncoderBitRateKey: 192_000
                ]
            )
            aIn.expectsMediaDataInRealTime = false
            writer.add(aIn)
            audioWriterInput = aIn
        }

        guard reader.startReading() else {
            throw HLGExportError.readerStartFailed(reader.error?.localizedDescription ?? "unknown")
        }
        guard writer.startWriting() else {
            reader.cancelReading()
            throw HLGExportError.writerStartFailed(writer.error?.localizedDescription ?? "unknown")
        }
        writer.startSession(atSourceTime: .zero)

        let totalSec = max(0.1, CMTimeGetSeconds(composition.duration))

        // 5. Pump video & audio frames concurrently on background queues
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let group = DispatchGroup()
                let stateLock = NSLock()
                var wasCancelled = false

                group.enter()
                let videoQueue = DispatchQueue(label: "com.storieshlg.export.video", qos: .userInitiated)
                videoWriterInput.requestMediaDataWhenReady(on: videoQueue) {
                    while videoWriterInput.isReadyForMoreMediaData {
                        if Task.isCancelled {
                            stateLock.lock()
                            wasCancelled = true
                            stateLock.unlock()
                            reader.cancelReading()
                            videoWriterInput.markAsFinished()
                            group.leave()
                            return
                        }
                        if let sample = videoReaderOutput.copyNextSampleBuffer() {
                            let pts = CMSampleBufferGetPresentationTimeStamp(sample)
                            let progress = min(0.99, max(0.0, CMTimeGetSeconds(pts) / totalSec))
                            onProgress?(progress)
                            if !videoWriterInput.append(sample) {
                                videoWriterInput.markAsFinished()
                                group.leave()
                                return
                            }
                        } else {
                            videoWriterInput.markAsFinished()
                            group.leave()
                            return
                        }
                    }
                }

                if let aOut = audioReaderOutput, let aIn = audioWriterInput {
                    group.enter()
                    let audioQueue = DispatchQueue(label: "com.storieshlg.export.audio", qos: .userInitiated)
                    aIn.requestMediaDataWhenReady(on: audioQueue) {
                        while aIn.isReadyForMoreMediaData {
                            if Task.isCancelled {
                                stateLock.lock()
                                wasCancelled = true
                                stateLock.unlock()
                                reader.cancelReading()
                                aIn.markAsFinished()
                                group.leave()
                                return
                            }
                            if let sample = aOut.copyNextSampleBuffer() {
                                if !aIn.append(sample) {
                                    aIn.markAsFinished()
                                    group.leave()
                                    return
                                }
                            } else {
                                aIn.markAsFinished()
                                group.leave()
                                return
                            }
                        }
                    }
                }

                group.notify(queue: DispatchQueue(label: "com.storieshlg.export.finish")) {
                    stateLock.lock()
                    let cancelled = wasCancelled || Task.isCancelled
                    stateLock.unlock()

                    if cancelled {
                        writer.cancelWriting()
                        try? FileManager.default.removeItem(at: outputURL)
                        continuation.resume(throwing: HLGExportError.cancelled)
                        return
                    }

                    writer.finishWriting {
                        if writer.status == .completed {
                            onProgress?(1.0)
                            continuation.resume(returning: ())
                        } else {
                            try? FileManager.default.removeItem(at: outputURL)
                            let errMsg = writer.error?.localizedDescription ?? reader.error?.localizedDescription ?? "status \(writer.status.rawValue)"
                            continuation.resume(throwing: HLGExportError.exportFailed(errMsg))
                        }
                    }
                }
            }
        } onCancel: {
            reader.cancelReading()
        }

        return outputURL
    }
}
