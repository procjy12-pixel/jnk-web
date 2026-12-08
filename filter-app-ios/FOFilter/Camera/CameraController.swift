import AVFoundation
import CoreImage
import CoreMotion
import UIKit

struct LensButton: Hashable {
    let display: Float   // 화면 배율 (.5 · 1 · 3)
    let factor: CGFloat  // videoZoomFactor
}

/// 앱 카메라: 실시간 LUT 미리보기 · 사진 · 영상(필터를 입힌 채로 녹화) · 렌즈 버튼 · 줌 · 초점.
final class CameraController: NSObject, ObservableObject {
    enum Mode { case photo, video }

    @Published private(set) var authorized: Bool?
    @Published private(set) var mode: Mode = .photo
    @Published private(set) var position: AVCaptureDevice.Position = .back
    @Published private(set) var lenses: [LensButton] = []
    @Published private(set) var zoomDisplay: Float = 1
    @Published private(set) var isRecording = false
    @Published private(set) var recordSeconds = 0
    @Published private(set) var processing = 0
    @Published private(set) var lastThumb: UIImage?
    @Published var flash: AVCaptureDevice.FlashMode = .off
    @Published private(set) var exposureBias: Float = 0
    @Published private(set) var exposureRange: ClosedRange<Float> = -2...2
    @Published var message: String?
    /// 수동 노출(셔터 · ISO). iOS 는 둘을 같이 잠가서, 하나를 만지면 다른 하나도 그 값에 멈춤
    @Published private(set) var manualExposure = false
    @Published private(set) var manualWB = false
    /// 지금 값 (자동이면 카메라가 고른 값을 따라감)
    @Published private(set) var shutter: Double = 1.0 / 60
    @Published private(set) var iso: Float = 100
    @Published private(set) var kelvin: Float = 5600
    @Published private(set) var shutterSteps = Manual.shutters(shortest: 1.0 / 8000, longest: 1.0 / 8)
    @Published private(set) var isoSteps = Manual.isos(min: 25, max: 3200)
    private var meter: Timer?
    private var meterTick = 0
    /// 화이트밸런스 틴트 (−150...150, + 마젠타). 수동 화이트밸런스와 함께 잠김
    @Published private(set) var wbTint: Float = 0
    /// 수동 초점: 렌즈 위치 0(가까이)...1(멀리)
    @Published private(set) var manualFocus = false
    @Published private(set) var lensPosition: Float = 0.5
    /// 피킹 · 제브라 · 히스토그램 (미리보기에만)
    @Published var assist = Assist.saved { didSet { assist.save(); lock.lock(); assistNow = assist; lock.unlock() } }
    private var assistNow = Assist.saved
    @Published private(set) var histogram: [Float] = []
    /// 마이크 크기 0...1 (−60 dB...0 dB), 채널마다. 영상 모드에서만
    @Published private(set) var audioLevels: [Float] = []
    /// 영상 설정. 영상 모드에서 바꾸면 바로 카메라에 반영 (녹화 중엔 못 바꿈)
    @Published var video = VideoSpec.saved {
        didSet {
            guard video != oldValue else { return }
            video.save()
            if mode == .video, !isRecording { reconfigure(audio: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized) }
        }
    }
    /// 이 카메라가 되는 해상도@프레임 조합
    @Published private(set) var videoCombos: Set<String> = []
    /// 폰을 든 방향에 맞춰 아이콘 · 글자를 돌릴 각도(도). 화면 배치는 그대로
    @Published private(set) var uiAngle: Double = 0
    /// 색 맞추기(이중합치) 켜짐 · 지금 색이 맞았는지
    /// 색 맞추기(이중합치). 처음부터 켜져 있고, 끄면 꺼진 채로 기억함
    @Published var colorMatch = CameraController.savedColorMatch {
        didSet {
            syncMatch()
            UserDefaults.standard.set(colorMatch, forKey: Self.colorMatchKey)
        }
    }
    /// 색 맞추기는 사진 모드에서만 (영상에선 눈금자가 노출이라 겹쳐 쓰지 않음)
    var matchActive: Bool { colorMatch && mode == .photo }
    private func syncMatch() {
        let on = matchActive
        lock.lock(); matchOn = on; matchHave = false; lock.unlock()
        if !on { colorMatched = false }
    }
    static let colorMatchKey = "camera.colorMatch"
    static var savedColorMatch: Bool { UserDefaults.standard.object(forKey: colorMatchKey) as? Bool ?? true }
    @Published private(set) var colorMatched = false

