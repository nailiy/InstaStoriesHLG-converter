import SwiftUI

struct ExportProgressSheet: View {
    @EnvironmentObject var store: AppStore

    private var activeItems: [VideoQueueItem] {
        store.exportItemIDs.compactMap { id in
            store.items.first(where: { $0.id == id })
        }
    }

    private var isSingle: Bool {
        max(store.totalExportCount, activeItems.count) <= 1
    }

    private var currentSingleProgress: Double {
        for item in activeItems {
            if case .exporting(let p) = item.status { return p }
            if case .saved = item.status { return 1.0 }
        }
        return 0
    }

    private var overallBatchProgress: Double {
        guard !activeItems.isEmpty else { return 0 }
        let sum = activeItems.reduce(0.0) { acc, item in
            switch item.status {
            case .pending: return acc
            case .exporting(let p): return acc + p
            case .saved, .failed: return acc + 1.0
            }
        }
        return min(1.0, sum / Double(activeItems.count))
    }

    var body: some View {
        VStack(spacing: 16) {
            Capsule()
                .fill(Color.secondary.opacity(0.4))
                .frame(width: 38, height: 5)
                .padding(.top, 10)

            if isSingle {
                singleVideoContent
            } else {
                batchVideosContent
            }

            bottomActionButton
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
        }
        .presentationDetents(isSingle ? [.height(265)] : [.medium, .large])
        .presentationDragIndicator(.hidden)
        .background(Color(.systemBackground).ignoresSafeArea())
    }

    // MARK: - Single Video Compact Layout

    @ViewBuilder
    private var singleVideoContent: some View {
        if store.isExporting {
            VStack(spacing: 10) {
                Text("Конвертация в 1080p HLG")
                    .font(.headline)

                if let first = activeItems.first {
                    Text(first.fileName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                ProgressView(value: currentSingleProgress, total: 1.0)
                    .tint(.orange)
                    .padding(.horizontal, 24)
                    .padding(.top, 4)

                Text("\(Int(currentSingleProgress * 100))%")
                    .font(.title2.bold().monospacedDigit())
                    .foregroundStyle(.orange)

                Text(store.isCancellingExport ? "Отмена..." : "Не сворачивайте приложение во время рендера")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: store.exportErrors.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(store.exportErrors.isEmpty ? .green : .orange)

                Text(store.exportFinishedSummary ?? "Готово")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)

                if let firstErr = store.exportErrors.first {
                    Text(firstErr)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .padding(.horizontal, 20)
                }
            }
            .padding(.vertical, 6)
        }
    }

    // MARK: - Batch (2–20 Videos) Scrollable Layout

    private var batchVideosContent: some View {
        VStack(spacing: 12) {
            VStack(spacing: 6) {
                if store.isExporting {
                    HStack {
                        Text("Конвертация в 1080p HLG")
                            .font(.headline)
                        Spacer()
                        Text("\(store.currentExportIndex) из \(max(1, store.totalExportCount))")
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                    ProgressView(value: overallBatchProgress, total: 1.0)
                        .tint(.orange)
                    Text(store.isCancellingExport ? "Отмена..." : "Не сворачивайте приложение во время рендера")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(spacing: 10) {
                        Image(systemName: store.exportErrors.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.title2)
                            .foregroundStyle(store.exportErrors.isEmpty ? .green : .orange)
                        Text(store.exportFinishedSummary ?? "Готово")
                            .font(.headline)
                        Spacer()
                    }
                }
            }
            .padding(.horizontal, 20)

            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(activeItems) { item in
                        BatchExportItemRow(item: item)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 4)
            }
            .frame(maxHeight: .infinity)
        }
    }

    // MARK: - Bottom Button

    @ViewBuilder
    private var bottomActionButton: some View {
        if store.isExporting {
            Button(role: .destructive) {
                store.cancelExport()
            } label: {
                Text(store.isCancellingExport ? "Отменяем..." : "Отменить")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color.red.opacity(0.18), in: RoundedRectangle(cornerRadius: 14))
            }
            .disabled(store.isCancellingExport)
        } else {
            Button {
                store.showExportSheet = false
            } label: {
                Text("Готово")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color.orange, in: RoundedRectangle(cornerRadius: 14))
                    .foregroundStyle(.black)
            }
        }
    }
}

private struct BatchExportItemRow: View {
    let item: VideoQueueItem

    var body: some View {
        HStack(spacing: 10) {
            statusIcon
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.fileName)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                if case .failed(let msg) = item.status {
                    Text(msg)
                        .font(.caption2)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
            }

            Spacer()

            statusTrailing
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch item.status {
        case .pending:
            Image(systemName: "clock")
                .foregroundStyle(.secondary)
        case .exporting:
            ProgressView()
                .scaleEffect(0.8)
                .tint(.orange)
        case .saved:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        }
    }

    @ViewBuilder
    private var statusTrailing: some View {
        switch item.status {
        case .pending:
            Text("Ожидание")
                .font(.caption2)
                .foregroundStyle(.secondary)
        case .exporting(let p):
            Text("\(Int(p * 100))%")
                .font(.caption.bold().monospacedDigit())
                .foregroundStyle(.orange)
        case .saved:
            Text("Сохранено")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.green)
        case .failed:
            Text("Ошибка")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.red)
        }
    }
}
