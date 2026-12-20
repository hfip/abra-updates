import SwiftUI
import UIKit

/// الإعدادات: المحركات، التخزين المؤقت، المظهر، سجل المشاكل
/// المنقّح، وحول التطبيق مع إسناد GPL.
struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var problemLog = ProblemLog.shared
    @AppStorage("pictureEngine") private var pictureEngineRaw = EngineKind.vlc.rawValue
    @AppStorage("audioEngine") private var audioEngineRaw = EngineKind.vlc.rawValue
    @AppStorage("bufferSeconds") private var bufferSeconds = 1.0
    @AppStorage("appearance") private var appearanceRaw = AppearanceChoice.dark.rawValue
    @State private var copiedLog = false
    @State private var showingClearHistory = false

    var body: some View {
        Form {
            Section {
                Picker("محرك الصورة", selection: $pictureEngineRaw) {
                    ForEach(EngineKind.allCases) { engine in
                        Text(engine.title).tag(engine.rawValue)
                    }
                }
                Picker("محرك صوت التعليق", selection: $audioEngineRaw) {
                    ForEach(EngineKind.allCases) { engine in
                        Text(engine.title).tag(engine.rawValue)
                    }
                }
            } header: {
                Text("محركات التشغيل")
            } footer: {
                Text("VLC يشغّل صيغاً أكثر (MKV وصوتيات متعددة). مشغّل آبل يدعم صورة داخل صورة. يمكن التبديل داخل المشغّل أيضاً.")
            }

            Section("التخزين المؤقت") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("حجم البفر")
                        Spacer()
                        Text("\(bufferSeconds, specifier: "%.1f") ثانية")
                            .foregroundColor(Theme.textSecondary)
                    }
                    Slider(value: $bufferSeconds, in: 0.3...10, step: 0.1)
                        .tint(Theme.accent)
                    Text("بفر أصغر = بدء أسرع وتأخير أقل للبث الحي. بفر أكبر = ثبات أفضل على اتصال ضعيف.")
                        .font(.caption)
                        .foregroundColor(Theme.textSecondary)
                }
            }

            Section("المظهر") {
                Picker("المظهر", selection: $appearanceRaw) {
                    ForEach(AppearanceChoice.allCases) { choice in
                        Text(choice.title).tag(choice.rawValue)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("البيانات") {
                Button("مسح ذاكرة الصور والشبكة المؤقتة") {
                    URLCache.shared.removeAllCachedResponses()
                    ProblemLog.shared.log("إعدادات", "مُسحت الذاكرة المؤقتة")
                }
                Button("مسح تابع المشاهدة", role: .destructive) {
                    showingClearHistory = true
                }
            }

            Section {
                if problemLog.entries.isEmpty {
                    Text("لا أحداث مسجلة بعد.")
                        .foregroundColor(Theme.textSecondary)
                } else {
                    ForEach(Array(problemLog.entries.suffix(30).enumerated()), id: \.offset) { _, entry in
                        Text(entry)
                            .font(.caption.monospaced())
                            .environment(\.layoutDirection, .leftToRight)
                    }
                }
                Button {
                    UIPasteboard.general.string = problemLog.copyText
                    copiedLog = true
                } label: {
                    Label(copiedLog ? "نُسخ السجل" : "نسخ سجل المشاكل", systemImage: "doc.on.doc")
                }
                Button("مسح السجل", role: .destructive) {
                    problemLog.clear()
                    copiedLog = false
                }
            } header: {
                Text("سجل المشاكل")
            } footer: {
                Text("السجل منقّح: هوستات فقط، بلا كلمات مرور ولا روابط كاملة. آمن للمشاركة عند طلب المساعدة.")
            }

            Section("حول") {
                LabeledContent("التطبيق", value: "أبرا OwnTV")
                LabeledContent("الإصدار", value: "1.0.1 (2)")
                Text("مشغّل لقوائمك وإضافاتك أنت فقط: لا قنوات ولا قوائم ولا مصادر محتوى مدمجة. مبني على فكرة OwnTV مفتوح المصدر وتعديلات أبرا، ويوزَّع برخصة GPL-3.0؛ مكتبات VLC برخصتها LGPL.")
                    .font(.subheadline)
                    .foregroundColor(Theme.textSecondary)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("الإعدادات")
        .confirmationDialog(
            "مسح تابع المشاهدة؟",
            isPresented: $showingClearHistory,
            titleVisibility: .visible
        ) {
            Button("مسح", role: .destructive) {
                store.clearHistory()
            }
            Button("إلغاء", role: .cancel) {}
        } message: {
            Text("ستُحذف مواضع المتابعة وعلامات المشاهدة. قوائمك ومفضلتك تبقى.")
        }
    }
}
