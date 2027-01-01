import AVFoundation
import HLGCore
import SwiftUI
import UIKit

struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerHostUIView {
        let view = PlayerHostUIView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resize
        return view
    }

    func updateUIView(_ uiView: PlayerHostUIView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }

    final class PlayerHostUIView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}

struct EditorView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @Binding var item: VideoQueueItem
    let isSingleMode: Bool

    @State private var player: AVPlayer = AVPlayer()
    @State private var isPlaying: Bool = false
    @State private var currentTime: Double = 0
    @State private var timeObserver: Any?

    @State private var dragBasePan: CGPoint?
    @State private var pinchBaseZoom: Double?
    @State private var isInteractingCrop: Bool = false

    var body: some View {
        VStack(spacing: 12) {
            // Top metadata strip
            HStack(spacing: 6) {
                TagChip(text: item.metadata.resolutionLabel, tint: .secondary)
                TagChip(text: item.metadata.colorTag, tint: item.metadata.isHDR ? .orange : .gray)
                TagChip(text: item.metadata.fpsLabel, tint: .secondary)
                TagChip(text: "→ 1080p HLG", tint: .orange)
                Spacer()
                let estMB = TransformCalculator.estimatedFileSizeMB(
                    duration: item.edit.trimmedDuration,
                    bitrate: store.settings.bitrate,
                    isMuted: item.edit.isMuted
                )
                Text("≈ \(String(format: "%.1f", estMB)) МБ")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)

            // Interactive HDR Video Preview with 9:16 crop / pan / zoom / rotate
            previewCanvas
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 16)

            // Quick horizontal framing hint / presets when source is landscape
            if item.metadata.isLandscape {
                horizontalQuickBar
                    .padding(.horizontal, 16)
            }

            // Editing toolbar (Play, Rotate CCW/CW, Crop 9:16, Mute, Reset)
            toolsBar
                .padding(.horizontal, 16)

            // Timeline Trimmer
            TimelineTrimmerView(
                videoURL: item.sourceURL,
                duration: item.metadata.duration,
                trimStart: $item.edit.trimStart,
                trimEnd: $item.edit.trimEnd,
                currentTime: currentTime,
                onDragStateChanged: { dragging in
                    if dragging && isPlaying {
                        pausePlayer()
                    }
                },
                onSeek: { t in
                    seekPlayer(to: t)
                }
            )
            .padding(.horizontal, 20)

            // Bottom action bar (single mode includes quick settings + export; batch mode returns to queue or exports this one)
            bottomBar
        }
        .background(InteractivePopDisabler())
        .background(Color.black.ignoresSafeArea())
        .navigationTitle(item.fileName)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { setupPlayer() }
        .onDisappear { teardownPlayer() }
        .onChange(of: item.edit.isMuted) { muted in
            player.isMuted = muted
        }
    }

    // MARK: - Interactive Preview Canvas

    private var previewCanvas: some View {
        GeometryReader { outer in
            let rotSize = TransformCalculator.rotatedSize(
                uprightSize: item.metadata.displaySize,
                rotation: item.edit.rotation
            )
            let frameAspect: CGFloat = item.edit.cropTo9x16
                ? (9.0 / 16.0)
                : max(0.2, rotSize.width / max(1, rotSize.height))

            let boxSize = fittedSize(aspect: frameAspect, in: outer.size)

            // Scale matching TransformCalculator: aspect fill inside viewport * zoom
            let baseScale = max(boxSize.width / max(1, rotSize.width), boxSize.height / max(1, rotSize.height))
            let zoom = item.edit.cropTo9x16 ? CGFloat(item.edit.zoom) : 1.0
            let effScale = baseScale * zoom

            let scaledRotW = rotSize.width * effScale
            let scaledRotH = rotSize.height * effScale
            let maxPanX = max(0, (scaledRotW - boxSize.width) / 2.0)
            let maxPanY = max(0, (scaledRotH - boxSize.height) / 2.0)

            let offsetX = item.edit.cropTo9x16 ? CGFloat(item.edit.panX) * maxPanX : 0
            let offsetY = item.edit.cropTo9x16 ? CGFloat(item.edit.panY) * maxPanY : 0

            let uprightW = item.metadata.displaySize.width * effScale
            let uprightH = item.metadata.displaySize.height * effScale

            ZStack {
                Color.black

                PlayerLayerView(player: player)
                    .frame(width: uprightW, height: uprightH)
                    .rotationEffect(.degrees(Double(item.edit.rotation.rawValue)))
                    .offset(x: offsetX, y: offsetY)
                    .frame(width: boxSize.width, height: boxSize.height)
                    .clipped()
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(
                                isInteractingCrop ? Color.orange : Color.white.opacity(0.22),
                                lineWidth: isInteractingCrop ? 2 : 1
                            )
                    )
                    .overlay {
                        if isInteractingCrop {
                            RuleOfThirdsGrid()
                                .stroke(Color.white.opacity(0.35), lineWidth: 0.7)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                    .onTapGesture { togglePlay() }
                    .gesture(
                        DragGesture()
                            .onChanged { value in
                                guard item.edit.cropTo9x16 else { return }
                                isInteractingCrop = true
                                if dragBasePan == nil {
                                    dragBasePan = CGPoint(x: item.edit.panX, y: item.edit.panY)
                                }
                                let base = dragBasePan ?? .zero
                                if maxPanX > 1 {
                                    let nx = Double(base.x) + Double(value.translation.width / maxPanX)
                                    item.edit.panX = min(1, max(-1, nx))
                                }
                                if maxPanY > 1 {
                                    let ny = Double(base.y) + Double(value.translation.height / maxPanY)
                                    item.edit.panY = min(1, max(-1, ny))
                                }
                            }
                            .onEnded { _ in
                                dragBasePan = nil
                                isInteractingCrop = false
                            }
                    )
                    .simultaneousGesture(
                        MagnificationGesture()
                            .onChanged { mag in
                                guard item.edit.cropTo9x16 else { return }
                                isInteractingCrop = true
                                if pinchBaseZoom == nil {
                                    pinchBaseZoom = item.edit.zoom
                                }
                                let candidate = (pinchBaseZoom ?? 1.0) * Double(mag)
                                item.edit.zoom = min(4.0, max(1.0, candidate))
                            }
                            .onEnded { _ in
                                pinchBaseZoom = nil
                                isInteractingCrop = false
                            }
                    )

                if !isPlaying {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 52))
                        .foregroundStyle(.white.opacity(0.85))
                        .shadow(radius: 6)
                        .allowsHitTesting(false)
                }

                // Helpful hint when horizontal can be panned
                if item.edit.cropTo9x16 && (maxPanX > 8 || maxPanY > 8) && !isInteractingCrop {
                    VStack {
                        Spacer()
                        Text("Двигайте и приближайте кадр пальцами")
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(.bottom, 10)
                    }
                    .frame(width: boxSize.width, height: boxSize.height)
                    .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Horizontal Quick Mode Switcher

    private var horizontalQuickBar: some View {
        HStack(spacing: 8) {
            let isRotatedVertical = item.edit.rotation.isQuarterTurn
            let modeCrop = item.edit.cropTo9x16 && !isRotatedVertical
            let modeRotated = isRotatedVertical
            let modeOriginal = !item.edit.cropTo9x16 && !isRotatedVertical

            Button {
                item.edit.rotation = .deg0
                item.edit.cropTo9x16 = true
                item.edit.panX = 0
                item.edit.panY = 0
                item.edit.zoom = 1.0
            } label: {
                Text("Кроп 9:16")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(modeCrop ? Color.orange : Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                    .foregroundStyle(modeCrop ? .black : .primary)
            }

            Button {
                item.edit.rotation = item.edit.rotation == .deg90 ? .deg270 : .deg90
                item.edit.cropTo9x16 = true
                item.edit.panX = 0
                item.edit.panY = 0
                item.edit.zoom = 1.0
            } label: {
                Text("Повернуть 90°")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(modeRotated ? Color.orange : Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                    .foregroundStyle(modeRotated ? .black : .primary)
            }

            Button {
                item.edit.rotation = .deg0
                item.edit.cropTo9x16 = false
                item.edit.panX = 0
                item.edit.panY = 0
                item.edit.zoom = 1.0
            } label: {
                Text("16:9 без кропа")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(modeOriginal ? Color.orange : Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                    .foregroundStyle(modeOriginal ? .black : .primary)
            }
        }
    }

    // MARK: - Tools Bar

    private var toolsBar: some View {
        HStack(spacing: 10) {
            ToolButton(icon: isPlaying ? "pause.fill" : "play.fill", label: isPlaying ? "Пауза" : "Плей", active: false) {
                togglePlay()
            }
            ToolButton(icon: "rotate.left", label: "-90°", active: false) {
                item.edit.rotation = item.edit.rotation.rotatedCounterClockwise()
                item.edit.panX = 0
                item.edit.panY = 0
                item.edit.zoom = 1.0
            }
            ToolButton(icon: "rotate.right", label: "+90°", active: item.edit.rotation != .deg0) {
                item.edit.rotation = item.edit.rotation.rotatedClockwise()
                item.edit.panX = 0
                item.edit.panY = 0
                item.edit.zoom = 1.0
            }
            ToolButton(icon: "crop", label: item.edit.cropTo9x16 ? "9:16" : "Исх.", active: item.edit.cropTo9x16) {
                item.edit.cropTo9x16.toggle()
                item.edit.panX = 0
                item.edit.panY = 0
                item.edit.zoom = 1.0
            }
            ToolButton(
                icon: item.edit.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                label: item.edit.isMuted ? "Без звука" : "Звук",
                active: item.edit.isMuted
            ) {
                item.edit.isMuted.toggle()
            }
        }
    }

    // MARK: - Bottom Action Bar

    private var bottomBar: some View {
        VStack(spacing: 10) {
            if isSingleMode {
                HStack(spacing: 10) {
                    Picker("FPS", selection: $store.settings.fpsMode) {
                        ForEach(FPSMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("Битрейт", selection: $store.settings.bitrate) {
                        ForEach(BitratePreset.allCases) { preset in
                            Text("\(preset.mbps)М").tag(preset)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                HStack {
                    Text("Сохранить:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("Куда", selection: $store.settings.saveDestination) {
                        ForEach(SaveDestination.allCases) { dest in
                            Text(dest.title).tag(dest)
                        }
                    }
                    .pickerStyle(.menu)
                    Spacer()
                    if item.edit.panX != 0 || item.edit.panY != 0 || item.edit.zoom > 1.01 || item.edit.rotation != .deg0 {
                        Button("Сброс кадра") {
                            item.edit.rotation = .deg0
                            item.edit.panX = 0
                            item.edit.panY = 0
                            item.edit.zoom = 1.0
                        }
                        .font(.caption)
                    }
                }
            }

            HStack(spacing: 10) {
                if !isSingleMode {
                    Button {
                        dismiss()
                    } label: {
                        Text("К очереди")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                            .foregroundStyle(.primary)
                    }
                }

                Button {
                    pausePlayer()
                    store.startExport(itemIDs: [item.id])
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "square.and.arrow.down")
                        Text("Сохранить 1080p HLG")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color.orange, in: RoundedRectangle(cornerRadius: 14))
                    .foregroundStyle(.black)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color(.secondarySystemBackground))
    }

    // MARK: - Player Lifecycle

    private func setupPlayer() {
        let pItem = AVPlayerItem(url: item.sourceURL)
        player.replaceCurrentItem(with: pItem)
        player.isMuted = item.edit.isMuted
        seekPlayer(to: item.edit.trimStart)

        let interval = CMTime(seconds: 0.05, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { time in
            let sec = CMTimeGetSeconds(time)
            guard sec.isFinite else { return }
            currentTime = sec
            if isPlaying && sec >= item.edit.trimEnd {
                seekPlayer(to: item.edit.trimStart)
            }
        }
    }

    private func teardownPlayer() {
        pausePlayer()
        if let obs = timeObserver {
            player.removeTimeObserver(obs)
            timeObserver = nil
        }
        player.replaceCurrentItem(with: nil)
    }

    private func togglePlay() {
        if isPlaying {
            pausePlayer()
        } else {
            if currentTime < item.edit.trimStart || currentTime >= item.edit.trimEnd - 0.1 {
                seekPlayer(to: item.edit.trimStart)
            }
            player.play()
            isPlaying = true
        }
    }

    private func pausePlayer() {
        player.pause()
        isPlaying = false
    }

    private func seekPlayer(to seconds: Double) {
        currentTime = seconds
        let cm = CMTime(seconds: seconds, preferredTimescale: 600)
        player.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func fittedSize(aspect: CGFloat, in container: CGSize) -> CGSize {
        guard container.width > 0, container.height > 0 else { return .zero }
        let containerAspect = container.width / container.height
        if aspect > containerAspect {
            return CGSize(width: container.width, height: container.width / aspect)
        } else {
            return CGSize(width: container.height * aspect, height: container.height)
        }
    }
}

private struct ToolButton: View {
    let icon: String
    let label: String
    let active: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                Text(label)
                    .font(.system(size: 10, weight: .medium))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(active ? Color.orange.opacity(0.22) : Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
            .foregroundStyle(active ? .orange : .primary)
        }
    }
}

private struct RuleOfThirdsGrid: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        for i in 1...2 {
            let x = rect.width * CGFloat(i) / 3.0
            p.move(to: CGPoint(x: x, y: 0))
            p.addLine(to: CGPoint(x: x, y: rect.height))
            let y = rect.height * CGFloat(i) / 3.0
            p.move(to: CGPoint(x: 0, y: y))
            p.addLine(to: CGPoint(x: rect.width, y: y))
        }
        return p
    }
}

/// Disables UIKit's left-edge swipe-back gesture while inside the video editor so dragging the left trim handle never pops the screen.
private struct InteractivePopDisabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> HelperViewController {
        HelperViewController()
    }

    func updateUIViewController(_ uiViewController: HelperViewController, context: Context) {}

    final class HelperViewController: UIViewController {
        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            navigationController?.interactivePopGestureRecognizer?.isEnabled = false
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            navigationController?.interactivePopGestureRecognizer?.isEnabled = false
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            navigationController?.interactivePopGestureRecognizer?.isEnabled = true
        }
    }
}
