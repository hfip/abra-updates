import AVFoundation
import AVKit
import Foundation
import MobileVLCKit
import SwiftUI
import UIKit

/// محرك التشغيل المختار. الصورة والصوت (التعليق) لكل منهما
/// إعداد مستقل في الإعدادات، ويمكن التبديل داخل المشغّل.
enum EngineKind: String, CaseIterable, Identifiable {
    case vlc
    case apple

    var id: String { rawValue }
    var title: String {
        switch self {
        case .vlc: return "VLC"
        case .apple: return "مشغّل آبل"
        }
    }
}

struct TrackOption: Identifiable, Equatable {
    var id: Int32
    var name: String
}

// MARK: - غلاف VLC

/// غلاف VLCMediaPlayer واحد. البناء كسول عند أول تشغيل فعلي،
/// وربط سطح العرض يحدث عند دخول السطح النافذة وعند أول تخطيط
/// بحجم حقيقي مع إعادة ربط قسرية — الربط بإطار صفري هو سبب
/// «صوت بلا صورة» المعروف عند دخول ملء الشاشة.
@MainActor
final class VLCPlayerWrapper: NSObject {
    private var player: VLCMediaPlayer?
    private weak var pendingDrawable: UIView?
    private var pendingVolume: Double?
    private var pendingAudioDelay: Double = 0

    var onReady: (() -> Void)?
    var onFailure: (() -> Void)?
    var onBuffering: (() -> Void)?

    private(set) var isLoaded = false
    private var didReportReady = false
    private var didReportFailure = false
    private var readinessTimer: Timer?
    private var loadedURL: URL?
    /// نية التشغيل: إن طُلب التشغيل قبل ربط سطح العرض (تبديل
    /// محرك مثلاً) يُعاد إطلاقه فور الربط بدل بقاء التحميل معلقاً.
    private var wantsPlay = false
    private var lastLoggedState: VLCMediaPlayerState?

    var isPlaying: Bool { player?.isPlaying ?? false }
    var state: VLCMediaPlayerState { player?.state ?? .stopped }

    var currentTime: Double {
        guard let player else { return 0 }
        return max(Double(player.time.intValue) / 1000.0, 0)
    }

    var duration: Double {
        guard let length = player?.media?.length else { return 0 }
        return max(Double(length.intValue) / 1000.0, 0)
    }

    private func ensurePlayer() -> VLCMediaPlayer {
        if let player { return player }
        let created = VLCMediaPlayer()
        created.delegate = self
        player = created
        if let pendingDrawable {
            created.drawable = pendingDrawable
        }
        if let pendingVolume {
            applyVolume(pendingVolume, to: created)
        }
        return created
    }

    func load(url: URL, isVideo: Bool, bufferSeconds: Double) {
        stop()
        didReportReady = false
        didReportFailure = false
        loadedURL = url
        let player = ensurePlayer()
        let media = VLCMedia(url: url)
        let caching = Int32(max(bufferSeconds, 0.3) * 1000)
        var options: [String: Any] = [
            "network-caching": caching,
            "live-caching": caching,
            "clock-jitter": 0,
            "clock-synchro": 0,
            "http-reconnect": true
        ]
        if !isVideo {
            options["no-video"] = true
        }
        media.addOptions(options)
        player.media = media
        isLoaded = true
        lastLoggedState = nil
        ProblemLog.shared.log(
            "VLC",
            "تحميل من \(url.host ?? "مصدر") بذاكرة مؤقتة \(caching)ms وسطح \(pendingDrawable == nil ? "غير مربوط بعد" : "مربوط")"
        )
        startReadinessTimer()
    }

    func play() {
        guard isLoaded else { return }
        wantsPlay = true
        try? AVAudioSession.sharedInstance().setActive(true)
        ensurePlayer().play()
        applyPendingAudioDelay()
    }

    func pause() {
        wantsPlay = false
        if let player, player.isPlaying { player.pause() }
    }

    func stop() {
        wantsPlay = false
        stopReadinessTimer()
        if let player, isLoaded || player.media != nil {
            player.stop()
            player.media = nil
        }
        isLoaded = false
        loadedURL = nil
    }

