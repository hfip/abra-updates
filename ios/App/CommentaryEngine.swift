import Combine
import Foundation

/// مصدر تعليق اختاره المستخدم: قناة من أي قائمة، رابط مباشر،
/// أو ملف صوتي مستورد.
struct CommentarySource: Identifiable, Equatable {
    var id: String
    var title: String
    var ref: PlayableRef
    var streamURL: URL
    var isFile: Bool
}

/// محرك التعليق العربي فوق الصورة. مشغّل ثانٍ مستقل تماماً:
/// تحميله أو فشله لا يوقف الصورة أبداً. الإزاحة بالثواني:
/// التأخير يُنفَّذ بإيقاف مؤقت ثم استئناف (موثوق مع البث الحي)،
/// والتقديم بتقديم موضع التعليق. مجموع الإزاحة هو «الموازنة»
/// القابلة للحفظ لكل زوج صورة+تعليق.
@MainActor
final class CommentaryEngine: ObservableObject {
    @Published private(set) var source: CommentarySource?
    @Published private(set) var isActive = false
    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = false
    @Published private(set) var errorMessage: String?
    /// مجموع إزاحة التعليق بالثواني: موجب = التعليق متأخر
    /// عمداً عن الصورة، سالب = مقدَّم.
    @Published private(set) var offsetSeconds: Double = 0
    @Published private(set) var engine: EngineKind = .vlc

    private let vlc = VLCPlayerWrapper()
    private let apple = AVPlayerWrapper()
    private var resumeTask: Task<Void, Never>?
    private var userPaused = false
    private var bufferSeconds: Double = 1.0
    private var pendingRestoreOffset: Double?

    var pairKey: String? {
        guard let source else { return nil }
        return source.id
    }

    func start(
        source: CommentarySource,
        engine: EngineKind,
        bufferSeconds: Double,
        restoreOffset: Double?
    ) {
        stop()
        self.source = source
        self.engine = engine
        self.bufferSeconds = bufferSeconds
        isActive = true
        isBuffering = true
        errorMessage = nil
        offsetSeconds = 0
        userPaused = false
        pendingRestoreOffset = restoreOffset

        vlc.onReady = { [weak self] in self?.handleReady() }
        vlc.onFailure = { [weak self] in self?.handleFailure() }
        vlc.onBuffering = { [weak self] in
            if self?.isActive == true { self?.isBuffering = true }
        }
        apple.onReady = { [weak self] in self?.handleReady() }
        apple.onFailure = { [weak self] in self?.handleFailure() }
        apple.onBuffering = { [weak self] in
            if self?.isActive == true { self?.isBuffering = true }
        }

        switch engine {
        case .vlc:
            vlc.load(url: source.streamURL, isVideo: false, bufferSeconds: bufferSeconds)
            vlc.setVolume(1)
            vlc.play()
        case .apple:
            apple.load(url: source.streamURL)
            apple.setVolume(1)
            apple.play()
        }
        ProblemLog.shared.log(
            "تعليق",
            "بدأ تعليق «\(source.title)» بمحرك \(engine.title) من \(source.streamURL.host ?? "ملف محلي")"
        )
    }

    private func handleReady() {
        guard isActive else { return }
        isBuffering = false
        isPlaying = !userPaused
        if let restore = pendingRestoreOffset, restore != 0 {
            pendingRestoreOffset = nil
            applyShift(seconds: restore, countsAsOffset: true)
            ProblemLog.shared.log("تعليق", "استُعيدت موازنة محفوظة \(restore) ثانية")
        }
    }

    private func handleFailure() {
        guard isActive else { return }
        isBuffering = false
        isPlaying = false
        errorMessage = "تعذّر تشغيل التعليق. الصورة مستمرة؛ جرّب مصدراً آخر أو محركاً آخر."
        ProblemLog.shared.log("تعليق", "فشل مصدر التعليق وبقيت الصورة تعمل")
    }

    func retry() {
        guard let source else { return }
        start(
            source: source,
            engine: engine,
            bufferSeconds: bufferSeconds,
            restoreOffset: offsetSeconds == 0 ? nil : offsetSeconds
        )
    }

    func switchEngine(_ newEngine: EngineKind) {
        guard let source, newEngine != engine else { return }
        start(
            source: source,
            engine: newEngine,
            bufferSeconds: bufferSeconds,
            restoreOffset: offsetSeconds == 0 ? nil : offsetSeconds
        )
    }

    /// إزاحة التعليق: موجب = تأخير، سالب = تقديم.
    func shift(by seconds: Double) {
        guard isActive else { return }
        applyShift(seconds: seconds, countsAsOffset: true)
    }

    private func applyShift(seconds: Double, countsAsOffset: Bool) {
        if countsAsOffset {
            offsetSeconds += seconds
        }
        resumeTask?.cancel()
        if seconds > 0 {
            // تأخير: إيقاف مؤقت ثم استئناف بعد المدة.
            pausePlayers()
            isPlaying = false
            let delay = seconds
            resumeTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard let self, !Task.isCancelled, self.isActive, !self.userPaused else { return }
                self.playPlayers()
                self.isPlaying = true
            }
        } else if seconds < 0 {
            // تقديم: قفز للأمام في التعليق.
            let jump = -seconds
            switch engine {
            case .vlc:
                vlc.seek(to: vlc.currentTime + jump)
            case .apple:
                apple.seek(to: apple.currentTime + jump)
            }
            if !userPaused {
                playPlayers()
                isPlaying = true
            }
        }
    }

    func togglePause() {
        guard isActive else { return }
        if userPaused {
            userPaused = false
            playPlayers()
            isPlaying = true
        } else {
            userPaused = true
            resumeTask?.cancel()
            pausePlayers()
            isPlaying = false
        }
    }

    func stop() {
        resumeTask?.cancel()
        resumeTask = nil
        vlc.stop()
        apple.stop()
        source = nil
        isActive = false
        isPlaying = false
        isBuffering = false
        errorMessage = nil
        offsetSeconds = 0
        userPaused = false
        pendingRestoreOffset = nil
    }

    private func playPlayers() {
        switch engine {
        case .vlc: vlc.play()
        case .apple: apple.play()
        }
    }

    private func pausePlayers() {
        switch engine {
        case .vlc: vlc.pause()
        case .apple: apple.pause()
        }
    }
}
