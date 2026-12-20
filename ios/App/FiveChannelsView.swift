import SwiftUI

/// قنواتي الخمس: خمس خانات تملؤها بنفسك من قناة في قوائمك
/// أو رابط مباشر. تعمل كقناة رئيسية، ومن داخل المشغّل كصورة
/// مصغّرة بصوتها فوق القناة الحالية.
struct FiveChannelsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var editingSlot: SlotSelection?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                Text("خمس خانات فيديو تملؤها بنفسك. شغّلها كقناة رئيسية، أو من داخل المشغّل اعرضها مصغّرة بصوتها فوق قناتك الحالية.")
                    .font(.subheadline)
                    .foregroundColor(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                ForEach(store.fiveSlots) { slot in
                    slotCard(slot)
                }
            }
            .padding(16)
        }
        .background(Theme.background)
        .navigationTitle("قنواتي الخمس")
        .sheet(item: $editingSlot) { selection in
            FiveSlotEditorView(slotIndex: selection.index)
                .environmentObject(store)
        }
    }

    private func slotCard(_ slot: FiveSlot) -> some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: Theme.corner)
                    .fill(Theme.surface)
                if let ref = slot.ref {
                    RemoteImage(urlString: ref.imageURL, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.corner))
                } else {
                    Text("\(slot.index + 1)")
                        .font(.title.bold())
                        .foregroundColor(Theme.textSecondary)
                }
            }
            .frame(width: 96, height: 64)

            VStack(alignment: .leading, spacing: 4) {
                Text(slot.ref?.title ?? "خانة فارغة")
                    .font(.headline)
                    .foregroundColor(Theme.textPrimary)
                    .lineLimit(2)
                Text(slot.ref == nil ? "اضغط للتعبئة" : "جاهزة للتشغيل")
                    .font(.caption)
                    .foregroundColor(Theme.textSecondary)
            }
            Spacer()
            if slot.ref != nil {
                Button {
                    if let ref = slot.ref {
                        store.play(ref: ref)
                    }
                } label: {
                    Image(systemName: "play.circle.fill")
                        .font(.title)
                        .foregroundColor(Theme.accent)
                }
                Button(role: .destructive) {
                    store.setFiveSlot(index: slot.index, ref: nil)
                } label: {
                    Image(systemName: "trash")
                }
            }
            Button {
                editingSlot = SlotSelection(index: slot.index)
            } label: {
                Image(systemName: slot.ref == nil ? "plus.circle.fill" : "pencil.circle.fill")
                    .font(.title2)
                    .foregroundColor(Theme.amber)
            }
        }
        .padding(14)
        .background(Theme.surface.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: Theme.corner))
        .contentShape(Rectangle())
        .onTapGesture {
            if slot.ref == nil {
                editingSlot = SlotSelection(index: slot.index)
            }
        }
    }
}

struct SlotSelection: Identifiable {
    var index: Int
    var id: Int { index }
}

/// محرر خانة: اختيار قناة من القائمة النشطة أو رابط مباشر.
struct FiveSlotEditorView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    var slotIndex: Int

    @State private var directTitle = ""
    @State private var directURL = ""
    @State private var query = ""
    @State private var displayedChannels: [Channel] = []

    var body: some View {
        NavigationStack {
            List {
                Section("رابط مباشر") {
                    TextField("اسم القناة", text: $directTitle)
                    TextField("رابط البث المباشر", text: $directURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .environment(\.layoutDirection, .leftToRight)
                    Button("حفظ الرابط في الخانة \(slotIndex + 1)") {
                        saveDirect()
                    }
                    .disabled(URL(string: directURL.trimmingCharacters(in: .whitespaces)) == nil)
                }
                Section("من قنوات قائمتك النشطة") {
                    TextField("ابحث عن قناة…", text: $query)
                        .autocorrectionDisabled()
                    ForEach(displayedChannels) { channel in
                        Button {
                            store.setFiveSlot(index: slotIndex, ref: store.ref(for: channel))
                            dismiss()
                        } label: {
                            ChannelRow(
                                channel: channel,
                                isFavorite: store.isFavorite(key: channel.key),
                                epgNow: nil,
                                epgNext: nil
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    if displayedChannels.isEmpty {
                        Text(store.channels.isEmpty
                             ? "لا قنوات محملة؛ أضف قائمة أولاً."
                             : "لا قناة تطابق البحث.")
                            .foregroundColor(Theme.textSecondary)
                    }
                }
            }
            .navigationTitle("تعبئة الخانة \(slotIndex + 1)")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("إلغاء") { dismiss() }
                }
            }
            .onAppear { recompute() }
            .onChange(of: query) { _, _ in recompute() }
            .onChange(of: store.channels.count) { _, _ in recompute() }
        }
    }

    private func saveDirect() {
        let url = directURL.trimmingCharacters(in: .whitespaces)
        guard URL(string: url) != nil else { return }
        let title = directTitle.trimmingCharacters(in: .whitespaces)
        let ref = PlayableRef(
            kind: .live,
            playlistID: nil,
            remoteID: url,
            containerExtension: "",
            directURL: url,
            title: title.isEmpty ? "قناة مباشرة" : title,
            subtitle: "قنواتي الخمس",
            imageURL: nil
        )
        store.setFiveSlot(index: slotIndex, ref: ref)
        dismiss()
    }

    private func recompute() {
        let normalized = ArabicSearch.normalize(query)
        if normalized.isEmpty {
            displayedChannels = Array(store.channels.prefix(100))
        } else {
            displayedChannels = Array(store.channels.filter {
                ArabicSearch.matches(
                    normalizedName: $0.normalizedName,
                    normalizedQuery: normalized
                )
            }.prefix(100))
        }
    }
}
