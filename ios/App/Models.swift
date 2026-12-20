import Foundation

// MARK: - القوائم

enum PlaylistKind: String, Codable, Sendable {
    case xtream
    case m3uURL
    case m3uFile
}

/// قائمة أضافها المستخدم بنفسه. كلمة مرور Xtream ليست هنا:
/// في Keychain فقط (انظر KeychainStore).
struct Playlist: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var name: String
    var kind: PlaylistKind
    /// هوست Xtream بعد التطبيع، أو رابط M3U، أو اسم ملف M3U محلي.
    var source: String
    var username: String
    var createdAt: Date

    var kindTitle: String {
        switch kind {
        case .xtream: return "Xtream"
        case .m3uURL: return "M3U برابط"
        case .m3uFile: return "M3U بملف"
        }
    }

    var hostForDisplay: String {
        if let url = URL(string: source), let host = url.host {
            if let port = url.port { return "\(host):\(port)" }
            return host
        }
        return source
    }
}

// MARK: - الكتالوج

enum CatalogKind: String, Codable, Sendable {
    case live
    case movie
    case series
}

struct Category: Identifiable, Equatable, Codable, Sendable {
    var id: String
    var name: String
    var kind: CatalogKind
}

struct Channel: Identifiable, Equatable, Codable, Sendable {
    var id: String
    var playlistID: UUID
    var name: String
    var normalizedName: String
    var logoURL: String?
    var categoryID: String
    /// معرف البث عند المزوّد (Xtream) أو فارغ لـ M3U.
    var streamID: String
    /// رابط مباشر لقنوات M3U فقط؛ قنوات Xtream تُبنى روابطها
    /// لحظة التشغيل من بيانات القائمة حتى لا تُحفظ كلمة المرور.
    var directURL: String?
    var epgID: String?
    var number: Int?

    var key: String { "\(playlistID.uuidString)|live|\(id)" }
}

struct MovieItem: Identifiable, Equatable, Codable, Sendable {
    var id: String
    var playlistID: UUID
    var name: String
    var normalizedName: String
    var posterURL: String?
    var categoryID: String
    var streamID: String
    var containerExtension: String
    var rating: String?
    var year: String?
    var plot: String?
    var addedAt: Int

    var key: String { "\(playlistID.uuidString)|movie|\(id)" }
}

struct SeriesItem: Identifiable, Equatable, Codable, Sendable {
    var id: String
    var playlistID: UUID
    var name: String
    var normalizedName: String
    var posterURL: String?
    var categoryID: String
    var seriesID: String
    var rating: String?
    var year: String?
    var plot: String?
    var addedAt: Int

    var key: String { "\(playlistID.uuidString)|series|\(id)" }
}

struct EpisodeItem: Identifiable, Equatable, Sendable {
    var id: String
    var playlistID: UUID
    var seriesKey: String
    var seriesName: String
    var title: String
    var season: Int
    var episodeNumber: Int
    var streamID: String
    var containerExtension: String
    var plot: String?
    var posterURL: String?

    var key: String { "\(playlistID.uuidString)|episode|\(id)" }
    var displayTitle: String {
        "الموسم \(season) · الحلقة \(episodeNumber)"
    }
}

struct EPGEntry: Identifiable, Equatable, Sendable {
    var id: String
    var title: String
    var description: String?
    var start: Date?
    var end: Date?
    var isNow: Bool
}

// MARK: - عنصر قابل للتشغيل

enum PlayableKind: String, Codable {
    case live
    case movie
    case episode
    case addonStream
    case direct
}

/// مرجع تشغيل لا يحمل كلمة مرور: لقنوات/أفلام Xtream نحفظ
/// المعرف فقط ونبني الرابط لحظة التشغيل، وللمصادر المباشرة
/// (M3U/إضافات/روابط يدوية) نحفظ الرابط كما أدخله المستخدم.
struct PlayableRef: Codable, Equatable {
    var kind: PlayableKind
    var playlistID: UUID?
    var remoteID: String
    var containerExtension: String
    var directURL: String?
    var title: String
    var subtitle: String
    var imageURL: String?

    var stableKey: String {
        if let playlistID {
            return "\(playlistID.uuidString)|\(kind.rawValue)|\(remoteID)"
        }
        return "direct|\(kind.rawValue)|\(remoteID)"
    }

    var isLive: Bool { kind == .live }
}

/// عنصر جاهز للعرض في المشغّل: مرجع + رابط محلول الآن فقط.
/// الرابط المحلول لا يُحفظ على القرص أبداً.
struct PlayableItem: Identifiable {
    var presentationID = UUID()
    var ref: PlayableRef
    var streamURL: URL
    var resumePosition: Double

    var id: UUID { presentationID }
    var title: String { ref.title }
    var isLive: Bool { ref.isLive }
}

struct HistoryEntry: Identifiable, Codable, Equatable {
    var ref: PlayableRef
    var position: Double
    var duration: Double
    var watched: Bool
    var updatedAt: Date

    var id: String { ref.stableKey }
    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(max(position / duration, 0), 1)
    }
}

struct FavoriteEntry: Identifiable, Codable, Equatable {
    var ref: PlayableRef
    var addedAt: Date
    var id: String { ref.stableKey }
}

/// خانة من «قنواتي الخمس».
struct FiveSlot: Identifiable, Codable, Equatable {
    var index: Int
    var ref: PlayableRef?
    var id: Int { index }
    var isEmpty: Bool { ref == nil }
}

// MARK: - إضافات المحتوى (Stremio)

struct AddonCatalog: Codable, Equatable, Identifiable {
    var type: String
    var catalogID: String
    var name: String
    var id: String { "\(type)|\(catalogID)" }
}

struct Addon: Identifiable, Codable, Equatable {
    var id: UUID
    /// قاعدة الإضافة بدون manifest.json
    var baseURL: String
    var name: String
    var description: String
    var types: [String]
    var catalogs: [AddonCatalog]
    var resources: [String]
    var addedAt: Date

    var supportsStreams: Bool { resources.contains("stream") }
}

struct AddonMeta: Identifiable, Equatable {
    var id: String
    var addonID: UUID
    var addonName: String
    var type: String
    var name: String
    var normalizedName: String
    var posterURL: String?
    var description: String?
    var year: String?
    var rating: String?
}

/// حلقة مسلسل من بيانات إضافة/كتالوج (لطلب مصادر الحلقة).
struct AddonVideo: Identifiable, Equatable {
    var id: String
    var title: String
    var season: Int?
    var episode: Int?
    var displayTitle: String {
        if let season, let episode {
            return "الموسم \(season) · الحلقة \(episode)"
        }
        return title
    }
}

struct AddonStream: Identifiable, Equatable {
    var id: String
    var addonID: UUID
    var addonName: String
    var title: String
    var url: String
}

// MARK: - حالة التحميل

enum LoadState: Equatable {
    case idle
    case loading
    case loaded
    case failed(String)
}

// MARK: - مساعدات فك JSON متسامحة
// حقول Xtream تصل أحياناً نصاً وأحياناً رقماً لنفس الحقل.

enum Flex {
    static func string(_ value: Any?) -> String? {
        if let text = value as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let number = value as? NSNumber {
            return number.stringValue
        }
        return nil
    }

    static func int(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let text = value as? String { return Int(text.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    static func double(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let text = value as? String { return Double(text.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    static func dict(_ value: Any?) -> [String: Any]? {
        value as? [String: Any]
    }

    static func array(_ value: Any?) -> [[String: Any]] {
        (value as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
    }
}
