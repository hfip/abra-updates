import Foundation
import SwiftUI

/// مخزن التطبيق المركزي: القوائم، كتالوج القائمة النشطة،
/// المفضلة، تابع المشاهدة، قنواتي الخمس، الإضافات، الترتيب،
/// تأخير الصوت وحفظ الموازنة. كل القوائم المعروضة محسوبة
/// مسبقاً هنا؛ لا فرز ولا فلترة للكتالوج داخل جسم أي واجهة.
@MainActor
final class AppStore: ObservableObject {
    // القوائم
    @Published private(set) var playlists: [Playlist] = []
    @Published private(set) var activePlaylistID: UUID?
    @Published private(set) var libraryState: LoadState = .idle
    /// تحديث خلفي مع بقاء المحتوى المخزن ظاهراً وقابلاً للاستخدام.
    @Published private(set) var isRefreshingLibrary = false
    @Published private(set) var liveSectionState: LoadState = .idle
    @Published private(set) var vodSectionState: LoadState = .idle
    @Published private(set) var seriesSectionState: LoadState = .idle

    // كتالوج القائمة النشطة (مرتب جاهز للعرض)
    @Published private(set) var liveCategories: [Category] = []
    @Published private(set) var channels: [Channel] = []
    @Published private(set) var vodCategories: [Category] = []
    @Published private(set) var movies: [MovieItem] = []
    @Published private(set) var seriesCategories: [Category] = []
    @Published private(set) var series: [SeriesItem] = []
    /// قنوات مجمعة حسب الفئة، محسوبة عند التحميل/الترتيب فقط.
    @Published private(set) var channelsByCategory: [String: [Channel]] = [:]
    @Published private(set) var moviesByCategory: [String: [MovieItem]] = [:]
    @Published private(set) var seriesByCategory: [String: [SeriesItem]] = [:]
    /// أحدث الأفلام/المسلسلات للرئيسية (مقصوصة).
    @Published private(set) var latestMovies: [MovieItem] = []
    @Published private(set) var latestSeries: [SeriesItem] = []

    // بيانات المستخدم
    @Published private(set) var favorites: [FavoriteEntry] = []
    @Published private(set) var history: [HistoryEntry] = []
    @Published private(set) var fiveSlots: [FiveSlot] = (0..<5).map { FiveSlot(index: $0, ref: nil) }
    @Published private(set) var addons: [Addon] = []

    // تنقل وتشغيل
    @Published var selectedTab: Int = 0
    @Published var pendingLiveCategoryID: String?
    @Published var nowPlaying: PlayableItem?
    /// محرك مفروض لمرة واحدة من قائمة الضغط المطوّل.
    var pendingEngineOverride: EngineKind?

    // ترتيب مخصص: مفتاح "playlistID|kind" -> [معرفات بالترتيب]
    private var categoryOrder: [String: [String]] = [:]
    private var channelOrder: [String: [String]] = [:]
    // تأخير صوت القناة لكل قناة (ثوانٍ)
    private var audioDelays: [String: Double] = [:]
    // موازنة محفوظة لكل زوج صورة+تعليق (ثوانٍ)
    private var savedBalances: [String: Double] = [:]

    private let defaults = UserDefaults.standard
    private var loadedPlaylistID: UUID?
    private var reloadGeneration = 0

    init() {
        loadPersisted()
        if activePlaylistID != nil {
            Task { await reloadLibrary() }
        }
    }

    var activePlaylist: Playlist? {
        playlists.first { $0.id == activePlaylistID }
    }

    var continueWatching: [HistoryEntry] {
        history
            .filter { !$0.watched && $0.position > 5 }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(20)
            .map { $0 }
    }

    // MARK: - الحفظ والاسترجاع

