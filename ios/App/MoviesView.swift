import SwiftUI

/// شبكة ملصقات مشتركة للأفلام والمسلسلات مع فئات وبحث.
struct CatalogGridView<Item: Identifiable>: View {
    var title: String
    var categories: [Category]
    var itemsByCategory: [String: [Item]]
    var allItems: [Item]
    var itemTitle: (Item) -> String
    var itemNormalized: (Item) -> String
    var itemPoster: (Item) -> String?
    var itemBadge: (Item) -> String?
    var destination: (Item) -> AnyView

    @EnvironmentObject private var store: AppStore
    @State private var selectedCategoryID: String?
    @State private var query = ""
    @State private var displayed: [Item] = []

    private let columns = [
        GridItem(.adaptive(minimum: 110, maximum: 140), spacing: 12)
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchField
                categoryChips
                content
            }
            .background(Theme.background)
            .navigationTitle(title)
            .onAppear { syncSelection() }
            .onChange(of: categories) { _, _ in syncSelection() }
            .onChange(of: selectedCategoryID) { _, _ in recompute() }
            .onChange(of: query) { _, _ in recompute() }
            .onChange(of: allItems.count) { _, _ in recompute() }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(Theme.textSecondary)
            TextField("ابحث…", text: $query)
                .textFieldStyle(.plain)
                .foregroundColor(Theme.textPrimary)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button { query = "" } label: {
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
                ForEach(categories) { category in
                    Button {
                        selectedCategoryID = category.id
                    } label: {
                        Text(category.name)
                            .font(.subheadline.bold())
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(selectedCategoryID == category.id ? Theme.accent : Theme.surface)
                            .foregroundColor(selectedCategoryID == category.id ? .black : Theme.textPrimary)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
    }

    @ViewBuilder
    private var content: some View {
        if store.playlists.isEmpty {
            StateView(
                icon: "film.slash",
                title: "لا قوائم بعد",
                message: "أضف قائمتك من «المزيد ← قوائمي».",
                retryTitle: "إضافة قائمة",
                retry: { store.selectedTab = 4 }
            )
            Spacer()
        } else if store.libraryState == .loading && categories.isEmpty && displayed.isEmpty {
            LoadingView()
            Spacer()
        } else if case .failed(let message) = store.libraryState, displayed.isEmpty {
            StateView(
                icon: "exclamationmark.triangle.fill",
                title: "تعذّر تحميل القائمة",
                message: message,
                retryTitle: "إعادة المحاولة",
                retry: { Task { await store.reloadLibrary() } }
            )
            Spacer()
        } else if displayed.isEmpty && store.isRefreshingLibrary {
            LoadingView()
            Spacer()
        } else if displayed.isEmpty {
            StateView(
                icon: "magnifyingglass",
                title: query.isEmpty ? "لا عناصر هنا" : "لا نتائج",
                message: query.isEmpty
                    ? "قد تكون قائمتك بلا هذا القسم، أو اختر فئة أخرى."
                    : "لا عنصر يطابق «\(query)».",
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
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(displayed) { item in
                        NavigationLink {
                            destination(item)
                        } label: {
                            PosterCard(
                                title: itemTitle(item),
                                imageURL: itemPoster(item),
                                badge: itemBadge(item),
                                progress: nil
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
                if displayed.count >= 400 {
                    Text("تظهر أول ٤٠٠ نتيجة؛ ضيّق البحث لعرض الباقي.")
                        .font(.caption)
                        .foregroundColor(Theme.textSecondary)
                        .padding(.bottom, 16)
                }
            }
            .refreshable { await store.reloadLibrary() }
        }
    }

    private func syncSelection() {
        if selectedCategoryID == nil
            || !categories.contains(where: { $0.id == selectedCategoryID }) {
            selectedCategoryID = categories.first?.id
        }
        recompute()
    }

    private func recompute() {
        let normalizedQuery = ArabicSearch.normalize(query)
        if normalizedQuery.isEmpty {
            let base = selectedCategoryID.flatMap { itemsByCategory[$0] } ?? []
            displayed = Array(base.prefix(400))
        } else {
            var results: [Item] = []
            for item in allItems {
                if ArabicSearch.matches(
                    normalizedName: itemNormalized(item),
                    normalizedQuery: normalizedQuery
                ) {
                    results.append(item)
                    if results.count >= 400 { break }
                }
            }
            displayed = results
        }
    }
}

struct MoviesView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        CatalogGridView<MovieItem>(
            title: "أفلام",
            categories: store.vodCategories,
            itemsByCategory: store.moviesByCategory,
            allItems: store.movies,
            itemTitle: { $0.name },
            itemNormalized: { $0.normalizedName },
            itemPoster: { $0.posterURL },
            itemBadge: { $0.rating },
            destination: { AnyView(MovieDetailView(movie: $0)) }
        )
    }
}

struct SeriesView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        CatalogGridView<SeriesItem>(
            title: "مسلسلات",
            categories: store.seriesCategories,
            itemsByCategory: store.seriesByCategory,
            allItems: store.series,
            itemTitle: { $0.name },
            itemNormalized: { $0.normalizedName },
            itemPoster: { $0.posterURL },
            itemBadge: { $0.rating },
            destination: { AnyView(SeriesDetailView(series: $0)) }
        )
    }
}

// MARK: - تفاصيل فيلم

struct MovieDetailView: View {
    @EnvironmentObject private var store: AppStore
    var movie: MovieItem

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                RemoteImage(urlString: movie.posterURL, maxPixelSize: 900)
                    .frame(height: 320)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.corner))
                Text(movie.name)
                    .font(.title2.bold())
                    .foregroundColor(Theme.textPrimary)
                HStack(spacing: 12) {
                    if let rating = movie.rating {
                        Label(rating, systemImage: "star.fill")
                            .foregroundColor(Theme.amber)
                    }
                    if let year = movie.year {
                        Text(year).foregroundColor(Theme.textSecondary)
                    }
                    Text(movie.containerExtension.uppercased())
                        .foregroundColor(Theme.textSecondary)
                }
                .font(.subheadline)
                if let plot = movie.plot, !plot.isEmpty {
                    Text(plot)
                        .font(.body)
                        .foregroundColor(Theme.textSecondary)
                }
                HStack(spacing: 12) {
                    Button {
                        store.play(movie: movie)
                    } label: {
                        Label(playTitle, systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .foregroundColor(.black)

                    Button {
                        store.toggleFavorite(ref: store.ref(for: movie))
                    } label: {
                        Image(systemName: store.isFavorite(key: movie.key) ? "star.fill" : "star")
                    }
                    .buttonStyle(.bordered)
                    .tint(Theme.amber)
                }
                Button {
                    store.markWatched(
                        ref: store.ref(for: movie),
                        watched: !store.isWatched(key: movie.key)
                    )
                } label: {
                    Label(
                        store.isWatched(key: movie.key) ? "إلغاء علامة المشاهدة" : "وضع علامة: شاهدته",
                        systemImage: "eye"
                    )
                }
                .buttonStyle(.bordered)
            }
            .padding(16)
        }
        .background(Theme.background)
        .navigationTitle("فيلم")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var playTitle: String {
        if let entry = store.history.first(where: { $0.ref.stableKey == movie.key }),
           !entry.watched, entry.position > 5 {
            return "متابعة من \(formatTime(entry.position))"
        }
        return "تشغيل"
    }
}

