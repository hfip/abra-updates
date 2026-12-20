import SwiftUI

/// الرئيسية: «تابع المشاهدة» أولاً، ثم المفضلة، أحدث ما في
/// قائمتك، معاينة فئات البث، وصفوف كتالوج Cinemeta العامة
/// (بيانات وصفية فقط؛ المصادر من إضافاتك).
struct HomeView: View {
    @EnvironmentObject private var store: AppStore
    @State private var cinemetaMovies: [AddonMeta] = []
    @State private var cinemetaSeries: [AddonMeta] = []
    @State private var cinemetaState: LoadState = .idle

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    header
                    if store.playlists.isEmpty {
                        StateView(
                            icon: "list.bullet.rectangle",
                            title: "لا قوائم بعد",
                            message: "أضف قائمتك بنفسك Xtream أو M3U من «المزيد ← قوائمي». لا توجد قنوات أو قوائم جاهزة داخل التطبيق.",
                            retryTitle: "إضافة قائمة",
                            retry: { store.selectedTab = 4 }
                        )
                    } else {
                        libraryContent
                    }
                    cinemetaSection
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Theme.background)
            .navigationTitle("أبرا OwnTV")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    playlistMenu
                }
            }
            .task {
                await loadCinemeta()
            }
            .refreshable {
                await store.reloadLibrary()
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("أبرا OwnTV")
                .font(.largeTitle.bold())
                .foregroundColor(Theme.textPrimary)
            if let playlist = store.activePlaylist {
                Text("القائمة النشطة: \(playlist.name) · \(playlist.hostForDisplay)")
                    .font(.subheadline)
                    .foregroundColor(Theme.textSecondary)
            } else {
                Text("قوائمك وإضافاتك أنت، بلا محتوى مدمج")
                    .font(.subheadline)
                    .foregroundColor(Theme.textSecondary)
            }
        }
    }

    private var playlistMenu: some View {
        Menu {
            ForEach(store.playlists) { playlist in
                Button {
                    store.setActivePlaylist(playlist)
                } label: {
                    if playlist.id == store.activePlaylistID {
                        Label(playlist.name, systemImage: "checkmark")
                    } else {
                        Text(playlist.name)
                    }
                }
            }
        } label: {
            Image(systemName: "arrow.triangle.2.circlepath")
        }
        .disabled(store.playlists.isEmpty)
    }

    @ViewBuilder
    private var libraryContent: some View {
        if store.libraryState == .loading
            && store.channels.isEmpty && store.movies.isEmpty && store.series.isEmpty {
            LoadingView(title: "جارٍ تحميل قائمتك…")
        } else if case .failed(let message) = store.libraryState,
                  store.channels.isEmpty && store.movies.isEmpty && store.series.isEmpty {
            StateView(
                icon: "exclamationmark.triangle.fill",
                title: "تعذّر تحميل القائمة",
                message: message,
                retryTitle: "إعادة المحاولة",
                retry: { Task { await store.reloadLibrary() } }
            )
        } else {
            if store.isRefreshingLibrary {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("جارٍ تحديث قائمتك بالخلفية…")
                        .font(.caption)
                        .foregroundColor(Theme.textSecondary)
                }
            }
            continueRow
            favoritesRow
            livePreview
            latestMoviesRow
            latestSeriesRow
        }
    }

    @ViewBuilder
    private var continueRow: some View {
        let entries = store.continueWatching
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "تابع المشاهدة")
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(entries) { entry in
                            Button {
                                store.play(ref: entry.ref)
                            } label: {
                                PosterCard(
                                    title: entry.ref.title,
                                    imageURL: entry.ref.imageURL,
                                    badge: formatTime(entry.position),
                                    progress: entry.progress
                                )
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button(role: .destructive) {
                                    store.markWatched(ref: entry.ref, watched: true)
                                } label: {
                                    Label("إزالة من تابع المشاهدة", systemImage: "eye.slash")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var favoritesRow: some View {
        if !store.favorites.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "المفضلة")
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(store.favorites.prefix(20)) { favorite in
                            Button {
                                store.play(ref: favorite.ref)
                            } label: {
                                PosterCard(
                                    title: favorite.ref.title,
                                    imageURL: favorite.ref.imageURL,
                                    badge: favorite.ref.isLive ? "مباشر" : nil,
                                    progress: nil
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var livePreview: some View {
        if !store.liveCategories.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(
                    title: "البث المباشر",
                    subtitle: "\(store.channels.count) قناة في \(store.liveCategories.count) فئة"
                )
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        ForEach(store.liveCategories.prefix(20)) { category in
                            Button {
                                store.pendingLiveCategoryID = category.id
                                store.selectedTab = 1
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(category.name)
                                        .font(.subheadline.bold())
                                        .foregroundColor(Theme.textPrimary)
                                        .lineLimit(1)
                                    Text("\(store.channelsByCategory[category.id]?.count ?? 0) قناة")
                                        .font(.caption)
                                        .foregroundColor(Theme.textSecondary)
                                }
                                .padding(12)
                                .frame(width: 160, alignment: .leading)
                                .background(Theme.surface)
                                .clipShape(RoundedRectangle(cornerRadius: Theme.corner))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var latestMoviesRow: some View {
        if !store.latestMovies.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "أحدث الأفلام في قائمتك")
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(store.latestMovies) { movie in
                            NavigationLink {
                                AnyView(MovieDetailView(movie: movie))
                            } label: {
                                PosterCard(
                                    title: movie.name,
                                    imageURL: movie.posterURL,
                                    badge: movie.rating,
                                    progress: nil
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var latestSeriesRow: some View {
        if !store.latestSeries.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "أحدث المسلسلات في قائمتك")
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(store.latestSeries) { item in
                            NavigationLink {
                                AnyView(SeriesDetailView(series: item))
                            } label: {
                                PosterCard(
                                    title: item.name,
                                    imageURL: item.posterURL,
                                    badge: item.rating,
                                    progress: nil
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var cinemetaSection: some View {
        if cinemetaState == .loading && cinemetaMovies.isEmpty {
            LoadingView(title: "جارٍ تحميل كتالوج Cinemeta…")
        }
        if !cinemetaMovies.isEmpty {
            cinemetaRow(title: "أفلام رائجة — كتالوج Cinemeta", metas: cinemetaMovies)
        }
        if !cinemetaSeries.isEmpty {
            cinemetaRow(title: "مسلسلات رائجة — كتالوج Cinemeta", metas: cinemetaSeries)
        }
    }

    private func cinemetaRow(title: String, metas: [AddonMeta]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(
                title: title,
                subtitle: "كتالوج وبيانات فقط؛ المصادر من إضافاتك أنت"
            )
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(metas.prefix(30)) { meta in
                        NavigationLink {
                            AnyView(AddonMetaDetailView(meta: meta, fromCinemeta: true))
                        } label: {
                            PosterCard(
                                title: meta.name,
                                imageURL: meta.posterURL,
                                badge: meta.rating,
                                progress: nil
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func loadCinemeta() async {
        guard cinemetaMovies.isEmpty else { return }
        cinemetaState = .loading
        let placeholderID = UUID(uuidString: "00000000-0000-0000-0000-000000000001") ?? UUID()
        async let moviesTask = try? AddonClient.fetchCatalog(
            base: AddonClient.cinemetaBase,
            addonID: placeholderID,
            addonName: "Cinemeta",
            catalog: AddonCatalog(type: "movie", catalogID: "top", name: "Top")
        )
        async let seriesTask = try? AddonClient.fetchCatalog(
            base: AddonClient.cinemetaBase,
            addonID: placeholderID,
            addonName: "Cinemeta",
            catalog: AddonCatalog(type: "series", catalogID: "top", name: "Top")
        )
        let (movies, seriesItems) = await (moviesTask, seriesTask)
        cinemetaMovies = movies ?? []
        cinemetaSeries = seriesItems ?? []
        cinemetaState = .loaded
    }
}
