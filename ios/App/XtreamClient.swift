import Foundation

enum PlaylistError: LocalizedError {
    case invalidHost
    case invalidURL
    case network(String)
    case server(Int)
    case badResponse
    case authFailed
    case emptyPlaylist
    case fileUnreadable

    var errorDescription: String? {
        switch self {
        case .invalidHost:
            return "الهوست غير صحيح. اكتبه مثل http://example.com:8080"
        case .invalidURL:
            return "الرابط غير صحيح."
        case .network(let detail):
            return "تعذّر الاتصال بالمصدر. \(detail)"
        case .server(let code):
            return "ردّ المصدر بخطأ \(code). تأكد من الهوست وبيانات الدخول."
        case .badResponse:
            return "ردّ المصدر غير مفهوم. قد لا يكون هذا هوست Xtream صحيحاً."
        case .authFailed:
            return "بيانات الدخول مرفوضة أو الاشتراك منتهٍ."
        case .emptyPlaylist:
            return "القائمة فارغة أو لا تحتوي قنوات."
        case .fileUnreadable:
            return "تعذّرت قراءة الملف."
        }
    }
}

/// عميل Xtream Codes عبر player_api.php. فك متسامح: الحقول
/// تصل نصاً أو رقماً، وبعض اللوحات ترجع كائنات بدل مصفوفات.
struct XtreamClient: Sendable {
    let playlist: Playlist
    let password: String

    /// تطبيع الهوست: إضافة http:// عند غياب المخطط، حذف
    /// الشرطة الأخيرة وأي لاحقة player_api.php كتبها المستخدم.
    static func normalizeHost(_ raw: String) -> String? {
        var host = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if host.isEmpty { return nil }
        if !host.contains("://") {
            host = "http://" + host
        }
        while host.hasSuffix("/") { host.removeLast() }
        for suffix in ["/player_api.php", "/get.php"] where host.hasSuffix(suffix) {
            host.removeLast(suffix.count)
            while host.hasSuffix("/") { host.removeLast() }
        }
        guard let url = URL(string: host), url.host != nil else { return nil }
        return host
    }

    private func apiURL(action: String?, extra: [String: String] = [:]) -> URL? {
        var components = URLComponents(string: playlist.source + "/player_api.php")
        var items = [
            URLQueryItem(name: "username", value: playlist.username),
            URLQueryItem(name: "password", value: password)
        ]
        if let action {
            items.append(URLQueryItem(name: "action", value: action))
        }
        for (key, value) in extra.sorted(by: { $0.key < $1.key }) {
            items.append(URLQueryItem(name: key, value: value))
        }
        components?.queryItems = items
        return components?.url
    }

    private nonisolated func fetchJSON(action: String?, extra: [String: String] = [:]) async throws -> Any {
        guard let url = apiURL(action: action, extra: extra) else {
            throw PlaylistError.invalidHost
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        request.setValue("AbraOwnTV/1.0.1", forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            ProblemLog.shared.logURLFailure("Xtream", url: url, error: error)
            throw PlaylistError.network("تحقق من الإنترنت والهوست والمنفذ.")
        }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw PlaylistError.server(http.statusCode)
        }
        do {
            return try JSONSerialization.jsonObject(with: data)
        } catch {
            throw PlaylistError.badResponse
        }
    }

    /// اختبار الاتصال وبيانات الاشتراك.
    nonisolated func testConnection() async throws -> String {
        let root = try await fetchJSON(action: nil)
        guard let dict = Flex.dict(root),
              let userInfo = Flex.dict(dict["user_info"]) else {
            throw PlaylistError.badResponse
        }
        let auth = Flex.int(userInfo["auth"]) ?? 0
        guard auth == 1 else { throw PlaylistError.authFailed }
        var parts: [String] = []
        if let status = Flex.string(userInfo["status"]) {
            parts.append("الحالة: \(status)")
        }
        if let exp = Flex.int(userInfo["exp_date"]), exp > 0 {
            let date = Date(timeIntervalSince1970: TimeInterval(exp))
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.locale = Locale(identifier: "ar")
            parts.append("ينتهي: \(formatter.string(from: date))")
        }
        if let max = Flex.string(userInfo["max_connections"]) {
            parts.append("الاتصالات المسموحة: \(max)")
        }
        return parts.isEmpty ? "الاتصال ناجح." : parts.joined(separator: " · ")
    }

