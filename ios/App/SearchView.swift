import SwiftUI

/// بحث شامل: قنوات وأفلام ومسلسلات القائمة النشطة وكتالوجات
/// الإضافات، بتسامح عربي وبسقوف نتائج حتى لا يثقل.
struct SearchView: View {
    @EnvironmentObject private var store: AppStore
    @State private var query = ""
    @State private var channels: [Channel] = []
    @State private var movies: [MovieItem] = []
    @State private var seriesItems: [SeriesItem] = []
    @State private var addonMetas: [AddonMeta] = []
    @State private var searchingAddons = false
    @State private var searchTask: Task<Void, Never>?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                searchField
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    StateView(
                        icon: "magnifyingglass",
                        title: "ابحث في كل شيء",
                        message: "قنوات وأفلام ومسلسلات قائمتك وكتالوجات إضافاتك، والبحث متسامح مع ة/ه وى/ي والتشكيل.",
                        retryTitle: nil,
                        retry: nil
                    )
                } else {
                    results
                }
            }
            .padding(16)
        }
        .background(Theme.background)
        .navigationTitle("بحث")
        .onChange(of: query) { _, _ in scheduleSearch() }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(Theme.textSecondary)
            TextField("اكتب اسم قناة أو فيلم أو مسلسل…", text: $query)
                .textFieldStyle(.plain)
                .foregroundColor(Theme.textPrimary)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(Theme.textSecondary)
                }
            }
        }
        .padding(12)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.corner))
    }

    @ViewBuilder
    private var results: some View {
        if !channels.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: "قنوات (\(channels.count))")
                ForEach(channels) { channel in
                    Button {
                        store.play(channel: channel)
                    } label: {
                        ChannelRow(
                            channel: channel,
                            isFavorite: store.isFavorite(key: channel.key),
                            epgNow: nil,
                            epgNext: nil
                        )
                    }
                    .buttonStyle(.plain)
                    Divider().background(Theme.surface)
                }
            }
        }
        if !movies.isEmpty {
            posterSection(title: "أفلام (\(movies.count))") {
                ForEach(movies) { movie in
                    NavigationLink {
                        AnyView(MovieDetailView(movie: movie))
                    } label: {
                        PosterCard(title: movie.name, imageURL: movie.posterURL,
                                   badge: movie.rating, progress: nil)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        if !seriesItems.isEmpty {
            posterSection(title: "مسلسلات (\(seriesItems.count))") {
                ForEach(seriesItems) { item in
                    NavigationLink {
                        AnyView(SeriesDetailView(series: item))
                    } label: {
                        PosterCard(title: item.name, imageURL: item.posterURL,
                                   badge: item.rating, progress: nil)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        if searchingAddons {
            LoadingView(title: "جارٍ البحث في الإضافات…")
        }
        if !addonMetas.isEmpty {
            posterSection(title: "من إضافاتك (\(addonMetas.count))") {
                ForEach(addonMetas) { meta in
                    NavigationLink {
                        AnyView(AddonMetaDetailView(meta: meta, fromCinemeta: false))
                    } label: {
                        PosterCard(title: meta.name, imageURL: meta.posterURL,
                                   badge: meta.addonName, progress: nil)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        if channels.isEmpty && movies.isEmpty && seriesItems.isEmpty
            && addonMetas.isEmpty && !searchingAddons {
            StateView(
                icon: "magnifyingglass",
                title: "لا نتائج",
                message: "لا شيء يطابق «\(query)» في قائمتك وإضافاتك.",
                retryTitle: nil,
                retry: nil
            )
        }
    }

    private func posterSection<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: title)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    content()
                }
            }
        }
    }

    private func scheduleSearch() {
        searchTask?.cancel()
        let currentQuery = query
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            await runLocalSearch(currentQuery)
            guard !Task.isCancelled else { return }
            await runAddonSearch(currentQuery)
        }
    }

    /// الفلترة بعيداً عن الخيط الرئيسي وبخروج مبكر عند بلوغ
    /// السقف، حتى لا يعلق البحث في كتالوجات بعشرات الآلاف.
    private func runLocalSearch(_ rawQuery: String) async {
        let normalized = ArabicSearch.normalize(rawQuery)
        guard !normalized.isEmpty else {
            channels = []
            movies = []
            seriesItems = []
            addonMetas = []
            return
        }
        let allChannels = store.channels
        let allMovies = store.movies
        let allSeries = store.series
        let result = await Task.detached(priority: .userInitiated) {
            var foundChannels: [Channel] = []
            for channel in allChannels {
                if ArabicSearch.matches(
                    normalizedName: channel.normalizedName,
                    normalizedQuery: normalized
                ) {
                    foundChannels.append(channel)
                    if foundChannels.count >= 50 { break }
                }
            }
            var foundMovies: [MovieItem] = []
            for movie in allMovies {
                if ArabicSearch.matches(
                    normalizedName: movie.normalizedName,
                    normalizedQuery: normalized
                ) {
                    foundMovies.append(movie)
                    if foundMovies.count >= 50 { break }
                }
            }
            var foundSeries: [SeriesItem] = []
            for item in allSeries {
                if ArabicSearch.matches(
                    normalizedName: item.normalizedName,
                    normalizedQuery: normalized
                ) {
                    foundSeries.append(item)
                    if foundSeries.count >= 50 { break }
                }
            }
            return (foundChannels, foundMovies, foundSeries)
        }.value
        guard !Task.isCancelled else { return }
        channels = result.0
        movies = result.1
        seriesItems = result.2
    }

    private func runAddonSearch(_ rawQuery: String) async {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !store.addons.isEmpty else {
            addonMetas = []
            return
        }
        searchingAddons = true
        defer { searchingAddons = false }
        var collected: [AddonMeta] = []
        for addon in store.addons {
            // كتالوج واحد لكل نوع حتى لا نغرق الإضافة بطلبات.
            var searchedTypes = Set<String>()
            for catalog in addon.catalogs where !searchedTypes.contains(catalog.type) {
                searchedTypes.insert(catalog.type)
                if let metas = try? await AddonClient.fetchCatalog(
                    base: addon.baseURL,
                    addonID: addon.id,
                    addonName: addon.name,
                    catalog: catalog,
                    search: trimmed
                ) {
                    collected.append(contentsOf: metas.prefix(20))
                }
                if Task.isCancelled { return }
            }
        }
        addonMetas = Array(collected.prefix(60))
    }
}
