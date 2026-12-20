import SwiftUI

/// الجذر: خمسة تبويبات، كل تبويب نوع واجهة مستقل خلف حد
/// AnyView حتى لا تتضخم شجرة الأنواع وتفيض مكدس SwiftUI عند
/// أول تخطيط (درس مجرب من تطبيقات المستخدم السابقة).
struct ContentView: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage("appearance") private var appearanceRaw = AppearanceChoice.dark.rawValue

    var body: some View {
        TabView(selection: $store.selectedTab) {
            AnyView(HomeView())
                .tabItem { Label("الرئيسية", systemImage: "house.fill") }
                .tag(0)
            AnyView(LiveView())
                .tabItem { Label("البث المباشر", systemImage: "tv.fill") }
                .tag(1)
            AnyView(MoviesView())
                .tabItem { Label("أفلام", systemImage: "film.fill") }
                .tag(2)
            AnyView(SeriesView())
                .tabItem { Label("مسلسلات", systemImage: "play.rectangle.on.rectangle.fill") }
                .tag(3)
            AnyView(MoreView())
                .tabItem { Label("المزيد", systemImage: "ellipsis.circle.fill") }
                .tag(4)
        }
        .tint(Theme.accent)
        .preferredColorScheme(
            (AppearanceChoice(rawValue: appearanceRaw) ?? .dark).colorScheme
        )
        .fullScreenCover(item: $store.nowPlaying) { item in
            PlayerView(item: item)
                .environmentObject(store)
                .environment(\.layoutDirection, .leftToRight)
        }
    }
}

/// تبويب «المزيد»: بحث، إضافات، قنواتي الخمس، ترتيب، إعدادات.
struct MoreView: View {
    var body: some View {
        NavigationStack {
            List {
                NavigationLink {
                    AnyView(SearchView())
                } label: {
                    Label("بحث", systemImage: "magnifyingglass")
                }
                NavigationLink {
                    AnyView(AddonsView())
                } label: {
                    Label("إضافات المحتوى", systemImage: "puzzlepiece.extension.fill")
                }
                NavigationLink {
                    AnyView(FiveChannelsView())
                } label: {
                    Label("قنواتي الخمس", systemImage: "5.square.fill")
                }
                NavigationLink {
                    AnyView(ReorderView())
                } label: {
                    Label("ترتيب القوائم والقنوات", systemImage: "arrow.up.arrow.down")
                }
                NavigationLink {
                    AnyView(PlaylistsView())
                } label: {
                    Label("قوائمي", systemImage: "list.bullet.rectangle.fill")
                }
                NavigationLink {
                    AnyView(SettingsView())
                } label: {
                    Label("الإعدادات", systemImage: "gearshape.fill")
                }
            }
            .navigationTitle("المزيد")
            .scrollContentBackground(.hidden)
            .background(Theme.background)
        }
    }
}
