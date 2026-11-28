import SwiftUI
import WebKit

#if os(macOS)
struct WebViewHost: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ v: WKWebView, context: Context) {}
}
#else
struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ v: WKWebView, context: Context) {}
}
#endif

struct ReaderView: View {
    @StateObject private var model: ReaderModel
    @EnvironmentObject private var settings: AppSettings
    let onClose: () -> Void

    @State private var showTOC = false
    @State private var showAppearance = false
    @State private var showVoice = false

    init(book: Book, library: LibraryStore, settings: AppSettings, onClose: @escaping () -> Void) {
        _model = StateObject(wrappedValue: ReaderModel(book: book, library: library, settings: settings))
        self.onClose = onClose
    }

    private var theme: ReaderTheme { settings.theme }
    private var dim: Color { theme.fgColor.opacity(0.62) }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ZStack {
                WebViewHost(webView: model.webView)
                    .opacity(model.readerBook == nil ? 0 : 1)
                if let err = model.loadError {
                    VStack(spacing: 16) {
                        Image(systemName: "exclamationmark.triangle").font(.largeTitle)
                        Text(err).font(.title3)
                        Button(L("Back to Library", "Zurück zur Bibliothek"), action: onClose).buttonStyle(.borderedProminent)
                    }
                } else if model.readerBook == nil {
                    ProgressView(L("Opening book…", "Buch wird geöffnet …")).controlSize(.large)
                }
            }
            bottomBar
        }
        .foregroundStyle(theme.fgColor)
        .background(theme.bgColor.ignoresSafeArea())
        .environment(\.colorScheme, theme.dark ? .dark : .light)
        .onAppear { model.open() }
        .onDisappear { model.close() }
        #if os(iOS)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        #endif
    }

    // MARK: Bars

    private var topBar: some View {
        HStack(spacing: 6) {
            Button(action: { model.stopSpeech(); onClose() }) {
                Label(L("Library", "Bibliothek"), systemImage: "chevron.left")
                    .font(.body.weight(.medium))
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .contentShape(Rectangle())
            }
            .keyboardShortcut(.escape, modifiers: [])
            .help(L("Back to the library", "Zurück zur Bibliothek"))

            Spacer(minLength: 8)
            VStack(spacing: 1) {
                Text(model.readerBook?.title ?? model.book.title).font(.headline).lineLimit(1)
                Text(model.chapterTitle).font(.caption).foregroundStyle(dim).lineLimit(1)
            }
            Spacer(minLength: 8)

            barButton("list.bullet", L("Contents", "Inhalt")) { showTOC = true }
                .popover(isPresented: $showTOC, arrowEdge: .bottom) { tocList }
            barButton("textformat.size", L("Appearance", "Darstellung")) { showAppearance = true }
                .popover(isPresented: $showAppearance, arrowEdge: .bottom) {
                    AppearancePanel().environmentObject(settings)
                }
            barButton("person.wave.2", L("Voice", "Stimme")) { showVoice = true }
                .popover(isPresented: $showVoice, arrowEdge: .bottom) {
                    VoiceSettingsView(bookLanguage: model.readerBook?.language ?? model.book.language)
                        .environmentObject(settings)
                        .frame(minWidth: 380, minHeight: 420)
                }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    private func barButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.title3).frame(width: 40, height: 36).contentShape(Rectangle())
        }
        .help(label)
        .accessibilityLabel(label)
    }

    private var bottomBar: some View {
        VStack(spacing: 10) {
            Text(model.progressText).font(.footnote.monospacedDigit()).foregroundStyle(dim)

            HStack(spacing: 14) {
                pageButton("chevron.left", L("Previous page", "Vorherige Seite")) { model.previousPage() }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                Spacer(minLength: 0)

                if model.isSpeaking {
                    roundButton("backward.fill", L("Previous sentence", "Vorheriger Satz")) { model.skipSentence(-1) }
                }
                Button(action: model.toggleSpeech) {
                    HStack(spacing: 10) {
                        Image(systemName: model.isSpeaking && !model.isPaused ? "pause.fill" : "play.fill")
                            .font(.title2)
                        Text(model.isSpeaking && !model.isPaused ? L("Pause", "Pause")
                             : model.isPaused ? L("Continue", "Weiter") : L("Read aloud", "Vorlesen"))
                            .font(.title3.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 26).padding(.vertical, 13)
                    .background(Capsule().fill(Color.accentColor))
                    .contentShape(Capsule())
                }
                .keyboardShortcut(.space, modifiers: [])
                .accessibilityLabel(L("Read aloud", "Vorlesen"))
                if model.isSpeaking {
                    roundButton("forward.fill", L("Next sentence", "Nächster Satz")) { model.skipSentence(1) }
                    roundButton("stop.fill", L("Stop", "Stopp")) { model.stopSpeech() }
                }

                Spacer(minLength: 0)
                pageButton("chevron.right", L("Next page", "Nächste Seite")) { model.nextPage() }
                    .keyboardShortcut(.rightArrow, modifiers: [])
            }
            .buttonStyle(.plain)

            // Always takes its space, so the page area never changes height (which would re-flow the text).
            Text(L("Voice: \(model.voiceName)", "Stimme: \(model.voiceName)"))
                .font(.caption).foregroundStyle(dim)
                .opacity(model.isSpeaking && !model.voiceName.isEmpty ? 1 : 0)
        }
        .padding(.horizontal, 18)
        .padding(.top, 6)
        .padding(.bottom, 14)
        .animation(.easeInOut(duration: 0.2), value: model.isSpeaking)
    }

    private func pageButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .semibold))
                .frame(width: 56, height: 50)
                .background(Circle().fill(theme.fgColor.opacity(0.08)))
                .contentShape(Circle())
        }
        .help(label)
        .accessibilityLabel(label)
    }

    private func roundButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 46, height: 46)
                .background(Circle().fill(theme.fgColor.opacity(0.08)))
                .contentShape(Circle())
        }
        .help(label)
        .accessibilityLabel(label)
        .transition(.scale.combined(with: .opacity))
    }

    // MARK: Table of contents

    private var tocList: some View {
        let entries = model.readerBook?.toc ?? []
        let currentID = entries.last { $0.spineIndex <= model.spineIndex }?.id
        return ScrollViewReader { proxy in
            List(entries) { e in
                Button {
                    showTOC = false
                    model.go(to: e)
                } label: {
                    HStack {
                        Text(e.title)
                            .font(e.level == 0 ? .body : .callout)
                            .padding(.leading, CGFloat(e.level) * 16)
                            .lineLimit(2)
                        Spacer()
                        if e.id == currentID { Image(systemName: "bookmark.fill").foregroundStyle(Color.accentColor) }
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .id(e.id)
            }
            .frame(minWidth: 340, idealWidth: 380, minHeight: 420, idealHeight: 560)
            .onAppear { if let currentID { proxy.scrollTo(currentID, anchor: .center) } }
        }
    }
}

// MARK: - Appearance panel ("Aa")

struct AppearancePanel: View {
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    sizeButton("textformat.size.smaller", -2)
                    Text("\(Int(settings.fontSize)) pt").font(.headline.monospacedDigit()).frame(minWidth: 60)
                    sizeButton("textformat.size.larger", 2)
                }
                .frame(maxWidth: .infinity)

                Text(L("Theme", "Farbschema")).font(.subheadline.weight(.semibold))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 10)], spacing: 10) {
                    ForEach(ReaderTheme.all) { t in
                        Button { settings.themeID = t.id } label: {
                            VStack(spacing: 4) {
                                Text("Aa").font(.system(size: 22, weight: .semibold, design: .serif))
                                Text(t.name).font(.caption)
                            }
                            .foregroundStyle(t.fgColor)
                            .frame(maxWidth: .infinity, minHeight: 64)
                            .background(RoundedRectangle(cornerRadius: 12).fill(t.bgColor))
                            .overlay(RoundedRectangle(cornerRadius: 12)
                                .strokeBorder(settings.themeID == t.id ? Color.accentColor : Color.gray.opacity(0.35),
                                              lineWidth: settings.themeID == t.id ? 3 : 1))
                        }
                        .buttonStyle(.plain)
                    }
                }

                Picker(L("Font", "Schrift"), selection: $settings.fontID) {
                    ForEach(ReaderFont.all) { Text($0.name).tag($0.id) }
                }

                Picker(L("Line spacing", "Zeilenabstand"), selection: $settings.lineHeight) {
                    Text(L("Tight", "Eng")).tag(1.3)
                    Text(L("Normal", "Normal")).tag(1.55)
                    Text(L("Loose", "Weit")).tag(1.8)
                    Text(L("Extra loose", "Sehr weit")).tag(2.1)
                }
                Picker(L("Margins", "Ränder"), selection: $settings.margin) {
                    Text(L("Narrow", "Schmal")).tag(0.04)
                    Text(L("Normal", "Normal")).tag(0.07)
                    Text(L("Wide", "Breit")).tag(0.11)
                }
                Toggle(L("Bold text", "Fettere Schrift"), isOn: $settings.boldText)
                Toggle(L("Justify text", "Blocksatz"), isOn: $settings.justify)
                Toggle(L("Two pages side by side on wide screens", "Zwei Seiten nebeneinander (breite Bildschirme)"),
                       isOn: $settings.twoPages)
            }
            .padding(20)
        }
        .frame(minWidth: 340, idealWidth: 360, minHeight: 480)
    }

    private func sizeButton(_ icon: String, _ delta: Double) -> some View {
        Button {
            settings.fontSize = min(72, max(12, settings.fontSize + delta))
        } label: {
            Image(systemName: icon).font(.title2).frame(width: 64, height: 44)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.gray.opacity(0.15)))
        }
        .buttonStyle(.plain)
    }
}