    func seek(to seconds: Double) {
        guard let player, isLoaded else { return }
        player.time = VLCTime(int: Int32(max(seconds, 0) * 1000))
    }

    func setRate(_ rate: Float) {
        player?.rate = rate
    }

    func setVolume(_ value: Double) {
        let clamped = min(max(value, 0), 1)
        pendingVolume = clamped
        if let player {
            applyVolume(clamped, to: player)
        }
    }

    private func applyVolume(_ value: Double, to player: VLCMediaPlayer) {
        player.audio?.volume = Int32((value * 100).rounded())
    }

    /// تأخير صوت القناة نفسها بالثواني (موجب = الصوت متأخر
    /// عن الصورة). وحدة VLCKit هي الميكروثانية.
    func setAudioDelay(seconds: Double) {
        pendingAudioDelay = seconds
        applyPendingAudioDelay()
    }

    private func applyPendingAudioDelay() {
        guard let player, isLoaded else { return }
        player.currentAudioPlaybackDelay = Int(pendingAudioDelay * 1_000_000)
    }

    // MARK: المسارات

    var audioTracks: [TrackOption] {
        guard let player else { return [] }
        let names = (player.audioTrackNames as? [String]) ?? []
        let indexes = (player.audioTrackIndexes as? [NSNumber]) ?? []
        return zip(indexes, names).map {
            TrackOption(id: $0.int32Value, name: $1)
        }
    }

    var subtitleTracks: [TrackOption] {
        guard let player else { return [] }
        let names = (player.videoSubTitlesNames as? [String]) ?? []
        let indexes = (player.videoSubTitlesIndexes as? [NSNumber]) ?? []
        return zip(indexes, names).map {
            TrackOption(id: $0.int32Value, name: $1)
        }
    }

    var currentAudioTrack: Int32 { player?.currentAudioTrackIndex ?? -1 }
    var currentSubtitleTrack: Int32 { player?.currentVideoSubTitleIndex ?? -1 }

    func selectAudioTrack(_ id: Int32) {
        player?.currentAudioTrackIndex = id
    }

    func selectSubtitleTrack(_ id: Int32) {
        player?.currentVideoSubTitleIndex = id
    }

    // MARK: سطح العرض

    func attach(to view: UIView?, force: Bool = false) {
        pendingDrawable = view
        guard let player else { return }
        if force || (player.drawable as? UIView) !== view {
            if force, view != nil {
                player.drawable = nil
            }
            player.drawable = view
            if let view {
                ProblemLog.shared.log(
                    "VLC",
                    "رُبط سطح العرض \(Int(view.bounds.width))×\(Int(view.bounds.height))"
                )
            }
        }
        // التشغيل طُلب قبل الربط أو توقف بسببه: أعد إطلاقه الآن.
        if wantsPlay, isLoaded, view != nil, !player.isPlaying {
            player.play()
            applyPendingAudioDelay()
        }
    }

    /// فصل السطح فقط إن كان هو الحالي، حتى لا يسرق سطح يُفكَّك
    /// مخرجَ السطح الذي حل محله (ملء الشاشة/المصغّرة).
    func detach(from view: UIView) {
        if pendingDrawable === view {
            pendingDrawable = nil
        }
        if let player, (player.drawable as? UIView) === view {
            player.drawable = nil
        }
    }

    // MARK: الجاهزية والفشل

