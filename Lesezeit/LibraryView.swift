import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var settings: AppSettings
    @State private var openBook: Book?

    var body: some View {
        ZStack {
            switch library.state {
            case .starting:
                ProgressView()
            case .needsFolder:
                WelcomeView()
            case .ready:
                if openBook == nil {
                    LibraryView { book in withAnimation(.easeInOut(duration: 0.25)) { openBook = book } }
                        .transition(.opacity)
                }
            }
            if let b = openBook {
                ReaderView(book: b, library: library, settings: settings) {
                    withAnimation(.easeInOut(duration: 0.25)) { openBook = nil }
                }
                .id(b.id)
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
                .zIndex(1)
            }
        }
        #if os(macOS)
        .frame(minWidth: 760, minHeight: 560)
        #endif
    }
}

// MARK: - First launch (no folder yet)

struct WelcomeView: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var picking = false

    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: "books.vertical.fill").font(.system(size: 64)).foregroundStyle(Color.accentColor)
            Text(L("Welcome to Lesezeit", "Willkommen bei Lesezeit")).font(.largeTitle.bold())
            Text(L("Choose the folder that holds your books (for example “Bücher” in iCloud Drive). Lesezeit will show every EPUB inside it.",
                   "Wählen Sie den Ordner mit Ihren Büchern (zum Beispiel „Bücher“ in iCloud Drive). Lesezeit zeigt alle EPUB-Bücher darin an."))
                .font(.title3).multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 520)
            Button { picking = true } label: {
                Label(L("Choose Books Folder", "Bücherordner wählen"), systemImage: "folder")
                    .font(.title3.weight(.semibold)).padding(.horizontal, 18).padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(40)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { library.setFolder(url) }
        }
    }
}

// MARK: - Library

enum SidebarItem: Hashable {
    case home, all, collection(String)
}

struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore
    let open: (Book) -> Void

    @State private var selection: SidebarItem? = .home
    @State private var search = ""
    @State private var showSettings = false

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section(L("Library", "Bibliothek")) {
                    Label(L("Home", "Start"), systemImage: "house").tag(SidebarItem.home)
                    Label(L("All Books", "Alle Bücher"), systemImage: "books.vertical").tag(SidebarItem.all)
                }
                ForEach(library.collectionGroups) { group in
                    Section(group.name) {
                        ForEach(group.children, id: \.path) { c in
                            Label(c.name, systemImage: "folder").tag(SidebarItem.collection(c.path))
                        }
                    }
                }
            }
            .navigationTitle("Lesezeit")
            #if os(macOS)
            .navigationSplitViewColumnWidth(min: 200, ideal: 240)
            #endif
        } detail: {
            NavigationStack {
                LibraryDetail(selection: selection ?? .home, search: search, open: open)
                    .navigationTitle(title)
                    .searchable(text: $search, prompt: L("Search books", "Bücher suchen"))
                    .toolbar {
                        ToolbarItem {
                            Button { Task { await library.rescan() } } label: {
                                Label(L("Refresh", "Aktualisieren"), systemImage: "arrow.clockwise")
                            }
                            .disabled(library.isScanning)
                        }
                        #if os(iOS)
                        ToolbarItem {
                            Button { showSettings = true } label: { Label(L("Settings", "Einstellungen"), systemImage: "gearshape") }
                        }
                        #endif
                    }
            }
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                SettingsView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Done", "Fertig")) { showSettings = false } } }
            }
        }
    }

    private var title: String {
        switch selection ?? .home {
        case .home: return L("Home", "Start")
        case .all: return L("All Books", "Alle Bücher")
        case .collection(let p): return p.replacingOccurrences(of: "/", with: " · ")
        }
    }
}

struct LibraryDetail: View {
    @EnvironmentObject private var library: LibraryStore
    let selection: SidebarItem
    let search: String
    let open: (Book) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                if library.isScanning || !library.hasScanned {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(library.scanTotal > 0
                             ? L("Loading books… \(library.scanDone) of \(library.scanTotal)", "Bücher werden geladen … \(library.scanDone) von \(library.scanTotal)")
                             : L("Looking for books…", "Suche nach Büchern …"))
                            .foregroundStyle(.secondary)
                    }
                }
                content
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 20)
        }
    }

    @ViewBuilder private var content: some View {
        let q = search.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            let hits = library.books.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.author.localizedCaseInsensitiveContains(q) }
            if hits.isEmpty { empty(L("No books match “\(q)”.", "Keine Bücher zu „\(q)“ gefunden.")) }
            else { BookGrid(books: hits, open: open) }
        } else {
            switch selection {
            case .home:
                let cont = library.continueReading
                if !cont.isEmpty {
                    sectionTitle(L("Continue Reading", "Weiterlesen"))
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .bottom, spacing: 26) {
                            ForEach(cont.prefix(12)) { b in ContinueCard(book: b, open: open) }
                        }
                        .padding(.bottom, 6)
                    }
                }
                if !library.books.isEmpty {
                    sectionTitle(L("Recently Added", "Neu hinzugefügt"))
                    BookGrid(books: library.recentlyAdded, open: open)
                } else if library.hasScanned && !library.isScanning {
                    empty(L("No EPUB books were found in this folder.", "In diesem Ordner wurden keine EPUB-Bücher gefunden."))
                }
            case .all:
                BookGrid(books: library.books, open: open)
            case .collection(let path):
                BookGrid(books: library.books(in: path), open: open)
            }
        }
    }

    private func sectionTitle(_ s: String) -> some View {
        Text(s).font(.title2.bold())
    }

    private func empty(_ s: String) -> some View {
        Text(s).font(.title3).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 60)
    }
}

