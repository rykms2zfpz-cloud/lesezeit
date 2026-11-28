import SwiftUI
import WebKit
import AVFoundation
import Combine

enum ReaderPosition {
    case start, end, fraction(Double), anchor(String)

    var json: String {
        switch self {
        case .start: return #"{"kind":"start"}"#
        case .end: return #"{"kind":"end"}"#
        case .fraction(let f): return #"{"kind":"fraction","value":\#(f)}"#
        case .anchor(let a):
            let esc = (try? String(data: JSONSerialization.data(withJSONObject: [a]), encoding: .utf8)) ?? "[\"\"]"
            return #"{"kind":"anchor","value":\#(esc)[0]}"#
        }
    }
}

private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: ReaderModel?
    init(_ t: ReaderModel) { target = t }
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated { target?.handle(message.body) }
    }
}

@MainActor
final class ReaderModel: NSObject, ObservableObject {
    let book: Book
    private let library: LibraryStore
    private let settings: AppSettings

    @Published var readerBook: ReaderBook?
    @Published var loadError: String?
    @Published var spineIndex = 0
    @Published var page = 0
    @Published var pageCount = 1
    @Published var isSpeaking = false
    @Published var isPaused = false
    @Published var voiceName = ""

    let webView: WKWebView
    private var synth = AVSpeechSynthesizer()
    private var webReady = false
    private var pending: ReaderPosition = .start
    private var lastStyle = ""
    private var lastVoiceKey = ""
    private var bag: Set<AnyCancellable> = []

    // speech state
    private var sentences: [String] = []
    private var utterances: [Int: AVSpeechUtterance] = [:]   // sentence index → queued utterance
    private var nextToQueue = 0
    private var currentVoice: (voice: AVSpeechSynthesisVoice?, isSystem: Bool) = (nil, true)
    private var currentSentence = 0
    private var speechGeneration = 0
    private var speakWhenReady = false
    private var restartOnResume = false