    private func startReadinessTimer() {
        readinessTimer?.invalidate()
        readinessTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkReadiness()
            }
        }
    }

    private func stopReadinessTimer() {
        readinessTimer?.invalidate()
        readinessTimer = nil
    }

    private func checkReadiness() {
        guard isLoaded, !didReportReady, !didReportFailure, let player else { return }
        if player.isPlaying || player.state == .playing || player.time.intValue > 0 {
            didReportReady = true
            stopReadinessTimer()
            applyPendingAudioDelay()
            onReady?()
        }
    }

    private func reportFailure() {
        guard isLoaded, !didReportFailure else { return }
        didReportFailure = true
        stopReadinessTimer()
        if let loadedURL {
            ProblemLog.shared.log(
                "VLC",
                "فشل التشغيل من \(loadedURL.host ?? "مصدر غير معروف")"
            )
        }
        onFailure?()
    }

    fileprivate func handleStateChanged() {
        guard isLoaded, let player else { return }
        if lastLoggedState != player.state {
            lastLoggedState = player.state
            ProblemLog.shared.log("VLC", "الحالة: \(player.state.rawValue)")
        }
        switch player.state {
        case .playing:
            checkReadiness()
        case .buffering, .opening:
            onBuffering?()
            checkReadiness()
        case .error:
            reportFailure()
        case .ended:
            // بث حي ينتهي وحده = انقطاع؛ فيديو عند الطلب انتهى طبيعياً
            // يعالجه المشغّل من المدة والموضع، فلا نعلنه فشلاً هنا
            // إلا إذا لم يتقدم الوقت أصلاً.
            if player.time.intValue <= 0 {
                reportFailure()
            }
        default:
            checkReadiness()
        }
    }
}

extension VLCPlayerWrapper: VLCMediaPlayerDelegate {
    nonisolated func mediaPlayerStateChanged(_ aNotification: Notification) {
        Task { @MainActor [weak self] in
            self?.handleStateChanged()
        }
    }

    nonisolated func mediaPlayerTimeChanged(_ aNotification: Notification) {
        Task { @MainActor [weak self] in
            self?.checkReadiness()
        }
    }
}

// MARK: - غلاف مشغّل آبل

@MainActor
final class AVPlayerWrapper: NSObject {
    private(set) var player: AVPlayer?
    private var statusObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private var loadedURL: URL?

    var onReady: (() -> Void)?
    var onFailure: (() -> Void)?
    var onBuffering: (() -> Void)?

    private(set) var isLoaded = false
    private var didReportReady = false
    private var didReportFailure = false

    var isPlaying: Bool {
        player?.timeControlStatus == .playing
    }

    var currentTime: Double {
        guard let time = player?.currentTime() else { return 0 }
        let seconds = CMTimeGetSeconds(time)
        return seconds.isFinite ? max(seconds, 0) : 0
    }

    var duration: Double {
        guard let duration = player?.currentItem?.duration else { return 0 }
        let seconds = CMTimeGetSeconds(duration)
        return seconds.isFinite ? max(seconds, 0) : 0
    }

    func load(url: URL) {
        stop()
        didReportReady = false
        didReportFailure = false
        loadedURL = url
        let item = AVPlayerItem(url: url)
        let created = AVPlayer(playerItem: item)
        created.automaticallyWaitsToMinimizeStalling = true
        player = created
        isLoaded = true

        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch item.status {
                case .readyToPlay:
                    if !self.didReportReady {
                        self.didReportReady = true
                        self.onReady?()
                    }
                case .failed:
                    self.reportFailure()
                default:
                    break
                }
            }
        }
        timeControlObservation = created.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if player.timeControlStatus == .waitingToPlayAtSpecifiedRate {
                    self.onBuffering?()
                }
            }
        }
    }

    private func reportFailure() {
        guard isLoaded, !didReportFailure else { return }
        didReportFailure = true
        if let loadedURL {
            ProblemLog.shared.log(
                "آبل",
                "فشل التشغيل من \(loadedURL.host ?? "مصدر غير معروف")"
            )
        }
        onFailure?()
    }

    func play() {
        guard isLoaded else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        player?.play()
    }

    func pause() {
        player?.pause()
    }

    func stop() {
        statusObservation?.invalidate()
        timeControlObservation?.invalidate()
        statusObservation = nil
        timeControlObservation = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        isLoaded = false
        loadedURL = nil
    }

    func seek(to seconds: Double) {
        let time = CMTime(seconds: max(seconds, 0), preferredTimescale: 600)
        player?.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func setRate(_ rate: Float) {
        player?.rate = rate
    }

    func setVolume(_ value: Double) {
        player?.volume = Float(min(max(value, 0), 1))
        player?.isMuted = value <= 0
    }

    // MARK: مسارات آبل

    func mediaOptions(group: AVMediaCharacteristic) -> [TrackOption] {
        guard let item = player?.currentItem,
              let selectionGroup = item.asset.mediaSelectionGroup(forMediaCharacteristic: group)
        else { return [] }
        return selectionGroup.options.enumerated().map { index, option in
            TrackOption(id: Int32(index), name: option.displayName)
        }
    }

    func selectMediaOption(group: AVMediaCharacteristic, index: Int32) {
        guard let item = player?.currentItem,
              let selectionGroup = item.asset.mediaSelectionGroup(forMediaCharacteristic: group)
        else { return }
        if index < 0 {
            item.select(nil, in: selectionGroup)
        } else if selectionGroup.options.indices.contains(Int(index)) {
            item.select(selectionGroup.options[Int(index)], in: selectionGroup)
        }
    }
}

