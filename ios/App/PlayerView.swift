import AVFoundation
import AVKit
import MediaPlayer
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum AspectMode: String, CaseIterable, Identifiable {
    case fit
    case fill
    case ratio16x9
    case ratio4x3

    var id: String { rawValue }
    var title: String {
        switch self {
        case .fit: return "ملاءمة"
        case .fill: return "ملء الشاشة"
        case .ratio16x9: return "16:9"
        case .ratio4x3: return "4:3"
        }
    }
}

/// مشغّل ملء الشاشة: محركا VLC وآبل، تعليق عربي فوق الصورة،
/// قناة مصغّرة من قنواتي الخمس، تأخير صوت القناة، مسارات،
/// سرعة، أبعاد، صورة داخل صورة لمشغّل آبل، وصوت بالخلفية.
/// عناصر التحكم LTR دائماً حتى لا تنعكس أزرار التقديم/التأخير.
struct PlayerView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    var item: PlayableItem

    @AppStorage("pictureEngine") private var pictureEngineRaw = EngineKind.vlc.rawValue
    @AppStorage("audioEngine") private var audioEngineRaw = EngineKind.vlc.rawValue
    @AppStorage("bufferSeconds") private var bufferSeconds = 1.0

    @StateObject private var commentary = CommentaryEngine()
    @State private var vlc = VLCPlayerWrapper()
    @State private var apple = AVPlayerWrapper()
    @State private var miniVLC = VLCPlayerWrapper()
    @State private var avSurface: AVSurfaceUIView?

    @State private var engine: EngineKind = .vlc
    @State private var isPlaying = false
    @State private var isBuffering = true
    @State private var errorMessage: String?
    @State private var currentTime: Double = 0
    @State private var duration: Double = 0
    @State private var rate: Float = 1
    @State private var aspect: AspectMode = .fit
    @State private var showControls = true
    @State private var isLandscape = false
    @State private var audioDelay: Double = 0
    @State private var pendingSeek: Double?
    @State private var started = false
    @State private var lastProgressSave = Date.distantPast
    @State private var controlsTask: Task<Void, Never>?
    @State private var pollTimer: Timer?
    @State private var loadingTimeoutTask: Task<Void, Never>?
    @State private var hasStartedPlaying = false
    @State private var lastObservedTime: Double = 0

    @State private var showingCommentary = false
    @State private var showingTracks = false
    @State private var showingFive = false
    @State private var miniRef: PlayableRef?
    @State private var miniError: String?
    @State private var epgEntries: [EPGEntry] = []

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()
                videoSurface(in: geo.size)
                // طبقة لمس شفافة فوق سطح الفيديو (الذي يبتلع اللمس)
                // وتحت عناصر التحكم، حتى يعمل إظهار/إخفاء التحكم دائماً.
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { toggleControls() }
                if isBuffering && errorMessage == nil {
                    VStack(spacing: 10) {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(1.4)
                        Text("جارٍ التحميل…")
                            .foregroundColor(.white.opacity(0.85))
                            .font(.subheadline)
                        Text("الإغلاق وتبديل المحرك متاحان من عناصر التحكم")
                            .foregroundColor(.white.opacity(0.6))
                            .font(.caption)
                    }
                    .allowsHitTesting(false)
                }
                if let errorMessage {
                    errorOverlay(errorMessage)
                }
                if miniRef != nil {
                    miniOverlay(in: geo.size)
                }
                if showControls {
                    controlsOverlay(size: geo.size, safeArea: geo.safeAreaInsets)
                }
                if commentary.isActive {
                    commentaryBar
                        .padding(.bottom, geo.safeAreaInsets.bottom)
                }
            }
        }
        .background(Color.black)
        .statusBarHidden(!showControls)
        .onAppear { start() }
        .onDisappear { teardown() }
        .sheet(isPresented: $showingCommentary) {
            CommentaryPickerView(pictureRef: item.ref) { source in
                startCommentary(source)
            }
            .environmentObject(store)
            .environment(\.layoutDirection, .rightToLeft)
        }
        .sheet(isPresented: $showingTracks) {
            tracksSheet
                .environment(\.layoutDirection, .rightToLeft)
        }
        .sheet(isPresented: $showingFive) {
            fiveSheet
                .environment(\.layoutDirection, .rightToLeft)
        }
    }

    // MARK: سطح الفيديو

    @ViewBuilder
    private func videoSurface(in size: CGSize) -> some View {
        let surfaceSize = aspectSize(in: size)
        ZStack {
            Color.black
            Group {
                if engine == .vlc {
                    VLCVideoSurface(wrapper: vlc)
                } else {
                    AVVideoSurface(
                        wrapper: apple,
                        gravity: aspect == .fill ? .resizeAspectFill : .resizeAspect,
                        onSurfaceReady: { surface in
                            avSurface = surface
                        }
                    )
                }
            }
            .frame(width: surfaceSize.width, height: surfaceSize.height)
            .clipped()
        }
        .frame(width: size.width, height: size.height)
    }

    private func aspectSize(in size: CGSize) -> CGSize {
        switch aspect {
        case .fit, .fill:
            return size
        case .ratio16x9:
            return fittedSize(aspect: 16.0 / 9.0, in: size)
        case .ratio4x3:
            return fittedSize(aspect: 4.0 / 3.0, in: size)
        }
    }

    private func fittedSize(aspect: CGFloat, in size: CGSize) -> CGSize {
        let widthByHeight = size.height * aspect
        if widthByHeight <= size.width {
            return CGSize(width: widthByHeight, height: size.height)
        }
        return CGSize(width: size.width, height: size.width / aspect)
    }

    // MARK: عناصر التحكم

    private func controlsOverlay(size: CGSize, safeArea: EdgeInsets) -> some View {
        VStack(spacing: 0) {
            topBar
            Spacer(minLength: 0)
            bottomControls(isLandscapeLayout: size.width > size.height)
        }
        .padding(.top, safeArea.top)
        .padding(.bottom, safeArea.bottom)
        .padding(.leading, safeArea.leading)
        .padding(.trailing, safeArea.trailing)
        .background(
            LinearGradient(
                colors: [.black.opacity(0.65), .clear, .clear, .black.opacity(0.78)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
        )
    }

    /// زر أيقونة ثابت الحجم بهدف لمس ٤٤ نقطة على الأقل.
    private func iconButton(
        _ systemName: String,
        tint: Color = .white,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 19, weight: .semibold))
                .foregroundColor(tint)
                .frame(width: 44, height: 44)
                .background(Color.white.opacity(0.14))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            iconButton("chevron.down") { dismiss() }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if item.isLive {
                    HStack(spacing: 6) {
                        Text("مباشر")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.red)
                            .clipShape(Capsule())
                        if let now = epgEntries.first(where: { $0.isNow }) {
                            Text(now.title)
                                .font(.caption)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                } else if !item.ref.subtitle.isEmpty {
                    Text(item.ref.subtitle)
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.75))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            iconButton(
                store.isFavorite(key: item.ref.stableKey) ? "star.fill" : "star",
                tint: Theme.amber
            ) {
                store.toggleFavorite(ref: item.ref)
            }
            if engine == .apple {
                iconButton("pip.enter") { avSurface?.startPiP() }
            }
            iconButton(isLandscape ? "rectangle.portrait" : "rectangle.landscape.rotate") {
                toggleOrientation()
            }
        }
        .foregroundColor(.white)
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    private func bottomControls(isLandscapeLayout: Bool) -> some View {
        VStack(spacing: 8) {
            if !item.isLive {
                seekRow
            }
            primaryRow(isLandscapeLayout: isLandscapeLayout)
            if !isLandscapeLayout {
                secondaryRow
            }
            if item.isLive {
                audioDelayControls
            }
            if let next = epgEntries.first(where: { !$0.isNow }) {
                Text("التالي \(formatClock(next.start)): \(next.title)")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.75))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, commentary.isActive ? 215 : 10)
    }

    private var seekRow: some View {
        HStack(spacing: 8) {
            Text(formatTime(currentTime))
                .font(.caption.monospacedDigit())
                .frame(width: 52, alignment: .leading)
            Slider(
                value: Binding(
                    get: { min(currentTime, max(duration, 0)) },
                    set: { currentTime = $0 }
                ),
                in: 0...max(duration, 1),
                onEditingChanged: { editing in
                    if !editing {
                        seek(to: currentTime)
                    }
                }
            )
            .tint(Theme.accent)
            .disabled(duration <= 0)
            Text(formatTime(duration))
                .font(.caption.monospacedDigit())
                .frame(width: 52, alignment: .trailing)
        }
        .foregroundColor(.white)
    }

    private func primaryRow(isLandscapeLayout: Bool) -> some View {
        HStack(spacing: 6) {
            Button {
                togglePlay()
            } label: {
                Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 44))
                    .frame(width: 48, height: 48)
            }
            .buttonStyle(.plain)
            if !item.isLive {
                iconButton("gobackward.10") {
                    seek(to: max(currentTime - 10, 0))
                }
                iconButton("goforward.10") {
                    seek(to: min(currentTime + 10, duration))
                }
                if isLandscapeLayout {
                    rateMenu
                }
            }
            if isLandscapeLayout {
                aspectMenu
                iconButton("captions.bubble") { showingTracks = true }
                iconButton("5.square") { showingFive = true }
            }
            Spacer(minLength: 4)
            engineMenu
            commentaryButton
        }
        .foregroundColor(.white)
    }

    private var secondaryRow: some View {
        HStack(spacing: 8) {
            if !item.isLive {
                rateMenu
            }
            aspectMenu
            iconButton("captions.bubble") { showingTracks = true }
            iconButton("5.square") { showingFive = true }
            Spacer(minLength: 4)
            if isBuffering {
                HStack(spacing: 6) {
                    ProgressView()
                        .tint(.white)
                        .controlSize(.small)
                    Text("جارٍ التحميل…")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.8))
                }
            }
        }
        .foregroundColor(.white)
    }

    private var commentaryButton: some View {
        Button {
            showingCommentary = true
        } label: {
            Label("التعليق", systemImage: "mic.fill")
                .font(.subheadline.bold())
                .lineLimit(1)
                .frame(width: 104, height: 44)
                .background(commentary.isActive ? Theme.amber : Theme.accent)
                .foregroundColor(.black)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var rateMenu: some View {
        Menu {
            ForEach([Float(0.5), 0.75, 1, 1.25, 1.5, 2], id: \.self) { value in
                Button {
                    setRate(value)
                } label: {
                    if rate == value {
                        Label("\(value, specifier: "%.2g")×", systemImage: "checkmark")
                    } else {
                        Text("\(value, specifier: "%.2g")×")
                    }
                }
            }
        } label: {
            Text("\(rate, specifier: "%.2g")×")
                .font(.subheadline.bold())
                .lineLimit(1)
                .frame(width: 48, height: 44)
                .background(Color.white.opacity(0.14))
                .clipShape(Capsule())
        }
    }

    private var aspectMenu: some View {
        Menu {
            ForEach(AspectMode.allCases) { mode in
                Button {
                    aspect = mode
                } label: {
                    if aspect == mode {
                        Label(mode.title, systemImage: "checkmark")
                    } else {
                        Text(mode.title)
                    }
                }
            }
        } label: {
            Image(systemName: "aspectratio")
                .font(.system(size: 19, weight: .semibold))
                .frame(width: 44, height: 44)
                .background(Color.white.opacity(0.14))
                .clipShape(Circle())
        }
    }

    private var engineMenu: some View {
        Menu {
            ForEach(EngineKind.allCases) { kind in
                Button {
                    switchEngine(kind)
                } label: {
                    if engine == kind {
                        Label(kind.title, systemImage: "checkmark")
                    } else {
                        Text(kind.title)
                    }
                }
            }
        } label: {
            Text(engine.title)
                .font(.caption.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 72, height: 44)
                .background(Color.white.opacity(0.18))
                .clipShape(Capsule())
        }
    }

    private var audioDelayControls: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Text("تأخير صوت القناة")
                    .font(.caption.bold())
                    .fixedSize()
                Button("+٥ ثوانٍ") {
                    setAudioDelay(audioDelay + 5)
                }
                .buttonStyle(.bordered)
                .tint(Theme.accent)
                Button("−٠٫٥") {
                    setAudioDelay(audioDelay - 0.5)
                }
                .buttonStyle(.bordered)
                Button("+٠٫٥") {
                    setAudioDelay(audioDelay + 0.5)
                }
                .buttonStyle(.bordered)
                Text("\(audioDelay, specifier: "%.1f") ث")
                    .font(.caption.monospacedDigit())
                    .foregroundColor(Theme.amber)
                    .fixedSize()
                if audioDelay != 0 {
                    Button("تصفير") {
                        setAudioDelay(0)
                    }
                    .buttonStyle(.bordered)
                }
                if engine == .apple {
                    Text("تأخير الصوت يعمل بمحرك VLC")
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.7))
                        .fixedSize()
                }
            }
            .foregroundColor(.white)
            .font(.caption)
        }
    }

    // MARK: شريط التعليق

    private var commentaryBar: some View {
        VStack {
            Spacer()
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: "mic.fill")
                        .foregroundColor(Theme.amber)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(commentary.source?.title ?? "تعليق")
                            .font(.subheadline.bold())
                            .lineLimit(1)
                        if commentary.isBuffering {
                            Text("جارٍ تحميل التعليق… الصورة مستمرة")
                                .font(.caption)
                                .foregroundColor(.white.opacity(0.75))
                        } else if let error = commentary.errorMessage {
                            Text(error)
                                .font(.caption)
                                .foregroundColor(Theme.danger)
                                .lineLimit(2)
                        } else {
                            Text("الإزاحة: \(commentary.offsetSeconds, specifier: "%.0f") ثانية")
                                .font(.caption)
                                .foregroundColor(.white.opacity(0.75))
                        }
                    }
                    Spacer()
                    if commentary.errorMessage != nil {
                        Button("إعادة") { commentary.retry() }
                            .buttonStyle(.bordered)
                            .tint(Theme.accent)
                    }
                    Button {
                        commentary.togglePause()
                    } label: {
                        Image(systemName: commentary.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.title2)
                    }
                    Button(role: .destructive) {
                        stopCommentary()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                    }
                }
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 8),
                        GridItem(.flexible(), spacing: 8),
                        GridItem(.flexible(), spacing: 8)
                    ],
                    spacing: 8
                ) {
                    shiftButton("تأخير 10", seconds: 10)
                    shiftButton("تأخير 5", seconds: 5)
                    shiftButton("تأخير 1", seconds: 1)
                    shiftButton("تقديم 1", seconds: -1)
                    shiftButton("تقديم 5", seconds: -5)
                    shiftButton("تقديم 10", seconds: -10)
                }
                HStack(spacing: 8) {
                    if let pairKey = balancePairKey {
                        if store.savedBalance(pairKey: pairKey) != nil {
                            Label("الموازنة محفوظة", systemImage: "checkmark.seal.fill")
                                .font(.caption)
                                .foregroundColor(.green)
                            Button("إلغاء الحفظ") {
                                store.cancelSavedBalance(pairKey: pairKey)
                            }
                            .buttonStyle(.bordered)
                            .font(.caption)
                        } else {
                            Button("حفظ الموازنة") {
                                store.saveBalance(commentary.offsetSeconds, pairKey: pairKey)
                            }
                            .buttonStyle(.bordered)
                            .tint(Theme.amber)
                            .font(.caption)
                        }
                    }
                    Menu {
                        ForEach(EngineKind.allCases) { kind in
                            Button {
                                commentary.switchEngine(kind)
                            } label: {
                                if commentary.engine == kind {
                                    Label("صوت: \(kind.title)", systemImage: "checkmark")
                                } else {
                                    Text("صوت: \(kind.title)")
                                }
                            }
                        }
                    } label: {
                        Text("محرك الصوت: \(commentary.engine.title)")
                            .font(.caption)
                    }
                    Spacer()
                }
                if let source = commentary.source,
                   store.sameXtreamAccount(item.ref, source.ref) {
                    Label(
                        "تنبيه اتصال واحد: الصورة والتعليق من نفس الاشتراك وقد يُحسبان اتصالين عند المزوّد.",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.caption2)
                    .foregroundColor(Theme.amber)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .foregroundColor(.white)
            .padding(12)
            .background(Color.black.opacity(0.82))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
    }

    private func shiftButton(_ title: String, seconds: Double) -> some View {
        Button(title) {
            commentary.shift(by: seconds)
        }
        .buttonStyle(.bordered)
        .font(.caption)
        .frame(maxWidth: .infinity, minHeight: 36)
    }

    private var balancePairKey: String? {
        guard let source = commentary.source else { return nil }
        return "\(item.ref.stableKey)|\(source.id)"
    }

    // MARK: المصغّرة (قنواتي الخمس)

    private func miniOverlay(in size: CGSize) -> some View {
        let miniWidth = min(190, max(size.width - 24, 120))
        return VStack {
            HStack {
                Spacer()
                VStack(spacing: 4) {
                    ZStack(alignment: .topTrailing) {
                        VLCVideoSurface(wrapper: miniVLC)
                            .frame(width: miniWidth, height: miniWidth * 9 / 16)
                            .background(Color.black)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(Color.white.opacity(0.35), lineWidth: 1)
                            )
                        Button {
                            stopMini()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.white)
                                .background(Color.black.opacity(0.5))
                                .clipShape(Circle())
                        }
                        .padding(6)
                    }
                    HStack(spacing: 8) {
                        Text(miniRef?.title ?? "")
                            .font(.caption2)
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Spacer()
                        Button("جعله رئيسياً") {
                            if let miniRef {
                                stopMini()
                                dismiss()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                    store.play(ref: miniRef)
                                }
                            }
                        }
                        .font(.caption2.bold())
                        .foregroundColor(Theme.accent)
                    }
                    .frame(width: miniWidth)
                    if let miniError {
                        Text(miniError)
                            .font(.caption2)
                            .foregroundColor(Theme.danger)
                            .frame(width: miniWidth, alignment: .leading)
                    }
                }
                .padding(.top, 64)
                .padding(.trailing, 12)
            }
            Spacer()
        }
    }

    private var fiveSheet: some View {
        NavigationStack {
            List {
                Section {
                    Text("اختر خانة لعرضها مصغّرة بصوتها فوق القناة الحالية. صوت القناة الرئيسية يُكتم أثناء المصغّرة.")
                        .font(.subheadline)
                        .foregroundColor(Theme.textSecondary)
                }
                ForEach(store.fiveSlots) { slot in
                    if let ref = slot.ref {
                        Button {
                            showingFive = false
                            startMini(ref: ref)
                        } label: {
                            HStack(spacing: 12) {
                                RemoteImage(urlString: ref.imageURL, contentMode: .fit)
                                    .frame(width: 56, height: 42)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                Text(ref.title)
                                    .foregroundColor(Theme.textPrimary)
                                Spacer()
                                Text("خانة \(slot.index + 1)")
                                    .font(.caption)
                                    .foregroundColor(Theme.textSecondary)
                            }
                        }
                    } else {
                        HStack {
                            Text("خانة \(slot.index + 1) فارغة")
                                .foregroundColor(Theme.textSecondary)
                            Spacer()
                            Text("عبّئها من المزيد ← قنواتي الخمس")
                                .font(.caption)
                                .foregroundColor(Theme.textSecondary)
                        }
                    }
                }
            }
            .navigationTitle("قنواتي الخمس")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("إغلاق") { showingFive = false }
                }
            }
        }
    }

    // MARK: المسارات

    private var tracksSheet: some View {
        NavigationStack {
            List {
                if engine == .vlc {
                    Section("المسارات الصوتية") {
                        if vlc.audioTracks.isEmpty {
                            Text("لا مسارات صوتية ظاهرة بعد؛ انتظر بدء التشغيل.")
                                .foregroundColor(Theme.textSecondary)
                        }
                        ForEach(vlc.audioTracks) { track in
                            Button {
                                vlc.selectAudioTrack(track.id)
                                showingTracks = false
                            } label: {
                                HStack {
                                    Text(track.name)
                                    Spacer()
                                    if vlc.currentAudioTrack == track.id {
                                        Image(systemName: "checkmark")
                                            .foregroundColor(Theme.accent)
                                    }
                                }
                            }
                        }
                    }
                    Section("الترجمات") {
                        Button {
                            vlc.selectSubtitleTrack(-1)
                            showingTracks = false
                        } label: {
                            HStack {
                                Text("بدون ترجمة")
                                Spacer()
                                if vlc.currentSubtitleTrack < 0 {
                                    Image(systemName: "checkmark")
                                        .foregroundColor(Theme.accent)
                                }
                            }
                        }
                        ForEach(vlc.subtitleTracks) { track in
                            Button {
                                vlc.selectSubtitleTrack(track.id)
                                showingTracks = false
                            } label: {
                                HStack {
                                    Text(track.name)
                                    Spacer()
                                    if vlc.currentSubtitleTrack == track.id {
                                        Image(systemName: "checkmark")
                                            .foregroundColor(Theme.accent)
                                    }
                                }
                            }
                        }
                    }
                } else {
                    Section("المسارات الصوتية") {
                        let options = apple.mediaOptions(group: .audible)
                        if options.isEmpty {
                            Text("لا مسارات صوتية متعددة في هذا البث.")
                                .foregroundColor(Theme.textSecondary)
                        }
                        ForEach(options) { track in
                            Button {
                                apple.selectMediaOption(group: .audible, index: track.id)
                                showingTracks = false
                            } label: {
                                Text(track.name)
                            }
                        }
                    }
                    Section("الترجمات") {
                        Button {
                            apple.selectMediaOption(group: .legible, index: -1)
                            showingTracks = false
                        } label: {
                            Text("بدون ترجمة")
                        }
                        ForEach(apple.mediaOptions(group: .legible)) { track in
                            Button {
                                apple.selectMediaOption(group: .legible, index: track.id)
                                showingTracks = false
                            } label: {
                                Text(track.name)
                            }
                        }
                    }
                }
            }
            .navigationTitle("الصوت والترجمة")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("إغلاق") { showingTracks = false }
                }
            }
        }
    }

    private func errorOverlay(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 40))
                .foregroundColor(Theme.amber)
            Text("تعذّر التشغيل")
                .font(.headline)
                .foregroundColor(.white)
            Text(message)
                .font(.subheadline)
                .foregroundColor(.white.opacity(0.8))
                .multilineTextAlignment(.center)
            VStack(spacing: 10) {
                Button("إعادة المحاولة") {
                    loadCurrentEngine(seekTo: item.isLive ? nil : currentTime)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .frame(maxWidth: .infinity, minHeight: 44)
                Button(engine == .vlc ? "جرّب مشغّل آبل" : "جرّب VLC") {
                    switchEngine(engine == .vlc ? .apple : .vlc)
                }
                .buttonStyle(.bordered)
                .tint(.white)
                .frame(maxWidth: .infinity, minHeight: 44)
                Button("إغلاق") { dismiss() }
                    .buttonStyle(.bordered)
                    .tint(.white)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .frame(maxWidth: 320)
        }
        .padding(24)
        .background(Color.black.opacity(0.85))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .padding(24)
    }

    // MARK: دورة الحياة والتشغيل

    private func start() {
        guard !started else { return }
        started = true
        if let override = store.pendingEngineOverride {
            engine = override
            store.pendingEngineOverride = nil
        } else {
            engine = EngineKind(rawValue: pictureEngineRaw) ?? .vlc
        }
        audioDelay = store.audioDelay(forChannelKey: item.ref.stableKey)
        configureAudioSession()
        wireCallbacks()
        loadCurrentEngine(seekTo: item.isLive ? nil : (item.resumePosition > 5 ? item.resumePosition : nil))
        startPolling()
        scheduleControlsHide()
        Task { await loadEPG() }
        ProblemLog.shared.log(
            "مشغّل",
            "بدأ \(item.isLive ? "بث حي" : "فيديو") بمحرك \(engine.title) من \(item.streamURL.host ?? "مصدر")"
        )
    }

    private func teardown() {
        controlsTask?.cancel()
        loadingTimeoutTask?.cancel()
        loadingTimeoutTask = nil
        pollTimer?.invalidate()
        pollTimer = nil
        saveProgress()
        commentary.stop()
        miniVLC.stop()
        vlc.stop()
        apple.stop()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        if isLandscape {
            requestOrientation(.portrait)
        }
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: item.title,
            MPNowPlayingInfoPropertyIsLiveStream: item.isLive
        ]
    }

    private func wireCallbacks() {
        vlc.onReady = { handleReady() }
        vlc.onFailure = { handleFailure() }
        vlc.onBuffering = {
            if errorMessage == nil { isBuffering = true }
        }
        apple.onReady = { handleReady() }
        apple.onFailure = { handleFailure() }
        apple.onBuffering = {
            if errorMessage == nil { isBuffering = true }
        }
        miniVLC.onFailure = {
            miniError = "تعذّر تشغيل المصغّرة."
        }
        miniVLC.onReady = {
            miniError = nil
        }
    }

    private func loadCurrentEngine(seekTo position: Double?) {
        errorMessage = nil
        isBuffering = true
        showControls = true
        hasStartedPlaying = false
        lastObservedTime = position ?? 0
        pendingSeek = position
        startLoadingTimeout()
        switch engine {
        case .vlc:
            apple.stop()
            vlc.load(url: item.streamURL, isVideo: true, bufferSeconds: bufferSeconds)
            vlc.setAudioDelay(seconds: audioDelay)
            applyMainVolume()
            vlc.play()
        case .apple:
            vlc.stop()
            apple.load(url: item.streamURL)
            applyMainVolume()
            apple.play()
        }
        isPlaying = true
    }

    private func handleReady() {
        hasStartedPlaying = true
        loadingTimeoutTask?.cancel()
        loadingTimeoutTask = nil
        isBuffering = false
        errorMessage = nil
        if let pendingSeek, pendingSeek > 0, !item.isLive {
            seek(to: pendingSeek)
        }
        pendingSeek = nil
        if rate != 1 {
            setRate(rate)
        }
        scheduleControlsHide()
    }

    /// مهلة تحميل أولى: لا يبقى المستخدم أمام مؤشر تحميل أبدي.
    /// بعد ٢٥ ثانية بلا تشغيل فعلي ننتقل لحالة خطأ فيها إعادة
    /// وتبديل محرك وإغلاق.
    private func startLoadingTimeout() {
        loadingTimeoutTask?.cancel()
        loadingTimeoutTask = Task {
            try? await Task.sleep(nanoseconds: 25_000_000_000)
            guard !Task.isCancelled, !hasStartedPlaying, errorMessage == nil else { return }
            isBuffering = false
            isPlaying = false
            showControls = true
            errorMessage = "طال التحميل دون أن يبدأ التشغيل. جرّب إعادة المحاولة أو المحرك الآخر، وتأكد أن اشتراكك لا يعمل على جهاز آخر باتصال واحد."
            ProblemLog.shared.log(
                "مشغّل",
                "انتهت مهلة التحميل (٢٥ ثانية) بمحرك \(engine.title) من \(item.streamURL.host ?? "مصدر")"
            )
        }
    }

    private func handleFailure() {
        loadingTimeoutTask?.cancel()
        loadingTimeoutTask = nil
        isBuffering = false
        isPlaying = false
        showControls = true
        errorMessage = "رفض المصدر التشغيل أو انقطع الاتصال. جرّب إعادة المحاولة أو المحرك الآخر، وتأكد أن اشتراكك لا يعمل على جهاز آخر باتصال واحد."
    }

    private func switchEngine(_ newEngine: EngineKind) {
        guard newEngine != engine else { return }
        let position = item.isLive ? nil : currentTime
        engine = newEngine
        loadCurrentEngine(seekTo: position)
        ProblemLog.shared.log("مشغّل", "بُدّل المحرك إلى \(newEngine.title)")
    }

    private func togglePlay() {
        if isPlaying {
            switch engine {
            case .vlc: vlc.pause()
            case .apple: apple.pause()
            }
            isPlaying = false
        } else {
            switch engine {
            case .vlc: vlc.play()
            case .apple: apple.play()
            }
            isPlaying = true
        }
        scheduleControlsHide()
    }

    private func seek(to seconds: Double) {
        guard !item.isLive else { return }
        switch engine {
        case .vlc: vlc.seek(to: seconds)
        case .apple: apple.seek(to: seconds)
        }
        currentTime = seconds
    }

    private func setRate(_ value: Float) {
        rate = value
        switch engine {
        case .vlc: vlc.setRate(value)
        case .apple: apple.setRate(value)
        }
    }

    private func setAudioDelay(_ seconds: Double) {
        audioDelay = min(max(seconds, -15), 15)
        store.setAudioDelay(audioDelay, forChannelKey: item.ref.stableKey)
        if engine == .vlc {
            vlc.setAudioDelay(seconds: audioDelay)
        }
    }

    private func applyMainVolume() {
        let muted = commentary.isActive || miniRef != nil
        let volume = muted ? 0.0 : 1.0
        vlc.setVolume(volume)
        apple.setVolume(volume)
    }

    // MARK: التعليق والمصغّرة

    private func startCommentary(_ source: CommentarySource) {
        let pairKey = "\(item.ref.stableKey)|\(source.id)"
        let saved = store.savedBalance(pairKey: pairKey)
        commentary.start(
            source: source,
            engine: EngineKind(rawValue: audioEngineRaw) ?? .vlc,
            bufferSeconds: bufferSeconds,
            restoreOffset: saved
        )
        applyMainVolume()
        showControls = true
        scheduleControlsHide()
    }

    private func stopCommentary() {
        commentary.stop()
        applyMainVolume()
    }

    private func startMini(ref: PlayableRef) {
        guard let url = store.resolveURL(for: ref) else {
            miniError = "تعذّر بناء رابط المصغّرة."
            return
        }
        miniRef = ref
        miniError = nil
        miniVLC.load(url: url, isVideo: true, bufferSeconds: bufferSeconds)
        miniVLC.setVolume(1)
        miniVLC.play()
        applyMainVolume()
    }

    private func stopMini() {
        miniVLC.stop()
        miniRef = nil
        miniError = nil
        applyMainVolume()
    }

    // MARK: متابعة دورية

    private func startPolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            Task { @MainActor in
                poll()
            }
        }
    }

    private func poll() {
        let observedTime: Double
        let observedDuration: Double
        let observedPlaying: Bool
        let engineBuffering: Bool
        switch engine {
        case .vlc:
            guard vlc.isLoaded else { return }
            observedTime = vlc.currentTime
            observedDuration = vlc.duration
            observedPlaying = vlc.isPlaying
            engineBuffering = vlc.state == .buffering || vlc.state == .opening
        case .apple:
            guard apple.isLoaded else { return }
            observedTime = apple.currentTime
            observedDuration = apple.duration
            observedPlaying = apple.isPlaying
            engineBuffering = apple.player?.timeControlStatus == .waitingToPlayAtSpecifiedRate
        }
        currentTime = observedTime
        duration = observedDuration
        isPlaying = observedPlaying

        // الوقت المتقدم دليل تشغيل حتى لو بقيت حالة المحرك
        // «تخزين مؤقت»؛ لا نعيد إظهار المؤشر فوق صورة تعمل.
        let timeAdvancing = observedTime > lastObservedTime + 0.25
        if timeAdvancing {
            lastObservedTime = observedTime
        }
        if observedPlaying || timeAdvancing {
            if !hasStartedPlaying {
                handleReady()
            }
            isBuffering = false
        } else if engineBuffering && errorMessage == nil {
            isBuffering = true
            showControls = true
            controlsTask?.cancel()
        }
        if !item.isLive, Date().timeIntervalSince(lastProgressSave) > 10 {
            saveProgress()
        }
    }

    private func saveProgress() {
        guard !item.isLive, currentTime > 0 else { return }
        lastProgressSave = Date()
        store.recordProgress(ref: item.ref, position: currentTime, duration: duration)
    }

    private func toggleControls() {
        if showControls {
            // لا إخفاء أثناء التحميل أو الخطأ أو الإيقاف المؤقت:
            // المستخدم يحتاج الإغلاق وتبديل المحرك في هذه الحالات.
            guard isPlaying, !isBuffering, errorMessage == nil else { return }
            controlsTask?.cancel()
            withAnimation { showControls = false }
        } else {
            withAnimation { showControls = true }
            scheduleControlsHide()
        }
    }

    private func scheduleControlsHide() {
        controlsTask?.cancel()
        guard showControls, isPlaying, !isBuffering, errorMessage == nil else { return }
        controlsTask = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled, isPlaying, !isBuffering, errorMessage == nil else { return }
            withAnimation { showControls = false }
        }
    }

    private func toggleOrientation() {
        isLandscape.toggle()
        requestOrientation(isLandscape ? .landscapeRight : .portrait)
    }

    private func requestOrientation(_ orientations: UIInterfaceOrientationMask) {
        guard let scene = UIApplication.shared.connectedScenes
            .first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene
        else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientations)) { _ in }
    }

    private func loadEPG() async {
        guard item.isLive,
              let playlistID = item.ref.playlistID,
              let playlist = store.playlists.first(where: { $0.id == playlistID }),
              playlist.kind == .xtream else { return }
        let client = store.xtreamClient(for: playlist)
        if let entries = try? await client.shortEPG(streamID: item.ref.remoteID) {
            epgEntries = entries
        }
    }
}

