import SwiftUI
import AVFoundation

struct VoiceSettingsView: View {
    let bookLanguage: String?
    var body: some View {
        Form { VoiceSettingsSection(bookLanguage: bookLanguage) }
            .formStyle(.grouped)
    }
}

struct VoiceSettingsSection: View {
    @EnvironmentObject private var settings: AppSettings
    let bookLanguage: String?
    @State private var showAllLanguages = false
    @State private var personalVoiceStatus = AVSpeechSynthesizer.personalVoiceAuthorizationStatus
    @State private var refresh = 0

    private struct VoiceInfo: Identifiable { let id: String; let label: String }
    private struct VoiceGroup: Identifiable { let id: String; let title: String; let voices: [VoiceInfo] }

    private var groups: [VoiceGroup] {
        _ = refresh
        var wanted = Set(Locale.preferredLanguages.map { String($0.prefix(2)) })
        wanted.insert("en"); wanted.insert("de")
        if let b = bookLanguage { wanted.insert(String(b.prefix(2)).lowercased()) }
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { !$0.voiceTraits.contains(.isNoveltyVoice) }
        let byLang = Dictionary(grouping: voices) { String($0.language.prefix(2)) }
        return byLang.keys.sorted().compactMap { lang in
            guard showAllLanguages || wanted.contains(lang) else { return nil }
            let vs = byLang[lang]!.sorted {
                if $0.quality != $1.quality { return $0.quality.rawValue > $1.quality.rawValue }
                return $0.name < $1.name
            }.map { v -> VoiceInfo in
                let q = Voices.qualityLabel(v)
                let region = Locale.current.localizedString(forRegionCode: String(v.language.suffix(2))) ?? v.language
                return VoiceInfo(id: v.identifier, label: "\(v.name) (\(region)\(q.isEmpty ? "" : ", " + q))")
            }
            return VoiceGroup(id: lang, title: Voices.languageName(lang), voices: vs)
        }
    }

    private var systemLabel: String {
        let name = Voices.systemVoice()?.name
        return L("System voice", "Systemstimme") + (name.map { " (\($0))" } ?? "")
    }

    var body: some View {
        Section {
            Picker(L("Voice", "Stimme"), selection: $settings.voiceID) {
                Text(systemLabel).tag("")
                ForEach(groups) { g in
                    Section(g.title) { ForEach(g.voices) { Text($0.label).tag($0.id) } }
                }
            }
            Toggle(L("Show voices for all languages", "Stimmen aller Sprachen anzeigen"), isOn: $showAllLanguages)

            VStack(alignment: .leading, spacing: 6) {
                Text(L("Speaking speed", "Sprechtempo"))
                HStack {
                    Image(systemName: "tortoise")
                    Slider(value: $settings.rate, in: 0.3...0.62)
                    Image(systemName: "hare")
                }
            }

            Toggle(L("Use a matching voice when the book is in another language",
                     "Passende Stimme wählen, wenn das Buch eine andere Sprache hat"), isOn: $settings.matchBookLanguage)
            Toggle(L("Highlight each word while reading", "Jedes Wort beim Vorlesen markieren"), isOn: $settings.highlightWords)

            Button {
                VoicePreview.shared.play(settings: settings, language: bookLanguage)
            } label: {
                Label(L("Test voice", "Stimme testen"), systemImage: "speaker.wave.2.fill")
            }

            if personalVoiceStatus == .notDetermined {
                Button(L("Allow my Personal Voice", "Meine eigene Stimme (Personal Voice) erlauben")) {
                    AVSpeechSynthesizer.requestPersonalVoiceAuthorization { status in
                        DispatchQueue.main.async { personalVoiceStatus = status; refresh += 1 }
                    }
                }
            }
        } header: {
            Text(L("Reading aloud", "Vorlesen"))
        } footer: {
            Text(L("“System voice” is the voice chosen in Settings › Accessibility › Spoken Content. Better voices can be downloaded there under “System Voice › Manage Voices”.",
                   "„Systemstimme“ ist die Stimme aus Einstellungen › Bedienungshilfen › Gesprochene Inhalte. Bessere Stimmen lassen sich dort unter „Systemstimme › Stimmen verwalten“ laden."))
        }
    }
}
