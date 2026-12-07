// 独立字幕 App 画中画核心：AVPictureInPictureController + AVSampleBufferDisplayLayer
// 将实时通话字幕画成视频帧送入画中画小窗。
// 音频会话固定使用 .playback + .mixWithOthers，不抢占通话语音通道、不打断通话。
import AVFoundation
import AVKit
import Combine
import CoreMedia
import CoreVideo
import Foundation
import SwiftUI
import UIKit

final class SubtitleSampleHostView: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
    var displayLayer: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            SubtitlePiP.shared.hostViewDidMoveToWindow(self)
        }
    }
}

struct PiPHostRepresentable: UIViewRepresentable {
    let shape: SubtitleShape
    let backgroundColor: UIColor

    func makeUIView(context: Context) -> SubtitleSampleHostView {
        let size = shape.hostSize
        let view = SubtitleSampleHostView(frame: CGRect(origin: .zero, size: size))
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.displayLayer.videoGravity = .resizeAspect
        view.displayLayer.backgroundColor = backgroundColor.cgColor
        SubtitlePiP.shared.attachHostView(view)
        return view
    }

    func updateUIView(_ uiView: SubtitleSampleHostView, context: Context) {
        uiView.displayLayer.backgroundColor = backgroundColor.cgColor
    }
}

@MainActor
final class SubtitlePiP: NSObject, ObservableObject, AVPictureInPictureControllerDelegate, AVPictureInPictureSampleBufferPlaybackDelegate {
    static let shared = SubtitlePiP()

    @Published private(set) var isConnected: Bool = false
    @Published private(set) var connectedHostDisplay: String = ""
    @Published private(set) var connectionNotice: String?
    @Published private(set) var isPiPActive: Bool = false
    @Published private(set) var armed: Bool = false
    @Published private(set) var callActive: Bool = false
    @Published private(set) var partner: String?
    @Published private(set) var callStatus: String?
    @Published private(set) var lines: [SubtitleLine] = []
    @Published private(set) var lastUpdatedAt: Date?
    @Published private(set) var statusText: String = "未连接"
    @Published private(set) var appearance: SubtitleAppearance = SubtitleAppearance.load()