    private func loadPersisted() {
        if let data = defaults.data(forKey: "playlists"),
           let decoded = try? JSONDecoder().decode([Playlist].self, from: data) {
            playlists = decoded
        }
        if let text = defaults.string(forKey: "activePlaylistID") {
            activePlaylistID = UUID(uuidString: text)
        }
        if activePlaylistID == nil {
            activePlaylistID = playlists.first?.id
        }
        if let data = defaults.data(forKey: "favorites"),
           let decoded = try? JSONDecoder().decode([FavoriteEntry].self, from: data) {
            favorites = decoded
        }
        if let data = defaults.data(forKey: "history"),
           let decoded = try? JSONDecoder().decode([HistoryEntry].self, from: data) {
            history = decoded
        }
        if let data = defaults.data(forKey: "fiveSlots"),
           let decoded = try? JSONDecoder().decode([FiveSlot].self, from: data),
           decoded.count == 5 {
            fiveSlots = decoded.sorted { $0.index < $1.index }
        }
        if let data = defaults.data(forKey: "addons"),
           let decoded = try? JSONDecoder().decode([Addon].self, from: data) {
            addons = decoded
        }
        categoryOrder = defaults.dictionary(forKey: "categoryOrder") as? [String: [String]] ?? [:]
        channelOrder = defaults.dictionary(forKey: "channelOrder") as? [String: [String]] ?? [:]
        audioDelays = defaults.dictionary(forKey: "audioDelays") as? [String: Double] ?? [:]
        savedBalances = defaults.dictionary(forKey: "savedBalances") as? [String: Double] ?? [:]
    }

