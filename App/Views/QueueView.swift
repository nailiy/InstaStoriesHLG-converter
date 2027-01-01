import HLGCore
import SwiftUI

struct QueueView: View {
    @EnvironmentObject var store: AppStore
    let onAddMore: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if store.items.count > 1 {
                bulkActionsBar
            }

            List {
                ForEach(store.items) { item in
                    QueueItemRow(item: item, bitrate: store.settings.bitrate)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            store.selectedItemID = item.id
                        }
                        .listRowBackground(Color(.secondarySystemBackground))
                }
                .onDelete { offsets in
                    for idx in offsets {
                        store.removeItem(id: store.items[idx].id)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)

            exportSettingsPanel
        }
        .background(Color.black.ignoresSafeArea())
        .navigationTitle("StoriesHLG (\(store.items.count))")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Очистить", role: .destructive) {
                    store.clearAll()
                }
                .foregroundStyle(.red)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: onAddMore) {
                    Label("Добавить", systemImage: "plus")
                }
            }
        }
    }

    private var bulkActionsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Text("Ко всем:")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                Button {
                    let anyUnmuted = store.items.contains { !$0.edit.isMuted }
                    store.applyMuteToAll(anyUnmuted)
                } label: {
                    let allMuted = store.items.allSatisfy(\.edit.isMuted)
                    Label(allMuted ? "Вкл. звук" : "Без звука", systemImage: allMuted ? "speaker.wave.2" : "speaker.slash")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .tint(store.items.allSatisfy(\.edit.isMuted) ? .orange : .secondary)

                Button {
                    let allCropped = store.items.allSatisfy(\.edit.cropTo9x16)
                    store.applyCrop9x16ToAll(!allCropped)
                } label: {
                    Label("Кроп 9:16", systemImage: "crop")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .tint(store.items.allSatisfy(\.edit.cropTo9x16) ? .orange : .secondary)

                Button {
                    store.applyRotateClockwiseToAll()
                } label: {
                    Label("Поворот +90°", systemImage: "rotate.right")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .tint(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .background(Color(.systemBackground))
    }

    private var exportSettingsPanel: some View {
        VStack(spacing: 12) {
            Divider()

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("FPS")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Picker("FPS", selection: $store.settings.fpsMode) {
                        ForEach(FPSMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Битрейт HLG")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Picker("Битрейт", selection: $store.settings.bitrate) {
                        ForEach(BitratePreset.allCases) { preset in
                            Text("\(preset.mbps)М").tag(preset)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }

            HStack {
                Text("Сохранить:")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Picker("Куда сохранять", selection: $store.settings.saveDestination) {
                    ForEach(SaveDestination.allCases) { dest in
                        Text(dest.title).tag(dest)
                    }
                }
                .pickerStyle(.menu)
                Spacer()
                let totalMB = store.items.reduce(0.0) { acc, item in
                    acc + TransformCalculator.estimatedFileSizeMB(
                        duration: item.edit.trimmedDuration,
                        bitrate: store.settings.bitrate,
                        isMuted: item.edit.isMuted
                    )
                }
                Text("≈ \(String(format: "%.0f", totalMB)) МБ")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Button {
                store.startExport()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                    Text(store.items.count == 1
                         ? "Конвертировать в 1080p HLG"
                         : "Конвертировать все (\(store.items.count)) в 1080p HLG")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(Color.orange, in: RoundedRectangle(cornerRadius: 14))
                .foregroundStyle(.black)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .background(Color(.secondarySystemBackground))
    }
}

private struct QueueItemRow: View {
    let item: VideoQueueItem
    let bitrate: BitratePreset

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                if let img = item.thumbnail {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 48, height: 74)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .rotationEffect(.degrees(Double(item.edit.rotation.rawValue)))
                        .clipped()
                } else {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.gray.opacity(0.2))
                        .frame(width: 48, height: 74)
                }
            }
            .frame(width: 48, height: 74)

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(item.fileName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer()
                    statusBadge
                }

                HStack(spacing: 6) {
                    TagChip(text: item.metadata.resolutionLabel, tint: .secondary)
                    TagChip(text: item.metadata.colorTag, tint: item.metadata.isHDR ? .orange : .gray)
                    TagChip(text: item.metadata.fpsLabel, tint: .secondary)
                    TagChip(text: formatDuration(item.edit.trimmedDuration), tint: item.edit.trimmedDuration > 60 ? .red : .secondary)
                }

                HStack(spacing: 8) {
                    if item.edit.cropTo9x16 {
                        Label("9:16", systemImage: "crop")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    } else {
                        Label("Исходный", systemImage: "aspectratio")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if item.edit.rotation != .deg0 {
                        Label("\(item.edit.rotation.rawValue)°", systemImage: "rotate.right")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                    if item.edit.isMuted {
                        Label("Без звука", systemImage: "speaker.slash")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                    Spacer()
                    let estMB = TransformCalculator.estimatedFileSizeMB(
                        duration: item.edit.trimmedDuration,
                        bitrate: bitrate,
                        isMuted: item.edit.isMuted
                    )
                    Text("≈\(String(format: "%.0f", estMB)) МБ")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch item.status {
        case .pending:
            EmptyView()
        case .exporting(let p):
            Text("\(Int(p * 100))%")
                .font(.caption2.bold().monospacedDigit())
                .foregroundStyle(.orange)
        case .saved:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        }
    }

    private func formatDuration(_ sec: Double) -> String {
        let total = max(0, sec)
        let m = Int(total) / 60
        let s = total - Double(m * 60)
        return m > 0 ? String(format: "%d:%04.1f", m, s) : String(format: "%.1fс", s)
    }
}

struct TagChip: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.18), in: Capsule())
            .foregroundStyle(tint == .secondary ? .primary : tint)
    }
}
