import SwiftUI
import UniformTypeIdentifiers

/// إدارة القوائم: إضافة Xtream/M3U (رابط أو ملف)، تفعيل،
/// تعديل، حذف، واختبار اتصال برسائل عربية صريحة.
struct PlaylistsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var showingAdd = false
    @State private var editing: Playlist?

    var body: some View {
        List {
            if store.playlists.isEmpty {
                StateView(
                    icon: "list.bullet.rectangle",
                    title: "لا قوائم بعد",
                    message: "أضف قائمتك بنفسك: Xtream بهوست واسم مستخدم وكلمة مرور، أو M3U برابط أو ملف. لا توجد قوائم جاهزة داخل التطبيق.",
                    retryTitle: "إضافة قائمة",
                    retry: { showingAdd = true }
                )
                .listRowBackground(Color.clear)
            }
            ForEach(store.playlists) { playlist in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(playlist.name)
                                .font(.headline)
                            if playlist.id == store.activePlaylistID {
                                Text("نشطة")
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Theme.accent)
                                    .foregroundColor(.black)
                                    .clipShape(Capsule())
                            }
                        }
                        Text("\(playlist.kindTitle) · \(playlist.hostForDisplay)")
                            .font(.caption)
                            .foregroundColor(Theme.textSecondary)
                    }
                    Spacer()
                    if playlist.id != store.activePlaylistID {
                        Button("تفعيل") {
                            store.setActivePlaylist(playlist)
                        }
                        .buttonStyle(.bordered)
                    }
                    Button {
                        editing = playlist
                    } label: {
                        Image(systemName: "pencil")
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    if playlist.id != store.activePlaylistID {
                        store.setActivePlaylist(playlist)
                    }
                }
            }
            .onDelete { offsets in
                for index in offsets {
                    store.deletePlaylist(store.playlists[index])
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("قوائمي")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingAdd = true
                } label: {
                    Image(systemName: "plus")
                }
            }
            ToolbarItem(placement: .topBarLeading) {
                EditButton()
            }
        }
        .sheet(isPresented: $showingAdd) {
            PlaylistEditorView(existing: nil)
                .environmentObject(store)
        }
        .sheet(item: $editing) { playlist in
            PlaylistEditorView(existing: playlist)
                .environmentObject(store)
        }
    }
}

