import AVFoundation
import CoreLocation
import HLGCore
import Photos
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum ItemExportStatus: Equatable {
    case pending
    case exporting(Double)
    case saved
    case failed(String)
}

struct VideoQueueItem: Identifiable {
    let id: UUID
    let sourceURL: URL
    let fileName: String
    let metadata: VideoMetadata
    var edit: VideoEditConfig
    var thumbnail: UIImage?
    var status: ItemExportStatus = .pending
}

@MainActor
final class AppStore: ObservableObject {
    static let albumName = "StoriesHLG"

    @Published var items: [VideoQueueItem] = []
    @Published var selectedItemID: UUID?
    @Published var isImporting: Bool = false
    @Published var importError: String?

    @Published var settings: ExportSettings {
        didSet { persistSettings() }
    }

    @Published var isExporting: Bool = false
    @Published var isCancellingExport: Bool = false
    @Published var showExportSheet: Bool = false
    @Published var exportItemIDs: [UUID] = []
    @Published var currentExportIndex: Int = 0
    @Published var totalExportCount: Int = 0
    @Published var exportFinishedSummary: String?
    @Published var exportErrors: [String] = []

    private let engine = HLGExportEngine()
    private var exportTask: Task<Void, Never>?

    init() {
        let defaults = UserDefaults.standard
        let fps = FPSMode(rawValue: defaults.string(forKey: "hlg.fpsMode") ?? "") ?? .cap30
        let bitrate = BitratePreset(rawValue: defaults.integer(forKey: "hlg.bitrate")) ?? .optimal
        let dest = SaveDestination(rawValue: defaults.string(forKey: "hlg.saveDestination") ?? "") ?? .dedicatedAlbum
        self.settings = ExportSettings(fpsMode: fps, bitrate: bitrate, saveDestination: dest)
    }

    private func persistSettings() {
        let defaults = UserDefaults.standard
        defaults.set(settings.fpsMode.rawValue, forKey: "hlg.fpsMode")
        defaults.set(settings.bitrate.rawValue, forKey: "hlg.bitrate")
        defaults.set(settings.saveDestination.rawValue, forKey: "hlg.saveDestination")
    }

    func bindingForItem(id: UUID) -> Binding<VideoQueueItem>? {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        return Binding(
            get: { self.items[index] },
            set: { self.items[index] = $0 }
        )
    }

    func removeItem(id: UUID) {
        if let idx = items.firstIndex(where: { $0.id == id }) {
            let url = items[idx].sourceURL
            items.remove(at: idx)
            try? FileManager.default.removeItem(at: url)
            if selectedItemID == id {
                selectedItemID = nil
            }
        }
    }

    func clearAll() {
        for item in items {
            try? FileManager.default.removeItem(at: item.sourceURL)
        }
        items.removeAll()
        selectedItemID = nil
    }

    // MARK: - Bulk Actions

    func applyMuteToAll(_ muted: Bool) {
        for i in items.indices {
            items[i].edit.isMuted = muted
        }
    }

    func applyCrop9x16ToAll(_ enabled: Bool) {
        for i in items.indices {
            items[i].edit.cropTo9x16 = enabled
            if !enabled {
                items[i].edit.panX = 0
                items[i].edit.panY = 0
                items[i].edit.zoom = 1.0
            }
        }
    }

    func applyRotateClockwiseToAll() {
        for i in items.indices {
            items[i].edit.rotation = items[i].edit.rotation.rotatedClockwise()
            items[i].edit.panX = 0
            items[i].edit.panY = 0
            items[i].edit.zoom = 1.0
        }
    }

    // MARK: - Import from PHPicker