// MARK: - أسطح الفيديو

/// سطح VLC: الربط عند دخول النافذة وعند أول حجم حقيقي، مع
/// إعادة ربط قسرية، وفصل آمن عند التفكيك.
final class VLCSurfaceUIView: UIView {
    var onReadyToAttach: ((UIView) -> Void)?
    private var didAttachAtRealSize = false

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil, bounds.width > 1, bounds.height > 1 {
            didAttachAtRealSize = true
            onReadyToAttach?(self)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if window != nil, bounds.width > 1, bounds.height > 1, !didAttachAtRealSize {
            didAttachAtRealSize = true
            onReadyToAttach?(self)
        }
    }
}

struct VLCVideoSurface: UIViewRepresentable {
    let wrapper: VLCPlayerWrapper

    final class Coordinator {
        var wrapper: VLCPlayerWrapper?
    }

    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator()
        coordinator.wrapper = wrapper
        return coordinator
    }

    func makeUIView(context: Context) -> VLCSurfaceUIView {
        let view = VLCSurfaceUIView()
        view.backgroundColor = .black
        view.clipsToBounds = true
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.onReadyToAttach = { [weak wrapper] surface in
            wrapper?.attach(to: surface, force: true)
        }
        wrapper.attach(to: view)
        return view
    }

    func updateUIView(_ uiView: VLCSurfaceUIView, context: Context) {
        if uiView.window != nil, uiView.bounds.width > 1 {
            wrapper.attach(to: uiView)
        }
    }

    static func dismantleUIView(_ uiView: VLCSurfaceUIView, coordinator: Coordinator) {
        uiView.onReadyToAttach = nil
        coordinator.wrapper?.detach(from: uiView)
    }
}

/// سطح مشغّل آبل مع صورة داخل صورة.
final class AVSurfaceUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer {
        // layerClass مضمون من التعريف أعلاه.
        layer as! AVPlayerLayer
    }
    var pipController: AVPictureInPictureController?

    func configure(player: AVPlayer?, gravity: AVLayerVideoGravity) {
        playerLayer.player = player
        playerLayer.videoGravity = gravity
        if pipController == nil,
           AVPictureInPictureController.isPictureInPictureSupported() {
            pipController = AVPictureInPictureController(playerLayer: playerLayer)
            pipController?.canStartPictureInPictureAutomaticallyFromInline = true
        }
    }

    func startPiP() {
        if pipController?.isPictureInPicturePossible == true {
            pipController?.startPictureInPicture()
        }
    }
}

struct AVVideoSurface: UIViewRepresentable {
    let wrapper: AVPlayerWrapper
    var gravity: AVLayerVideoGravity = .resizeAspect
    /// يُستدعى عند إنشاء السطح ليحتفظ المشغّل بمرجع PiP.
    var onSurfaceReady: ((AVSurfaceUIView) -> Void)?

    func makeUIView(context: Context) -> AVSurfaceUIView {
        let view = AVSurfaceUIView()
        view.backgroundColor = .black
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.configure(player: wrapper.player, gravity: gravity)
        onSurfaceReady?(view)
        return view
    }

    func updateUIView(_ uiView: AVSurfaceUIView, context: Context) {
        uiView.configure(player: wrapper.player, gravity: gravity)
    }
}
