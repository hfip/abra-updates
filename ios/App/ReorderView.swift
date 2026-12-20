import SwiftUI

/// ترتيب فئات البث/الأفلام/المسلسلات وقنوات كل فئة بالسحب،
/// ويُحفظ الترتيب فوراً ويبقى بعد الإغلاق والتحديث.
struct ReorderView: View {
    @EnvironmentObject private var store: AppStore
    @State private var kind: CatalogKind = .live
    @State private var channelCategoryID: String?

    var body: some View {
        VStack(spacing: 0) {
            Picker("القسم", selection: $kind) {
                Text("فئات البث").tag(CatalogKind.live)
                Text("فئات الأفلام").tag(CatalogKind.movie)
                Text("فئات المسلسلات").tag(CatalogKind.series)
            }
            .pickerStyle(.segmented)
            .padding(16)

            if store.activePlaylist == nil {
                StateView(
                    icon: "arrow.up.arrow.down",
                    title: "لا قائمة نشطة",
                    message: "أضف قائمة وفعّلها أولاً لترتيب فئاتها وقنواتها.",
                    retryTitle: nil,
                    retry: nil
                )
                Spacer()
            } else {
                List {
                    Section("الفئات — اسحب للترتيب") {
                        ForEach(categories) { category in
                            HStack {
                                Text(category.name)
                                Spacer()
                                Text("\(count(for: category))")
                                    .foregroundColor(Theme.textSecondary)
                            }
                        }
                        .onMove { offsets, destination in
                            store.moveCategories(kind: kind, from: offsets, to: destination)
                        }
                    }
                    if kind == .live {
                        Section("قنوات فئة — اسحب للترتيب") {
                            Picker("الفئة", selection: $channelCategoryID) {
                                ForEach(store.liveCategories) { category in
                                    Text(category.name).tag(Optional(category.id))
                                }
                            }
                            if let channelCategoryID {
                                ForEach(store.channelsByCategory[channelCategoryID] ?? []) { channel in
                                    Text(channel.name)
                                        .lineLimit(1)
                                }
                                .onMove { offsets, destination in
                                    store.moveChannels(
                                        categoryID: channelCategoryID,
                                        from: offsets,
                                        to: destination
                                    )
                                }
                            }
                        }
                    }
                }
                .environment(\.editMode, .constant(.active))
            }
        }
        .background(Theme.background)
        .navigationTitle("الترتيب")
        .onAppear {
            if channelCategoryID == nil {
                channelCategoryID = store.liveCategories.first?.id
            }
        }
        .onChange(of: store.liveCategories) { _, newValue in
            if channelCategoryID == nil
                || !newValue.contains(where: { $0.id == channelCategoryID }) {
                channelCategoryID = newValue.first?.id
            }
        }
    }

    private var categories: [Category] {
        switch kind {
        case .live: return store.liveCategories
        case .movie: return store.vodCategories
        case .series: return store.seriesCategories
        }
    }

    private func count(for category: Category) -> Int {
        switch kind {
        case .live: return store.channelsByCategory[category.id]?.count ?? 0
        case .movie: return store.moviesByCategory[category.id]?.count ?? 0
        case .series: return store.seriesByCategory[category.id]?.count ?? 0
        }
    }
}