struct BookGrid: View {
    @EnvironmentObject private var library: LibraryStore
    let books: [Book]
    let open: (Book) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 190), spacing: 28, alignment: .bottom)],
                  alignment: .leading, spacing: 34) {
            ForEach(books) { b in BookCell(book: b, position: library.positions[b.id], open: open) }
        }
    }
}

struct BookCell: View {
    @EnvironmentObject private var library: LibraryStore
    let book: Book
    let position: ReadingPosition?
    let open: (Book) -> Void
    @State private var hover = false

    var body: some View {
        Button { open(book) } label: {
            VStack(alignment: .leading, spacing: 7) {
                CoverView(book: book)
                    .scaleEffect(hover ? 1.03 : 1)
                    .animation(.easeOut(duration: 0.15), value: hover)
                Text(book.title).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                HStack(spacing: 6) {
                    if let p = position {
                        Text("\(Int((p.percent * 100).rounded())) %").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    } else {
                        Text(L("NEW", "NEU")).font(.caption2.weight(.bold)).foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(Color.accentColor))
                    }
                    if !book.author.isEmpty {
                        Text(book.author).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if !book.downloaded { Image(systemName: "icloud.and.arrow.down").font(.caption).foregroundStyle(.secondary) }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .contextMenu {
            Button(L("Open", "Öffnen")) { open(book) }
            if position != nil {
                Button(L("Start from the beginning", "Von vorne beginnen")) { library.forgetPosition(book.id) }
            }
        }
        .accessibilityLabel("\(book.title), \(book.author)")
    }
}

struct ContinueCard: View {
    @EnvironmentObject private var library: LibraryStore
    let book: Book
    let open: (Book) -> Void

    var body: some View {
        Button { open(book) } label: {
            VStack(alignment: .leading, spacing: 8) {
                CoverView(book: book).frame(width: 170)
                Text(book.title).font(.subheadline.weight(.semibold)).lineLimit(2).frame(width: 170, alignment: .leading)
                let p = library.positions[book.id]?.percent ?? 0
                ProgressView(value: p).frame(width: 170).tint(.accentColor)
                Text(L("\(Int((p * 100).rounded())) % read", "\(Int((p * 100).rounded())) % gelesen"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
    }
}

struct CoverView: View {
    let book: Book
    @State private var image: PlatformImage?

    var body: some View {
        Color.clear
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay(alignment: .bottom) {
                Group {
                    if let image {
                        Image(platformImage: image).resizable().scaledToFit()
                    } else {
                        GeneratedCover(title: book.title, author: book.author).aspectRatio(2.0 / 3.0, contentMode: .fit)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(.black.opacity(0.08), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.22), radius: 6, x: 0, y: 4)
            }
            .task(id: book.coverURL) {
                if let u = book.coverURL { image = await CoverCache.shared.image(for: u) } else { image = nil }
            }
    }
}

struct GeneratedCover: View {
    let title: String
    let author: String

    var body: some View {
        let hue = Double(stableNumber(title) % 360) / 360
        ZStack {
            LinearGradient(colors: [Color(hue: hue, saturation: 0.42, brightness: 0.58),
                                    Color(hue: hue, saturation: 0.55, brightness: 0.30)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 10) {
                Rectangle().fill(.white.opacity(0.5)).frame(width: 30, height: 1.5)
                Text(title)
                    .font(.system(size: 17, weight: .semibold, design: .serif))
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.5)
                    .lineLimit(6)
                Spacer(minLength: 0)
                if !author.isEmpty {
                    Text(author).font(.system(size: 11, weight: .medium)).opacity(0.85).lineLimit(2)
                        .multilineTextAlignment(.center)
                }
            }
            .foregroundStyle(.white)
            .padding(14)
            .padding(.top, 10)
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var picking = false

    var body: some View {
        Form {
            Section(L("Books folder", "Bücherordner")) {
                Text(library.folderURL?.path(percentEncoded: false) ?? L("No folder chosen", "Kein Ordner gewählt"))
                    .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                Text(L("\(library.books.count) books", "\(library.books.count) Bücher")).font(.callout)
                Button(L("Choose another folder…", "Anderen Ordner wählen …")) { picking = true }
                Button(L("Look for new books", "Nach neuen Büchern suchen")) { Task { await library.rescan() } }
                    .disabled(library.isScanning)
            }
            VoiceSettingsSection(bookLanguage: nil)
        }
        .formStyle(.grouped)
        .navigationTitle(L("Settings", "Einstellungen"))
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { library.setFolder(url) }
        }
    }
}
