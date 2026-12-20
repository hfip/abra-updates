import SwiftUI

/// أبرا OwnTV — مشغّل قوائم المستخدم نفسه لآيفون وآيباد.
/// لا قنوات ولا قوائم ولا مصادر محتوى مدمجة: كل شيء يضيفه
/// المستخدم بنفسه (Xtream أو M3U أو إضافات محتوى).
@main
struct AbraOwnTVApp: App {
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environment(\.layoutDirection, .rightToLeft)
        }
    }
}
