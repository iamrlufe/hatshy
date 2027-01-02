import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

extension View {
    func audioImport(model: AppModel, isPresented: Binding<Bool>, error: Binding<String?>) -> some View {
        modifier(AudioImport(model: model, picking: isPresented, error: error))
    }
}

private struct AudioImport: ViewModifier {
    struct Selection: Identifiable {
        let url: URL
        var id: URL { url }
    }

    let model: AppModel
    @Binding var picking: Bool
    @Binding var error: String?
    @State private var selection: Selection?

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $picking, allowedContentTypes: [.audio]) { result in
                guard model.state == .idle else { return }
                switch result {
                case .success(let url): selection = Selection(url: url)
                case .failure(let failure): error = failure.localizedDescription
                }
            }
            .sheet(item: $selection) { item in
                ImportConfirmation(url: item.url) {
                    selection = nil
                    model.open(item.url, source: .picker)
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .onChange(of: model.state) {
                guard model.state != .idle else { return }
                selection = nil
                picking = false
            }
    }
}

private struct ImportConfirmation: View {
    let url: URL
    let confirm: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var duration: Duration?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(spacing: 14) {
                        Image(systemName: "waveform").font(.title2).foregroundStyle(Color.voice)
                            .frame(width: 48, height: 48).background(Color.flame.opacity(0.15), in: .rect(cornerRadius: 14))
                        VStack(alignment: .leading, spacing: 5) {
                            Text(url.lastPathComponent).font(.headline)
                            if let duration {
                                Text(duration, format: .time(pattern: .minuteSecond))
                                    .monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16).background(Color.surface, in: .rect(cornerRadius: 20))
                    Label("Распознавание на устройстве. В записях сохранится только текст.", systemImage: "checkmark.shield")
                        .foregroundStyle(.secondary).font(.subheadline)
                }.padding(20)
            }
            .navigationTitle(tr("Расшифровать файл")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                Button(action: confirm) {
                    Label("Расшифровать", systemImage: "waveform").frame(maxWidth: .infinity)
                }
                .buttonStyle(GlassButtonStyle(isProminent: true)).padding(18)
            }
            .task(id: url) {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let value = try? await AVURLAsset(url: url).load(.duration),
                      value.seconds.isFinite, value.seconds >= 0 else { return }
                duration = .seconds(value.seconds)
            }
        }
    }
}
