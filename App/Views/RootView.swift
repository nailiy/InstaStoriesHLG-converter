import PhotosUI
import SwiftUI

struct PhotoVideoPicker: UIViewControllerRepresentable {
    let selectionLimit: Int
    let onComplete: ([PHPickerResult]) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.filter = .videos
        config.selectionLimit = selectionLimit
        config.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onComplete: onComplete)
    }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onComplete: ([PHPickerResult]) -> Void

        init(onComplete: @escaping ([PHPickerResult]) -> Void) {
            self.onComplete = onComplete
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            onComplete(results)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: AppStore
    @State private var showPicker = false

    var body: some View {
        NavigationStack {
            Group {
                if store.items.isEmpty {
                    EmptyHomeView(onPick: { showPicker = true })
                } else {
                    QueueView(onAddMore: { showPicker = true })
                }
            }
            .navigationDestination(isPresented: Binding(
                get: { store.selectedItemID != nil },
                set: { if !$0 { store.selectedItemID = nil } }
            )) {
                if let itemID = store.selectedItemID,
                   let binding = store.bindingForItem(id: itemID) {
                    EditorView(item: binding, isSingleMode: store.items.count == 1)
                }
            }
        }
        .sheet(isPresented: $showPicker) {
            PhotoVideoPicker(selectionLimit: 20) { results in
                store.handlePickedResults(results)
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $store.showExportSheet) {
            ExportProgressSheet()
                .environmentObject(store)
                .interactiveDismissDisabled(store.isExporting)
        }
        .overlay {
            if store.isImporting {
                ZStack {
                    Color.black.opacity(0.6).ignoresSafeArea()
                    VStack(spacing: 12) {
                        ProgressView()
                            .scaleEffect(1.3)
                            .tint(.orange)
                        Text("Загрузка видео...")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white)
                    }
                    .padding(24)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
        }
        .alert("Ошибка импорта", isPresented: Binding(
            get: { store.importError != nil },
            set: { if !$0 { store.importError = nil } }
        )) {
            Button("ОК", role: .cancel) { store.importError = nil }
        } message: {
            Text(store.importError ?? "")
        }
    }
}

private struct EmptyHomeView: View {
    let onPick: () -> Void

    var body: some View {
        VStack(spacing: 28) {
            Spacer()

            ZStack {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.orange.opacity(0.22), Color.red.opacity(0.12)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 96, height: 140)
                    .overlay(
                        RoundedRectangle(cornerRadius: 26, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [.orange, .pink.opacity(0.8)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 2
                            )
                    )

                VStack(spacing: 8) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(.white)
                    Text("HLG")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(.orange)
                }
            }

            VStack(spacing: 10) {
                Text("StoriesHLG")
                    .font(.largeTitle.bold())
                Text("Чистый экспорт в 1080p 10-bit HLG\nдля Instagram Stories без мыла и потери HDR")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            VStack(alignment: .leading, spacing: 10) {
                FeatureRow(icon: "scissors", text: "Точная обрезка с шагом 0.1 сек")
                FeatureRow(icon: "crop.rotate", text: "Кроп под 9:16 и поворот 90° / 180°")
                FeatureRow(icon: "speaker.slash", text: "Выключение звука и чистый AAC")
                FeatureRow(icon: "square.stack.3d.up", text: "Пакетная конвертация нескольких видео")
            }
            .padding(16)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal, 24)

            Spacer()

            Button(action: onPick) {
                HStack(spacing: 10) {
                    Image(systemName: "photo.on.rectangle.angled")
                    Text("Выбрать видео из Фото")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(Color.orange, in: RoundedRectangle(cornerRadius: 16))
                .foregroundStyle(.black)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .background(Color.black.ignoresSafeArea())
    }
}

private struct FeatureRow: View {
    let icon: String
    let text: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(.orange)
                .frame(width: 22)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.primary)
        }
    }
}
