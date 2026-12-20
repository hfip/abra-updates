import SwiftUI

/// صورة بعيدة مع بديل هادئ عند غيابها أو فشلها.
struct RemoteImage: View {
    var urlString: String?
    var contentMode: ContentMode = .fill

    var body: some View {
        if let urlString, let url = URL(string: urlString) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                default:
                    placeholder
                }
            }
        } else {
            placeholder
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
            RemoteImage(urlString: channel.logoURL, contentMode: .fit)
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
