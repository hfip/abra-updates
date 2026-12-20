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
        if activePlaylistID == nil {
            activePlaylistID = playlist.id
        }
        persistPlaylists()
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
        guard activePlaylistID != playlist.id else { return }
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
        libraryState = .idle
    }

    func reloadLibrary() async {
        guard let playlist = activePlaylist else {
            clearLibrary()
            return
        }
        libraryState = .loading
        do {
            switch playlist.kind {
            case .xtream:
                let client = xtreamClient(for: playlist)
                async let liveCats = client.liveCategories()
                async let liveStreams = client.liveStreams()
                async let vodCats = client.vodCategories()
                async let vodStreams = client.vodStreams()
                async let seriesCats = client.seriesCategories()
                async let seriesItems = client.seriesList()
                // البث أساسي؛ فشل الأفلام/المسلسلات عند بعض اللوحات
                // لا يُسقط الكتالوج كله.
                let lc = try await liveCats
                let ch = try await liveStreams
                let vc = (try? await vodCats) ?? []
                let mv = (try? await vodStreams) ?? []
                let sc = (try? await seriesCats) ?? []
                let sr = (try? await seriesItems) ?? []
                guard activePlaylistID == playlist.id else { return }
                applyLibrary(
                    playlist: playlist,
                    liveCats: lc, channels: ch,
                    vodCats: vc, movies: mv,
                    seriesCats: sc, series: sr
                )
            case .m3uURL, .m3uFile:
                let text: String
                if playlist.kind == .m3uURL {
                    guard let url = URL(string: playlist.source) else {
                        throw PlaylistError.invalidURL
                    }
                    text = try await M3UParser.fetchText(url: url)
                } else {
                    let url = Self.documentsURL(playlist.source)
                    guard let content = try? String(contentsOf: url, encoding: .utf8) else {
                        throw PlaylistError.fileUnreadable
                    }
                    text = content
                }
                let parsed = M3UParser.parse(text: text, playlistID: playlist.id)
                guard activePlaylistID == playlist.id else { return }
                if parsed.channels.isEmpty { throw PlaylistError.emptyPlaylist }
                applyLibrary(
                    playlist: playlist,
                    liveCats: parsed.categories, channels: parsed.channels,
                    vodCats: [], movies: [],
                    seriesCats: [], series: []
                )
            }
            libraryState = .loaded
            ProblemLog.shared.log(
                "كتالوج",
                "حُمّلت قائمة \(playlist.hostForDisplay): \(channels.count) قناة، \(movies.count) فيلم، \(series.count) مسلسل"
            )
        } catch {
            guard activePlaylistID == playlist.id else { return }
            let message = (error as? LocalizedError)?.errorDescription
                ?? "تعذّر تحميل القائمة."
            libraryState = .failed(message)
            ProblemLog.shared.log("كتالوج", message)
        }
    }

    private func applyLibrary(
        playlist: Playlist,
        liveCats: [Category], channels rawChannels: [Channel],
        vodCats: [Category], movies rawMovies: [MovieItem],
        seriesCats: [Category], series rawSeries: [SeriesItem]
    ) {
        liveCategories = orderedCategories(liveCats, playlist: playlist, kind: .live)
        vodCategories = orderedCategories(vodCats, playlist: playlist, kind: .movie)
        seriesCategories = orderedCategories(seriesCats, playlist: playlist, kind: .series)
        channels = rawChannels
        movies = rawMovies
        series = rawSeries
        rebuildGroupings(playlist: playlist)
        latestMovies = Array(rawMovies.sorted { $0.addedAt > $1.addedAt }.prefix(30))
        latestSeries = Array(rawSeries.sorted { $0.addedAt > $1.addedAt }.prefix(30))
    }

    private func rebuildGroupings(playlist: Playlist) {
        var byChannel: [String: [Channel]] = [:]
        for channel in channels {
            byChannel[channel.categoryID, default: []].append(channel)
        }
        for (categoryID, list) in byChannel {
            byChannel[categoryID] = orderedChannels(list, playlist: playlist, categoryID: categoryID)
        }
        channelsByCategory = byChannel

        var byMovie: [String: [MovieItem]] = [:]
        for movie in movies {
            byMovie[movie.categoryID, default: []].append(movie)
        }
        moviesByCategory = byMovie

        var bySeries: [String: [SeriesItem]] = [:]
        for item in series {
            bySeries[item.categoryID, default: []].append(item)
        }
        seriesByCategory = bySeries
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

    private func orderedChannels(
        _ list: [Channel],
        playlist: Playlist,
        categoryID: String
    ) -> [Channel] {
        let key = "\(playlist.id.uuidString)|\(categoryID)"
        guard let order = channelOrder[key], !order.isEmpty else { return list }
        let indexByID = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return list.sorted {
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
            return M3UParser.parse(text: text, playlistID: playlist.id).channels
        case .m3uFile:
            let url = Self.documentsURL(playlist.source)
            guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                throw PlaylistError.fileUnreadable
            }
            return M3UParser.parse(text: text, playlistID: playlist.id).channels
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
