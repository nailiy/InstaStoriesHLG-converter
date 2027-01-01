import SwiftUI

struct ExportProgressSheet: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        VStack(spacing: 20) {
            Capsule()
                .fill(Color.secondary.opacity(0.4))
                .frame(width: 40, height: 5)
                .padding(.top, 10)

            if store.isExporting {
                VStack(spacing: 12) {
                    Text("Конвертация в 1080p HLG")
                        .font(.headline)

                    Text("Видео \(store.currentExportIndex) из \(max(1, store.totalExportCount))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    let currentProgress: Double = {
                        for item in store.items {
                            if case .exporting(let p) = item.status { return p }
                        }
                        return 0
                    }()

                    ProgressView(value: currentProgress, total: 1.0)
                        .tint(.orange)
                        .padding(.horizontal, 24)

                    Text("\(Int(currentProgress * 100))%")
                        .font(.title2.bold().monospacedDigit())
                        .foregroundStyle(.orange)

                    Text("Не сворачивайте приложение во время рендера")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button(role: .destructive) {
                    store.cancelExport()
                } label: {
                    Text("Отменить")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Color.red.opacity(0.18), in: RoundedRectangle(cornerRadius: 14))
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
            } else {
                VStack(spacing: 14) {
                    Image(systemName: store.exportErrors.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 54))
                        .foregroundStyle(store.exportErrors.isEmpty ? .green : .orange)

                    Text(store.exportFinishedSummary ?? "Готово")
                        .font(.headline)
                        .multilineTextAlignment(.center)

                    if !store.exportErrors.isEmpty {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(store.exportErrors, id: \.self) { err in
                                    Text("• \(err)")
                                        .font(.caption)
                                        .foregroundStyle(.red)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 120)
                        .padding(12)
                        .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                        .padding(.horizontal, 20)
                    }
                }

                Spacer()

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
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
            }
        }
        .presentationDetents([.medium])
        .background(Color(.systemBackground).ignoresSafeArea())
    }
}