    private func persist<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        }
    }

    private func persistPlaylists() {
        persist(playlists, key: "playlists")
        defaults.set(activePlaylistID?.uuidString, forKey: "activePlaylistID")
    }

    // MARK: - إدارة القوائم

    func addPlaylist(_ playlist: Playlist, password: String?) {
        playlists.append(playlist)
        if playlist.kind == .xtream, let password {
            KeychainStore.setPassword(password, for: playlist.id)
        }
        let becameActive = activePlaylistID == nil
        if becameActive {
            activePlaylistID = playlist.id
        }
        persistPlaylists()
        if becameActive {
            Task { await reloadLibrary() }
        }
        ProblemLog.shared.log("قوائم", "أُضيفت قائمة \(playlist.kindTitle) على \(playlist.hostForDisplay)")
    }

    func updatePlaylist(_ playlist: Playlist, password: String?) {
        guard let index = playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        playlists[index] = playlist
        if playlist.kind == .xtream, let password, !password.isEmpty {
            KeychainStore.setPassword(password, for: playlist.id)
        }
        persistPlaylists()
        if playlist.id == activePlaylistID {
            Task { await reloadLibrary() }
        }
    }

    func deletePlaylist(_ playlist: Playlist) {
        playlists.removeAll { $0.id == playlist.id }
        CatalogCache.remove(for: playlist.id)
        KeychainStore.deletePassword(for: playlist.id)
        if playlist.kind == .m3uFile {
            try? FileManager.default.removeItem(at: Self.documentsURL(playlist.source))
        }
        if activePlaylistID == playlist.id {
            activePlaylistID = playlists.first?.id
            clearLibrary()
            if activePlaylistID != nil {
                Task { await reloadLibrary() }
            }
        }
        persistPlaylists()
    }

    func setActivePlaylist(_ playlist: Playlist) {
        guard activePlaylistID != playlist.id else {
            if loadedPlaylistID != playlist.id {
                Task { await reloadLibrary() }
            }
            return
        }
        activePlaylistID = playlist.id
        persistPlaylists()
        Task { await reloadLibrary() }
    }

    func password(for playlist: Playlist) -> String {
        KeychainStore.password(for: playlist.id) ?? ""
    }

    func xtreamClient(for playlist: Playlist) -> XtreamClient {
        XtreamClient(playlist: playlist, password: password(for: playlist))
    }

    static func documentsURL(_ fileName: String) -> URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent(fileName)
    }

    // MARK: - تحميل الكتالوج

    private var hasAnyContent: Bool {
        !channels.isEmpty || !movies.isEmpty || !series.isEmpty
            || !liveCategories.isEmpty || !vodCategories.isEmpty
            || !seriesCategories.isEmpty
    }

    private func clearLibrary() {
        liveCategories = []
        channels = []
        vodCategories = []
        movies = []
        seriesCategories = []
        series = []
        channelsByCategory = [:]
        moviesByCategory = [:]
        seriesByCategory = [:]
        latestMovies = []
        latestSeries = []
        loadedPlaylistID = nil
        liveSectionState = .idle
        vodSectionState = .idle
        seriesSectionState = .idle
        libraryState = .idle
    }

    /// تحميل تدريجي: المخزن القرصي يظهر فوراً، ثم تُنشر الفئات
    /// فور وصولها، ثم كل قسم عند اكتماله، والتحديث كله في
    /// الخلفية دون حجب المحتوى الظاهر. الطلبات الستة متوازية.
    func reloadLibrary() async {
        guard let playlist = activePlaylist else {
            clearLibrary()
            return
        }
        reloadGeneration += 1
        let generation = reloadGeneration
        func isCurrent() -> Bool {
            generation == reloadGeneration && activePlaylistID == playlist.id
        }
        if loadedPlaylistID != playlist.id {
            clearLibrary()
        }
        isRefreshingLibrary = true
        defer {
            if generation == reloadGeneration {
                isRefreshingLibrary = false
            }
        }

        if !hasAnyContent, let cached = await CatalogCache.load(for: playlist) {
            guard isCurrent() else { return }
            await applyCached(cached, playlist: playlist)
            guard isCurrent() else { return }
            libraryState = .loaded
            liveSectionState = .loaded
            vodSectionState = .loaded
            seriesSectionState = .loaded
            ProblemLog.shared.log(
                "كتالوج",
                "عُرض المخزن فوراً لقائمة \(playlist.hostForDisplay) والتحديث جارٍ بالخلفية"
            )
        }
        if libraryState != .loaded {
            libraryState = .loading
        }
        if liveCategories.isEmpty && channels.isEmpty { liveSectionState = .loading }
        if vodCategories.isEmpty && movies.isEmpty { vodSectionState = .loading }
        if seriesCategories.isEmpty && series.isEmpty { seriesSectionState = .loading }

        do {
            switch playlist.kind {
            case .xtream:
                let client = xtreamClient(for: playlist)
                async let liveCatsTask = client.liveCategories()
                async let liveStreamsTask = client.liveStreams()
                async let vodCatsTask = client.vodCategories()
                async let vodStreamsTask = client.vodStreams()
                async let seriesCatsTask = client.seriesCategories()
                async let seriesTask = client.seriesList()

                // الفئات أولاً في الواجهة، والبثات تُجلب بالتوازي أصلاً.
                if let cats = try? await liveCatsTask {
                    guard isCurrent() else { return }
                    liveCategories = orderedCategories(cats, playlist: playlist, kind: .live)
                }
                if let cats = try? await vodCatsTask {
                    guard isCurrent() else { return }
                    vodCategories = orderedCategories(cats, playlist: playlist, kind: .movie)
                }
                if let cats = try? await seriesCatsTask {
                    guard isCurrent() else { return }
                    seriesCategories = orderedCategories(cats, playlist: playlist, kind: .series)
                }

                // البث أساسي؛ فشل الأفلام/المسلسلات عند بعض اللوحات
                // لا يُسقط الكتالوج كله.
                let live = try await liveStreamsTask
                guard isCurrent() else { return }
                await applyChannels(live, playlist: playlist)
                guard isCurrent() else { return }
                liveSectionState = .loaded
                libraryState = .loaded

                if let items = try? await vodStreamsTask {
                    guard isCurrent() else { return }
                    await applyMovies(items, playlist: playlist)
                    guard isCurrent() else { return }
                }
                vodSectionState = .loaded

                if let items = try? await seriesTask {
                    guard isCurrent() else { return }
                    await applySeries(items, playlist: playlist)
                    guard isCurrent() else { return }
                }
                seriesSectionState = .loaded
            case .m3uURL, .m3uFile:
                let text: String
                if playlist.kind == .m3uURL {
                    guard let url = URL(string: playlist.source) else {
                        throw PlaylistError.invalidURL
                    }
                    text = try await M3UParser.fetchText(url: url)
                } else {
                    let url = Self.documentsURL(playlist.source)
                    let content = await Task.detached(priority: .userInitiated) {
                        try? String(contentsOf: url, encoding: .utf8)
                    }.value
                    guard let content else {
                        throw PlaylistError.fileUnreadable
                    }
                    text = content
                }
                let playlistID = playlist.id
                let parsed = await Task.detached(priority: .userInitiated) {
                    M3UParser.parse(text: text, playlistID: playlistID)
                }.value
                guard isCurrent() else { return }
                if parsed.channels.isEmpty { throw PlaylistError.emptyPlaylist }
                liveCategories = orderedCategories(
                    parsed.categories, playlist: playlist, kind: .live
                )
                await applyChannels(parsed.channels, playlist: playlist)
                guard isCurrent() else { return }
                vodCategories = []
                seriesCategories = []
                await applyMovies([], playlist: playlist)
                await applySeries([], playlist: playlist)
                guard isCurrent() else { return }
                liveSectionState = .loaded
                vodSectionState = .loaded
                seriesSectionState = .loaded
            }
            guard isCurrent() else { return }
            loadedPlaylistID = playlist.id
            libraryState = .loaded
            saveCache(for: playlist)
            ProblemLog.shared.log(
                "كتالوج",
                "حُمّلت قائمة \(playlist.hostForDisplay): \(channels.count) قناة، \(movies.count) فيلم، \(series.count) مسلسل"
            )
        } catch {
            guard isCurrent() else { return }
            let message = (error as? LocalizedError)?.errorDescription
                ?? "تعذّر تحميل القائمة."
            if hasAnyContent {
                // فشل التحديث لا يمحو المحتوى الظاهر من المخزن.
                libraryState = .loaded
                liveSectionState = .loaded
                vodSectionState = .loaded
                seriesSectionState = .loaded
                ProblemLog.shared.log("كتالوج", "فشل التحديث وبقي المخزن ظاهراً: \(message)")
            } else {
                libraryState = .failed(message)
                liveSectionState = .failed(message)
                ProblemLog.shared.log("كتالوج", message)
            }
        }
    }

    private func applyCached(_ cached: CachedCatalog, playlist: Playlist) async {
        liveCategories = orderedCategories(cached.liveCategories, playlist: playlist, kind: .live)
        vodCategories = orderedCategories(cached.vodCategories, playlist: playlist, kind: .movie)
        seriesCategories = orderedCategories(cached.seriesCategories, playlist: playlist, kind: .series)
        await applyChannels(cached.channels, playlist: playlist)
        await applyMovies(cached.movies, playlist: playlist)
        await applySeries(cached.series, playlist: playlist)
        loadedPlaylistID = playlist.id
    }

    private func saveCache(for playlist: Playlist) {
        CatalogCache.save(
            CachedCatalog(
                playlistID: playlist.id,
                sourceHash: CatalogCache.sourceHash(for: playlist),
                savedAt: Date(),
                liveCategories: liveCategories,
                channels: channels,
                vodCategories: vodCategories,
                movies: movies,
                seriesCategories: seriesCategories,
                series: series
            ),
            for: playlist
        )
    }

    // التجميع والفرز الثقيل بعيداً عن الخيط الرئيسي، والنشر
    // دفعة واحدة لكل قسم عند جاهزيته.

    private func applyChannels(_ raw: [Channel], playlist: Playlist) async {
        let order = channelOrder
        let playlistID = playlist.id
        let grouped = await Task.detached(priority: .userInitiated) {
            Self.groupChannels(raw, playlistID: playlistID, order: order)
        }.value
        guard activePlaylistID == playlist.id else { return }
        channels = raw
        channelsByCategory = grouped
    }

    private func applyMovies(_ raw: [MovieItem], playlist: Playlist) async {
        let prepared = await Task.detached(priority: .userInitiated) {
            (
                grouped: Dictionary(grouping: raw, by: { $0.categoryID }),
                latest: Array(raw.sorted { $0.addedAt > $1.addedAt }.prefix(30))
            )
        }.value
        guard activePlaylistID == playlist.id else { return }
        movies = raw
        moviesByCategory = prepared.grouped
        latestMovies = prepared.latest
    }

    private func applySeries(_ raw: [SeriesItem], playlist: Playlist) async {
        let prepared = await Task.detached(priority: .userInitiated) {
            (
                grouped: Dictionary(grouping: raw, by: { $0.categoryID }),
                latest: Array(raw.sorted { $0.addedAt > $1.addedAt }.prefix(30))
            )
        }.value
        guard activePlaylistID == playlist.id else { return }
        series = raw
        seriesByCategory = prepared.grouped
        latestSeries = prepared.latest
    }

    nonisolated private static func groupChannels(
        _ raw: [Channel],
        playlistID: UUID,
        order: [String: [String]]
    ) -> [String: [Channel]] {
        var grouped = Dictionary(grouping: raw, by: { $0.categoryID })
        for (categoryID, list) in grouped {
            let key = "\(playlistID.uuidString)|\(categoryID)"
            guard let ids = order[key], !ids.isEmpty else { continue }
            let indexByID = Dictionary(
                ids.enumerated().map { ($1, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            grouped[categoryID] = list.sorted {
                (indexByID[$0.id] ?? Int.max) < (indexByID[$1.id] ?? Int.max)
            }
        }
        return grouped
    }

    // MARK: - الترتيب المخصص

    private func orderedCategories(
        _ categories: [Category],
        playlist: Playlist,
        kind: CatalogKind
    ) -> [Category] {
        let key = "\(playlist.id.uuidString)|\(kind.rawValue)"
        guard let order = categoryOrder[key], !order.isEmpty else { return categories }
        let indexByID = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return categories.sorted {
            (indexByID[$0.id] ?? Int.max) < (indexByID[$1.id] ?? Int.max)
        }
    }

    func moveCategories(kind: CatalogKind, from offsets: IndexSet, to destination: Int) {
        guard let playlist = activePlaylist else { return }
        var list: [Category]
        switch kind {
        case .live: list = liveCategories
        case .movie: list = vodCategories
        case .series: list = seriesCategories
        }
        list.move(fromOffsets: offsets, toOffset: destination)
        switch kind {
        case .live: liveCategories = list
        case .movie: vodCategories = list
        case .series: seriesCategories = list
        }
        categoryOrder["\(playlist.id.uuidString)|\(kind.rawValue)"] = list.map { $0.id }
        defaults.set(categoryOrder, forKey: "categoryOrder")
    }

    func moveChannels(categoryID: String, from offsets: IndexSet, to destination: Int) {
        guard let playlist = activePlaylist,
              var list = channelsByCategory[categoryID] else { return }
        list.move(fromOffsets: offsets, toOffset: destination)
        channelsByCategory[categoryID] = list
        channelOrder["\(playlist.id.uuidString)|\(categoryID)"] = list.map { $0.id }
        defaults.set(channelOrder, forKey: "channelOrder")
    }

    // MARK: - بناء مراجع التشغيل وحل الروابط

    func ref(for channel: Channel) -> PlayableRef {
        PlayableRef(
            kind: .live,
            playlistID: channel.playlistID,
            remoteID: channel.id,
            containerExtension: "m3u8",
            directURL: channel.directURL,
            title: channel.name,
            subtitle: "بث مباشر",
            imageURL: channel.logoURL
        )
    }

    func ref(for movie: MovieItem) -> PlayableRef {
        PlayableRef(
            kind: .movie,
            playlistID: movie.playlistID,
            remoteID: movie.streamID,
            containerExtension: movie.containerExtension,
            directURL: nil,
            title: movie.name,
            subtitle: "فيلم",
            imageURL: movie.posterURL
        )
    }

    func ref(for episode: EpisodeItem) -> PlayableRef {
        PlayableRef(
            kind: .episode,
            playlistID: episode.playlistID,
            remoteID: episode.streamID,
            containerExtension: episode.containerExtension,
            directURL: nil,
            title: episode.seriesName,
            subtitle: episode.displayTitle,
            imageURL: episode.posterURL
        )
    }

    /// حل رابط التشغيل الآن فقط؛ لا يُحفظ الرابط المحلول.
    func resolveURL(for ref: PlayableRef) -> URL? {
        if let direct = ref.directURL, !direct.isEmpty {
            if let url = URL(string: direct) { return url }
            let encoded = direct.replacingOccurrences(of: " ", with: "%20")
            return URL(string: encoded)
        }
        guard let playlistID = ref.playlistID,
              let playlist = playlists.first(where: { $0.id == playlistID }),
              playlist.kind == .xtream else {
            return nil
        }
        let client = xtreamClient(for: playlist)
        switch ref.kind {
        case .live:
            return client.liveURL(streamID: ref.remoteID)
        case .movie:
            return client.movieURL(streamID: ref.remoteID, extension: ref.containerExtension)
        case .episode:
            return client.episodeURL(streamID: ref.remoteID, extension: ref.containerExtension)
        case .addonStream, .direct:
            return nil
        }
    }

    func play(ref: PlayableRef) {
        guard let url = resolveURL(for: ref) else {
            ProblemLog.shared.log("تشغيل", "تعذّر بناء رابط التشغيل لـ \(ref.title)")
            return
        }
        let resume = history.first { $0.ref.stableKey == ref.stableKey && !$0.watched }?.position ?? 0
        nowPlaying = PlayableItem(ref: ref, streamURL: url, resumePosition: resume)
    }

    func play(channel: Channel) { play(ref: ref(for: channel)) }
    func play(movie: MovieItem) { play(ref: ref(for: movie)) }
    func play(episode: EpisodeItem) { play(ref: ref(for: episode)) }

    // MARK: - المفضلة والسجل

    func isFavorite(key: String) -> Bool {
        favorites.contains { $0.ref.stableKey == key }
    }

    func toggleFavorite(ref: PlayableRef) {
        if let index = favorites.firstIndex(where: { $0.ref.stableKey == ref.stableKey }) {
            favorites.remove(at: index)
        } else {
            favorites.insert(FavoriteEntry(ref: ref, addedAt: Date()), at: 0)
        }
        persist(favorites, key: "favorites")
    }

    func recordProgress(ref: PlayableRef, position: Double, duration: Double) {
        guard !ref.isLive, position > 0 else { return }
        let watched = duration > 0 && position / duration > 0.92
        if let index = history.firstIndex(where: { $0.ref.stableKey == ref.stableKey }) {
            history[index].position = position
            history[index].duration = duration
            history[index].watched = watched
            history[index].updatedAt = Date()
        } else {
            history.insert(
                HistoryEntry(ref: ref, position: position, duration: duration,
                             watched: watched, updatedAt: Date()),
                at: 0
            )
        }
        if history.count > 300 {
            history = Array(history.sorted { $0.updatedAt > $1.updatedAt }.prefix(300))
        }
        persist(history, key: "history")
    }

    func markWatched(ref: PlayableRef, watched: Bool) {
        if let index = history.firstIndex(where: { $0.ref.stableKey == ref.stableKey }) {
            history[index].watched = watched
            history[index].updatedAt = Date()
        } else {
            history.insert(
                HistoryEntry(ref: ref, position: 0, duration: 0,
                             watched: watched, updatedAt: Date()),
                at: 0
            )
        }
        persist(history, key: "history")
    }

    func isWatched(key: String) -> Bool {
        history.first { $0.ref.stableKey == key }?.watched ?? false
    }

    func clearHistory() {
        history.removeAll()
        persist(history, key: "history")
    }

    // MARK: - قنواتي الخمس

    func setFiveSlot(index: Int, ref: PlayableRef?) {
        guard fiveSlots.indices.contains(index) else { return }
        fiveSlots[index].ref = ref
        persist(fiveSlots, key: "fiveSlots")
    }

    func firstEmptyFiveSlot() -> Int? {
        fiveSlots.first { $0.isEmpty }?.index
    }

    // MARK: - الإضافات

    func addAddon(_ addon: Addon) {
        if let index = addons.firstIndex(where: { $0.baseURL == addon.baseURL }) {
            var updated = addon
            updated.id = addons[index].id
            addons[index] = updated
        } else {
            addons.append(addon)
        }
        persist(addons, key: "addons")
    }

    func deleteAddon(_ addon: Addon) {
        addons.removeAll { $0.id == addon.id }
        persist(addons, key: "addons")
    }

    // MARK: - تأخير الصوت والموازنة

    func audioDelay(forChannelKey key: String) -> Double {
        audioDelays[key] ?? 0
    }

    func setAudioDelay(_ seconds: Double, forChannelKey key: String) {
        let clamped = min(max(seconds, -15), 15)
        if clamped == 0 {
            audioDelays.removeValue(forKey: key)
        } else {
            audioDelays[key] = clamped
        }
        defaults.set(audioDelays, forKey: "audioDelays")
    }

    func savedBalance(pairKey: String) -> Double? {
        savedBalances[pairKey]
    }

    func saveBalance(_ seconds: Double, pairKey: String) {
        savedBalances[pairKey] = seconds
        defaults.set(savedBalances, forKey: "savedBalances")
    }

    func cancelSavedBalance(pairKey: String) {
        savedBalances.removeValue(forKey: pairKey)
        defaults.set(savedBalances, forKey: "savedBalances")
    }

    // MARK: - قنوات قائمة أخرى (للتعليق من أي قائمة)

    func loadLiveChannels(for playlist: Playlist) async throws -> [Channel] {
        if playlist.id == activePlaylistID, libraryState == .loaded {
            return channels
        }
        switch playlist.kind {
        case .xtream:
            return try await xtreamClient(for: playlist).liveStreams()
        case .m3uURL:
            guard let url = URL(string: playlist.source) else {
                throw PlaylistError.invalidURL
            }
            let text = try await M3UParser.fetchText(url: url)
            let playlistID = playlist.id
            return await Task.detached(priority: .userInitiated) {
                M3UParser.parse(text: text, playlistID: playlistID).channels
            }.value
        case .m3uFile:
            let url = Self.documentsURL(playlist.source)
            let content = await Task.detached(priority: .userInitiated) {
                try? String(contentsOf: url, encoding: .utf8)
            }.value
            guard let text = content else {
                throw PlaylistError.fileUnreadable
            }
            let playlistID = playlist.id
            return await Task.detached(priority: .userInitiated) {
                M3UParser.parse(text: text, playlistID: playlistID).channels
            }.value
        }
    }

    /// هل الصورة والتعليق من نفس حساب Xtream؟ تحذير اتصال واحد.
    func sameXtreamAccount(_ a: PlayableRef, _ b: PlayableRef) -> Bool {
        guard let aID = a.playlistID, let bID = b.playlistID else { return false }
        if aID == bID {
            return playlists.first { $0.id == aID }?.kind == .xtream
        }
        guard let pa = playlists.first(where: { $0.id == aID }),
              let pb = playlists.first(where: { $0.id == bID }),
              pa.kind == .xtream, pb.kind == .xtream else { return false }
        return pa.source == pb.source && pa.username == pb.username
    }
}
