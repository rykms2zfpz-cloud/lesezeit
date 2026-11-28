import SwiftUI
import AVFoundation
#if os(macOS)
import AppKit
#endif

// MARK: - Reader look

struct ReaderTheme: Identifiable {
    let id: String
    let name: String
    let bg: String
    let fg: String
    let dark: Bool
    let sentence: String
    let word: String
    let wordFg: String

    var bgColor: Color { Color(hex: bg) }
    var fgColor: Color { Color(hex: fg) }

    static let all: [ReaderTheme] = [
        ReaderTheme(id: "original", name: L("Original", "Original"), bg: "#FFFFFF", fg: "#1D1D1F", dark: false,
                    sentence: "rgba(255,204,0,0.22)", word: "rgba(255,190,0,0.80)", wordFg: "#000000"),
        ReaderTheme(id: "paper", name: L("Paper", "Papier"), bg: "#F8F1E3", fg: "#4F321C", dark: false,
                    sentence: "rgba(230,160,40,0.22)", word: "rgba(240,170,30,0.80)", wordFg: "#2A1A0A"),
        ReaderTheme(id: "calm", name: L("Calm", "Ruhig"), bg: "#EADFC9", fg: "#3B2F22", dark: false,
                    sentence: "rgba(200,140,40,0.22)", word: "rgba(220,150,30,0.80)", wordFg: "#21180E"),
        ReaderTheme(id: "quiet", name: L("Quiet", "Leise"), bg: "#4A4A4D", fg: "#E8E8EA", dark: true,
                    sentence: "rgba(255,214,10,0.20)", word: "rgba(255,214,10,0.90)", wordFg: "#000000"),
        ReaderTheme(id: "night", name: L("Night", "Nacht"), bg: "#121212", fg: "#D9D9D9", dark: true,
                    sentence: "rgba(255,214,10,0.18)", word: "rgba(255,214,10,0.90)", wordFg: "#000000"),
        ReaderTheme(id: "contrast", name: L("High Contrast", "Kontrast"), bg: "#000000", fg: "#FFFFFF", dark: true,
                    sentence: "rgba(255,255,0,0.25)", word: "#FFFF00", wordFg: "#000000"),
    ]

    static func find(_ id: String) -> ReaderTheme { all.first { $0.id == id } ?? all[0] }
}

struct ReaderFont: Identifiable {
    let id: String
    let name: String
    let css: String?

    static let all: [ReaderFont] = [
        ReaderFont(id: "original", name: L("Original", "Original"), css: nil),
        ReaderFont(id: "newyork", name: "New York", css: "ui-serif, 'New York', Georgia, serif"),
        ReaderFont(id: "sf", name: "San Francisco", css: "-apple-system, system-ui, 'Helvetica Neue', sans-serif"),
        ReaderFont(id: "georgia", name: "Georgia", css: "Georgia, serif"),
        ReaderFont(id: "palatino", name: "Palatino", css: "Palatino, 'Palatino Linotype', serif"),
        ReaderFont(id: "charter", name: "Charter", css: "Charter, 'Bitstream Charter', Georgia, serif"),
        ReaderFont(id: "iowan", name: "Iowan", css: "'Iowan Old Style', Palatino, serif"),
        ReaderFont(id: "avenir", name: "Avenir Next", css: "'Avenir Next', Avenir, sans-serif"),
        ReaderFont(id: "verdana", name: L("Verdana (easy to read)", "Verdana (gut lesbar)"), css: "Verdana, sans-serif"),
    ]

    static func find(_ id: String) -> ReaderFont { all.first { $0.id == id } ?? all[1] }
}

