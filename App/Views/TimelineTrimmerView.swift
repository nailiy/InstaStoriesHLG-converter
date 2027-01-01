import AVFoundation
import HLGCore
import SwiftUI
import UIKit

struct TimelineTrimmerView: View {
    let videoURL: URL
    let duration: Double
    @Binding var trimStart: Double
    @Binding var trimEnd: Double
    let currentTime: Double
    let onDragStateChanged: (Bool) -> Void
    let onSeek: (Double) -> Void

    @State private var thumbnails: [UIImage] = []
    @State private var dragStartInitial: Double?
    @State private var dragEndInitial: Double?

    private let minSegment: Double = 0.5
    private let handleVisualWidth: CGFloat = 18
    private let handleHitWidth: CGFloat = 44

    var body: some View {
        VStack(spacing: 10) {
            GeometryReader { geo in
                let totalWidth = max(1, geo.size.width - handleVisualWidth * 2)
                let safeDur = max(0.1, duration)
                let startFrac = min(1, max(0, trimStart / safeDur))
                let endFrac = min(1, max(startFrac, trimEnd / safeDur))
                let playFrac = min(1, max(0, currentTime / safeDur))

                let leftX = handleVisualWidth + totalWidth * startFrac
                let rightX = handleVisualWidth + totalWidth * endFrac
                let playX = handleVisualWidth + totalWidth * playFrac

                ZStack(alignment: .leading) {
                    // Filmstrip background
                    HStack(spacing: 0) {
                        if thumbnails.isEmpty {
                            Rectangle().fill(Color(.tertiarySystemBackground))
                        } else {
                            ForEach(Array(thumbnails.enumerated()), id: \.offset) { _, img in
                                Image(uiImage: img)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: totalWidth / CGFloat(thumbnails.count), height: 52)
                                    .clipped()
                            }
                        }
                    }
                    .frame(width: totalWidth, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .offset(x: handleVisualWidth)

                    // Dimmed excluded regions
                    Rectangle()
                        .fill(Color.black.opacity(0.68))
                        .frame(width: max(0, leftX - handleVisualWidth), height: 52)
                        .offset(x: handleVisualWidth)

                    Rectangle()
                        .fill(Color.black.opacity(0.68))
                        .frame(width: max(0, (handleVisualWidth + totalWidth) - rightX), height: 52)
                        .offset(x: rightX)

                    // Active amber top/bottom frame
                    Rectangle()
                        .stroke(Color.orange, lineWidth: 2.5)
                        .frame(width: max(2, rightX - leftX), height: 52)
                        .offset(x: leftX)

                    // Playhead
                    Capsule()
                        .fill(Color.white)
                        .frame(width: 2.5, height: 58)
                        .shadow(color: .black.opacity(0.6), radius: 2)
                        .offset(x: playX - 1.25)
                        .allowsHitTesting(false)

                    // Scrub gesture inside filmstrip (only between the handles)
                    Color.clear
                        .contentShape(Rectangle())
                        .frame(width: max(0, rightX - leftX), height: 52)
                        .offset(x: leftX)
                        .gesture(
                            DragGesture(minimumDistance: 0, coordinateSpace: .named("trimmerSpace"))
                                .onChanged { value in
                                    let frac = min(1, max(0, (value.location.x - handleVisualWidth) / totalWidth))
                                    let t = min(trimEnd, max(trimStart, frac * safeDur))
                                    onSeek(t)
                                }
                        )

                    // Left Trim Handle (generous 44pt hit area + fixed coordinateSpace)
                    ZStack(alignment: .center) {
                        Color.clear
                            .frame(width: handleHitWidth, height: 64)
                        TrimHandle(isLeft: true)
                            .frame(width: handleVisualWidth, height: 56)
                    }
                    .contentShape(Rectangle())
                    .offset(x: leftX - handleVisualWidth / 2 - handleHitWidth / 2)
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named("trimmerSpace"))
                            .onChanged { value in
                                if dragStartInitial == nil {
                                    dragStartInitial = trimStart
                                    onDragStateChanged(true)
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                }
                                let deltaSec = Double(value.translation.width / totalWidth) * safeDur
                                let candidate = (dragStartInitial ?? trimStart) + deltaSec
                                let clamped = min(trimEnd - minSegment, max(0, candidate))
                                trimStart = (clamped * 10).rounded() / 10
                                onSeek(trimStart)
                            }
                            .onEnded { _ in
                                dragStartInitial = nil
                                onDragStateChanged(false)
                            }
                    )

                    // Right Trim Handle (generous 44pt hit area + fixed coordinateSpace)
                    ZStack(alignment: .center) {
                        Color.clear
                            .frame(width: handleHitWidth, height: 64)
                        TrimHandle(isLeft: false)
                            .frame(width: handleVisualWidth, height: 56)
                    }
                    .contentShape(Rectangle())
                    .offset(x: rightX + handleVisualWidth / 2 - handleHitWidth / 2)
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named("trimmerSpace"))
                            .onChanged { value in
                                if dragEndInitial == nil {
                                    dragEndInitial = trimEnd
                                    onDragStateChanged(true)
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                }
                                let deltaSec = Double(value.translation.width / totalWidth) * safeDur
                                let candidate = (dragEndInitial ?? trimEnd) + deltaSec
                                let clamped = max(trimStart + minSegment, min(safeDur, candidate))
                                trimEnd = (clamped * 10).rounded() / 10
                                onSeek(trimEnd)
                            }
                            .onEnded { _ in
                                dragEndInitial = nil
                                onDragStateChanged(false)
                            }
                    )
                }
                .coordinateSpace(name: "trimmerSpace")
            }
            .frame(height: 64)

            // Fine +/- 0.1s nudge controls
            HStack {
                HStack(spacing: 6) {
                    Text("Начало")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(formatTime(trimStart))
                        .font(.caption.monospacedDigit().weight(.semibold))
                    Button {
                        trimStart = max(0, ((trimStart - 0.1) * 10).rounded() / 10)
                        onSeek(trimStart)
                    } label: {
                        Image(systemName: "minus.circle.fill")
                    }
                    .foregroundStyle(.secondary)
                    Button {
                        trimStart = min(trimEnd - minSegment, ((trimStart + 0.1) * 10).rounded() / 10)
                        onSeek(trimStart)
                    } label: {
                        Image(systemName: "plus.circle.fill")
                    }
                    .foregroundStyle(.orange)
                }

                Spacer()

                let trimmedDur = max(0, trimEnd - trimStart)
                Text(String(format: "%.1fс", trimmedDur))
                    .font(.caption.monospacedDigit().bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        (trimmedDur > 60 ? Color.red : Color.orange).opacity(0.2),
                        in: Capsule()
                    )
                    .foregroundStyle(trimmedDur > 60 ? .red : .orange)

                Spacer()

                HStack(spacing: 6) {
                    Button {
                        trimEnd = max(trimStart + minSegment, ((trimEnd - 0.1) * 10).rounded() / 10)
                        onSeek(trimEnd)
                    } label: {
                        Image(systemName: "minus.circle.fill")
                    }
                    .foregroundStyle(.orange)
                    Button {
                        trimEnd = min(duration, ((trimEnd + 0.1) * 10).rounded() / 10)
                        onSeek(trimEnd)
                    } label: {
                        Image(systemName: "plus.circle.fill")
                    }
                    .foregroundStyle(.secondary)
                    Text(formatTime(trimEnd))
                        .font(.caption.monospacedDigit().weight(.semibold))
                    Text("Конец")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .task(id: videoURL) {
            thumbnails = await loadThumbnails(url: videoURL, duration: duration)
        }
    }

    private func formatTime(_ sec: Double) -> String {
        let clamped = max(0, sec)
        let m = Int(clamped) / 60
        let s = clamped - Double(m * 60)
        return String(format: "%d:%04.1f", m, s)
    }

    private func loadThumbnails(url: URL, duration: Double) async -> [UIImage] {
        await Task.detached(priority: .utility) {
            let asset = AVURLAsset(url: url)
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 140, height: 140)
            let count = 9
            var images: [UIImage] = []
            let safeDur = max(0.1, duration)
            for i in 0..<count {
                let t = safeDur * (Double(i) + 0.5) / Double(count)
                if let cg = try? gen.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: nil) {
                    images.append(UIImage(cgImage: cg))
                }
            }
            return images
        }.value
    }
}

private struct TrimHandle: View {
    let isLeft: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.orange)
            Image(systemName: isLeft ? "chevron.compact.left" : "chevron.compact.right")
                .font(.caption.bold())
                .foregroundStyle(.black)
        }
    }
}
