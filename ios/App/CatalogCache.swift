import CryptoKit
import Foundation

/// نسخة قرصية من كتالوج قائمة واحدة. المفتاح معرف القائمة
/// وبصمة مصدرها واسم المستخدم؛ كلمة المرور لا تدخل التخزين
/// أبداً. الغرض أن تظهر المحتويات فوراً عند الفتح أو تبديل
/// القائمة، ثم تُحدَّث من الشبكة في الخلفية.
struct CachedCatalog: Codable, Sendable {
    var playlistID: UUID
    var sourceHash: String
    var savedAt: Date
    var liveCategories: [Category]
    var channels: [Channel]
    var vodCategories: [Category]
    var movies: [MovieItem]
    var seriesCategories: [Category]
    var series: [SeriesItem]
}

enum CatalogCache {
    static func sourceHash(for playlist: Playlist) -> String {
        let material = "\(playlist.kind.rawValue)|\(playlist.source)|\(playlist.username)"
        let digest = SHA256.hash(data: Data(material.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func directory() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("AbraOwnTVCatalog", isDirectory: true)
    }

    private static func fileURL(for playlist: Playlist) -> URL {
        directory().appendingPathComponent(
            "catalog-\(playlist.id.uuidString)-\(sourceHash(for: playlist)).json"
        )
    }

    /// فك التخزين بعيداً عن الخيط الرئيسي؛ الكتالوجات كبيرة.
    static func load(for playlist: Playlist) async -> CachedCatalog? {
        let url = fileURL(for: playlist)
        let expectedHash = sourceHash(for: playlist)
        return await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url),
                  let decoded = try? JSONDecoder().decode(CachedCatalog.self, from: data),
                  decoded.playlistID == playlist.id,
                  decoded.sourceHash == expectedHash else {
                return nil
            }
            return decoded
        }.value
    }

    static func save(_ catalog: CachedCatalog, for playlist: Playlist) {
        let url = fileURL(for: playlist)
        Task.detached(priority: .background) {
            guard let data = try? JSONEncoder().encode(catalog) else { return }
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try? data.write(to: url, options: .atomic)
        }
    }

    static func remove(for playlistID: UUID) {
        let dir = directory()
        Task.detached(priority: .background) {
            let prefix = "catalog-\(playlistID.uuidString)-"
            let files = (try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: nil
            )) ?? []
            for file in files where file.lastPathComponent.hasPrefix(prefix) {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }
}