    private nonisolated func categories(action: String, kind: CatalogKind) async throws -> [Category] {
        let root = try await fetchJSON(action: action)
        return Flex.array(root).compactMap { item in
            guard let id = Flex.string(item["category_id"]),
                  let name = Flex.string(item["category_name"]) else { return nil }
            return Category(id: id, name: name, kind: kind)
        }
    }

    nonisolated func liveCategories() async throws -> [Category] {
        try await categories(action: "get_live_categories", kind: .live)
    }

    nonisolated func vodCategories() async throws -> [Category] {
        try await categories(action: "get_vod_categories", kind: .movie)
    }

    nonisolated func seriesCategories() async throws -> [Category] {
        try await categories(action: "get_series_categories", kind: .series)
    }

    nonisolated func liveStreams() async throws -> [Channel] {
        let root = try await fetchJSON(action: "get_live_streams")
        return Flex.array(root).compactMap { item in
            guard let streamID = Flex.string(item["stream_id"]),
                  let name = Flex.string(item["name"]) else { return nil }
            return Channel(
                id: streamID,
                playlistID: playlist.id,
                name: name,
                normalizedName: ArabicSearch.normalize(name),
                logoURL: Flex.string(item["stream_icon"]),
                categoryID: Flex.string(item["category_id"]) ?? "",
                streamID: streamID,
                directURL: nil,
                epgID: Flex.string(item["epg_channel_id"]),
                number: Flex.int(item["num"])
            )
        }
    }

    nonisolated func vodStreams() async throws -> [MovieItem] {
        let root = try await fetchJSON(action: "get_vod_streams")
        return Flex.array(root).compactMap { item in
            guard let streamID = Flex.string(item["stream_id"]),
                  let name = Flex.string(item["name"]) else { return nil }
            return MovieItem(
                id: streamID,
                playlistID: playlist.id,
                name: name,
                normalizedName: ArabicSearch.normalize(name),
                posterURL: Flex.string(item["stream_icon"]),
                categoryID: Flex.string(item["category_id"]) ?? "",
                streamID: streamID,
                containerExtension: Flex.string(item["container_extension"]) ?? "mp4",
                rating: Flex.string(item["rating"]),
                year: Flex.string(item["year"]),
                plot: Flex.string(item["plot"]),
                addedAt: Flex.int(item["added"]) ?? 0
            )
        }
    }

    nonisolated func seriesList() async throws -> [SeriesItem] {
        let root = try await fetchJSON(action: "get_series")
        return Flex.array(root).compactMap { item in
            guard let seriesID = Flex.string(item["series_id"]),
                  let name = Flex.string(item["name"]) else { return nil }
            return SeriesItem(
                id: seriesID,
                playlistID: playlist.id,
                name: name,
                normalizedName: ArabicSearch.normalize(name),
                posterURL: Flex.string(item["cover"]),
                categoryID: Flex.string(item["category_id"]) ?? "",
                seriesID: seriesID,
                rating: Flex.string(item["rating"]),
                year: Flex.string(item["releaseDate"]) ?? Flex.string(item["year"]),
                plot: Flex.string(item["plot"]),
                addedAt: Flex.int(item["last_modified"]) ?? 0
            )
        }
    }

    nonisolated func seriesEpisodes(series: SeriesItem) async throws -> [EpisodeItem] {
        let root = try await fetchJSON(
            action: "get_series_info",
            extra: ["series_id": series.seriesID]
        )
        guard let dict = Flex.dict(root) else { throw PlaylistError.badResponse }
        var episodes: [EpisodeItem] = []
        // episodes: كائن مفاتيحه أرقام المواسم، أو مصفوفة أحياناً.
        if let seasons = Flex.dict(dict["episodes"]) {
            for (seasonKey, value) in seasons {
                let season = Int(seasonKey) ?? 1
                for item in Flex.array(value) {
                    if let episode = makeEpisode(item, series: series, fallbackSeason: season) {
                        episodes.append(episode)
                    }
                }
            }
        } else {
            for item in Flex.array(dict["episodes"]) {
                if let episode = makeEpisode(item, series: series, fallbackSeason: 1) {
                    episodes.append(episode)
                }
            }
        }
        return episodes.sorted {
            ($0.season, $0.episodeNumber) < ($1.season, $1.episodeNumber)
        }
    }