// MARK: - اختيار مصدر التعليق

/// اختيار التعليق: قناة من أي قائمة، رابط مباشر، أو ملف صوتي.
/// مع تحذير الاتصال الواحد عند تطابق حساب الصورة والتعليق.
struct CommentaryPickerView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    var pictureRef: PlayableRef
    var onPick: (CommentarySource) -> Void

    @State private var mode = 0
    @State private var selectedPlaylistID: UUID?
    @State private var channels: [Channel] = []
    @State private var displayedChannels: [Channel] = []
    @State private var query = ""
    @State private var state: LoadState = .idle
    @State private var directTitle = ""
    @State private var directURL = ""
    @State private var showingAudioImporter = false
    @State private var importError: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("المصدر", selection: $mode) {
                    Text("قناة").tag(0)
                    Text("رابط مباشر").tag(1)
                    Text("ملف صوتي").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(16)

                switch mode {
                case 0:
                    channelPicker
                case 1:
                    directForm
                default:
                    fileForm
                }
            }
            .background(Theme.background)
            .navigationTitle("التعليق العربي")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("إلغاء") { dismiss() }
                }
            }
            .onAppear {
                if selectedPlaylistID == nil {
                    selectedPlaylistID = store.activePlaylistID ?? store.playlists.first?.id
                }
                Task { await loadChannels() }
            }
            .onChange(of: selectedPlaylistID) { _, _ in
                Task { await loadChannels() }
            }
            .onChange(of: query) { _, _ in recompute() }
            .fileImporter(
                isPresented: $showingAudioImporter,
                allowedContentTypes: Self.audioTypes,
                allowsMultipleSelection: false
            ) { result in
                importAudio(result)
            }
        }
    }

    private static var audioTypes: [UTType] {
        var types: [UTType] = [.audio, .movie]
        for ext in ["mp3", "m4a", "aac", "wav", "ogg", "opus", "ts", "m3u8"] {
            if let type = UTType(filenameExtension: ext) {
                types.append(type)
            }
        }
        return types
    }

    private var channelPicker: some View {
        VStack(spacing: 0) {
            if store.playlists.isEmpty {
                StateView(
                    icon: "tv.slash",
                    title: "لا قوائم",
                    message: "أضف قائمة أولاً، أو استخدم رابطاً مباشراً أو ملفاً صوتياً.",
                    retryTitle: nil,
                    retry: nil
                )
                Spacer()
            } else {
                Picker("القائمة", selection: $selectedPlaylistID) {
                    ForEach(store.playlists) { playlist in
                        Text(playlist.name).tag(Optional(playlist.id))
                    }
                }
                .padding(.horizontal, 16)
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(Theme.textSecondary)
                    TextField("ابحث عن قناة التعليق…", text: $query)
                        .textFieldStyle(.plain)
                        .foregroundColor(Theme.textPrimary)
                        .autocorrectionDisabled()
                }
                .padding(10)
                .background(Theme.surface)
                .clipShape(RoundedRectangle(cornerRadius: Theme.corner))
                .padding(16)

                switch state {
                case .idle, .loading:
                    LoadingView(title: "جارٍ تحميل القنوات…")
                    Spacer()
                case .failed(let message):
                    StateView(
                        icon: "exclamationmark.triangle.fill",
                        title: "تعذّر تحميل القنوات",
                        message: message,
                        retryTitle: "إعادة المحاولة",
                        retry: { Task { await loadChannels() } }
                    )
                    Spacer()
                case .loaded:
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(displayedChannels) { channel in
                                Button {
                                    pick(channel: channel)
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        ChannelRow(
                                            channel: channel,
                                            isFavorite: store.isFavorite(key: channel.key),
                                            epgNow: nil,
                                            epgNext: nil
                                        )
                                        if store.sameXtreamAccount(pictureRef, store.ref(for: channel)) {
                                            Label(
                                                "نفس اشتراك الصورة: قد يُحسب اتصالاً ثانياً",
                                                systemImage: "exclamationmark.triangle.fill"
                                            )
                                            .font(.caption2)
                                            .foregroundColor(Theme.amber)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                                Divider().background(Theme.surface)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
            }
        }
    }

    private var directForm: some View {
        Form {
            Section("رابط صوتية مباشر") {
                TextField("اسم الصوتية", text: $directTitle)
                TextField("رابط البث أو الملف الصوتي", text: $directURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .environment(\.layoutDirection, .leftToRight)
            }
            Section {
                Button("بدء التعليق") {
                    pickDirect()
                }
                .disabled(URL(string: directURL.trimmingCharacters(in: .whitespaces)) == nil)
            } footer: {
                Text("الصورة تستمر أثناء تحميل التعليق، وصوت القناة يُكتم تلقائياً.")
            }
        }
        .scrollContentBackground(.hidden)
    }

    private var fileForm: some View {
        VStack(spacing: 16) {
            StateView(
                icon: "waveform",
                title: "ملف صوتي من جهازك",
                message: "اختر ملف تعليق صوتي (MP3 أو M4A أو AAC وغيرها). يُنسخ داخل التطبيق ويعمل فوق الصورة مع إزاحة ±١/٥/١٠ ثوانٍ.",
                retryTitle: "اختيار ملف صوتي",
                retry: { showingAudioImporter = true }
            )
            if let importError {
                Text(importError)
                    .foregroundColor(Theme.danger)
                    .font(.subheadline)
            }
            Spacer()
        }
        .padding(16)
    }

    private func loadChannels() async {
        guard let selectedPlaylistID,
              let playlist = store.playlists.first(where: { $0.id == selectedPlaylistID })
        else { return }
        state = .loading
        do {
            channels = try await store.loadLiveChannels(for: playlist)
            recompute()
            state = .loaded
        } catch {
            state = .failed(
                (error as? LocalizedError)?.errorDescription ?? "تعذّر تحميل القنوات."
            )
        }
    }

    private func recompute() {
        let normalized = ArabicSearch.normalize(query)
        if normalized.isEmpty {
            displayedChannels = Array(channels.prefix(200))
        } else {
            displayedChannels = Array(channels.filter {
                ArabicSearch.matches(
                    normalizedName: $0.normalizedName,
                    normalizedQuery: normalized
                )
            }.prefix(200))
        }
    }

    private func pick(channel: Channel) {
        let ref = store.ref(for: channel)
        guard let url = store.resolveURL(for: ref) else { return }
        onPick(CommentarySource(
            id: ref.stableKey,
            title: channel.name,
            ref: ref,
            streamURL: url,
            isFile: false
        ))
        dismiss()
    }

    private func pickDirect() {
        let urlText = directURL.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: urlText) else { return }
        let title = directTitle.trimmingCharacters(in: .whitespaces)
        let ref = PlayableRef(
            kind: .direct,
            playlistID: nil,
            remoteID: urlText,
            containerExtension: "",
            directURL: urlText,
            title: title.isEmpty ? "صوتية مباشرة" : title,
            subtitle: "تعليق",
            imageURL: nil
        )
        onPick(CommentarySource(
            id: ref.stableKey,
            title: ref.title,
            ref: ref,
            streamURL: url,
            isFile: false
        ))
        dismiss()
    }

    private func importAudio(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else {
            importError = "تعذّر اختيار الملف."
            return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let ext = url.pathExtension.isEmpty ? "mp3" : url.pathExtension
            let fileName = "commentary-\(UUID().uuidString).\(ext)"
            let destination = AppStore.documentsURL(fileName)
            try FileManager.default.copyItem(at: url, to: destination)
            let title = url.deletingPathExtension().lastPathComponent
            let ref = PlayableRef(
                kind: .direct,
                playlistID: nil,
                remoteID: fileName,
                containerExtension: ext,
                directURL: destination.absoluteString,
                title: title,
                subtitle: "تعليق من ملف",
                imageURL: nil
            )
            onPick(CommentarySource(
                id: ref.stableKey,
                title: title,
                ref: ref,
                streamURL: destination,
                isFile: true
            ))
            dismiss()
        } catch {
            importError = "تعذّرت قراءة الملف الصوتي."
        }
    }
}