    /// 마지막에 찍은 원본 (편집 화면에서 다시 손볼 때)
    private(set) var lastOriginal: CIImage?
    /// 찍은 사진 저장 (보통은 사진 앱, 잠금화면 카메라에선 잠금화면 보관함)
    var saveImage: (Data) async throws -> Void = { try await PhotoSaver.save(imageData: $0) }
    /// 사진을 다 저장했을 때 (최근 설정에 넣기)
    var onSaved: (@MainActor (Settings) -> Void)?

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "camera.session")
    private let videoQueue = DispatchQueue(label: "camera.video", qos: .userInteractive)
    private let photoQueue = DispatchQueue(label: "camera.photo", qos: .userInitiated)
    private let videoOutput = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    private let photoOutput = AVCapturePhotoOutput()
    private var videoInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private var device: AVCaptureDevice?
    private var wideFactor: CGFloat = 1
    private var pinchStart: CGFloat = 1
    private var configured = false

    // 렌더 상태: 메인에서 쓰고 카메라 스레드에서 읽음
    private let lock = NSLock()
    private var settings = Settings()
    private var grade = PreparedGrade.none
    private var watermark = Watermark()
    private var orientation: UIDeviceOrientation = .portrait
    private weak var preview: PreviewMetalView?
    #if targetEnvironment(simulator)
    private var shotFeed: DispatchSourceTimer?
    #endif
    private var frameIndex = 0
    private var frameSize: CGSize = .zero   // 세로로 돌린 카메라 프레임 크기
    // 색 맞추기: matchOn 은 lock 으로, 나머지는 카메라 스레드에서만
    private var matchOn = CameraController.savedColorMatch
    private var matchHave = false
    private var matchTarget: Float = 0
    private var matchWasHit = false
    /// 이 안으로 들어오면 맞은 것 (눈금자가 0.1 단위)
    static let matchTolerance: Float = 0.08

    // 녹화 (videoQueue 에서만)
    private var wantRecord = false
    private var recordOrientation: UIDeviceOrientation = .portrait
    private var recordSpec = VideoSpec()
    private var recordSettings = Settings()
    private var writer: AVAssetWriter?
    private var writerVideo: AVAssetWriterInput?
    private var writerAudio: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var recordStart: CMTime?
    private var timer: Timer?

    private let motion = CMMotionManager()

    func attach(preview v: PreviewMetalView) {
        lock.lock(); preview = v; lock.unlock()
    }

    func update(settings s: Settings, grade g: PreparedGrade, watermark w: Watermark) {
        lock.lock(); settings = s; grade = g; watermark = w; lock.unlock()
    }

    private func snapshot() -> (Settings, PreparedGrade, Watermark, UIDeviceOrientation) {
        lock.lock(); defer { lock.unlock() }
        return (settings, grade, watermark, orientation)
    }

    // MARK: 시작 · 멈춤

    func start() {
        startMotion()
        if meter == nil {
            meter = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }
        }
        #if targetEnvironment(simulator)
        // 시뮬레이터엔 카메라가 없어서, 스토어 스크린샷을 찍을 때만 사진 한 장을 미리보기로 흘림
        if let p = ProcessInfo.processInfo.environment["SHOT_IMAGE"],
           let img = CIImage(contentsOf: URL(fileURLWithPath: p)) {
            authorized = true
            if let o = ProcessInfo.processInfo.environment["SHOT_ORIENT"] {
                setOrientation(o == "left" ? .landscapeLeft : (o == "right" ? .landscapeRight : .portrait))
            }
            let t = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "shot.feed"))
            t.schedule(deadline: .now() + 0.3, repeating: 1.0 / 15)
            t.setEventHandler { [weak self] in
                guard let self else { return }
                self.frameIndex &+= 1
                self.showPreview(img, time: .zero)
            }
            t.resume()
            shotFeed = t
            return
        }
        #endif
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            authorized = true
            configureIfNeeded()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                DispatchQueue.main.async {
                    self.authorized = ok
                    if ok { self.configureIfNeeded() }
                }
            }
        default:
            authorized = false
        }
    }

    func resume() {
        sessionQueue.async { if self.configured && !self.session.isRunning { self.session.startRunning() } }
    }

    func pause() {
        if isRecording { stopRecording() }
        sessionQueue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    private func configureIfNeeded() {
        sessionQueue.async {
            guard !self.configured else { if !self.session.isRunning { self.session.startRunning() }; return }
            self.configured = true
            self.session.beginConfiguration()
            self.session.sessionPreset = .photo
            self.setupVideoInput(self.position)
            if self.session.canAddOutput(self.videoOutput) {
                self.session.addOutput(self.videoOutput)
                self.videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                self.videoOutput.alwaysDiscardsLateVideoFrames = true
                self.videoOutput.setSampleBufferDelegate(self, queue: self.videoQueue)
            }
            if self.session.canAddOutput(self.photoOutput) {
                self.session.addOutput(self.photoOutput)
                // 셔터 지연을 줄이면서 화질은 지킴
                self.photoOutput.maxPhotoQualityPrioritization = .balanced
            }
            self.configureConnections()
            self.session.commitConfiguration()
            self.session.startRunning()
        }
    }

    /// 렌즈가 여러 개인 폰은 가상 카메라(트리플·듀얼)를 써서 줌만으로 렌즈가 바뀌게 합니다.
    private func setupVideoInput(_ pos: AVCaptureDevice.Position) {
        let types: [AVCaptureDevice.DeviceType] = pos == .back
            ? [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera]
            : [.builtInWideAngleCamera]
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: pos).devices
        guard let dev = types.lazy.compactMap({ t in found.first { $0.deviceType == t } }).first,
              let input = try? AVCaptureDeviceInput(device: dev) else {
            DispatchQueue.main.async { self.message = "카메라를 열 수 없어요" }
            return
        }
        if let old = videoInput { session.removeInput(old) }
        guard session.canAddInput(input) else { return }
        session.addInput(input)
        videoInput = input
        device = dev

        var buttons: [LensButton] = [LensButton(display: 1, factor: 1)]
        if dev.isVirtualDevice {
            let switches = dev.virtualDeviceSwitchOverVideoZoomFactors.map { $0.floatValue }
            let hasUW = dev.constituentDevices.contains { $0.deviceType == .builtInUltraWideCamera }
            buttons = Lenses.presets(switchOvers: switches, hasUltraWide: hasUW).map { LensButton(display: $0.display, factor: CGFloat($0.factor)) }
        }
        wideFactor = buttons.first { $0.display == 1 }?.factor ?? 1
        if (try? dev.lockForConfiguration()) != nil {
            dev.videoZoomFactor = min(max(wideFactor, dev.minAvailableVideoZoomFactor), dev.maxAvailableVideoZoomFactor)
            if dev.isFocusModeSupported(.continuousAutoFocus) { dev.focusMode = .continuousAutoFocus }
            if dev.isExposureModeSupported(.continuousAutoExposure) { dev.exposureMode = .continuousAutoExposure }
            dev.setExposureTargetBias(0, completionHandler: nil)
            dev.unlockForConfiguration()
        }
        let range = dev.minExposureTargetBias...dev.maxExposureTargetBias
        refreshSteps()
        var combos = Set<String>()
        for r in VideoSpec.Res.allCases { for f in VideoSpec.fpsOptions where Self.format(dev, r, f) != nil { combos.insert(VideoSpec.combo(r, f)) } }
        let shown = buttons.count > 1 ? buttons : []
        DispatchQueue.main.async {
            self.lenses = shown
            self.videoCombos = combos
            self.zoomDisplay = 1
            self.exposureBias = 0
            self.exposureRange = max(range.lowerBound, -3)...min(range.upperBound, 3)
        }
    }

    private func configureConnections() {
        if let c = videoOutput.connection(with: .video) {
            if c.isVideoOrientationSupported { c.videoOrientation = .portrait }
            if c.isVideoMirroringSupported {
                c.automaticallyAdjustsVideoMirroring = false
                c.isVideoMirrored = position == .front
            }
            if c.isVideoStabilizationSupported {
                c.preferredVideoStabilizationMode = (mode == .video && video.stabilize) ? .standard : .off
            }
        }
    }

    // MARK: 모드 · 카메라 전환

    func setMode(_ m: Mode) {
        guard m != mode, !isRecording else { return }
        mode = m
        syncMatch()
        if m == .video {
            AVCaptureDevice.requestAccess(for: .audio) { ok in self.reconfigure(audio: ok) }
        } else {
            reconfigure(audio: false)
        }
    }

    private func reconfigure(audio: Bool) {
        let m = mode
        let spec = video
        let exp = manualExposure ? (shutter, iso) : nil
        let wb = manualWB ? (kelvin, wbTint) : nil
        let mf = manualFocus ? lensPosition : nil
        sessionQueue.async {
            self.session.beginConfiguration()
            if m == .photo {
                if let d = self.device, (try? d.lockForConfiguration()) != nil {
                    d.activeVideoMinFrameDuration = .invalid; d.activeVideoMaxFrameDuration = .invalid
                    d.unlockForConfiguration()
                }
                self.session.sessionPreset = .photo
            } else if !self.applyVideoFormat(spec) {
                self.session.sessionPreset = self.session.canSetSessionPreset(.hd1920x1080) ? .hd1920x1080 : .high
            }
            self.restoreZoom()
            if audio, self.audioInput == nil, let mic = AVCaptureDevice.default(for: .audio),
               let input = try? AVCaptureDeviceInput(device: mic), self.session.canAddInput(input) {
                self.session.addInput(input)
                self.audioInput = input
                if self.session.canAddOutput(self.audioOutput) {
                    self.session.addOutput(self.audioOutput)
                    self.audioOutput.setSampleBufferDelegate(self, queue: self.videoQueue)
                }
            } else if !audio, let input = self.audioInput {
                self.session.removeInput(input)
                self.session.removeOutput(self.audioOutput)
                self.audioInput = nil
            }
            self.configureConnections()
            self.session.commitConfiguration()
            // 센서 형식이 바뀌면 되는 범위도 바뀌고 수동 값이 풀릴 수 있어 다시 넣음
            self.refreshSteps()
            if let exp { self.applyExposure(exp.0, exp.1) }
            if let wb { self.applyKelvin(wb.0, wb.1) }
            if let mf { self.applyFocus(mf) }
        }
    }

    /// 해상도 · 프레임에 맞는 센서 형식 (8비트 · 그 프레임이 되는 것 중 가장 가벼운 것)
    private static func format(_ d: AVCaptureDevice, _ r: VideoSpec.Res, _ fps: Int) -> AVCaptureDevice.Format? {
        let top: (AVCaptureDevice.Format) -> Double = { $0.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0 }
        return d.formats.filter { f in
            let dim = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            return dim.width == r.size.w && dim.height == r.size.h
                && CMFormatDescriptionGetMediaSubType(f.formatDescription) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
                && f.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= Double(fps) && Double(fps) <= $0.maxFrameRate }
        }.min { top($0) < top($1) }
    }

    /// 세션 큐에서. 고른 해상도 · 프레임으로 센서를 맞춤. 안 되면 false
    private func applyVideoFormat(_ v: VideoSpec) -> Bool {
        guard let d = device, let f = Self.format(d, v.res, v.fps), (try? d.lockForConfiguration()) != nil else { return false }
        d.activeFormat = f
        let dur = CMTime(value: 1, timescale: CMTimeScale(v.fps))
        d.activeVideoMinFrameDuration = dur
        d.activeVideoMaxFrameDuration = dur
        d.unlockForConfiguration()
        return true
    }

    /// 센서 형식을 바꾸면 줌이 풀려서(여러 렌즈 폰은 초광각으로 감) 1배로 되돌림
    private func restoreZoom() {
        guard let d = device, (try? d.lockForConfiguration()) != nil else { return }
        d.videoZoomFactor = min(max(wideFactor, d.minAvailableVideoZoomFactor), d.maxAvailableVideoZoomFactor)
        d.unlockForConfiguration()
        DispatchQueue.main.async { self.zoomDisplay = 1 }
    }

    /// 다음 해상도로. 지금 프레임이 그 해상도에서 안 되면 되는 프레임으로 옮김
    func cycleResolution() {
        let all = VideoSpec.Res.allCases
        guard let i = all.firstIndex(of: video.res) else { return }
        for k in 1...all.count {
            let r = all[(i + k) % all.count]
            let fpsList = [video.fps] + VideoSpec.fpsOptions.reversed().filter { $0 <= 30 } + [60]
            if let f = fpsList.first(where: { videoCombos.contains(VideoSpec.combo(r, $0)) }) {
                var v = video; v.res = r; v.fps = f; video = v; return
            }
        }
    }

    func cycleFps() {
        let all = VideoSpec.fpsOptions
        guard let i = all.firstIndex(of: video.fps) else { video.fps = 30; return }
        for k in 1...all.count {
            let f = all[(i + k) % all.count]
            if videoCombos.contains(VideoSpec.combo(video.res, f)) { video.fps = f; return }
        }
    }

    func switchCamera() {
        guard !isRecording else { return }
        let next: AVCaptureDevice.Position = position == .back ? .front : .back
        position = next
        manualExposure = false; manualWB = false; manualFocus = false; wbTint = 0
        sessionQueue.async {
            self.session.beginConfiguration()
            self.setupVideoInput(next)
            self.configureConnections()
            self.session.commitConfiguration()
        }
    }

    // MARK: 줌 · 초점 · 노출

    func selectLens(_ b: LensButton) {
        sessionQueue.async {
            guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
            d.ramp(toVideoZoomFactor: min(max(b.factor, d.minAvailableVideoZoomFactor), d.maxAvailableVideoZoomFactor), withRate: 12)
            d.unlockForConfiguration()
            DispatchQueue.main.async { self.zoomDisplay = b.display }
        }
    }

    func pinch(_ scale: CGFloat, began: Bool) {
        sessionQueue.async {
            guard let d = self.device else { return }
            if began { self.pinchStart = d.videoZoomFactor }
            let maxZoom = min(d.maxAvailableVideoZoomFactor, self.wideFactor * 15)
            let z = min(max(self.pinchStart * scale, d.minAvailableVideoZoomFactor), maxZoom)
            guard (try? d.lockForConfiguration()) != nil else { return }
            d.cancelVideoZoomRamp()
            d.videoZoomFactor = z
            d.unlockForConfiguration()
            let shown = Float(z / self.wideFactor)
            DispatchQueue.main.async { self.zoomDisplay = shown }
        }
    }

    /// 미리보기 뷰 위 한 점 → 초점·노출. 사진 밖이면 false.
    func focus(viewPoint p: CGPoint) -> Bool {
        lock.lock(); let v = preview; let s = settings; let fs = frameSize; let o = orientation; let face = interfaceTurn; lock.unlock()
        guard let rect = v?.imageRect, rect.width > 0, rect.height > 0, fs.width > 0 else { return false }
        let u0 = (p.x - rect.minX) / rect.width, w0 = (p.y - rect.minY) / rect.height
        guard (0...1).contains(u0), (0...1).contains(w0) else { return false }
        // 화면이 돌아가 있으면(듀오 큰 화면) 세로 화면 기준 점으로 되돌림
        let pt = Self.unrotatePoint(CGPoint(x: u0, y: w0), quarters: Self.quarter(face))
        let u = pt.x, w = pt.y
        // 화면에 보이는 부분 (세로 카메라 프레임 안, 왼쪽 위 기준 0...1) → 그 안의 한 점
        let r = Self.visibleRect(frame: fs, settings: s, orientation: o)
        focus(at: CGPoint(x: r.minX + u * r.width, y: r.minY + w * r.height))
        return true
    }

    /// 카메라 프레임 위 한 점 (0...1, 왼쪽 위 기준, 세로 화면) → 초점·노출
    func focus(at p: CGPoint) {
        // 센서는 가로(홈 버튼 오른쪽) 기준: 세로 화면 (u, v) → (v, 1 − u). 전면은 좌우가 뒤집혀 (v, u).
        let poi = position == .front ? CGPoint(x: p.y, y: p.x) : CGPoint(x: p.y, y: 1 - p.x)
        let manual = manualExposure
        let mf = manualFocus
        sessionQueue.async {
            guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
            if !mf, d.isFocusPointOfInterestSupported, d.isFocusModeSupported(.autoFocus) {
                d.focusPointOfInterest = poi; d.focusMode = .autoFocus
            }
            if !manual, d.isExposurePointOfInterestSupported, d.isExposureModeSupported(.autoExpose) {
                d.exposurePointOfInterest = poi; d.exposureMode = .autoExpose
            }
            d.isSubjectAreaChangeMonitoringEnabled = true
            d.unlockForConfiguration()
        }
    }

    func setExposureBias(_ v: Float) {
        exposureBias = v
        sessionQueue.async {
            guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
            d.setExposureTargetBias(min(max(v, d.minExposureTargetBias), d.maxExposureTargetBias), completionHandler: nil)
            d.unlockForConfiguration()
        }
    }

    // MARK: 수동 셔터 · ISO · 화이트밸런스

    func setShutter(_ s: Double) { shutter = s; manualExposure = true; let i = iso; sessionQueue.async { self.applyExposure(s, i) } }
    func setISO(_ i: Float) { iso = i; manualExposure = true; let s = shutter; sessionQueue.async { self.applyExposure(s, i) } }

    func autoExposure() {
        manualExposure = false
        let bias = exposureBias
        sessionQueue.async {
            guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
            if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
            d.setExposureTargetBias(min(max(bias, d.minExposureTargetBias), d.maxExposureTargetBias), completionHandler: nil)
            d.unlockForConfiguration()
        }
    }

    func setKelvin(_ k: Float) { kelvin = k; manualWB = true; let t = wbTint; sessionQueue.async { self.applyKelvin(k, t) } }
    func setTint(_ t: Float) { wbTint = t; manualWB = true; let k = kelvin; sessionQueue.async { self.applyKelvin(k, t) } }

    func setFocus(_ p: Float) { lensPosition = p; manualFocus = true; sessionQueue.async { self.applyFocus(p) } }

    func autoFocus() {
        manualFocus = false
        sessionQueue.async {
            guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
            if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
            d.unlockForConfiguration()
        }
    }

    private func applyFocus(_ p: Float) {
        guard let d = device, d.isLockingFocusWithCustomLensPositionSupported, (try? d.lockForConfiguration()) != nil else { return }
        d.setFocusModeLocked(lensPosition: min(max(p, 0), 1), completionHandler: nil)
        d.unlockForConfiguration()
    }

    func autoWB() {
        manualWB = false; wbTint = 0
        sessionQueue.async {
            guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
            if d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { d.whiteBalanceMode = .continuousAutoWhiteBalance }
            d.unlockForConfiguration()
        }
    }

    /// 세션 큐에서. 영상은 한 프레임 시간보다 긴 셔터를 못 씀
    private func exposureLimits(_ d: AVCaptureDevice) -> (shortest: Double, longest: Double) {
        let f = d.activeFormat
        var longest = f.maxExposureDuration.seconds
        let frame = d.activeVideoMaxFrameDuration.seconds
        if frame.isFinite, frame > 0 { longest = min(longest, frame) }
        return (f.minExposureDuration.seconds, longest)
    }

    private func applyExposure(_ s: Double, _ i: Float) {
        guard let d = device, d.isExposureModeSupported(.custom), (try? d.lockForConfiguration()) != nil else { return }
        let lim = exposureLimits(d)
        let dur = min(max(s, lim.shortest), lim.longest)
        let v = min(max(i, d.activeFormat.minISO), d.activeFormat.maxISO)
        d.setExposureModeCustom(duration: CMTime(seconds: dur, preferredTimescale: 1_000_000), iso: v, completionHandler: nil)
        d.unlockForConfiguration()
    }

    private func applyKelvin(_ k: Float, _ tint: Float) {
        guard let d = device, d.isLockingWhiteBalanceWithCustomDeviceGainsSupported, (try? d.lockForConfiguration()) != nil else { return }
        var g = d.deviceWhiteBalanceGains(for: .init(temperature: k, tint: tint))
        let top = d.maxWhiteBalanceGain
        g.redGain = min(max(g.redGain, 1), top); g.greenGain = min(max(g.greenGain, 1), top); g.blueGain = min(max(g.blueGain, 1), top)
        d.setWhiteBalanceModeLocked(with: g, completionHandler: nil)
        d.unlockForConfiguration()
    }

    /// 세션 큐에서. 지금 센서 형식이 되는 셔터 · ISO 눈금
    private func refreshSteps() {
        guard let d = device else { return }
        let lim = exposureLimits(d)
        let s = Manual.shutters(shortest: lim.shortest, longest: lim.longest)
        let i = Manual.isos(min: d.activeFormat.minISO, max: d.activeFormat.maxISO)
        DispatchQueue.main.async { self.shutterSteps = s; self.isoSteps = i }
    }

    /// 0.1초마다: 마이크 크기는 매번, 노출 · 색온도 · 초점 값은 0.4초마다
    private func tick() {
        meterTick &+= 1
        if mode == .video, audioInput != nil, session.isRunning,
           let ch = audioOutput.connection(with: .audio)?.audioChannels, !ch.isEmpty {
            let v = ch.prefix(2).map { min(max(($0.peakHoldLevel + 60) / 60, 0), 1) }
            if v != audioLevels { audioLevels = v }
        } else if !audioLevels.isEmpty { audioLevels = [] }
        if meterTick % 4 == 0 { readMeter() }
    }

    /// 자동일 때 카메라가 고른 값을 읽어 표시
    private func readMeter() {
        guard let d = device, session.isRunning else { return }
        if !manualFocus {
            let p = (d.lensPosition * 100).rounded() / 100
            if p != lensPosition { lensPosition = p }
        }
        if !manualExposure {
            let s = d.exposureDuration.seconds, i = d.iso
            if s.isFinite, s > 0, abs(s - shutter) / shutter > 0.02 { shutter = s }
            if abs(i - iso) >= 1 { iso = i }
        }
        if !manualWB {
            var g = d.deviceWhiteBalanceGains
            let top = d.maxWhiteBalanceGain
            guard g.redGain > 0, top >= 1 else { return }
            g.redGain = min(max(g.redGain, 1), top); g.greenGain = min(max(g.greenGain, 1), top); g.blueGain = min(max(g.blueGain, 1), top)
            let k = (d.temperatureAndTintValues(for: g).temperature / 50).rounded() * 50
            if k.isFinite, k != kelvin { kelvin = k }
        }
    }

    // MARK: 방향 (화면 회전을 잠가도 폰을 가로로 들면 가로 사진)

    private func startMotion() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 0.2
        motion.startDeviceMotionUpdates(to: OperationQueue()) { [weak self] m, _ in
            guard let self, let g = m?.gravity, abs(g.z) < 0.85 else { return }   // 평평하게 두면 그대로
            let o: UIDeviceOrientation = abs(g.y) >= abs(g.x)
                ? (g.y < 0 ? .portrait : .portraitUpsideDown)
                : (g.x < 0 ? .landscapeLeft : .landscapeRight)
            self.lock.lock(); let was = self.orientation; self.lock.unlock()
            // 45도 언저리에서 세로 · 가로가 왔다 갔다 하지 않게: 바꿀 땐 새 방향으로 확실히(축에서 35도 안) 기울었을 때만
            guard o == was || Self.decisive(x: g.x, y: g.y) else { return }
            self.setOrientation(o)
        }
    }

    /// 중력이 한 축 쪽으로 확실히 기울었나 (대각선 근처면 false)
    static func decisive(x: Double, y: Double) -> Bool {
        let n = (x * x + y * y).squareRoot()
        return n > 0.3 && max(abs(x), abs(y)) / n >= 0.82
    }

    private func setOrientation(_ o: UIDeviceOrientation) {
        lock.lock(); orientation = o; let i = interfaceTurn; lock.unlock()
        updateUIAngle(Self.relative(o, to: i))
    }

    /// 아이콘을 돌릴 각도 = 화면 기준으로 폰이 돌아간 만큼
    private func updateUIAngle(_ r: UIDeviceOrientation) {
        let a: Double = r == .landscapeLeft ? 90 : (r == .landscapeRight ? -90 : (r == .portraitUpsideDown ? 180 : 0))
        DispatchQueue.main.async { if self.uiAngle != a { self.uiAngle = a } }
    }

    // MARK: 화면이 몸통과 어긋난 기기 (아이폰 듀오)
    // 카메라 영상(세로 고정)과 중력은 「몸통」 기준이다. 보통 폰은 화면 = 몸통이라 화면 방향이 늘 세로(0)지만,
    // 듀오는 접은 화면 · 펼친 화면이 몸통과 90도 어긋나 있다(2026-12-09). 사진 방향은 몸통 기준 중력(orientation) 그대로,
    // 미리보기 · 아이콘 · 초점 점은 「화면이 몸통 기준으로 돌아간 만큼(interfaceTurn)」을 빼서 맞춘다.

    /// 지금 화면이 몸통 기준으로 어느 쪽인가 (InterfaceProbe 가 RotationCoordinator 로 잰다)
    private var interfaceTurn: UIDeviceOrientation = .portrait

    func setInterface(quarter q: Int) {
        let d = Self.fromQuarter(q)
        lock.lock(); let changed = interfaceTurn != d; interfaceTurn = d; let o = orientation; lock.unlock()
        if changed { updateUIAngle(Self.relative(o, to: d)) }
    }

    /// 미리보기 각도(세로로 받은 영상 기준 90 = 화면도 몸통 세로) → 화면이 몸통 기준으로 돈 횟수
    static func faceQuarter(previewAngle a: CGFloat) -> Int {
        let q = Int(((90 - a) / 90).rounded())
        return ((q % 4) + 4) % 4
    }

    static func deviceEquivalent(_ io: UIInterfaceOrientation) -> UIDeviceOrientation {
        switch io {
        case .landscapeLeft: .landscapeRight
        case .landscapeRight: .landscapeLeft
        case .portraitUpsideDown: .portraitUpsideDown
        default: .portrait
        }
    }

    /// 세로 0 · 가로왼쪽 1 · 거꾸로 2 · 가로오른쪽 3 (upright 가 돌리는 각도 ÷ 90)
    static func quarter(_ o: UIDeviceOrientation) -> Int {
        switch o { case .landscapeLeft: 1; case .portraitUpsideDown: 2; case .landscapeRight: 3; default: 0 }
    }

    static func fromQuarter(_ q: Int) -> UIDeviceOrientation {
        [.portrait, .landscapeLeft, .portraitUpsideDown, .landscapeRight][((q % 4) + 4) % 4]
    }

    /// 화면 기준으로 본 폰 방향
    static func relative(_ o: UIDeviceOrientation, to screen: UIDeviceOrientation) -> UIDeviceOrientation {
        fromQuarter(quarter(o) - quarter(screen))
    }

    /// 화면 위 한 점(0...1, 왼쪽 위 기준) → 세로 화면이었다면의 점. 화면이 k번(90도씩) 돌아간 만큼 되돌림
    static func unrotatePoint(_ p: CGPoint, quarters k: Int) -> CGPoint {
        var q = p
        for _ in 0..<(((k % 4) + 4) % 4) { q = CGPoint(x: 1 - q.y, y: q.x) }
        return q
    }

    private static func videoOrientation(_ o: UIDeviceOrientation) -> AVCaptureVideoOrientation {
        switch o {
        case .landscapeLeft: .landscapeRight
        case .landscapeRight: .landscapeLeft
        case .portraitUpsideDown: .portraitUpsideDown
        default: .portrait
        }
    }

    /// 세로로 들어오는 프레임을 폰 방향에 맞게 돌림
    static func upright(_ img: CIImage, _ o: UIDeviceOrientation) -> CIImage {
        let angle: CGFloat
        switch o {
        case .landscapeLeft: angle = .pi / 2
        case .landscapeRight: angle = -.pi / 2
        case .portraitUpsideDown: angle = .pi
        default: return img
        }
        let r = img.transformed(by: CGAffineTransform(rotationAngle: angle))
        return r.transformed(by: CGAffineTransform(translationX: -r.extent.minX, y: -r.extent.minY))
    }

    /// 미리보기에 보이는 부분 = 세로 카메라 프레임의 어느 네모인가 (왼쪽 위 기준 0...1).
    /// 가로로 들면 프레임 비율 자르기를 가로로 세운 사진에서 하므로 그 네모를 세로 프레임으로 되돌려 잰다
    static func visibleRect(frame fs: CGSize, settings s: Settings, orientation o: UIDeviceOrientation) -> CGRect {
        let full = CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: fs))
        let up = upright(full, o)
        let e = up.extent.integral
        let b = cropBox(w: Int(e.width), h: Int(e.height), frame: s.frame, flip: s.frameFlip, cx: s.cropX, cy: s.cropY)
        // 세운 사진 위 네모 (Core Image 좌표) → 세로 프레임 위로 되돌림
        let cut = CGRect(x: e.minX + CGFloat(b.x), y: e.minY + e.height - CGFloat(b.y + b.h), width: CGFloat(b.w), height: CGFloat(b.h))
        // 세운 사진은 원점에 있으므로 되돌리는 회전(+원점 맞춤)만 걸면 세로 프레임 좌표
        let back = cut.applying(unturnTransform(e, o))
        // 왼쪽 위 기준으로
        return CGRect(x: back.minX / fs.width, y: (fs.height - back.maxY) / fs.height,
                      width: back.width / fs.width, height: back.height / fs.height)
    }

    /// unturn 이 거는 회전 (원점 맞추기 전)
    private static func unturnTransform(_ e: CGRect, _ o: UIDeviceOrientation) -> CGAffineTransform {
        let angle: CGFloat
        switch o {
        case .landscapeLeft: angle = -.pi / 2
        case .landscapeRight: angle = .pi / 2
        case .portraitUpsideDown: angle = .pi
        default: return .identity
        }
        let t = CGAffineTransform(rotationAngle: angle)
        let r = e.applying(t)
        return t.concatenating(CGAffineTransform(translationX: -r.minX, y: -r.minY))
    }

    /// upright 의 반대 (가로로 세워 만든 미리보기를 세로 화면에 다시 눕힘)
    static func unturn(_ img: CIImage, _ o: UIDeviceOrientation) -> CIImage {
        switch o {
        case .landscapeLeft: return upright(img, .landscapeRight)
        case .landscapeRight: return upright(img, .landscapeLeft)
        case .portraitUpsideDown: return upright(img, .portraitUpsideDown)
        default: return img
        }
    }

    // MARK: 사진

    func capturePhoto() {
        guard gate?() ?? true else { return }
        let (_, _, _, o) = snapshot()
        let flashMode = flash
        DispatchQueue.main.async { self.processing += 1 }
        sessionQueue.async {
            if let c = self.photoOutput.connection(with: .video), c.isVideoOrientationSupported {
                c.videoOrientation = Self.videoOrientation(o)
            }
            let ps = AVCapturePhotoSettings()
            if self.photoOutput.supportedFlashModes.contains(flashMode) { ps.flashMode = flashMode }
            ps.photoQualityPrioritization = .balanced
            self.photoOutput.capturePhoto(with: ps, delegate: self)
        }
    }

    private func finishPhoto(_ data: Data?) {
        let (s, g, wm, _) = snapshot()
        photoQueue.async {
            defer { DispatchQueue.main.async { self.processing -= 1 } }
            guard let data, let img = CIImage(data: data, options: [.applyOrientationProperty: true]) else {
                DispatchQueue.main.async { self.message = "사진을 읽지 못했어요" }
                return
            }
            let r = Renderer.shared
            let out = r.process(img, settings: s, grade: g, watermark: wm, grainScale: max(img.extent.width, img.extent.height) / 1440)
            guard let jpeg = r.jpeg(out) else { return }
            let thumb = r.uiImage(out, maxSide: 240)
            Task {
                do {
                    try await self.saveImage(jpeg)
                    await MainActor.run {
                        self.lastOriginal = img
                        self.lastThumb = thumb
                        self.onSaved?(s)
                    }
                } catch {
                    await MainActor.run { self.message = error.localizedDescription }
                }
            }
        }
    }

    // MARK: 영상 (필터를 입힌 프레임을 바로 기록)

    /// 찍기 · 녹화 시작 전에 묻기 (PRO 기능을 쓰는데 구독이 없으면 결제 화면을 띄우고 false)
    var gate: (() -> Bool)?

    func toggleRecording() {
        if isRecording { stopRecording() } else if gate?() ?? true { startRecording() }
    }

    /// 볼륨 버튼 · 카메라 컨트롤로 누른 셔터. 화면 셔터와 같은 일을 하되, 카메라가 돌고 있을 때만
    /// (편집 화면이 덮여 있거나 권한이 없으면 아무 일도 안 함)
    func hardwareShutter() {
        DispatchQueue.main.async {
            guard self.authorized == true, self.session.isRunning else { return }
            if self.mode == .video { self.toggleRecording() } else { self.capturePhoto() }
        }
    }

    private func startRecording() {
        let (s, _, _, o) = snapshot()
        let spec = video
        isRecording = true
        recordSeconds = 0
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.recordSeconds += 1 }
        videoQueue.async {
            self.recordOrientation = o
            self.recordSpec = spec
            self.recordSettings = s
            self.wantRecord = true
        }
    }

    func stopRecording() {
        timer?.invalidate(); timer = nil
        isRecording = false
        videoQueue.async {
            self.wantRecord = false
            guard let w = self.writer else { return }
            self.writerVideo?.markAsFinished()
            self.writerAudio?.markAsFinished()
            self.writer = nil; self.writerVideo = nil; self.writerAudio = nil; self.adaptor = nil; self.recordStart = nil
            let url = w.outputURL
            DispatchQueue.main.async { self.processing += 1 }
            w.finishWriting {
                Task {
                    do {
                        if w.status == .completed { try await PhotoSaver.save(videoURL: url) }
                        else { throw w.error ?? CocoaError(.fileWriteUnknown) }
                        await MainActor.run { self.message = "영상을 저장했어요" }
                    } catch {
                        await MainActor.run { self.message = "영상 저장 실패: \(error.localizedDescription)" }
                    }
                    try? FileManager.default.removeItem(at: url)
                    await MainActor.run { self.processing -= 1 }
                }
            }
        }
    }

    private func makeWriter(width: Int, height: Int, at time: CMTime) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("FOFilter-\(UUID().uuidString).mov")
        guard let w = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return }
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: recordSpec.codec.type,
            AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: recordSpec.bitrate(width: width, height: height),
                AVVideoExpectedSourceFrameRateKey: recordSpec.fps,
            ],
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ])
        video.expectsMediaDataInRealTime = true
        let ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
        guard w.canAdd(video) else { return }
        w.add(video)
        var audio: AVAssetWriterInput?
        if audioInput != nil {
            let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 1, AVSampleRateKey: 44_100, AVEncoderBitRateKey: 128_000,
            ])
            a.expectsMediaDataInRealTime = true
            if w.canAdd(a) { w.add(a); audio = a }
        }
        guard w.startWriting() else { return }
        w.startSession(atSourceTime: time)
        writer = w; writerVideo = video; writerAudio = audio; adaptor = ad; recordStart = time
    }

    private func appendVideo(_ image: CIImage, at time: CMTime) {
        if writer == nil {
            makeWriter(width: Int(image.extent.width) & ~1, height: Int(image.extent.height) & ~1, at: time)
        }
        guard let ad = adaptor, let input = writerVideo, input.isReadyForMoreMediaData, let pool = ad.pixelBufferPool else { return }
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
        guard let pb else { return }
        let r = Renderer.shared
        r.context.render(image, to: pb, bounds: CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb)), colorSpace: r.srgb)
        ad.append(pb, withPresentationTime: time)
    }
}

