import SwiftUI

/// إضافات المحتوى التي يضيفها المستخدم برابط manifest.
/// تصفح الكتالوجات موسوم باسم الإضافة، والمصادر منها فقط.
struct AddonsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var showingAdd = false

    var body: some View {
        List {
            if store.addons.isEmpty {
                StateView(
                    icon: "puzzlepiece.extension",
                    title: "لا إضافات بعد",
                    message: "أضف إضافة محتوى برابط manifest الخاص بها. التطبيق لا يحتوي أي إضافة أو مصدر محتوى مدمج.",
                    retryTitle: "إضافة إضافة",
                    retry: { showingAdd = true }
                )
                .listRowBackground(Color.clear)
            }
            ForEach(store.addons) { addon in
                Section {
                    ForEach(addon.catalogs) { catalog in
                        NavigationLink {
                            AnyView(AddonCatalogView(addon: addon, catalog: catalog))
                        } label: {
                            Label(
                                "\(catalog.name) (\(catalog.type))",
                                systemImage: "square.grid.2x2.fill"
                            )
                        }
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(addon.name)
                        if !addon.description.isEmpty {
                            Text(addon.description)
                                .font(.caption)
                                .foregroundColor(Theme.textSecondary)
                        }
                    }
                }
            }
            .onDelete { offsets in
                for index in offsets {
                    store.deleteAddon(store.addons[index])
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("إضافات المحتوى")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingAdd = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(isPresented: $showingAdd) {
            AddAddonView()
                .environmentObject(store)
        }
    }
}

struct AddAddonView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var urlText = ""
    @State private var state: LoadState = .idle
    @State private var preview: Addon?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("رابط manifest الإضافة", text: $urlText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .environment(\.layoutDirection, .leftToRight)
                } header: {
                    Text("رابط الإضافة")
                } footer: {
                    Text("الصق رابط manifest.json الخاص بإضافتك، أو رابط قاعدتها. لا توجد إضافات مدمجة في التطبيق.")
                }
                if let preview {
                    Section("وجدنا") {
                        LabeledContent("الاسم", value: preview.name)
                        LabeledContent("الكتالوجات", value: "\(preview.catalogs.count)")
                        LabeledContent(
                            "المصادر",
                            value: preview.supportsStreams ? "مدعومة" : "غير معلنة"
                        )
                    }
                }
                if case .failed(let message) = state {
                    Section {
                        Text(message).foregroundColor(Theme.danger)
                    }
                }
                Section {
                    Button {
                        Task { await fetchPreview() }
                    } label: {
                        if state == .loading {
                            HStack {
                                ProgressView()
                                Text("جارٍ الفحص…")
                            }
                        } else {
                            Text("فحص الإضافة")
                        }
                    }
                    .disabled(urlText.trimmingCharacters(in: .whitespaces).isEmpty || state == .loading)

                    Button("حفظ الإضافة") {
                        if let preview {
                            store.addAddon(preview)
                            dismiss()
                        }
                    }
                    .disabled(preview == nil)
                }
            }
            .navigationTitle("إضافة محتوى")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("إلغاء") { dismiss() }
                }
            }
        }
    }

    private func fetchPreview() async {
        guard let base = AddonClient.normalizeBase(urlText) else {
            state = .failed("الرابط غير صحيح.")
            return
        }
        state = .loading
        do {
            preview = try await AddonClient.fetchManifest(base: base)
            state = .loaded
        } catch {
            preview = nil
            state = .failed(
                (error as? LocalizedError)?.errorDescription ?? "تعذّر فحص الإضافة."
            )
        }
    }
}

struct AddonCatalogView: View {
    var addon: Addon
    var catalog: AddonCatalog

    @State private var metas: [AddonMeta] = []
    @State private var state: LoadState = .idle

    private let columns = [GridItem(.adaptive(minimum: 110, maximum: 140), spacing: 12)]