// MARK: - تفاصيل مسلسل

struct SeriesDetailView: View {
    @EnvironmentObject private var store: AppStore
    var series: SeriesItem

    @State private var episodes: [EpisodeItem] = []
    @State private var seasons: [Int] = []
    @State private var selectedSeason: Int?
    @State private var displayedEpisodes: [EpisodeItem] = []
    @State private var state: LoadState = .idle

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                RemoteImage(urlString: series.posterURL, maxPixelSize: 900)
                    .frame(height: 320)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.corner))
                Text(series.name)
                    .font(.title2.bold())
                    .foregroundColor(Theme.textPrimary)
                HStack(spacing: 12) {
                    if let rating = series.rating {
                        Label(rating, systemImage: "star.fill")
                            .foregroundColor(Theme.amber)
                    }
                    if let year = series.year {
                        Text(year).foregroundColor(Theme.textSecondary)
                    }
                }
                .font(.subheadline)
                if let plot = series.plot, !plot.isEmpty {
                    Text(plot)
                        .font(.body)
                        .foregroundColor(Theme.textSecondary)
                }
                Button {
                    store.toggleFavorite(ref: seriesRef)
                } label: {
                    Label(
                        store.isFavorite(key: seriesRef.stableKey) ? "في المفضلة" : "إضافة للمفضلة",
                        systemImage: store.isFavorite(key: seriesRef.stableKey) ? "star.fill" : "star"
                    )
                }
                .buttonStyle(.bordered)
                .tint(Theme.amber)

                episodesSection
            }
            .padding(16)
        }
        .background(Theme.background)
        .navigationTitle("مسلسل")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadEpisodes() }
    }

    private var seriesRef: PlayableRef {
        PlayableRef(
            kind: .direct,
            playlistID: series.playlistID,
            remoteID: series.seriesID,
            containerExtension: "",
            directURL: nil,
            title: series.name,
            subtitle: "مسلسل",
            imageURL: series.posterURL
        )
    }

    @ViewBuilder
    private var episodesSection: some View {
        switch state {
        case .idle, .loading:
            LoadingView(title: "جارٍ تحميل الحلقات…")
        case .failed(let message):
            StateView(
                icon: "exclamationmark.triangle.fill",
                title: "تعذّر تحميل الحلقات",
                message: message,
                retryTitle: "إعادة المحاولة",
                retry: { Task { await loadEpisodes() } }
            )
        case .loaded:
            if episodes.isEmpty {
                StateView(
                    icon: "play.slash",
                    title: "لا حلقات",
                    message: "لم يرجع المصدر حلقات لهذا المسلسل.",
                    retryTitle: nil,
                    retry: nil
                )
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: "الحلقات")
                    if seasons.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(spacing: 8) {
                                ForEach(seasons, id: \.self) { season in
                                    Button {
                                        selectedSeason = season
                                        displayedEpisodes = episodes.filter { $0.season == season }
                                    } label: {
                                        Text("الموسم \(season)")
                                            .font(.subheadline.bold())
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 8)
                                            .background(selectedSeason == season ? Theme.accent : Theme.surface)
                                            .foregroundColor(selectedSeason == season ? .black : Theme.textPrimary)
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    LazyVStack(spacing: 8) {
                        ForEach(displayedEpisodes) { episode in
                            episodeRow(episode)
                        }
                    }
                }
            }
        }
    }

    private func episodeRow(_ episode: EpisodeItem) -> some View {
        let entry = store.history.first { $0.ref.stableKey == episode.key }
        return Button {
            store.play(episode: episode)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "play.circle.fill")
                    .font(.title2)
                    .foregroundColor(Theme.accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text(episode.title.isEmpty ? episode.displayTitle : episode.title)
                        .font(.body)
                        .foregroundColor(Theme.textPrimary)
                        .lineLimit(2)
                    Text(episode.displayTitle)
                        .font(.caption)
                        .foregroundColor(Theme.textSecondary)
                    if let entry, entry.progress > 0 {
                        ProgressView(value: entry.progress)
                            .tint(Theme.amber)
                    }
                }
                Spacer()
                if entry?.watched == true {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)
                }
            }
            .padding(12)
            .background(Theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: Theme.corner))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                store.markWatched(
                    ref: store.ref(for: episode),
                    watched: !(entry?.watched ?? false)
                )
            } label: {
                Label(
                    entry?.watched == true ? "إلغاء علامة المشاهدة" : "وضع علامة: شاهدتها",
                    systemImage: "eye"
                )
            }
        }
    }

    private func loadEpisodes() async {
        guard state != .loading else { return }
        state = .loading
        guard let playlist = store.playlists.first(where: { $0.id == series.playlistID }),
              playlist.kind == .xtream else {
            state = .failed("الحلقات متاحة لقوائم Xtream فقط.")
            return
        }
        do {
            let loaded = try await store.xtreamClient(for: playlist)
                .seriesEpisodes(series: series)
            episodes = loaded
            seasons = Array(Set(loaded.map { $0.season })).sorted()
            selectedSeason = seasons.first
            displayedEpisodes = loaded.filter { $0.season == (seasons.first ?? 1) }
            state = .loaded
        } catch {
            state = .failed(
                (error as? LocalizedError)?.errorDescription ?? "تعذّر تحميل الحلقات."
            )
        }
    }
}
