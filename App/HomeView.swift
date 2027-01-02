import AVFoundation
import SwiftUI

/// Одна точка входа для записи, файла и трёх последних разговоров.
struct HomeView: View {
    let model: AppModel
    let openArchive: () -> Void
    @State private var showKeyboard = false
    @State private var importing = false
    @State private var error: String?
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                HStack(spacing: 9) {
                    LogoMark(base: .ocean).frame(width: 32, height: 32)
                    Text(LaunchSplash.word(Interface.shared.language))
                        .font(.title.bold()).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { showKeyboard = true } label: {
                        Image(systemName: "keyboard").font(.title3).frame(width: 48, height: 48)
                            .contentShape(.circle).glass(.circle)
                    }
                    .buttonStyle(.plain).accessibilityLabel("Клавиатура")
                }
                .padding(.horizontal, 20)

                VStack(spacing: 9) {
                    Button {
                        Task { await model.toggleRecording() }
                    } label: {
                        VStack(spacing: 9) {
                            Image(systemName: "mic.fill").font(.system(size: 44, weight: .medium))
                                .foregroundStyle(Color.onFlame).frame(width: 110, height: 110)
                                .glass(.circle, tint: .flame)
                                .frame(maxWidth: .infinity, minHeight: 142)
                                .background { VoiceRibbon() }
                            Text("Начать запись").font(.title2.bold())
                        }
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("Начать запись")
                    .disabled(!model.store.isReady)
                    .opacity(model.store.isReady ? 1 : 0.50)
                    if model.store.isReady {
                        Label("Без интернета", systemImage: "checkmark.shield")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                if !model.store.isReady {
                    VStack(spacing: 10) {
                        Text("Для диктовки нужна модель").font(.headline)
                        ModelControls(store: model.store)
                        if !model.store.isDownloading {
                            Button("Скачать, \(ModelKind.recommended.sizeText)") {
                                Task { await model.store.download(.recommended) }
                            }.buttonStyle(GlassButtonStyle(isProminent: true))
                        }
                    }.padding(.horizontal, 20)
                } else {
                    Button { importing = true } label: {
                        Label("Расшифровать файл", systemImage: "folder")
                            .foregroundStyle(Color.ocean).font(.headline)
                    }
                    .buttonStyle(GlassButtonStyle())
                    if !model.savedRecordings.isEmpty {
                        Button(action: openArchive) {
                            Label("Расшифровать сохранённую запись", systemImage: "waveform.badge.exclamationmark")
                        }
                        .buttonStyle(GlassButtonStyle())
                    }
                }
                if let until = model.standbyUntil {
                    VStack(spacing: 2) {
                        Label("Микрофон наготове до \(until, format: .dateTime.hour().minute())", systemImage: "mic")
                        Button("Выключить") { model.turnOffMicrophone() }.frame(minHeight: 44)
                    }
                    .font(.subheadline).padding(.horizontal, 16).padding(.top, 12)
                    .glass(.rect(cornerRadius: 22), interactive: false)
                }
                recent.padding(.horizontal, 20)
            }
            .padding(.vertical, 14)
        }
        .background { Color.ink.ignoresSafeArea() }
        .toolbar(.hidden, for: .navigationBar)
        .task(id: phase) { if phase == .active { await model.records.refresh() } }
        .refreshable { await model.records.refresh() }
        .safeAreaInset(edge: .bottom) { UndoRecording(records: model.records, error: $error) }
        .audioImport(model: model, isPresented: $importing, error: $error)
        .errorAlert($error)
        .sheet(isPresented: $showKeyboard) {
            NavigationStack {
                KeyboardSettingsView()
                    .safeAreaInset(edge: .bottom) {
                        if model.store.isReady, model.standbyUntil == nil {
                            Button {
                                showKeyboard = false
                                Task { await model.enableStandby() }
                            } label: {
                                Label("Включить микрофон", systemImage: "mic.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(GlassButtonStyle(isProminent: true)).padding(16)
                        }
                    }
                    .toolbar { Button("Готово") { showKeyboard = false } }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .onChange(of: model.state) { if model.state != .idle { showKeyboard = false } }
    }

    private func delete(_ record: Record) {
        withAnimation(.snappy) {
            do { try model.records.delete(record) } catch { self.error = error.localizedDescription }
        }
    }

    private var recent: some View {
        VStack(spacing: 6) {
            HStack {
                Text("Недавние").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: openArchive) {
                    HStack { Text("Все"); Image(systemName: "chevron.forward").font(.footnote) }
                        .frame(minWidth: 52, minHeight: 44).contentShape(.rect)
                }.accessibilityLabel("Все записи")
            }
            VStack(spacing: 0) {
                if model.records.items.isEmpty {
                    Text("Нажми на микрофон и говори. Здесь сохранятся звук и текст.")
                        .foregroundStyle(.secondary).padding(20).frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(model.records.items.prefix(3)) { record in
                    if record.id != model.records.items.first?.id { Divider().padding(.leading, 68) }
                    NavigationLink(value: record) {
                        HStack(spacing: 12) {
                            let color = record.audio == nil ? Color.voice : .ocean
                            Image(systemName: record.audio == nil ? "doc.text" : "waveform")
                                .font(.headline).foregroundStyle(color)
                                .frame(width: 42, height: 42).background(color.opacity(0.12), in: .circle)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(model.records.title(of: record)).font(.headline)
                                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                                Text(record.date, format: .dateTime.day().month().hour().minute())
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            if let url = record.audio, !typeSize.isAccessibilitySize {
                                ClipDuration(url: url)
                            }
                        }
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 14).padding(.vertical, 12).frame(minHeight: 74)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .modifier(SwipeToDelete { delete(record) })
                    .contextMenu { Button("Удалить", systemImage: "trash", role: .destructive) { delete(record) } }
                    .accessibilityAction(named: Text("Удалить")) { delete(record) }
                }
            }
            .background(Color.surface, in: .rect(cornerRadius: 24))
            .clipShape(.rect(cornerRadius: 24))
        }
    }
}

/// Смахивание влево открывает красную кнопку «Удалить». У `List` это встроено, а «Недавние» лежат в обычной прокрутке.
private struct SwipeToDelete: ViewModifier {
    let action: () -> Void
    @State private var offset = 0.0
    @State private var isOpen = false
    private let reveal = 88.0

    func body(content: Content) -> some View {
        content
            .background(Color.surface)
            .offset(x: offset)
            .background(alignment: .trailing) {
                Button(role: .destructive, action: action) {
                    VStack(spacing: 4) {
                        Image(systemName: "trash")
                        Text("Удалить").font(.caption)
                    }
                    .foregroundStyle(.white).frame(width: reveal).frame(maxHeight: .infinity).background(.red)
                }
                .buttonStyle(.plain)
                .opacity(offset < 0 ? 1 : 0).allowsHitTesting(isOpen)
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 20)
                    .onChanged { drag in
                        guard abs(drag.translation.width) > abs(drag.translation.height) else { return }
                        offset = min(0, max(-reveal, (isOpen ? -reveal : 0) + drag.translation.width))
                    }
                    .onEnded { drag in
                        let isHorizontal = abs(drag.translation.width) > abs(drag.translation.height)
                        withAnimation(.snappy) {
                            isOpen = isHorizontal && offset < -reveal / 2
                            offset = isOpen ? -reveal : 0
                        }
                    }
            )
    }
}

private struct ClipDuration: View {
    let url: URL
    @State private var duration: Duration?

    var body: some View {
        Group {
            if let duration {
                Text(duration, format: .time(pattern: .minuteSecond))
                    .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
            } else { Image(systemName: "chevron.forward").foregroundStyle(.secondary) }
        }
        .task(id: url) {
            duration = nil
            guard let time = try? await AVURLAsset(url: url).load(.duration),
                  !Task.isCancelled, time.seconds.isFinite, time.seconds >= 0 else { return }
            duration = .seconds(time.seconds)
        }
    }
}

/// Статическая волна из макета. Во время диктовки её заменяют реальные уровни сигнала.
struct VoiceRibbon: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { context, size in
            for mirrored in [false, true] {
                var layer = context
                layer.translateBy(x: mirrored ? size.width : 0, y: size.height / 2)
                layer.scaleBy(x: size.width / (mirrored ? -390 : 390), y: size.height / 126)
                let base = mirrored ? Color.flame : Color.ocean
                for index in 0...27 {
                    let t = CGFloat(index) / 27
                    var p = Path()
                    p.move(to: CGPoint(x: -12, y: -11 + 24*t))
                    p.addCurve(to: CGPoint(x: 57 + 15*t, y: 18 - 47*t),
                               control1: CGPoint(x: 21, y: -12 + 25*t),
                               control2: CGPoint(x: 30 + 5*t, y: 47 - 68*t))
                    p.addCurve(to: CGPoint(x: 128 + 19*t, y: -5 + 33*t),
                               control1: CGPoint(x: 89 + 7*t, y: -15 - 103*t),
                               control2: CGPoint(x: 109 - 6*t, y: -81 + 145*t))
                    p.addCurve(to: CGPoint(x: 195, y: 0), control1: CGPoint(x: 158, y: 85 - 86*t),
                               control2: CGPoint(x: 173, y: -39 + 30*t))
                    layer.stroke(p, with: .color(base.opacity(0.14 + Double(t) * (scheme == .dark ? 0.8 : 0.66))),
                                 lineWidth: 0.65 + 0.48*t)
                }
            }
        }
        .accessibilityHidden(true).allowsHitTesting(false)
    }
}
