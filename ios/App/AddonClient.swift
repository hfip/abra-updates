import Foundation

/// عميل إضافات محتوى Stremio التي يضيفها المستخدم بنفسه.
/// لا إضافات مدمجة: حتى كتالوج Cinemeta العام (بيانات وصفية
/// فقط بلا مصادر) يُعامل ككتالوج تصفح، والمصادر تأتي حصراً
/// من إضافات المستخدم.
struct AddonClient {
    /// كتالوج عام للبيانات الوصفية فقط (أسماء وملصقات)،
    /// بلا أي روابط تشغيل. المصادر من إضافات المستخدم.
    static let cinemetaBase = "https://v3-cinemeta.strem.io"

    /// تطبيع رابط الإضافة: قبول رابط manifest كامل أو قاعدة.
    static func normalizeBase(_ raw: String) -> String? {
        var base = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty { return nil }
        if base.hasPrefix("stremio://") {
            base = "https://" + String(base.dropFirst("stremio://".count))
        }
        if !base.contains("://") {
            base = "https://" + base
        }
        if base.hasSuffix("/manifest.json") {
            base.removeLast("/manifest.json".count)
        }
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: base), url.host != nil else { return nil }
        return base
    }

    private static func fetchJSON(url: URL) async throws -> Any {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("AbraOwnTV/1.0.0", forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            ProblemLog.shared.logURLFailure("إضافات", url: url, error: error)
            throw PlaylistError.network("تعذّر الوصول للإضافة.")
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

    static func fetchManifest(base: String) async throws -> Addon {
        guard let url = URL(string: base + "/manifest.json") else {
            throw PlaylistError.invalidURL
        }
        let root = try await fetchJSON(url: url)
        guard let dict = Flex.dict(root),
              let name = Flex.string(dict["name"]) else {
            throw PlaylistError.badResponse
        }
        let catalogs = Flex.array(dict["catalogs"]).compactMap { item -> AddonCatalog? in
            guard let type = Flex.string(item["type"]),
                  let catalogID = Flex.string(item["id"]) else { return nil }
            return AddonCatalog(
                type: type,
                catalogID: catalogID,
                name: Flex.string(item["name"]) ?? catalogID
            )
        }
        let resources: [String] = (dict["resources"] as? [Any])?.compactMap { entry in
            if let text = entry as? String { return text }
            if let object = entry as? [String: Any] { return Flex.string(object["name"]) }
            return nil
        } ?? []
        let types: [String] = (dict["types"] as? [Any])?.compactMap { $0 as? String } ?? []
        return Addon(
            id: UUID(),
            baseURL: base,
            name: name,
            description: Flex.string(dict["description"]) ?? "",
            types: types,
            catalogs: catalogs,
            resources: resources,
            addedAt: Date()
        )
    }

    static func fetchCatalog(
        base: String,
        addonID: UUID,
        addonName: String,
        catalog: AddonCatalog,
        search: String? = nil
    ) async throws -> [AddonMeta] {
        var path = "\(base)/catalog/\(catalog.type)/\(catalog.catalogID)"
        if let search, !search.isEmpty,
           let encoded = search.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) {
            path += "/search=\(encoded)"
        }
        path += ".json"
        guard let url = URL(string: path) else { throw PlaylistError.invalidURL }
        let root = try await fetchJSON(url: url)
        guard let dict = Flex.dict(root) else { return [] }
        return Flex.array(dict["metas"]).compactMap { item in
            guard let id = Flex.string(item["id"]),
                  let name = Flex.string(item["name"]) else { return nil }
            return AddonMeta(
                id: id,
                addonID: addonID,
                addonName: addonName,
                type: Flex.string(item["type"]) ?? catalog.type,
                name: name,
                normalizedName: ArabicSearch.normalize(name),
                posterURL: Flex.string(item["poster"]),
                description: Flex.string(item["description"]),
                year: Flex.string(item["releaseInfo"]) ?? Flex.string(item["year"]),
                rating: Flex.string(item["imdbRating"])
            )
        }
    }

    /// حلقات مسلسل من نقطة meta عند الإضافة/الكتالوج.
    static func fetchMetaVideos(
        base: String,
        type: String,
        metaID: String
    ) async throws -> [AddonVideo] {
        let encodedID = metaID.addingPercentEncoding(
            withAllowedCharacters: .urlPathAllowed
        ) ?? metaID
        guard let url = URL(string: "\(base)/meta/\(type)/\(encodedID).json") else {
            throw PlaylistError.invalidURL
        }
        let root = try await fetchJSON(url: url)
        guard let dict = Flex.dict(root),
              let meta = Flex.dict(dict["meta"]) else { return [] }
        return Flex.array(meta["videos"]).compactMap { item in
            guard let id = Flex.string(item["id"]) else { return nil }
            return AddonVideo(
                id: id,
                title: Flex.string(item["title"]) ?? Flex.string(item["name"]) ?? id,
                season: Flex.int(item["season"]),
                episode: Flex.int(item["episode"])
            )
        }.sorted {
            ($0.season ?? 0, $0.episode ?? 0) < ($1.season ?? 0, $1.episode ?? 0)
        }
    }

    static func fetchStreams(
        addon: Addon,
        type: String,
        metaID: String
    ) async throws -> [AddonStream] {
        let encodedID = metaID.addingPercentEncoding(
            withAllowedCharacters: .urlPathAllowed
        ) ?? metaID
        let path = "\(addon.baseURL)/stream/\(type)/\(encodedID).json"
        guard let url = URL(string: path) else { throw PlaylistError.invalidURL }
        let root = try await fetchJSON(url: url)
        guard let dict = Flex.dict(root) else { return [] }
        return Flex.array(dict["streams"]).compactMap { item in
            guard let streamURL = Flex.string(item["url"]) else { return nil }
            let title = Flex.string(item["title"])
                ?? Flex.string(item["name"])
                ?? "مصدر"
            return AddonStream(
                id: "\(addon.id.uuidString)|\(streamURL)",
                addonID: addon.id,
                addonName: addon.name,
                title: title,
                url: streamURL
            )
        }
    }
}
