import CryptoKit
import ImageIO
import SwiftUI
import UIKit

/// محمّل صور بذاكرة وقرص وتصغير عند الفك. AsyncImage وحده
/// يعيد تنزيل الملصقات والشعارات كاملة الحجم في كل تمرير،
/// وهو سبب رئيسي لثقل القوائم الكبيرة. المهمة تُلغى تلقائياً
/// من SwiftUI عند خروج الخلية من الشاشة عبر ‎.task(id:)‎.
final class RemoteImageLoader: @unchecked Sendable {
    static let shared = RemoteImageLoader()

    private let memory = NSCache<NSString, UIImage>()
    private let session: URLSession

    private init() {
        memory.countLimit = 300
        memory.totalCostLimit = 64 * 1024 * 1024
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.requestCachePolicy = .returnCacheDataElseLoad
        session = URLSession(configuration: config)
    }

    func image(for url: URL, maxPixelSize: Int) async throws -> UIImage {
        let key = "\(url.absoluteString)|\(maxPixelSize)" as NSString
        if let cached = memory.object(forKey: key) {
            return cached
        }
        let diskURL = Self.diskURL(for: key as String)
        if let data = try? Data(contentsOf: diskURL),
           let image = UIImage(data: data) {
            memory.setObject(image, forKey: key, cost: Self.cost(of: image))
            return image
        }
        var request = URLRequest(url: url)
        request.setValue("AbraOwnTV/1.0.1", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw URLError(.badServerResponse)
        }
        guard let image = Self.downsample(data: data, maxPixelSize: maxPixelSize) else {
            throw URLError(.cannotDecodeContentData)
        }
        memory.setObject(image, forKey: key, cost: Self.cost(of: image))
        if let jpeg = image.jpegData(compressionQuality: 0.82) {
            try? FileManager.default.createDirectory(
                at: diskURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try? jpeg.write(to: diskURL, options: .atomic)
        }
        return image
    }

    private static func cost(of image: UIImage) -> Int {
        Int(image.size.width * image.size.height * image.scale * image.scale * 4)
    }

    private static func diskURL(for key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("AbraOwnTVImages", isDirectory: true)
            .appendingPathComponent(name + ".jpg")
    }

    private static func downsample(data: Data, maxPixelSize: Int) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary) else {
            return nil
        }
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(maxPixelSize, 64)
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(
            source, 0, thumbnailOptions as CFDictionary
        ) else {
            return nil
        }
        return UIImage(cgImage: cgImage, scale: 2, orientation: .up)
    }
}

/// صورة بعيدة مخزنة ومصغرة مع بديل هادئ عند غيابها أو فشلها.
struct RemoteImage: View {
    var urlString: String?
    var contentMode: ContentMode = .fill
    var maxPixelSize: Int = 480

    @State private var loadedImage: UIImage?

    var body: some View {
        Group {
            if let loadedImage {
                Image(uiImage: loadedImage)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                placeholder
            }
        }
        .task(id: taskID) {
            await load()
        }
    }

    private var taskID: String {
        "\(urlString ?? "")|\(maxPixelSize)"
    }

    private func load() async {
        guard let urlString, let url = URL(string: urlString) else {
            loadedImage = nil
            return
        }
        do {
            let image = try await RemoteImageLoader.shared.image(
                for: url,
                maxPixelSize: maxPixelSize
            )
            guard !Task.isCancelled else { return }
            loadedImage = image
        } catch {
            if !Task.isCancelled {
                loadedImage = nil
            }
        }
    }

    private var placeholder: some View {
        ZStack {
            Theme.surfaceLight
            Image(systemName: "tv")
                .foregroundColor(Theme.textSecondary)
        }
    }
}

struct SectionHeader: View {
    var title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.headline)
                .foregroundColor(Theme.textPrimary)
            if let subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundColor(Theme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// حالات التحميل/الفراغ/الخطأ منفصلة دائماً مع إعادة محاولة.
struct StateView: View {
    var icon: String
    var title: String
    var message: String
    var retryTitle: String?
    var retry: (() -> Void)?

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 40))
                .foregroundColor(Theme.accent)
            Text(title)
                .font(.headline)
                .foregroundColor(Theme.textPrimary)
            Text(message)
                .font(.subheadline)
                .foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
            if let retryTitle, let retry {
                Button(retryTitle) { retry() }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }
}

struct LoadingView: View {
    var title: String = "جارٍ التحميل…"
    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
                .tint(Theme.accent)
            Text(title)
                .font(.subheadline)
                .foregroundColor(Theme.textSecondary)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }
}

/// بطاقة ملصق عمودية للأفلام والمسلسلات.
struct PosterCard: View {
    var title: String
    var imageURL: String?
    var badge: String?
    var progress: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                RemoteImage(urlString: imageURL)
                    .frame(width: 120, height: 170)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.corner))
                if let badge {
                    Text(badge)
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.black.opacity(0.7))
                        .foregroundColor(Theme.amber)
                        .clipShape(Capsule())
                        .padding(6)
                }
            }
            .overlay(alignment: .bottom) {
                if let progress, progress > 0 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Color.white.opacity(0.25))
                            Rectangle()
                                .fill(Theme.amber)
                                .frame(width: geo.size.width * CGFloat(min(progress, 1)))
                        }
                    }
                    .frame(height: 4)
                    .clipShape(Capsule())
                    .padding(.horizontal, 4)
                    .padding(.bottom, 4)
                }
            }
            Text(title)
                .font(.caption)
                .foregroundColor(Theme.textPrimary)
                .lineLimit(2)
                .frame(width: 120, alignment: .leading)
        }
    }
}

/// صف قناة بشعار واسم ودليل الآن/التالي اختياري.
struct ChannelRow: View {
    var channel: Channel
    var isFavorite: Bool
    var epgNow: String?
    var epgNext: String?

    var body: some View {
        HStack(spacing: 12) {
            RemoteImage(urlString: channel.logoURL, contentMode: .fit, maxPixelSize: 192)
                .frame(width: 56, height: 42)
                .background(Theme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 3) {
                Text(channel.name)
                    .font(.body)
                    .foregroundColor(Theme.textPrimary)
                    .lineLimit(1)
                if let epgNow {
                    Text("الآن: \(epgNow)")
                        .font(.caption)
                        .foregroundColor(Theme.accent)
                        .lineLimit(1)
                }
                if let epgNext {
                    Text("التالي: \(epgNext)")
                        .font(.caption)
                        .foregroundColor(Theme.textSecondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            if isFavorite {
                Image(systemName: "star.fill")
                    .foregroundColor(Theme.amber)
            }
            Image(systemName: "play.circle.fill")
                .font(.title3)
                .foregroundColor(Theme.accent)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let total = Int(seconds)
    let hours = total / 3600
    let minutes = (total % 3600) / 60
    let secs = total % 60
    if hours > 0 {
        return String(format: "%d:%02d:%02d", hours, minutes, secs)
    }
    return String(format: "%d:%02d", minutes, secs)
}

func formatClock(_ date: Date?) -> String {
    guard let date else { return "" }
    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm"
    formatter.locale = Locale(identifier: "en_US_POSIX")
    return formatter.string(from: date)
}
