import CoreFoundation
import Foundation

/// محلل M3U/M3U8: EXTINF مع tvg-logo وgroup-title وtvg-id.
/// يتحمل أسطراً ناقصة وترتيب خصائص مختلفاً.
enum M3UParser {
    nonisolated static func parse(text: String, playlistID: UUID) -> (categories: [Category], channels: [Channel]) {
        var channels: [Channel] = []
        var categoryNames: [String] = []
        var seenCategories = Set<String>()

        var pendingName: String?
        var pendingLogo: String?
        var pendingGroup: String?
        var pendingEPG: String?
        var counter = 0

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#EXTINF") {
                pendingLogo = attribute("tvg-logo", in: line)
                pendingGroup = attribute("group-title", in: line)
                pendingEPG = attribute("tvg-id", in: line)
                if let comma = line.lastIndex(of: ",") {
                    let name = String(line[line.index(after: comma)...])
                        .trimmingCharacters(in: .whitespaces)
                    pendingName = name.isEmpty ? nil : name
                } else {
                    pendingName = nil
                }
                continue
            }
            if line.hasPrefix("#") { continue }
            // سطر رابط
            counter += 1
            let group = (pendingGroup?.isEmpty == false) ? (pendingGroup ?? "عام") : "عام"
            if !seenCategories.contains(group) {
                seenCategories.insert(group)
                categoryNames.append(group)
            }
            let name = pendingName ?? "قناة \(counter)"
            channels.append(Channel(
                id: "m3u-\(counter)",
                playlistID: playlistID,
                name: name,
                normalizedName: ArabicSearch.normalize(name),
                logoURL: pendingLogo,
                categoryID: group,
                streamID: "",
                directURL: line,
                epgID: pendingEPG,
                number: counter
            ))
            pendingName = nil
            pendingLogo = nil
            pendingGroup = nil
            pendingEPG = nil
        }

        let categories = categoryNames.map {
            Category(id: $0, name: $0, kind: .live)
        }
        return (categories, channels)
    }

    private static func attribute(_ key: String, in line: String) -> String? {
        // key="value" أو key='value'
        for quote in ["\"", "'"] {
            let needle = "\(key)=\(quote)"
            if let start = line.range(of: needle) {
                let rest = line[start.upperBound...]
                if let end = rest.firstIndex(of: Character(quote)) {
                    let value = String(rest[..<end])
                        .trimmingCharacters(in: .whitespaces)
                    return value.isEmpty ? nil : value
                }
            }
        }
        return nil
    }

    nonisolated static func fetchText(url: URL) async throws -> String {
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        request.setValue("AbraOwnTV/1.0.1", forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            ProblemLog.shared.logURLFailure("M3U", url: url, error: error)
            throw PlaylistError.network("تحقق من رابط القائمة والإنترنت.")
        }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw PlaylistError.server(http.statusCode)
        }
        if let text = String(data: data, encoding: .utf8) {
            return text
        }
        // بعض القوائم بترميز ويندوز عربي قديم (Windows-1256).
        let windowsArabic = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.windowsArabic.rawValue)))
        if let text = String(data: data, encoding: windowsArabic) {
            return text
        }
        throw PlaylistError.badResponse
    }
}