    init(book: Book, library: LibraryStore, settings: AppSettings) {
        self.book = book
        self.library = library
        self.settings = settings
        let config = WKWebViewConfiguration()
        config.userContentController = WKUserContentController()
        #if os(iOS)
        config.dataDetectorTypes = []
        config.allowsInlineMediaPlayback = true
        #endif
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()

        if let url = Bundle.main.url(forResource: "reader", withExtension: "js"),
           let js = try? String(contentsOf: url, encoding: .utf8) {
            config.userContentController.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        config.userContentController.add(WeakScriptHandler(self), name: "lz")
        installBootScript()

        #if os(macOS)
        webView.setValue(false, forKey: "drawsBackground")
        #else
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        #endif
        webView.allowsBackForwardNavigationGestures = false
        webView.navigationDelegate = self
        synth.delegate = self

        lastStyle = stylePayload()
        lastVoiceKey = voiceKey()
        settings.objectWillChange
            .debounce(for: .milliseconds(80), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.settingsChanged() }
            .store(in: &bag)
    }

    // MARK: Opening

    func open() {
        guard readerBook == nil, loadError == nil else { return }
        let url = book.url, id = book.id
        Task {
            do {
                let rb = try await Task.detached(priority: .userInitiated) { try ReaderBook.prepare(fileURL: url, id: id) }.value
                readerBook = rb
                library.refresh(book)
                if let p = library.positions[book.id], p.spine < rb.spine.count {
                    go(spine: p.spine, position: .fraction(p.fraction))
                } else {
                    go(spine: 0, position: .start)
                }
            } catch {
                loadError = L("This book could not be opened.", "Dieses Buch konnte nicht geöffnet werden.")
            }
        }
    }

    func close() {
        stopSpeech()
        webView.stopLoading()
        bag.removeAll()
    }

    // MARK: Navigation

    func go(spine: Int, position: ReaderPosition) {
        guard let rb = readerBook, rb.spine.indices.contains(spine) else { return }
        if isSpeaking {
            speechGeneration += 1
            synth.stopSpeaking(at: .immediate)
            if isPaused { restartOnResume = true } else { speakWhenReady = true }
        }
        spineIndex = spine
        pending = position
        webReady = false
        webView.loadFileURL(rb.spine[spine], allowingReadAccessTo: rb.root)
    }

    func go(to entry: TOCEntry) {
        if entry.spineIndex == spineIndex, let f = entry.fragment, webReady {
            js("LZ.goToAnchor(\(jsString(f)))")
        } else {
            go(spine: entry.spineIndex, position: entry.fragment.map { .anchor($0) } ?? .start)
        }
    }

    func nextPage() { if webReady { js("LZ.next()") } }
    func previousPage() { if webReady { js("LZ.prev()") } }

    var chapterTitle: String { readerBook?.chapterTitle(for: spineIndex) ?? "" }

    var progressText: String {
        guard let rb = readerBook else { return "" }
        let left = max(0, pageCount - page - 1)
        let chapter = L("Chapter \(spineIndex + 1) of \(rb.spine.count)", "Kapitel \(spineIndex + 1) von \(rb.spine.count)")
        if left == 0 { return chapter + " · " + L("last page", "letzte Seite") }
        return chapter + " · " + (left == 1 ? L("1 page left", "noch 1 Seite") : L("\(left) pages left", "noch \(left) Seiten"))
    }

    // MARK: Messages from the page

    func handle(_ body: Any) {
        guard let m = body as? [String: Any], let type = m["type"] as? String else { return }
        switch type {
        case "ready":
            webReady = true
            page = m["page"] as? Int ?? 0
            pageCount = m["pages"] as? Int ?? 1
            savePosition()
            #if os(macOS)
            webView.window?.makeFirstResponder(webView)
            #endif
            if speakWhenReady { speakWhenReady = false; startSpeech() }
        case "page":
            page = m["page"] as? Int ?? 0
            pageCount = m["pages"] as? Int ?? 1
            savePosition()
            let auto = m["auto"] as? Bool ?? false
            if !auto && isSpeaking {
                if isPaused { restartOnResume = true } else { startSpeech() }
            }
        case "boundary":
            let dir = m["dir"] as? Int ?? 1
            guard let rb = readerBook else { return }
            if dir > 0, spineIndex + 1 < rb.spine.count { go(spine: spineIndex + 1, position: .start) }
            if dir < 0, spineIndex > 0 { go(spine: spineIndex - 1, position: .end) }
        default:
            break
        }
    }

    private func savePosition() {
        guard let rb = readerBook else { return }
        let fraction = pageCount > 0 ? Double(page) / Double(pageCount) : 0
        library.savePosition(book.id, spine: spineIndex, fraction: fraction, spineCount: rb.spine.count)
    }

    // MARK: Styling

    private func stylePayload() -> String {
        let t = settings.theme
        let dict: [String: Any] = [
            "theme": ["bg": t.bg, "fg": t.fg, "dark": t.dark, "sentence": t.sentence, "word": t.word, "wordFg": t.wordFg],
            "font": settings.font.css ?? NSNull(),
            "fontSize": settings.fontSize,
            "lineHeight": settings.lineHeight,
            "margin": settings.margin,
            "justify": settings.justify,
            "bold": settings.boldText,
            "twoPage": settings.twoPages,
            "words": settings.highlightWords,
            "lang": readerBook?.language ?? book.language ?? "",
        ]
        let data = (try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    /// Paints the theme background before a chapter's own styles load, so pages never flash white.
    private func installBootScript() {
        let ucc = webView.configuration.userContentController
        let scripts = ucc.userScripts.filter { $0.injectionTime == .atDocumentEnd }
        ucc.removeAllUserScripts()
        let bg = settings.theme.bg
        let boot = """
        (function(){var s=document.createElementNS('http://www.w3.org/1999/xhtml','style');s.id='lz-boot';\
        s.textContent='html{background:\(bg) !important;} body{opacity:0 !important;}';\
        document.documentElement.appendChild(s);})();
        """
        ucc.addUserScript(WKUserScript(source: boot, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        scripts.forEach { ucc.addUserScript($0) }
    }

    private func settingsChanged() {
        let style = stylePayload()
        if style != lastStyle {
            lastStyle = style
            installBootScript()
            if webReady { js("LZ.setStyle(\(style))") }
        }
        let vk = voiceKey()
        if vk != lastVoiceKey {
            lastVoiceKey = vk
            if isSpeaking && !isPaused { speak(from: currentSentence) }
        }
    }

    private func voiceKey() -> String {
        "\(settings.voiceID)|\(settings.rate)|\(settings.matchBookLanguage)"
    }

    // MARK: Reading aloud

    func toggleSpeech() {
        if !isSpeaking { startSpeech() }
        else if isPaused { resumeSpeech() }
        else { pauseSpeech() }
    }

    func startSpeech() {
        isSpeaking = true
        isPaused = false
        restartOnResume = false
        ScreenAwake.set(true)
        guard webReady else { speakWhenReady = true; return }
        let gen = speechGeneration + 1
        speechGeneration = gen
        synth.stopSpeaking(at: .immediate)
        webView.evaluateJavaScript("LZ.prepareSpeech()") { [weak self] result, _ in
            guard let self, self.speechGeneration == gen, self.isSpeaking,
                  let s = result as? String, let d = s.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
            self.sentences = obj["texts"] as? [String] ?? []
            self.speak(from: obj["start"] as? Int ?? 0)
        }
    }

    private func speak(from index: Int) {
        speechGeneration += 1
        let gen = speechGeneration
        // A fresh synthesizer per run: re-using one right after stopSpeaking can leave it stuck.
        synth.delegate = nil
        synth.stopSpeaking(at: .immediate)
        synth = AVSpeechSynthesizer()
        synth.delegate = self
        utterances = [:]
        isSpeaking = true
        isPaused = false
        activateAudioSession()

        guard index < sentences.count else {
            // Nothing to read here (e.g. a cover image): show it briefly, then continue.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self, self.speechGeneration == gen, self.isSpeaking, !self.isPaused else { return }
                self.advanceChapter()
            }
            return
        }
        currentVoice = Voices.resolve(settings: settings, bookLanguage: readerBook?.language ?? book.language)
        voiceName = currentVoice.voice?.name ?? ""
        currentSentence = max(0, index)
        nextToQueue = currentSentence
        queueAhead()
    }

    /// Keeps only a few sentences queued, so starting, skipping and stopping stay instant.
    private func queueAhead() {
        while nextToQueue < sentences.count && nextToQueue <= currentSentence + 3 {
            let i = nextToQueue
            let u = AVSpeechUtterance(string: sentences[i])
            u.voice = currentVoice.voice
            u.rate = Float(settings.rate)
            u.postUtteranceDelay = 0.04
            #if os(iOS)
            if currentVoice.isSystem { u.prefersAssistiveTechnologySettings = true }
            #endif
            utterances[i] = u
            synth.speak(u)
            nextToQueue += 1
        }
    }

    private func advanceChapter() {
        guard let rb = readerBook else { return }
        if spineIndex + 1 < rb.spine.count {
            go(spine: spineIndex + 1, position: .start)
            speakWhenReady = true
        } else {
            stopSpeech()
        }
    }

    func pauseSpeech() {
        guard isSpeaking, !isPaused else { return }
        synth.pauseSpeaking(at: .word)
        isPaused = true
        ScreenAwake.set(false)
    }

    func resumeSpeech() {
        guard isSpeaking, isPaused else { return }
        if restartOnResume || !synth.isPaused {
            startSpeech()
        } else {
            isPaused = false
            ScreenAwake.set(true)
            synth.continueSpeaking()
        }
    }

    func stopSpeech() {
        speechGeneration += 1
        synth.stopSpeaking(at: .immediate)
        isSpeaking = false
        isPaused = false
        speakWhenReady = false
        restartOnResume = false
        utterances = [:]
        ScreenAwake.set(false)
        if webReady { js("LZ.clearHighlights()") }
    }

    func skipSentence(_ delta: Int) {
        guard isSpeaking, !sentences.isEmpty else { return }
        let target = currentSentence + delta
        if target >= sentences.count { advanceChapter(); return }
        speak(from: max(0, target))
        js("LZ.highlightSentence(\(currentSentence))")
    }

    private func activateAudioSession() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
    }

    fileprivate func index(of u: AVSpeechUtterance) -> Int? {
        utterances.first { $0.value === u }?.key
    }

    fileprivate func didStart(_ u: AVSpeechUtterance) {
        guard let i = index(of: u) else { return }
        currentSentence = i
        utterances = utterances.filter { $0.key >= i }
        queueAhead()
        js("LZ.highlightSentence(\(i))")
    }

    fileprivate func willSpeak(_ range: NSRange, _ u: AVSpeechUtterance) {
        guard let i = index(of: u) else { return }
        js("LZ.highlightWord(\(i),\(range.location),\(range.length))")
    }

    fileprivate func didFinish(_ u: AVSpeechUtterance) {
        guard let i = index(of: u), isSpeaking else { return }
        if i == sentences.count - 1 { advanceChapter() }
    }

    // MARK: Helpers

    private func js(_ s: String) {
        webView.evaluateJavaScript(s) { _, error in
            #if DEBUG
            if let error { print("[Lesezeit] JS error:", error, "in", s.prefix(80)) }
            #endif
        }
    }

    private func jsString(_ s: String) -> String {
        let d = (try? JSONSerialization.data(withJSONObject: [s])) ?? Data("[\"\"]".utf8)
        return (String(data: d, encoding: .utf8) ?? "[\"\"]") + "[0]"
    }
}

extension ReaderModel: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didStart u: AVSpeechUtterance) {
        Task { @MainActor in if s === self.synth { self.didStart(u) } }
    }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, willSpeakRangeOfSpeechString r: NSRange, utterance u: AVSpeechUtterance) {
        Task { @MainActor in if s === self.synth { self.willSpeak(r, u) } }
    }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        Task { @MainActor in if s === self.synth { self.didFinish(u) } }
    }
}

extension ReaderModel: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard action.navigationType == .linkActivated, let url = action.request.url else { return .allow }
        if url.isFileURL, let rb = readerBook {
            let target = url.resolvingSymlinksInPath().path
            if let i = rb.spine.firstIndex(where: { $0.resolvingSymlinksInPath().path == target }) {
                let frag = url.fragment
                if i == spineIndex, let frag { js("LZ.goToAnchor(\(jsString(frag)))") }
                else { go(spine: i, position: frag.map { .anchor($0) } ?? .start) }
            }
            return .cancel
        }
        if let scheme = url.scheme, ["http", "https", "mailto"].contains(scheme) { openExternally(url) }
        return .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        lastStyle = stylePayload()
        js("LZ.init(\(lastStyle), \(pending.json))")
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        let fraction = pageCount > 0 ? Double(page) / Double(pageCount) : 0
        go(spine: spineIndex, position: .fraction(fraction))
    }
}