// MARK: - Settings

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private let d = UserDefaults.standard

    @Published var themeID: String { didSet { d.set(themeID, forKey: "themeID") } }
    @Published var fontID: String { didSet { d.set(fontID, forKey: "fontID") } }
    @Published var fontSize: Double { didSet { d.set(fontSize, forKey: "fontSize") } }
    @Published var lineHeight: Double { didSet { d.set(lineHeight, forKey: "lineHeight") } }
    @Published var margin: Double { didSet { d.set(margin, forKey: "margin") } }
    @Published var justify: Bool { didSet { d.set(justify, forKey: "justify") } }
    @Published var boldText: Bool { didSet { d.set(boldText, forKey: "boldText") } }
    @Published var twoPages: Bool { didSet { d.set(twoPages, forKey: "twoPages") } }

    /// Empty = the voice chosen in the system's Accessibility › Spoken Content settings.
    @Published var voiceID: String { didSet { d.set(voiceID, forKey: "voiceID") } }
    @Published var rate: Double { didSet { d.set(rate, forKey: "rate") } }
    @Published var matchBookLanguage: Bool { didSet { d.set(matchBookLanguage, forKey: "matchBookLanguage") } }
    @Published var highlightWords: Bool { didSet { d.set(highlightWords, forKey: "highlightWords") } }

    @Published var folderBookmark: Data? { didSet { d.set(folderBookmark, forKey: "folderBookmark") } }

    private init() {
        themeID = d.string(forKey: "themeID") ?? "original"
        fontID = d.string(forKey: "fontID") ?? "newyork"
        fontSize = d.object(forKey: "fontSize") as? Double ?? 22
        lineHeight = d.object(forKey: "lineHeight") as? Double ?? 1.55
        margin = d.object(forKey: "margin") as? Double ?? 0.07
        justify = d.object(forKey: "justify") as? Bool ?? false
        boldText = d.object(forKey: "boldText") as? Bool ?? false
        twoPages = d.object(forKey: "twoPages") as? Bool ?? true
        voiceID = d.string(forKey: "voiceID") ?? ""
        rate = d.object(forKey: "rate") as? Double ?? Double(AVSpeechUtteranceDefaultSpeechRate)
        matchBookLanguage = d.object(forKey: "matchBookLanguage") as? Bool ?? true
        highlightWords = d.object(forKey: "highlightWords") as? Bool ?? true
        folderBookmark = d.data(forKey: "folderBookmark")
    }

    var theme: ReaderTheme { ReaderTheme.find(themeID) }
    var font: ReaderFont { ReaderFont.find(fontID) }
}

// MARK: - Voices

@MainActor
enum Voices {
    /// The voice set in System Settings › Accessibility › Spoken Content.
    static func systemVoice() -> AVSpeechSynthesisVoice? {
        #if os(macOS)
        let id = NSSpeechSynthesizer.defaultVoice.rawValue
        if let v = AVSpeechSynthesisVoice(identifier: id) { return v }
        #endif
        return AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
    }

    static func best(for lang: String) -> AVSpeechSynthesisVoice? {
        let prefix = String(lang.prefix(2)).lowercased()
        let region = Locale.current.region?.identifier ?? ""
        let candidates = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.lowercased().hasPrefix(prefix) && !$0.voiceTraits.contains(.isNoveltyVoice)
        }
        return candidates.max { a, b in
            if a.quality != b.quality { return a.quality.rawValue < b.quality.rawValue }
            return !a.language.hasSuffix(region) && b.language.hasSuffix(region)
        }
    }

    /// Picks the voice for a book: the user's choice, else the system voice —
    /// unless that voice speaks another language than the book and matching is on.
    static func resolve(settings: AppSettings, bookLanguage: String?) -> (voice: AVSpeechSynthesisVoice?, isSystem: Bool) {
        if !settings.voiceID.isEmpty, let v = AVSpeechSynthesisVoice(identifier: settings.voiceID) { return (v, false) }
        let sys = systemVoice()
        if settings.matchBookLanguage, let lang = bookLanguage?.prefix(2).lowercased(), lang.count == 2,
           let s = sys, !s.language.lowercased().hasPrefix(lang), let alt = best(for: String(lang)) {
            return (alt, false)
        }
        return (sys, true)
    }

    static func qualityLabel(_ v: AVSpeechSynthesisVoice) -> String {
        if v.voiceTraits.contains(.isPersonalVoice) { return L("Personal Voice", "Eigene Stimme") }
        if v.identifier.contains("siri") { return "Siri" }
        switch v.quality {
        case .premium: return "Premium"
        case .enhanced: return L("Enhanced", "Verbessert")
        default: return ""
        }
    }

    static func languageName(_ code: String) -> String {
        Locale.current.localizedString(forIdentifier: code) ?? code
    }
}

@MainActor
final class VoicePreview {
    static let shared = VoicePreview()
    private let synth = AVSpeechSynthesizer()

    func play(settings: AppSettings, language: String?) {
        synth.stopSpeaking(at: .immediate)
        let (voice, isSystem) = Voices.resolve(settings: settings, bookLanguage: language)
        let lang = voice?.language ?? "en"
        let text = lang.hasPrefix("de")
            ? "Hallo! So klingt diese Stimme beim Vorlesen."
            : "Hello! This is how this voice sounds when reading aloud."
        let u = AVSpeechUtterance(string: text)
        u.voice = voice
        u.rate = Float(settings.rate)
        #if os(iOS)
        if isSystem { u.prefersAssistiveTechnologySettings = true }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        synth.speak(u)
    }
}