    private func makeEpisode(
        _ item: [String: Any],
        series: SeriesItem,
        fallbackSeason: Int
    ) -> EpisodeItem? {
        guard let episodeID = Flex.string(item["id"]) else { return nil }
        let info = Flex.dict(item["info"]) ?? [:]
        return EpisodeItem(
            id: episodeID,
            playlistID: playlist.id,
            seriesKey: series.key,
            seriesName: series.name,
            title: Flex.string(item["title"]) ?? "",
            season: Flex.int(item["season"]) ?? fallbackSeason,
            episodeNumber: Flex.int(item["episode_num"]) ?? 0,
            streamID: episodeID,
            containerExtension: Flex.string(item["container_extension"]) ?? "mp4",
            plot: Flex.string(info["plot"]),
            posterURL: Flex.string(info["movie_image"]) ?? series.posterURL
        )
    }

    nonisolated func shortEPG(streamID: String, limit: Int = 4) async throws -> [EPGEntry] {
        let root = try await fetchJSON(
            action: "get_short_epg",
            extra: ["stream_id": streamID, "limit": String(limit)]
        )
        guard let dict = Flex.dict(root) else { return [] }
        let now = Date()
        return Flex.array(dict["epg_listings"]).compactMap { item in
            let title = Self.decodeBase64(Flex.string(item["title"]) ?? "")
            if title.isEmpty { return nil }
            let start = Flex.int(item["start_timestamp"]).map {
                Date(timeIntervalSince1970: TimeInterval($0))
            }
            let end = Flex.int(item["stop_timestamp"]).map {
                Date(timeIntervalSince1970: TimeInterval($0))
            }
            let isNow: Bool
            if let start, let end {
                isNow = start <= now && now < end
            } else {
                isNow = (Flex.int(item["now_playing"]) ?? 0) == 1
            }
            return EPGEntry(
                id: Flex.string(item["id"]) ?? title,
                title: title,
                description: Self.decodeBase64(Flex.string(item["description"]) ?? ""),
                start: start,
                end: end,
                isNow: isNow
            )
        }
    }

    /// عناوين EPG تصل Base64 غالباً، وأحياناً نصاً عادياً.
    static func decodeBase64(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "" }
        var padded = trimmed
        let remainder = padded.count % 4
        if remainder != 0 {
            padded += String(repeating: "=", count: 4 - remainder)
        }
        if let data = Data(base64Encoded: padded),
           let decoded = String(data: data, encoding: .utf8),
           !decoded.isEmpty,
           decoded.unicodeScalars.allSatisfy({ $0 == "\n" || $0 == "\t" || !CharacterSet.controlCharacters.contains($0) }) {
            return decoded
        }
        return trimmed
    }

    // MARK: روابط التشغيل (تُبنى لحظة التشغيل فقط)

    private func pathEncoded(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }

    func liveURL(streamID: String) -> URL? {
        URL(string: "\(playlist.source)/live/\(pathEncoded(playlist.username))/\(pathEncoded(password))/\(pathEncoded(streamID)).m3u8")
    }

    func movieURL(streamID: String, extension ext: String) -> URL? {
        URL(string: "\(playlist.source)/movie/\(pathEncoded(playlist.username))/\(pathEncoded(password))/\(pathEncoded(streamID)).\(ext)")
    }

    func episodeURL(streamID: String, extension ext: String) -> URL? {
        URL(string: "\(playlist.source)/series/\(pathEncoded(playlist.username))/\(pathEncoded(password))/\(pathEncoded(streamID)).\(ext)")
    }
}