    var body: some View {
        ScrollView {
            switch state {
            case .idle, .loading:
                LoadingView(title: "جارٍ تحميل كتالوج \(addon.name)…")
            case .failed(let message):
                StateView(
                    icon: "exclamationmark.triangle.fill",
                    title: "تعذّر تحميل الكتالوج",
                    message: message,
                    retryTitle: "إعادة المحاولة",
                    retry: { Task { await load() } }
                )
            case .loaded:
                if metas.isEmpty {
                    StateView(
                        icon: "square.grid.2x2",
                        title: "كتالوج فارغ",
                        message: "لم ترجع الإضافة عناصر في هذا الكتالوج.",
                        retryTitle: nil,
                        retry: nil
                    )
                } else {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(metas) { meta in
                            NavigationLink {
                                AnyView(AddonMetaDetailView(meta: meta, fromCinemeta: false))
                            } label: {
                                PosterCard(
                                    title: meta.name,
                                    imageURL: meta.posterURL,
                                    badge: meta.rating,
                                    progress: nil
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(16)
                }
            }
        }
        .background(Theme.background)
        .navigationTitle("\(catalog.name) — من إضافة: \(addon.name)")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        guard state != .loading else { return }
        state = .loading
        do {
            metas = try await AddonClient.fetchCatalog(
                base: addon.baseURL,
                addonID: addon.id,
                addonName: addon.name,
                catalog: catalog
            )
            state = .loaded
        } catch {
            state = .failed(
                (error as? LocalizedError)?.errorDescription ?? "تعذّر تحميل الكتالوج."
            )
        }
    }
}

/// تفاصيل عنصر إضافة/كتالوج: المصادر من إضافات المستخدم.
/// لعنصر Cinemeta نطلب المصادر من كل إضافات المستخدم،
/// ولعنصر إضافة نطلبها من إضافته أولاً ثم البقية.
struct AddonMetaDetailView: View {
    @EnvironmentObject private var store: AppStore
    var meta: AddonMeta
    var fromCinemeta: Bool

    @State private var streams: [AddonStream] = []
    @State private var state: LoadState = .idle
    @State private var videos: [AddonVideo] = []
    @State private var selectedVideo: AddonVideo?
    @State private var videosState: LoadState = .idle

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                RemoteImage(urlString: meta.posterURL)
                    .frame(height: 320)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.corner))
                Text(meta.name)
                    .font(.title2.bold())
                    .foregroundColor(Theme.textPrimary)
                HStack(spacing: 12) {
                    if let rating = meta.rating {
                        Label(rating, systemImage: "star.fill")
                            .foregroundColor(Theme.amber)
                    }
                    if let year = meta.year {
                        Text(year).foregroundColor(Theme.textSecondary)
                    }
                    Text(fromCinemeta ? "كتالوج Cinemeta" : "من إضافة: \(meta.addonName)")
                        .foregroundColor(Theme.textSecondary)
                }
                .font(.subheadline)
                if let description = meta.description, !description.isEmpty {
                    Text(description)
                        .font(.body)
                        .foregroundColor(Theme.textSecondary)
                }
                if meta.type == "series" {
                    videosSection
                }
                streamsSection
            }
            .padding(16)
        }
        .background(Theme.background)
        .navigationTitle(meta.type == "series" ? "مسلسل" : "فيلم")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if meta.type == "series" {
                await loadVideos()
            } else {
                await loadStreams()
            }
        }
    }

    @ViewBuilder
    private var videosSection: some View {
        SectionHeader(title: "الحلقات")
        switch videosState {
        case .idle, .loading:
            LoadingView(title: "جارٍ تحميل الحلقات…")
        case .failed(let message):
            StateView(
                icon: "exclamationmark.triangle.fill",
                title: "تعذّر تحميل الحلقات",
                message: message,
                retryTitle: "إعادة المحاولة",
                retry: { Task { await loadVideos() } }
            )
        case .loaded:
            if videos.isEmpty {
                Text("لم ترجع بيانات المسلسل حلقات؛ جرّب طلب المصادر مباشرة من الأسفل.")
                    .font(.subheadline)
                    .foregroundColor(Theme.textSecondary)
                Button("طلب المصادر مباشرة") {
                    Task { await loadStreams() }
                }
                .buttonStyle(.bordered)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(videos.prefix(200)) { video in
                        Button {
                            selectedVideo = video
                            Task { await loadStreams() }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "play.circle")
                                    .foregroundColor(Theme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(video.displayTitle)
                                        .foregroundColor(Theme.textPrimary)
                                    if video.title != video.displayTitle {
                                        Text(video.title)
                                            .font(.caption)
                                            .foregroundColor(Theme.textSecondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                                if selectedVideo?.id == video.id {
                                    Image(systemName: "checkmark")
                                        .foregroundColor(Theme.accent)
                                }
                            }
                            .padding(10)
                            .background(Theme.surface)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.corner))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func loadVideos() async {
        guard videosState != .loading else { return }
        videosState = .loading
        let base: String
        if fromCinemeta {
            base = AddonClient.cinemetaBase
        } else if let addon = store.addons.first(where: { $0.id == meta.addonID }) {
            base = addon.baseURL
        } else {
            base = AddonClient.cinemetaBase
        }
        do {
            videos = try await AddonClient.fetchMetaVideos(
                base: base,
                type: meta.type,
                metaID: meta.id
            )
            videosState = .loaded
        } catch {
            videosState = .failed(
                (error as? LocalizedError)?.errorDescription ?? "تعذّر تحميل الحلقات."
            )
        }
    }

    @ViewBuilder
    private var streamsSection: some View {
        SectionHeader(title: selectedVideo.map { "مصادر \($0.displayTitle)" } ?? "المصادر")
        if meta.type == "series" && selectedVideo == nil && !videos.isEmpty {
            Text("اختر حلقة أولاً لتظهر مصادرها من إضافاتك.")
                .font(.subheadline)
                .foregroundColor(Theme.textSecondary)
        } else if store.addons.isEmpty {
            StateView(
                icon: "puzzlepiece.extension",
                title: "لا إضافات مصادر",
                message: "هذا كتالوج بيانات فقط. أضف إضافة محتوى من «المزيد ← إضافات المحتوى» لتظهر المصادر هنا.",
                retryTitle: nil,
                retry: nil
            )
        } else {
            switch state {
            case .idle, .loading:
                LoadingView(title: "جارٍ جلب المصادر من إضافاتك…")
            case .failed(let message):
                StateView(
                    icon: "exclamationmark.triangle.fill",
                    title: "تعذّر جلب المصادر",
                    message: message,
                    retryTitle: "إعادة المحاولة",
                    retry: { Task { await loadStreams() } }
                )
            case .loaded:
                if streams.isEmpty {
                    StateView(
                        icon: "play.slash",
                        title: "لا مصادر",
                        message: "لم ترجع إضافاتك مصادر لهذا العمل.",
                        retryTitle: nil,
                        retry: nil
                    )
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(streams) { stream in
                            Button {
                                play(stream)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "play.circle.fill")
                                        .font(.title2)
                                        .foregroundColor(Theme.accent)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(stream.title)
                                            .font(.body)
                                            .foregroundColor(Theme.textPrimary)
                                            .lineLimit(3)
                                            .multilineTextAlignment(.leading)
                                        Text("من إضافة: \(stream.addonName)")
                                            .font(.caption)
                                            .foregroundColor(Theme.textSecondary)
                                    }
                                    Spacer()
                                }
                                .padding(12)
                                .background(Theme.surface)
                                .clipShape(RoundedRectangle(cornerRadius: Theme.corner))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func play(_ stream: AddonStream) {
        let ref = PlayableRef(
            kind: .addonStream,
            playlistID: nil,
            remoteID: selectedVideo?.id ?? meta.id,
            containerExtension: "",
            directURL: stream.url,
            title: meta.name,
            subtitle: selectedVideo.map { "\($0.displayTitle) · من إضافة: \(stream.addonName)" }
                ?? "من إضافة: \(stream.addonName)",
            imageURL: meta.posterURL
        )
        store.play(ref: ref)
    }

    private func loadStreams() async {
        guard !store.addons.isEmpty, state != .loading else { return }
        state = .loading
        var collected: [AddonStream] = []
        var lastError: Error?
        // إضافة العنصر أولاً ثم بقية الإضافات.
        let ordered = store.addons.sorted { a, b in
            (a.id == meta.addonID) && (b.id != meta.addonID)
        }
        for addon in ordered where addon.supportsStreams {
            do {
                let found = try await AddonClient.fetchStreams(
                    addon: addon,
                    type: meta.type,
                    metaID: selectedVideo?.id ?? meta.id
                )
                collected.append(contentsOf: found)
            } catch {
                lastError = error
            }
        }
        streams = collected
        if collected.isEmpty, let lastError {
            state = .failed(
                (lastError as? LocalizedError)?.errorDescription ?? "تعذّر جلب المصادر."
            )
        } else {
            state = .loaded
        }
    }
}