extension CameraController: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === audioOutput {
            if let a = writerAudio, let start = recordStart, a.isReadyForMoreMediaData,
               CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(sampleBuffer), start) >= 0 {
                a.append(sampleBuffer)
            }
            return
        }
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        frameIndex &+= 1
        let base = CIImage(cvPixelBuffer: pb)
        showPreview(base, time: CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
    }

    private func showPreview(_ base: CIImage, time: CMTime) {
        let (s, g, wm, o) = snapshot()
        let r = Renderer.shared
        lock.lock(); frameSize = base.extent.size; lock.unlock()

        if wantRecord {
            let rs = recordSettings
            let img = r.process(Self.upright(base, recordOrientation), settings: rs, grade: g, watermark: wm,
                                grainScale: 1, seed: frameIndex)
            appendVideo(img, at: time)
        }

        lock.lock(); let view = preview; lock.unlock()
        // 미리보기: 보이는 그대로 찍히게 프레임·색·워터마크까지.
        // 가로로 들면 찍히는 사진처럼 가로로 세워 프레임·날짜·워터마크를 얹은 뒤 화면 방향으로 되돌린다
        // (안 그러면 비율 자르기 · 날짜 위치가 실제 사진과 달라진다)
        lock.lock(); let face = interfaceTurn; lock.unlock()
        var shown = Self.unturn(r.process(Self.upright(base, o), settings: s, grade: g, watermark: wm, seed: frameIndex),
                                Self.relative(o, to: face))
        // 보조 표시는 색 맞추기 네모보다 먼저 (네모 테두리를 피킹이 잡지 않게)
        lock.lock(); let a = assistNow; lock.unlock()
        if a.histogram, frameIndex % 6 == 0 {
            let h = Assist.histogram(rgba: r.rgbaPixels(shown, maxSide: 64))
            DispatchQueue.main.async { self.histogram = h }
        }
        if a.zebra { shown = r.zebra(shown, phase: frameIndex) }
        if a.peaking { shown = r.peaking(shown) }
        lock.lock(); let matching = matchOn; if !matching { matchHave = false }; let have = matchHave; lock.unlock()
        if matching {
            // 장면에 맞는 색온도를 가끔 다시 잼 (회색 세계 가정 · 색 입히기 전 프레임에서), 튀지 않게 천천히 따라감
            if !have || frameIndex % 12 == 0 {
                let t = AutoFix.whiteBalance(rgba: r.rgbaPixels(base, maxSide: 48)).temperature
                matchTarget = have ? matchTarget * 0.8 + t * 0.2 : t
                lock.lock(); matchHave = true; lock.unlock()
            }
            let err = s.adjust.temperature - matchTarget
            shown = r.colorMatchPatch(shown, error: err)
            let hit = abs(err) < Self.matchTolerance
            if hit != matchWasHit {
                matchWasHit = hit
                DispatchQueue.main.async {
                    guard self.matchActive else { return }
                    self.colorMatched = hit
                    if hit { UIImpactFeedbackGenerator(style: .rigid).impactOccurred() }
                }
            }
        } else { matchWasHit = false }
        view?.display(shown)
    }
}

extension CameraController: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error {
            DispatchQueue.main.async { self.message = "촬영 실패: \(error.localizedDescription)"; self.processing -= 1 }
            return
        }
        finishPhoto(photo.fileDataRepresentation())
    }
}