    var pipSupported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }
    var isRunning: Bool { isPiPActive || armed }
    var hasPendingImmediateStart: Bool { wantImmediateStart }
    var shapeChangePending: Bool {
        guard isPiPActive, let activeShape = activePiPShape else { return false }
        return activeShape != appearance.shape
    }

    var displayShape: SubtitleShape { activePiPShape ?? appearance.shape }
    private var frameWidth: Int { displayShape.frameWidth }
    private var frameHeight: Int { displayShape.frameHeight }

    private let pollIntervalSeconds: Double = 1.0
    private let postCallAutoStopSeconds: TimeInterval = 3
    private let noCallAutoStopSeconds: TimeInterval = 3 * 60

    private let urlSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 8
        cfg.timeoutIntervalForResource = 12
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: cfg)
    }()

    let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private var config: ConnectionConfig?
    private weak var hostView: SubtitleSampleHostView?
    private var pipController: AVPictureInPictureController?
    private var possibleObs: NSKeyValueObservation?
    private var activePiPShape: SubtitleShape?

    private var wantImmediateStart = false
    private var immediateStartTask: Task<Void, Never>?
    private var immediateStartAttempts = 0
    private var lastStartAttemptAt: Date = .distantPast
    private var pollTask: Task<Void, Never>?
    private var fetchInFlight = false
    private var sessionStartedAt: Date?
    private var sawActiveCall = false
    private var callEndedSince: Date?
    // 长句翻页：最新一句一屏放不下时分页轮流显示
    private var pagingKey: String?
    private var pagingSince = Date()
    private var pageText = ""

    private override init() {
        super.init()
        reloadConfig()

        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            Task { @MainActor [weak self] in
                guard let self, self.armed || self.isPiPActive else { return }
                self.activateAudioSession()
                self.renderCurrentFrame()
            }
        }
        center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.armed || self.isPiPActive else { return }
                self.activateAudioSession()
                self.renderCurrentFrame()
            }
        }
    }

    // MARK: - 外观设置

    func updateAppearance(_ mutate: (inout SubtitleAppearance) -> Void) {
        var next = appearance
        let oldShape = next.shape
        mutate(&next)
        next.fontSize = min(SubtitleAppearance.maxFontSize, max(SubtitleAppearance.minFontSize, next.fontSize))
        next.bgOpacity = min(SubtitleAppearance.maxBgOpacity, max(SubtitleAppearance.minBgOpacity, next.bgOpacity))
        guard next != appearance else { return }

        appearance = next
        appearance.save()
        hostView?.displayLayer.backgroundColor = appearance.effectiveBgUIColor.cgColor

        if next.shape != oldShape && !isPiPActive {
            rebuildPiPControllerForShapeChange()
        } else {
            renderCurrentFrame()
        }
    }

    func resetAppearance() {
        updateAppearance { $0 = .default }
    }

    private func rebuildPiPControllerForShapeChange() {
        guard !isPiPActive else { return }
        if pipController != nil {
            pipController?.canStartPictureInPictureAutomaticallyFromInline = false
            possibleObs = nil
            pipController = nil
            setupPiPControllerIfPossible()
            if armed {
                pipController?.canStartPictureInPictureAutomaticallyFromInline = true
            }
        } else {
            renderCurrentFrame()
        }
    }

    // MARK: - 配置与连接（callsub://connect、手动填写、callsub://start）

    func reloadConfig() {
        config = KeychainStore.load()
        isConnected = config != nil
        connectedHostDisplay = Self.extractHostDisplay(config?.host)
        statusText = isConnected ? "已连接" : "未连接"
    }

    private static func extractHostDisplay(_ rawHost: String?) -> String {
        guard let raw = rawHost?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return ""
        }
        if let host = URL(string: raw)?.host, !host.isEmpty {
            return host
        }
        let stripped = raw
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
        return stripped.split(separator: "/").first.map(String.init) ?? raw
    }

    /// 手动连接服务器；成功返回 nil，失败返回错误说明。
    func connectManually(host rawHost: String, key rawKey: String) -> String? {
        var host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !host.isEmpty else { return "请输入服务器地址" }
        if !host.lowercased().hasPrefix("http://") && !host.lowercased().hasPrefix("https://") {
            host = "https://\(host)"
        }
        guard let parsed = URL(string: host), let hostName = parsed.host, !hostName.isEmpty else {
            return "服务器地址格式不对"
        }
        guard !key.isEmpty else { return "请输入钥匙" }

        guard KeychainStore.save(host: host, key: key) else {
            return "保存连接失败"
        }
        reloadConfig()
        connectionNotice = "已连接"
        statusText = "已连接"
        Task { @MainActor [weak self] in
            await self?.fetchSubtitlesOnce()
        }
        return nil
    }

    func disconnect() {
        stop()
        KeychainStore.clear()
        callActive = false
        partner = nil
        callStatus = nil
        lines = []
        lastUpdatedAt = nil
        connectionNotice = nil
        pagingKey = nil
        pageText = ""
        reloadConfig()
        renderCurrentFrame()
    }

    func handleOpenURL(_ url: URL) {
        guard url.scheme?.lowercased() == "callsub" else { return }
        let action = (url.host ?? "").lowercased()
        let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let items = parts?.queryItems ?? []

        if action == "connect" {
            let host = items.first(where: { $0.name == "host" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let key = items.first(where: { $0.name == "key" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard (host.hasPrefix("https://") || host.hasPrefix("http://")), !key.isEmpty else {
                statusText = "连接链接无效"
                return
            }
            if KeychainStore.save(host: host, key: key) {
                reloadConfig()
                connectionNotice = "已连接"
                statusText = "已连接"
                Task { @MainActor [weak self] in
                    await self?.fetchSubtitlesOnce()
                }
            } else {
                statusText = "保存连接失败"
            }
            return
        }

        if action == "start" {
            guard isConnected else {
                statusText = "未连接，请先连接服务器"
                return
            }
            let startNow = items.first(where: { $0.name == "now" })?.value == "1"
            prepareForAutoStart(startNow: startNow)
        }
    }

    func refreshPreviewIfConnected() {
        guard isConnected else { return }
        Task { @MainActor [weak self] in
            await self?.fetchSubtitlesOnce()
        }
    }

    // MARK: - 画中画控制

    func attachHostView(_ view: SubtitleSampleHostView) {
        guard hostView !== view else { return }
        hostView = view
        pipController = nil
        possibleObs = nil
        setupPiPControllerIfPossible()
        if armed {
            pipController?.canStartPictureInPictureAutomaticallyFromInline = true
            renderCurrentFrame()
            tryImmediateStartIfReady()
        }
    }

    func hostViewDidMoveToWindow(_ view: SubtitleSampleHostView) {
        guard hostView === view else { return }
        setupPiPControllerIfPossible()
        if armed {
            pipController?.canStartPictureInPictureAutomaticallyFromInline = true
            renderCurrentFrame()
            tryImmediateStartIfReady()
        }
    }

    func startFromButton() {
        guard isConnected else {
            statusText = "先连接服务器"
            return
        }
        guard pipSupported else {
            statusText = "当前设备不支持画中画"
            return
        }
        connectionNotice = nil
        prepareForAutoStart(startNow: true)
    }

    /// 准备好画中画并开启切走自动弹小窗（callsub://start?now=1 与按钮共用）。
    func prepareForAutoStart(startNow: Bool = false) {
        guard isConnected, pipSupported else { return }
        armed = true
        sessionStartedAt = Date()
        sawActiveCall = callActive
        callEndedSince = nil
        if startNow { armImmediateStart() }

        activateAudioSession()
        setupPiPControllerIfPossible()
        pipController?.canStartPictureInPictureAutomaticallyFromInline = true
        renderCurrentFrame()
        if startNow { tryImmediateStartIfReady() }

        startPollingIfNeeded()
        Task { @MainActor [weak self] in
            await self?.fetchSubtitlesOnce()
        }
    }

    func stop(reason: String? = nil) {
        armed = false
        stopSilence()
        wantImmediateStart = false
        immediateStartAttempts = 0
        sessionStartedAt = nil
        sawActiveCall = false
        callEndedSince = nil
        immediateStartTask?.cancel()
        immediateStartTask = nil
        stopPolling()
        pipController?.canStartPictureInPictureAutomaticallyFromInline = false
        if pipController?.isPictureInPictureActive == true {
            pipController?.stopPictureInPicture()
        }
        if let reason { statusText = reason }
    }

    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            // 只用 .playback + .mixWithOthers，不抢占通话语音通道
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            print("[sub-pip] audio session error: \(error.localizedDescription)")
        }
        if armed || isPiPActive { startSilence() }
    }

    // 挂了电话 App 在后台被冻住、收不到「已结束」→ 小窗开着时一直放听不见的静音，保持后台运行
    private var silencePlayer: AVAudioPlayer?

    private func startSilence() {
        if silencePlayer == nil {
            silencePlayer = try? AVAudioPlayer(data: Self.silentWav())
            silencePlayer?.numberOfLoops = -1
            silencePlayer?.volume = 0
        }
        if silencePlayer?.isPlaying != true { silencePlayer?.play() }
    }

    private func stopSilence() {
        silencePlayer?.stop()
    }

    private static func silentWav() -> Data {
        let rate: UInt32 = 8000, samples: UInt32 = 8000
        let dataSize = samples * 2
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + dataSize)
        d.append(contentsOf: Array("WAVEfmt ".utf8)); u32(16); u16(1); u16(1)
        u32(rate); u32(rate * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(dataSize)
        d.append(Data(count: Int(dataSize)))
        return d
    }

    private func setupPiPControllerIfPossible() {
        guard let host = hostView else { return }
        renderCurrentFrame()
        guard pipController == nil else { return }

        let source = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: host.displayLayer,
            playbackDelegate: self
        )
        let controller = AVPictureInPictureController(contentSource: source)
        controller.delegate = self
        controller.requiresLinearPlayback = true
        // 隐藏小窗默认控制按钮，保持字幕画面干净
        if controller.responds(to: NSSelectorFromString("setControlsStyle:")) {
            controller.setValue(2, forKey: "controlsStyle")
        }
        controller.canStartPictureInPictureAutomaticallyFromInline = armed
        possibleObs = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.tryImmediateStartIfReady()
            }
        }
        pipController = controller
    }

    private func armImmediateStart() {
        wantImmediateStart = true
        immediateStartAttempts = 0
        lastStartAttemptAt = .distantPast
        immediateStartTask?.cancel()
        // 冷启动 callsub://start?now=1 时，视图上屏、进入 active 态、isPictureInPicturePossible 变 true 可能差几百毫秒；
        // 主动按短间隔重送首帧并尝试 startPictureInPicture，直到成功或超时。
        immediateStartTask = Task { @MainActor [weak self] in
            for _ in 0..<25 {
                guard !Task.isCancelled, let self, self.wantImmediateStart else { return }
                self.tryImmediateStartIfReady()
                try? await Task.sleep(for: .milliseconds(150))
            }
            guard !Task.isCancelled, let self else { return }
            self.wantImmediateStart = false
            self.immediateStartTask = nil
        }
    }

    func tryImmediateStartIfReady() {
        guard wantImmediateStart, armed else { return }
        if pipController?.isPictureInPictureActive == true {
            wantImmediateStart = false
            immediateStartTask?.cancel()
            immediateStartTask = nil
            return
        }
        guard let host = hostView, host.window != nil else { return }
        setupPiPControllerIfPossible()
        guard let pip = pipController else { return }
        // 每次尝试前确保音频会话激活且有最新视频帧，推动 isPictureInPicturePossible 就绪
        activateAudioSession()
        renderCurrentFrame()
        guard UIApplication.shared.applicationState == .active else { return }
        guard pip.isPictureInPicturePossible else { return }
        guard immediateStartAttempts < 3 else {
            wantImmediateStart = false
            immediateStartTask?.cancel()
            immediateStartTask = nil
            return
        }
        guard Date().timeIntervalSince(lastStartAttemptAt) >= 0.35 else { return }
        immediateStartAttempts += 1
        lastStartAttemptAt = Date()
        pip.startPictureInPicture()
    }

    // MARK: - 1 秒轮询 + 挂断 3 秒 / 3 分钟无通话自动关小窗

    private func startPollingIfNeeded() {
        guard pollTask == nil, (armed || isPiPActive), isConnected else { return }
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(self?.pollIntervalSeconds ?? 1.0))
                guard !Task.isCancelled, let self else { return }
                guard self.armed || self.isPiPActive else {
                    self.pollTask = nil
                    return
                }
                await self.fetchSubtitlesOnce()
                self.checkAutoStop()
            }
        }
    }

    private func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func checkAutoStop() {
        guard armed || isPiPActive else { return }
        let now = Date()
        if callActive && callStatus != "ended" {
            sawActiveCall = true
            callEndedSince = nil
            return
        }
        if sawActiveCall {
            let endedAt = callEndedSince ?? now
            if callEndedSince == nil { callEndedSince = endedAt }
            if now.timeIntervalSince(endedAt) >= postCallAutoStopSeconds {
                stop(reason: "通话已结束，小窗已自动关闭")
            }
        } else {
            let startedAt = sessionStartedAt ?? now
            if sessionStartedAt == nil { sessionStartedAt = startedAt }
            if now.timeIntervalSince(startedAt) >= noCallAutoStopSeconds {
                stop(reason: "3 分钟未检测到通话，已自动关闭")
            }
        }
    }

    private func makeLiveRequest() -> URLRequest? {
        guard let config else { return nil }
        guard var comps = URLComponents(string: "\(config.host)/api/subtitles/live") else { return nil }
        comps.queryItems = [
            URLQueryItem(name: "key", value: config.key),
            URLQueryItem(name: "limit", value: "6"),
        ]
        guard let url = comps.url else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue(config.key, forHTTPHeaderField: "x-sub-key")
        return req
    }

    func fetchSubtitlesOnce() async {
        guard !fetchInFlight, let req = makeLiveRequest() else { return }
        fetchInFlight = true
        defer { fetchInFlight = false }

        do {
            let (data, res) = try await urlSession.data(for: req)
            let code = (res as? HTTPURLResponse)?.statusCode ?? 0
            if code == 401 {
                statusText = "钥匙无效，请检查服务器设置"
                renderCurrentFrame()
                return
            }
            guard code == 200 else {
                statusText = "连接异常（\(code)）"
                renderCurrentFrame()
                return
            }

            let decoded = try JSONDecoder().decode(LiveSubtitleResponse.self, from: data)
            lastUpdatedAt = Date()

            if !decoded.active {
                let wasActive = callActive
                callActive = false
                partner = nil
                callStatus = nil
                lines = []
                if (armed || isPiPActive), sawActiveCall, (wasActive || callEndedSince == nil) {
                    callEndedSince = Date()
                }
                statusText = "已连接 · 未在通话"
                renderCurrentFrame()
                return
            }

            callActive = true
            sawActiveCall = true
            // 服务器挂断后通常保留约 10 秒（status=ended），看到 ended 后开始数 3 秒自动关小窗
            if decoded.status == "ended" {
                if callEndedSince == nil { callEndedSince = Date() }
            } else {
                callEndedSince = nil
            }
            let trimmedPartner = decoded.partner?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            partner = trimmedPartner.isEmpty ? nil : trimmedPartner
            callStatus = decoded.status ?? "active"
            statusText = trimmedPartner.isEmpty ? "已连接 · 通话中" : "已连接 · \(trimmedPartner)通话中"

            lines = decoded.lines.enumerated().compactMap { idx, item in
                let display = item.display.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !display.isEmpty else { return nil }
                let ts = item.at ?? 0
                let rawRole = (item.role ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let role = (rawRole == "her" || rawRole == "user") ? "her" : "him"
                let trimmedName = item.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let name: String? = trimmedName.isEmpty ? nil : trimmedName
                return SubtitleLine(
                    id: "\(decoded.callId ?? "c")-\(idx)-\(Int(ts))-\(display.prefix(12))",
                    role: role,
                    name: name,
                    display: display,
                    at: ts
                )
            }
            renderCurrentFrame()
        } catch {
            // 网络短暂抖动时保留上一帧文字，只刷新时间戳与状态
            statusText = "网络波动，重试中…"
            if armed || isPiPActive { renderCurrentFrame() }
        }
    }

    // MARK: - 文字画成视频帧送进 AVSampleBufferDisplayLayer

    func renderCurrentFrame() {
        guard let host = hostView, let sample = makeSampleBuffer() else { return }
        if #available(iOS 17.0, *) {
            let renderer = host.displayLayer.sampleBufferRenderer
            renderer.flush()
            renderer.enqueue(sample)
        } else {
            host.displayLayer.flush()
            host.displayLayer.enqueue(sample)
        }
    }

    private func makeSampleBuffer() -> CMSampleBuffer? {
        var pixelBuffer: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            frameWidth,
            frameHeight,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let buffer = pixelBuffer else { return nil }

        CVPixelBufferLockBaseAddress(buffer, [])
        let drew = drawIntoPixelBuffer(buffer)
        CVPixelBufferUnlockBaseAddress(buffer, [])
        guard drew else { return nil }

        var formatDesc: CMVideoFormatDescription?
        let fmtStatus = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: buffer,
            formatDescriptionOut: &formatDesc
        )
        guard fmtStatus == noErr, let formatDescription = formatDesc else { return nil }

        let now = CMClockGetTime(CMClockGetHostTimeClock())
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: now,
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        let sbStatus = CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: buffer,
            formatDescription: formatDescription,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        )
        guard sbStatus == noErr, let sample = sampleBuffer else { return nil }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0,
           let rawDict = CFArrayGetValueAtIndex(attachments, 0) {
            let dict = unsafeBitCast(rawDict, to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }
        return sample
    }

    private func drawIntoPixelBuffer(_ buffer: CVPixelBuffer) -> Bool {
        guard let baseAddress = CVPixelBufferGetBaseAddress(buffer) else { return false }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(
            data: baseAddress,
            width: frameWidth,
            height: frameHeight,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return false }

        ctx.translateBy(x: 0, y: CGFloat(frameHeight))
        ctx.scaleBy(x: 1, y: -1)

        UIGraphicsPushContext(ctx)
        defer { UIGraphicsPopContext() }

        let w = CGFloat(frameWidth)
        let h = CGFloat(frameHeight)

        // 背景色（含不透明度深浅）
        appearance.effectiveBgUIColor.setFill()
        UIRectFill(CGRect(x: 0, y: 0, width: w, height: h))

        let padX: CGFloat = 24
        let footerTop: CGFloat = h - 42
        let contentRect = CGRect(x: padX, y: 18, width: w - padX * 2, height: footerTop - 28)

        // 底部分隔线
        appearance.dividerUIColor.setFill()
        UIRectFill(CGRect(x: padX, y: footerTop, width: w - padX * 2, height: 1))

        pageText = ""
        if !callActive {
            drawCenteredStatus("没有在通话", in: contentRect, fontSize: 34, color: appearance.chromeUIColor(alpha: 0.90))
        } else if lines.isEmpty {
            let msg = callStatus == "dialing" ? "正在接通…" : "通话中，等待字幕…"
            drawCenteredStatus(msg, in: contentRect, fontSize: 30, color: appearance.chromeUIColor(alpha: 0.88))
        } else {
            drawSubtitleLines(lines, in: contentRect)
        }

        // 左下角通话状态（接口返回 partner 时附带对方名字）
        let partnerName = partner ?? ""
        let leftText = callActive ? (partnerName.isEmpty ? "● 通话中" : "● \(partnerName)") : "○ 未在通话"
        let leftColor = callActive ? appearance.activeBadgeUIColor : appearance.chromeUIColor(alpha: 0.48)
        let leftPara = NSMutableParagraphStyle()
        leftPara.lineBreakMode = .byTruncatingTail
        let leftWidth: CGFloat = pageText.isEmpty
            ? max(120, w - padX * 2 - 120)
            : max(90, w / 2 - padX - 62)
        let leftAttr = NSAttributedString(string: leftText, attributes: [
            .font: UIFont.systemFont(ofSize: 17, weight: .medium),
            .foregroundColor: leftColor,
            .paragraphStyle: leftPara,
        ])
        leftAttr.draw(in: CGRect(x: padX, y: footerTop + 9, width: leftWidth, height: 26))

        // 右下角小字 hh:mm:ss
        let stamp = clockFormatter.string(from: lastUpdatedAt ?? Date())
        let rightPara = NSMutableParagraphStyle()
        rightPara.alignment = .right
        let rightAttr = NSAttributedString(string: stamp, attributes: [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 18, weight: .regular),
            .foregroundColor: appearance.chromeUIColor(alpha: 0.62),
            .paragraphStyle: rightPara,
        ])
        rightAttr.draw(in: CGRect(x: w - padX - 115, y: footerTop + 9, width: 115, height: 26))

        // 底栏中间：长句翻页的页码
        if !pageText.isEmpty {
            let midPara = NSMutableParagraphStyle()
            midPara.alignment = .center
            let midAttr = NSAttributedString(string: pageText, attributes: [
                .font: UIFont.monospacedDigitSystemFont(ofSize: 18, weight: .semibold),
                .foregroundColor: appearance.chromeUIColor(alpha: 0.78),
                .paragraphStyle: midPara,
            ])
            midAttr.draw(in: CGRect(x: w / 2 - 56, y: footerTop + 9, width: 112, height: 26))
        }

        return true
    }

    private func drawCenteredStatus(_ text: String, in rect: CGRect, fontSize: CGFloat, color: UIColor) {
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        let attr = NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: color,
            .paragraphStyle: para,
        ])
        let size = attr.boundingRect(with: rect.size, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).size
        let y = rect.minY + max(0, (rect.height - size.height) / 2)
        attr.draw(with: CGRect(x: rect.minX, y: y, width: rect.width, height: ceil(size.height)), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
    }

    private func drawSubtitleLines(_ items: [SubtitleLine], in rect: CGRect) {
        let gap: CGFloat = 12
        guard let newestLine = items.last else { return }

        func compose(_ line: SubtitleLine, isNewest: Bool, fontSize: CGFloat) -> NSAttributedString {
            let para = NSMutableParagraphStyle()
            para.lineSpacing = 4
            para.lineBreakMode = .byWordWrapping
            let alpha: CGFloat = isNewest ? 1.0 : 0.78
            let speakerColor = appearance.textColor.speakerUIColor(role: line.role, alpha: alpha)
            let textColor = appearance.textColor.uiColor.withAlphaComponent(alpha)

            let composed = NSMutableAttributedString()
            if let name = line.name, !name.isEmpty {
                composed.append(NSAttributedString(string: "\(name)：", attributes: [
                    .font: UIFont.systemFont(ofSize: fontSize, weight: .bold),
                    .foregroundColor: speakerColor,
                    .paragraphStyle: para,
                ]))
            }
            composed.append(NSAttributedString(string: line.display, attributes: [
                .font: UIFont.systemFont(ofSize: fontSize, weight: isNewest ? .semibold : .regular),
                .foregroundColor: textColor,
                .paragraphStyle: para,
            ]))
            return composed
        }

        func measure(_ attr: NSAttributedString) -> CGFloat {
            ceil(attr.boundingRect(
                with: CGSize(width: rect.width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                context: nil
            ).height)
        }

        // 1) 最新一句整句显示：优先按设定字号，放不下尝试缩小 4pt，仍放不下则整句翻页
        var fontSize = CGFloat(appearance.fontSize)
        var newest = compose(newestLine, isNewest: true, fontSize: fontSize)
        var newestH = measure(newest)
        if newestH > rect.height && fontSize > 20 {
            fontSize = max(16, fontSize - 4)
            newest = compose(newestLine, isNewest: true, fontSize: fontSize)
            newestH = measure(newest)
        }
        if newestH > rect.height {
            drawPaged(newest, fullHeight: newestH, line: newestLine, fontSize: fontSize, in: rect)
            return
        }
        pagingKey = nil

        // 2) 剩下的地方从新到旧放前面的句子（每句最多两行），放不下就不放
        let lineHeight = ceil(fontSize * 1.32)
        var blocks: [(NSAttributedString, CGFloat)] = [(newest, newestH)]
        var used = newestH
        for line in items.dropLast().suffix(3).reversed() {
            let attr = compose(line, isNewest: false, fontSize: fontSize)
            let h = min(measure(attr), lineHeight * 2 + 4)
            if used + gap + h > rect.height { break }
            blocks.insert((attr, h), at: 0)
            used += gap + h
        }

        var y = rect.minY + max(0, (rect.height - used) / 2)
        for (attr, blockH) in blocks {
            attr.draw(
                with: CGRect(x: rect.minX, y: y, width: rect.width, height: blockH),
                options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine],
                context: nil
            )
            y += blockH + gap
        }
    }

    /// 一屏放不下的长句：按页显示，每页停留时间按字数算（约每秒 5 个字，至少 4 秒），翻到最后一页就停住。
    /// 字幕每秒轮询一次、每次都会重画，所以不用另开计时器。
    private func drawPaged(_ attr: NSAttributedString, fullHeight: CGFloat, line: SubtitleLine, fontSize: CGFloat, in rect: CGRect) {
        let pitch = UIFont.systemFont(ofSize: fontSize, weight: .semibold).lineHeight + 4
        let perPage = max(1, Int((rect.height + 4) / pitch))
        let totalLines = max(1, Int(((fullHeight + 4) / pitch).rounded()))
        let pages = max(1, (totalLines + perPage - 1) / perPage)

        let key = "\(line.role)|\(line.name ?? "")|\(line.at)|\(line.display)"
        if pagingKey != key {
            pagingKey = key
            pagingSince = Date()
        }
        let dwell = max(4.0, Double(line.display.count) / Double(pages) / 5.0)
        let page = min(pages - 1, Int(Date().timeIntervalSince(pagingSince) / dwell))
        pageText = "\(page + 1)/\(pages)"

        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        ctx.saveGState()
        ctx.clip(to: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: CGFloat(perPage) * pitch - 2))
        let y = rect.minY - CGFloat(page * perPage) * pitch
        attr.draw(
            with: CGRect(x: rect.minX, y: y, width: rect.width, height: fullHeight + 8),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )
        ctx.restoreGState()
    }

    // MARK: - AVPictureInPictureControllerDelegate

    func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        activePiPShape = appearance.shape
        isPiPActive = true
        wantImmediateStart = false
        immediateStartTask?.cancel()
        immediateStartTask = nil
        if sessionStartedAt == nil { sessionStartedAt = Date() }
        activateAudioSession()
        renderCurrentFrame()
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        isPiPActive = true
        wantImmediateStart = false
        immediateStartTask?.cancel()
        immediateStartTask = nil
        renderCurrentFrame()
        startPollingIfNeeded()
        Task { @MainActor [weak self] in
            await self?.fetchSubtitlesOnce()
        }
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        activePiPShape = nil
        isPiPActive = false
        statusText = "小窗启动失败"
        print("[sub-pip] failed to start: \(error.localizedDescription)")
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        let hadPendingShape = shapeChangePending
        activePiPShape = nil
        isPiPActive = false
        armed = false
        stopSilence()
        wantImmediateStart = false
        immediateStartAttempts = 0
        sessionStartedAt = nil
        sawActiveCall = false
        callEndedSince = nil
        immediateStartTask?.cancel()
        immediateStartTask = nil
        pipController?.canStartPictureInPictureAutomaticallyFromInline = false
        stopPolling()
        statusText = isConnected ? "已连接" : "未连接"
        if hadPendingShape {
            rebuildPiPControllerForShapeChange()
        } else {
            renderCurrentFrame()
        }
    }

    // MARK: - AVPictureInPictureSampleBufferPlaybackDelegate

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool) {
        Task { @MainActor [weak self] in
            await self?.fetchSubtitlesOnce()
        }
    }

    func pictureInPictureControllerTimeRangeForPlayback(_ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    func pictureInPictureControllerIsPlaybackPaused(_ pictureInPictureController: AVPictureInPictureController) -> Bool {
        false
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {
        renderCurrentFrame()
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, skipByInterval skipInterval: CMTime, completion completionHandler: @escaping () -> Void) {
        completionHandler()
    }
}