struct PlaylistEditorView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    var existing: Playlist?

    @State private var name = ""
    @State private var kind: PlaylistKind = .xtream
    @State private var host = ""
    @State private var username = ""
    @State private var password = ""
    @State private var m3uURL = ""
    @State private var importedFileName: String?
    @State private var showingImporter = false
    @State private var testState: LoadState = .idle
    @State private var testMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("الاسم") {
                    TextField("اسم القائمة (مثال: اشتراكي)", text: $name)
                }
                if existing == nil {
                    Section("النوع") {
                        Picker("النوع", selection: $kind) {
                            Text("Xtream").tag(PlaylistKind.xtream)
                            Text("M3U برابط").tag(PlaylistKind.m3uURL)
                            Text("M3U بملف").tag(PlaylistKind.m3uFile)
                        }
                        .pickerStyle(.segmented)
                    }
                }
                switch effectiveKind {
                case .xtream:
                    Section {
                        TextField("الهوست: http://example.com:8080", text: $host)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .environment(\.layoutDirection, .leftToRight)
                        TextField("اسم المستخدم", text: $username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .environment(\.layoutDirection, .leftToRight)
                        SecureField(
                            existing == nil ? "كلمة المرور" : "كلمة المرور (اتركها فارغة للإبقاء)",
                            text: $password
                        )
                        .environment(\.layoutDirection, .leftToRight)
                    } header: {
                        Text("بيانات Xtream")
                    } footer: {
                        Text("كلمة المرور تُحفظ في Keychain الجهاز فقط، ولا تظهر في السجلات.")
                    }
                case .m3uURL:
                    Section("رابط M3U") {
                        TextField("https://example.com/playlist.m3u", text: $m3uURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .environment(\.layoutDirection, .leftToRight)
                    }
                case .m3uFile:
                    Section("ملف M3U") {
                        if let importedFileName {
                            Label(importedFileName, systemImage: "doc.fill")
                        }
                        Button("اختيار ملف M3U من الجهاز") {
                            showingImporter = true
                        }
                    }
                }
                if let testMessage {
                    Section {
                        Text(testMessage)
                            .foregroundColor(testState == .loaded ? .green : Theme.danger)
                    }
                }
                Section {
                    Button {
                        Task { await testConnection() }
                    } label: {
                        if testState == .loading {
                            HStack {
                                ProgressView()
                                Text("جارٍ الاختبار…")
                            }
                        } else {
                            Text("اختبار الاتصال")
                        }
                    }
                    .disabled(!canTest || testState == .loading)

                    Button(existing == nil ? "حفظ القائمة" : "حفظ التعديلات") {
                        save()
                    }
                    .disabled(!canSave)
                }
            }
            .navigationTitle(existing == nil ? "إضافة قائمة" : "تعديل قائمة")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("إلغاء") { dismiss() }
                }
            }
            .onAppear { prefill() }
            .fileImporter(
                isPresented: $showingImporter,
                allowedContentTypes: Self.m3uTypes,
                allowsMultipleSelection: false
            ) { result in
                importFile(result)
            }
        }
    }

    private var effectiveKind: PlaylistKind {
        existing?.kind ?? kind
    }

    private static var m3uTypes: [UTType] {
        var types: [UTType] = [.text, .data]
        if let m3u = UTType(filenameExtension: "m3u") { types.append(m3u) }
        if let m3u8 = UTType(filenameExtension: "m3u8") { types.append(m3u8) }
        return types
    }

    private var canTest: Bool {
        switch effectiveKind {
        case .xtream:
            return XtreamClient.normalizeHost(host) != nil
                && !username.trimmingCharacters(in: .whitespaces).isEmpty
                && (!password.isEmpty || existing != nil)
        case .m3uURL:
            return URL(string: m3uURL.trimmingCharacters(in: .whitespaces)) != nil
        case .m3uFile:
            return importedFileName != nil
        }
    }

    private var canSave: Bool {
        canTest || (effectiveKind == .m3uFile && existing != nil)
    }

    private func prefill() {
        guard let existing else { return }
        name = existing.name
        kind = existing.kind
        switch existing.kind {
        case .xtream:
            host = existing.source
            username = existing.username
        case .m3uURL:
            m3uURL = existing.source
        case .m3uFile:
            importedFileName = existing.source
        }
    }

    private func importFile(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else {
            testState = .failed("تعذّر اختيار الملف.")
            testMessage = "تعذّر اختيار الملف."
            return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let data = try Data(contentsOf: url)
            let fileName = "playlist-\(UUID().uuidString).m3u"
            try data.write(to: AppStore.documentsURL(fileName))
            importedFileName = fileName
            if name.isEmpty {
                name = url.deletingPathExtension().lastPathComponent
            }
            testMessage = "استُورد الملف. اختبر الاتصال ثم احفظ."
            testState = .loaded
        } catch {
            testState = .failed("تعذّرت قراءة الملف.")
            testMessage = "تعذّرت قراءة الملف."
        }
    }

    private func draftPlaylist() -> Playlist? {
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        switch effectiveKind {
        case .xtream:
            guard let normalized = XtreamClient.normalizeHost(host) else { return nil }
            return Playlist(
                id: existing?.id ?? UUID(),
                name: trimmedName.isEmpty ? "قائمة Xtream" : trimmedName,
                kind: .xtream,
                source: normalized,
                username: username.trimmingCharacters(in: .whitespaces),
                createdAt: existing?.createdAt ?? Date()
            )
        case .m3uURL:
            let url = m3uURL.trimmingCharacters(in: .whitespaces)
            guard URL(string: url) != nil else { return nil }
            return Playlist(
                id: existing?.id ?? UUID(),
                name: trimmedName.isEmpty ? "قائمة M3U" : trimmedName,
                kind: .m3uURL,
                source: url,
                username: "",
                createdAt: existing?.createdAt ?? Date()
            )
        case .m3uFile:
            guard let importedFileName else { return nil }
            return Playlist(
                id: existing?.id ?? UUID(),
                name: trimmedName.isEmpty ? "قائمة M3U" : trimmedName,
                kind: .m3uFile,
                source: importedFileName,
                username: "",
                createdAt: existing?.createdAt ?? Date()
            )
        }
    }

    private func testConnection() async {
        guard let draft = draftPlaylist() else {
            testState = .failed("أكمل البيانات أولاً.")
            testMessage = "أكمل البيانات أولاً."
            return
        }
        testState = .loading
        testMessage = nil
        do {
            switch draft.kind {
            case .xtream:
                let effectivePassword = password.isEmpty
                    ? store.password(for: draft)
                    : password
                let client = XtreamClient(playlist: draft, password: effectivePassword)
                testMessage = try await client.testConnection()
            case .m3uURL:
                guard let url = URL(string: draft.source) else {
                    throw PlaylistError.invalidURL
                }
                let text = try await M3UParser.fetchText(url: url)
                let parsed = M3UParser.parse(text: text, playlistID: draft.id)
                if parsed.channels.isEmpty { throw PlaylistError.emptyPlaylist }
                testMessage = "الاتصال ناجح: \(parsed.channels.count) قناة في \(parsed.categories.count) فئة."
            case .m3uFile:
                let url = AppStore.documentsURL(draft.source)
                guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                    throw PlaylistError.fileUnreadable
                }
                let parsed = M3UParser.parse(text: text, playlistID: draft.id)
                if parsed.channels.isEmpty { throw PlaylistError.emptyPlaylist }
                testMessage = "الملف سليم: \(parsed.channels.count) قناة في \(parsed.categories.count) فئة."
            }
            testState = .loaded
        } catch {
            testState = .failed("فشل")
            testMessage = (error as? LocalizedError)?.errorDescription
                ?? "تعذّر الاتصال بالمصدر."
        }
    }

    private func save() {
        guard let draft = draftPlaylist() else { return }
        if existing == nil {
            store.addPlaylist(draft, password: password.isEmpty ? nil : password)
            store.setActivePlaylist(draft)
        } else {
            store.updatePlaylist(draft, password: password.isEmpty ? nil : password)
        }
        dismiss()
    }
}