    func handlePickedResults(_ results: [PHPickerResult]) {
        guard !results.isEmpty else { return }
        isImporting = true
        importError = nil

        let wasEmpty = items.isEmpty
        Task {
            var addedIDs: [UUID] = []
            for (offset, result) in results.enumerated() {
                let provider = result.itemProvider
                guard provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) else { continue }
                do {
                    let (copiedURL, originalName) = try await Self.copyPickedMovie(
                        from: provider,
                        assetIdentifier: result.assetIdentifier,
                        fallbackIndex: offset + 1
                    )
                    let meta = try await engine.inspect(url: copiedURL)
                    let thumb = await Self.generateThumbnail(url: copiedURL)
                    let edit = VideoEditConfig(
                        trimStart: 0,
                        trimEnd: meta.duration,
                        rotation: .deg0,
                        cropTo9x16: true,
                        panX: 0,
                        panY: 0,
                        zoom: 1.0,
                        isMuted: false
                    )
                    let item = VideoQueueItem(
                        id: UUID(),
                        sourceURL: copiedURL,
                        fileName: originalName,
                        metadata: meta,
                        edit: edit,
                        thumbnail: thumb
                    )
                    items.append(item)
                    addedIDs.append(item.id)
                } catch {
                    importError = "Не удалось загрузить видео: \(error.localizedDescription)"
                }
            }
            isImporting = false
            // If user picked a single video from an empty queue, jump straight into editor
            if wasEmpty && addedIDs.count == 1 {
                selectedItemID = addedIDs.first
            }
        }
    }

    private static func copyPickedMovie(
        from provider: NSItemProvider,
        assetIdentifier: String?,
        fallbackIndex: Int
    ) async throws -> (url: URL, originalBaseName: String) {
        // Resolve the true original filename from PHAsset if Photos permission is already granted
        var resolvedBaseName: String? = nil
        if let assetID = assetIdentifier {
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil)
            if let phAsset = assets.firstObject,
               let resource = PHAssetResource.assetResources(for: phAsset).first {
                let raw = URL(fileURLWithPath: resource.originalFilename).deletingPathExtension().lastPathComponent
                if !raw.isEmpty {
                    resolvedBaseName = raw
                }
            }
        }

        return try await withCheckedThrowingContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { tempURL, error in
                if let error = error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let tempURL = tempURL else {
                    continuation.resume(throwing: HLGExportError.readerStartFailed("Файл не получен из Фото"))
                    return
                }
                let fm = FileManager.default
                let itemDir = fm.temporaryDirectory
                    .appendingPathComponent("hlg_imports", isDirectory: true)
                    .appendingPathComponent(UUID().uuidString, isDirectory: true)
                try? fm.createDirectory(at: itemDir, withIntermediateDirectories: true)

                let ext = tempURL.pathExtension.isEmpty ? "mov" : tempURL.pathExtension
                let providerName = provider.suggestedName
                    .map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
                let tempBase = tempURL.deletingPathExtension().lastPathComponent
                let baseName = [resolvedBaseName, providerName, tempBase]
                    .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .first(where: { !$0.isEmpty }) ?? "Video_\(fallbackIndex)"

                let destURL = itemDir.appendingPathComponent("\(baseName).\(ext)")
                do {
                    if fm.fileExists(atPath: destURL.path) {
                        try fm.removeItem(at: destURL)
                    }
                    try fm.copyItem(at: tempURL, to: destURL)
                    continuation.resume(returning: (destURL, baseName))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private static func generateThumbnail(url: URL) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            let asset = AVURLAsset(url: url)
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 240, height: 320)
            let cg = try? gen.copyCGImage(at: CMTime(seconds: 0.2, preferredTimescale: 600), actualTime: nil)
            return cg.map { UIImage(cgImage: $0) }
        }.value
    }

    // MARK: - Export (Single or Batch)

    func startExport(itemIDs: [UUID]? = nil) {
        guard !isExporting else { return }
        let targetIDs = itemIDs ?? items.map(\.id)
        guard !targetIDs.isEmpty else { return }

        for i in items.indices where targetIDs.contains(items[i].id) {
            items[i].status = .pending
        }

        isExporting = true
        isCancellingExport = false
        showExportSheet = true
        exportItemIDs = targetIDs
        currentExportIndex = 0
        totalExportCount = targetIDs.count
        exportFinishedSummary = nil
        exportErrors = []

        let currentSettings = settings

        exportTask = Task {
            UIApplication.shared.isIdleTimerDisabled = true
            defer {
                UIApplication.shared.isIdleTimerDisabled = false
                isExporting = false
                isCancellingExport = false
            }

            let authorized = await Self.requestPhotoPermission(for: currentSettings.saveDestination)
            guard authorized else {
                exportErrors.append("Нет доступа к «Фото». Разрешите доступ в Настройках iPhone → StoriesHLG.")
                exportFinishedSummary = "Экспорт не выполнен"
                return
            }

            let album: PHAssetCollection?
            if currentSettings.saveDestination == .dedicatedAlbum {
                album = try? await Self.findOrCreateAlbum(named: Self.albumName)
            } else {
                album = nil
            }

            var savedCount = 0
            let exportDir = FileManager.default.temporaryDirectory.appendingPathComponent("hlg_exports", isDirectory: true)
            try? FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)

            for (idx, id) in targetIDs.enumerated() {
                if Task.isCancelled { break }
                guard let itemIndex = items.firstIndex(where: { $0.id == id }) else { continue }
                let item = items[itemIndex]
                currentExportIndex = idx + 1
                items[itemIndex].status = .exporting(0.01)

                let itemExportDir = exportDir.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try? FileManager.default.createDirectory(at: itemExportDir, withIntermediateDirectories: true)
                let outputFilename = OutputNaming.hlgFilename(for: item.fileName)
                let outURL = itemExportDir.appendingPathComponent(outputFilename)
                do {
                    _ = try await engine.export(
                        inputURL: item.sourceURL,
                        outputURL: outURL,
                        edit: item.edit,
                        settings: currentSettings,
                        onProgress: { progress in
                            Task { @MainActor [weak self] in
                                guard let self, let i = self.items.firstIndex(where: { $0.id == id }) else { return }
                                self.items[i].status = .exporting(progress)
                            }
                        }
                    )

                    try await Self.saveVideoToPhotos(
                        fileURL: outURL,
                        outputFilename: outputFilename,
                        metadata: item.metadata,
                        album: album
                    )
                    try? FileManager.default.removeItem(at: itemExportDir)

                    if let i = items.firstIndex(where: { $0.id == id }) {
                        items[i].status = .saved
                    }
                    savedCount += 1
                } catch is CancellationError {
                    try? FileManager.default.removeItem(at: itemExportDir)
                    if let i = items.firstIndex(where: { $0.id == id }) {
                        items[i].status = .pending
                    }
                    break
                } catch let err as HLGExportError where err.localizedDescription == HLGExportError.cancelled.localizedDescription {
                    try? FileManager.default.removeItem(at: itemExportDir)
                    if let i = items.firstIndex(where: { $0.id == id }) {
                        items[i].status = .pending
                    }
                    break
                } catch {
                    try? FileManager.default.removeItem(at: itemExportDir)
                    if let i = items.firstIndex(where: { $0.id == id }) {
                        items[i].status = .failed(error.localizedDescription)
                    }
                    exportErrors.append("\(item.fileName): \(error.localizedDescription)")
                }
            }

            if Task.isCancelled || isCancellingExport {
                // Reset any unfinished items back to pending
                for i in items.indices where targetIDs.contains(items[i].id) {
                    if case .exporting = items[i].status {
                        items[i].status = .pending
                    }
                }
                if savedCount == 0 {
                    showExportSheet = false
                } else {
                    exportFinishedSummary = "Экспорт отменён (сохранено: \(savedCount) из \(targetIDs.count))"
                }
            } else if exportErrors.isEmpty {
                let destLabel = album != nil ? "в альбом «\(Self.albumName)»" : "в «Фото»"
                exportFinishedSummary = savedCount == 1
                    ? "Готово! Видео сохранено \(destLabel)."
                    : "Готово! Сохранено \(savedCount) видео \(destLabel)."
            } else {
                exportFinishedSummary = "Сохранено \(savedCount) из \(targetIDs.count)"
            }
        }
    }

    func cancelExport() {
        guard isExporting else {
            showExportSheet = false
            return
        }
        isCancellingExport = true
        exportTask?.cancel()
    }

    // MARK: - Photos Library Helpers

    private static func requestPhotoPermission(for destination: SaveDestination) async -> Bool {
        let level: PHAccessLevel = (destination == .dedicatedAlbum) ? .readWrite : .addOnly
        let status = await PHPhotoLibrary.requestAuthorization(for: level)
        if status == .authorized || status == .limited {
            return true
        }
        // Fallback to addOnly if readWrite denied
        if level == .readWrite {
            let addStatus = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            return addStatus == .authorized || addStatus == .limited
        }
        return false
    }

    private static func findOrCreateAlbum(named title: String) async throws -> PHAssetCollection? {
        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(format: "title = %@", title)
        if let existing = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: fetchOptions).firstObject {
            return existing
        }

        var placeholderID: String?
        try await PHPhotoLibrary.shared().performChanges {
            let req = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
            placeholderID = req.placeholderForCreatedAssetCollection.localIdentifier
        }
        guard let id = placeholderID else { return nil }
        return PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject
    }

    private static func saveVideoToPhotos(
        fileURL: URL,
        outputFilename: String,
        metadata: VideoMetadata,
        album: PHAssetCollection?
    ) async throws {
        var parsedLocation: CLLocation? = nil
        if let iso = metadata.locationISO6709,
           let coords = OutputNaming.parseISO6709(iso) {
            if let alt = coords.altitude {
                parsedLocation = CLLocation(
                    coordinate: CLLocationCoordinate2D(latitude: coords.latitude, longitude: coords.longitude),
                    altitude: alt,
                    horizontalAccuracy: 10,
                    verticalAccuracy: 10,
                    timestamp: metadata.creationDate ?? Date()
                )
            } else {
                parsedLocation = CLLocation(latitude: coords.latitude, longitude: coords.longitude)
            }
        }

        try await PHPhotoLibrary.shared().performChanges {
            let creationRequest = PHAssetCreationRequest.forAsset()
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = outputFilename
            options.shouldMoveFile = false
            creationRequest.addResource(with: .video, fileURL: fileURL, options: options)

            if let creationDate = metadata.creationDate {
                creationRequest.creationDate = creationDate
            }
            if let location = parsedLocation {
                creationRequest.location = location
            }

            if let placeholder = creationRequest.placeholderForCreatedAsset,
               let album = album,
               let albumReq = PHAssetCollectionChangeRequest(for: album) {
                albumReq.addAssets([placeholder] as NSFastEnumeration)
            }
        }
    }
}
