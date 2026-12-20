import SwiftUI
import UIKit

/// البث المباشر: فئات، قنوات بشعارات، بحث عربي متسامح،
/// دليل الآن/التالي، مفضلة، وقائمة ضغط مطوّل.
struct LiveView: View {
    @EnvironmentObject private var store: AppStore
    @State private var selectedCategoryID: String?
    @State private var query = ""
    @State private var displayedChannels: [Channel] = []
    @State private var epgCache: [String: [EPGEntry]] = [:]
    @State private var epgLoading: Set<String> = []

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchField
                categoryChips
                content
            }
            .background(Theme.background)
            .navigationTitle("البث المباشر")
            .onAppear { syncSelection() }
            .onChange(of: store.liveCategories) { _, _ in syncSelection() }
            .onChange(of: store.pendingLiveCategoryID) { _, newValue in
                if let newValue {
                    selectedCategoryID = newValue
                    store.pendingLiveCategoryID = nil
                    recomputeDisplayed()
                }
            }
            .onChange(of: selectedCategoryID) { _, _ in recomputeDisplayed() }
            .onChange(of: query) { _, _ in recomputeDisplayed() }
            .onChange(of: store.channelsByCategory) { _, _ in recomputeDisplayed() }
            .onChange(of: store.favorites) { _, _ in recomputeDisplayed() }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(Theme.textSecondary)
            TextField("ابحث عن قناة…", text: $query)
                .textFieldStyle(.plain)
                .foregroundColor(Theme.textPrimary)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(Theme.textSecondary)
                }
            }
        }
        .padding(10)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.corner))
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 8) {
                chip(title: "المفضلة", id: "__favorites__")
                ForEach(store.liveCategories) { category in
                    chip(title: category.name, id: category.id)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
    }

    private func chip(title: String, id: String) -> some View {
        Button {
            selectedCategoryID = id
        } label: {
            Text(title)
                .font(.subheadline.bold())
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(selectedCategoryID == id ? Theme.accent : Theme.surface)
                .foregroundColor(selectedCategoryID == id ? .black : Theme.textPrimary)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var content: some View {
        if store.playlists.isEmpty {
            StateView(
                icon: "tv.slash",
                title: "لا قوائم بعد",
                message: "أضف قائمتك من «المزيد ← قوائمي» لتظهر قنواتك هنا.",
                retryTitle: "إضافة قائمة",
                retry: { store.selectedTab = 4 }
            )
            Spacer()
        } else if store.libraryState == .loading && store.liveCategories.isEmpty && displayedChannels.isEmpty {
            LoadingView(title: "جارٍ تحميل القنوات…")
            Spacer()
        } else if case .failed(let message) = store.libraryState, displayedChannels.isEmpty {
            StateView(
                icon: "exclamationmark.triangle.fill",
                title: "تعذّر تحميل القائمة",
                message: message,
                retryTitle: "إعادة المحاولة",
                retry: { Task { await store.reloadLibrary() } }
            )
            Spacer()
        } else if displayedChannels.isEmpty && store.liveSectionState == .loading {
            LoadingView(title: "جارٍ تحميل القنوات…")
            Spacer()
        } else if displayedChannels.isEmpty {
            StateView(
                icon: "magnifyingglass",
                title: query.isEmpty ? "لا قنوات في هذه الفئة" : "لا نتائج",
                message: query.isEmpty
                    ? "اختر فئة أخرى أو حدّث القائمة."
                    : "لا قناة تطابق «\(query)». جرّب كلمة أقصر.",
                retryTitle: nil,
                retry: nil
            )
            Spacer()
        } else {
            if store.isRefreshingLibrary {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("جارٍ التحديث بالخلفية…")
                        .font(.caption)
                        .foregroundColor(Theme.textSecondary)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
            }
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(displayedChannels) { channel in
                        channelButton(channel)
                        Divider().background(Theme.surface)
                    }
                    if displayedChannels.count >= 300 {
                        Text("تظهر أول ٣٠٠ نتيجة؛ ضيّق البحث لعرض الباقي.")
                            .font(.caption)
                            .foregroundColor(Theme.textSecondary)
                            .padding(.vertical, 12)
                    }
                }
                .padding(.horizontal, 16)
            }
            .refreshable {
                await store.reloadLibrary()
            }
        }
    }

    private func channelButton(_ channel: Channel) -> some View {
        let epg = epgCache[channel.key] ?? []
        let now = epg.first { $0.isNow }
        let next = epg.first { !$0.isNow }
        return Button {
            store.play(channel: channel)
        } label: {
            ChannelRow(
                channel: channel,
                isFavorite: store.isFavorite(key: channel.key),
                epgNow: now?.title,
                epgNext: next?.title
            )
        }
        .buttonStyle(.plain)
        .task(id: channel.key) {
            await loadEPG(for: channel)
        }
        .contextMenu {
            Button {
                store.play(channel: channel)
            } label: {
                Label("تشغيل", systemImage: "play.fill")
            }
            Button {
                store.pendingEngineOverride = .vlc
                store.play(channel: channel)
            } label: {
                Label("تشغيل بـ VLC", systemImage: "play.rectangle.fill")
            }
            Button {
                store.pendingEngineOverride = .apple
                store.play(channel: channel)
            } label: {
                Label("تشغيل بمشغّل آبل", systemImage: "apple.logo")
            }
            Button {
                store.toggleFavorite(ref: store.ref(for: channel))
            } label: {
                Label(
                    store.isFavorite(key: channel.key) ? "إزالة من المفضلة" : "إضافة للمفضلة",
                    systemImage: "star"
                )
            }
            if let slot = store.firstEmptyFiveSlot() {
                Button {
                    store.setFiveSlot(index: slot, ref: store.ref(for: channel))
                } label: {
                    Label("إضافة لقنواتي الخمس (خانة \(slot + 1))", systemImage: "5.square")
                }
            }
            if let epgText = epgSummary(channel: channel) {
                Button {
                    UIPasteboard.general.string = epgText
                } label: {
                    Label("نسخ دليل البرامج", systemImage: "doc.on.doc")
                }
            }
        }
    }

    private func epgSummary(channel: Channel) -> String? {
        guard let entries = epgCache[channel.key], !entries.isEmpty else { return nil }
        return entries.map { entry in
            "\(formatClock(entry.start)) \(entry.title)"
        }.joined(separator: "\n")
    }

    private func syncSelection() {
        if let pending = store.pendingLiveCategoryID {
            selectedCategoryID = pending
            store.pendingLiveCategoryID = nil
        } else if selectedCategoryID == nil
            || (selectedCategoryID != "__favorites__"
                && !store.liveCategories.contains { $0.id == selectedCategoryID }) {
            selectedCategoryID = store.liveCategories.first?.id
        }
        recomputeDisplayed()
    }

    /// الفلترة هنا عند تغير المدخلات فقط، لا داخل جسم الواجهة،
    /// وبسقف ٣٠٠ نتيجة حتى لا تثقل القوائم الضخمة.
    private func recomputeDisplayed() {
        let base: [Channel]
        if selectedCategoryID == "__favorites__" {
            let favoriteKeys = Set(store.favorites.map { $0.ref.stableKey })
            base = store.channels.filter { favoriteKeys.contains($0.key) }
        } else if let selectedCategoryID {
            base = store.channelsByCategory[selectedCategoryID] ?? []
        } else {
            base = []
        }
        let normalizedQuery = ArabicSearch.normalize(query)
        if normalizedQuery.isEmpty {
            displayedChannels = Array(base.prefix(300))
        } else {
            // البحث في كل القنوات لا الفئة الحالية فقط.
            var results: [Channel] = []
            for channel in store.channels {
                if ArabicSearch.matches(
                    normalizedName: channel.normalizedName,
                    normalizedQuery: normalizedQuery
                ) {
                    results.append(channel)
                    if results.count >= 300 { break }
                }
            }
            displayedChannels = results
        }
    }

    private func loadEPG(for channel: Channel) async {
        guard epgCache[channel.key] == nil,
              !epgLoading.contains(channel.key),
              let playlist = store.activePlaylist,
              playlist.kind == .xtream,
              playlist.id == channel.playlistID else { return }
        epgLoading.insert(channel.key)
        defer { epgLoading.remove(channel.key) }
        let client = store.xtreamClient(for: playlist)
        if let entries = try? await client.shortEPG(streamID: channel.streamID) {
            epgCache[channel.key] = entries
        } else {
            epgCache[channel.key] = []
        }
    }
}
