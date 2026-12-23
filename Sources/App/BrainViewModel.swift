import Combine
import Darwin
import Foundation
import UIKit

/// 自瞄回显需要的几何与遥测，全部是屏幕像素坐标。
struct AimOverlay: Equatable {
    var roiX: Float = 0
    var roiY: Float = 0
    var side: Float = 320
    var screenW: Float = 0
    var screenH: Float = 0
    var crosshairX: Float = 0
    var crosshairY: Float = 0
    /// 瞄准点 = 准星 + (errorX, errorY)
    var aimX: Float = 0
    var aimY: Float = 0
    var fingerX: Float = 0
    var fingerY: Float = 0
    var targetId: Int32 = -1
    var errorX: Float = 0
    var errorY: Float = 0
    var deadzone: Float = 0
    var stability: Float = 1
    var gainX: Float = 0
    var gainY: Float = 0
    var delayMs: Float = 0
    var action: UInt8 = 0
    var touching = false
    var shiftQ: Float = 0
}

final class BrainViewModel: ObservableObject {
    @Published private(set) var isListening = false
    @Published private(set) var listenerStatus = "未监听"
    // 固定显示 iPhone 热点网关地址（平板连热点后把帧发到这里）。
    @Published private(set) var localIP = BrainViewModel.fixedLocalIP
    @Published private(set) var clientDescription = "未连接"
    @Published private(set) var receivedFrameCount = 0
    @Published private(set) var framesPerSecond = 0.0
    @Published private(set) var latestSequence: UInt32?
    @Published private(set) var latestFrameByteCount = 0
    @Published private(set) var latestCaptureTsMs: UInt64?

    // MARK: - 推理

    @Published private(set) var latestInferMs: UInt32 = 0
    @Published private(set) var detectionCount = 0
    @Published private(set) var latestDetections: [Detection] = []
    @Published private(set) var latestFrame: UIImage?
    /// 检测框所在的坐标空间边长（320 / 416 / 模型自带）。
    @Published private(set) var previewInputSize = InputSizeStore.shared.value
    @Published private(set) var modelInfo: ModelInfo?
    @Published private(set) var engineSummary = "未加载模型"
    @Published private(set) var engineError: String?
    @Published private(set) var inputSize = InputSizeStore.shared.value
    @Published private(set) var aimOverlay = AimOverlay()

    let port: UInt16 = 9000

    /// 自瞄参数（界面可调，改动防抖后交给 bridge）。
    let aimSettings = AimSettingsStore()

    private let server = TCPServer()
    private var fpsWindowStartedAt = Date()
    private var framesInFPSWindow = 0

    private let coreLock = NSLock()
    private var inferCore = InferCore(engine: nil)

    // 控制核心：屏幕尺寸确定后创建，尺寸变化时重建。
    private var aimBridge: AimCoreBridge?
    private var aimBridgeScreen = CGSize.zero
    /// 待应用的参数。step 只在 TCP 接收线程调用，所以参数也统一在那一步落地，避免跨线程改 C++ 状态。
    private let settingsLock = NSLock()
    private var pendingAimSettings: ABSettings?
    private var pendingCalibrationReset = false
    // 平板时钟与设备时钟的偏差：取滑动窗口里的最小值（最快到达的那一帧最接近纯时钟差）。
    private var clockOffsetNs = 0.0
    private var offsetSamples: [Double] = []
    private let offsetWindowSize = 240
    /// 单程传输 + 端上处理延迟（均值减最小值），用来给平板实际施加的手指位移回填发送时刻。
    private var oneWayNs = 0.0

    init() {
        // 旧版本 Core ML EP 会往 tmp 写编译产物，启动时清一遍。
        Self.clearTemporaryDirectory()
        ModelStore.shared.ensureDirectory()

        aimSettings.onChange = { [weak self] in
            self?.queueAimSettingsApply()
        }

        server.onStateChange = { [weak self] state in
            if Thread.isMainThread {
                self?.apply(state)
            } else {
                DispatchQueue.main.async {
                    self?.apply(state)
                }
            }
        }

        server.onFrame = { [weak self] frame in
            DispatchQueue.main.async {
                self?.record(frame)
            }
        }

        // 推理与控制必须在本帧回包前完成，因此直接跑在 TCPServer 的接收队列上。
        server.processFrame = { [weak self] frame in
            self?.process(frame) ?? CSCTResponse()
        }

        installEngine()
    }

    deinit {
        server.stop()
    }

    /// 清掉学到的相机响应：删存档，并在下一次喂帧时把 bridge 的先验重置。
    func resetCalibration() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "aim.calib.gainX")
        defaults.removeObject(forKey: "aim.calib.gainY")
        defaults.removeObject(forKey: "aim.calib.delayS")

        settingsLock.lock()
        pendingCalibrationReset = true
        settingsLock.unlock()
    }

    func toggleListening() {
        if isListening {
            stopListening()
        } else {
            startListening()
        }
    }

    func startListening() {
        resetFrameStatistics()
        do {
            try server.start(port: port)
            isListening = true
            listenerStatus = "正在启动…"
        } catch {
            isListening = false
            listenerStatus = "错误：\(error.localizedDescription)"
        }
    }

    func stopListening() {
        server.stop()
    }

    // MARK: - 模型与引擎

    func importModel(from url: URL) throws {
        modelInfo = try ModelStore.shared.importModel(from: url)
        installEngine()
    }

    func deleteModel() throws {
        try ModelStore.shared.deleteCurrent()
        installEngine()
    }

    /// 清理缓存：只删临时产物，保留当前模型。
    func cleanupTemporaryFiles() -> String {
        ModelStore.shared.cleanupTemporaryFiles().text
    }

    func setInputSize(_ size: Int) {
        if InputSizeStore.shared.set(size) {
            inputSize = size
            installEngine()
        } else {
            inputSize = InputSizeStore.shared.value
        }
    }

    /// 重建引擎：模型导入/删除、输入边长变化后调用。
    private func installEngine() {
        let result = InferenceSetup.make(inputSize: InputSizeStore.shared.value)
        let core = InferCore(engine: result.engine)

        core.onPreview = { [weak self] pixelBuffer, detections, size in
            let image = ImageDecoder.cgImage(from: pixelBuffer).map { UIImage(cgImage: $0) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.latestFrame = image
                self.latestDetections = detections
                self.detectionCount = detections.count
                self.previewInputSize = size
            }
        }

        core.onInferError = { [weak self] message in
            DispatchQueue.main.async {
                self?.engineError = "推理错误：\(message)"
            }
        }

        coreLock.lock()
        inferCore = core
        coreLock.unlock()

        modelInfo = ModelStore.shared.current()
        engineSummary = result.name
        engineError = result.engine == nil ? result.detail : nil
    }

    private func process(_ frame: CSFRFrame) -> CSCTResponse {
        var response = CSCTResponse()
        // 只有 JPEG 载荷需要解码推理，其余格式原样回 0。
        guard Self.isJPEG(frame.payload) else { return response }

        coreLock.lock()
        let core = inferCore
        coreLock.unlock()

        let output = core.run(jpeg: frame.payload)
        response.inferMs = output.inferMs

        // 没有模型就没有可用的检测，不进入控制核心。
        guard core.hasEngine, !output.rgba.isEmpty else {
            DispatchQueue.main.async { [weak self] in
                self?.latestInferMs = output.inferMs
            }
            return response
        }

        // 时间对齐：captureTsMs 来自平板时钟，换算到设备单调时钟。
        // 偏差用窗口最小值而不是 EMA：EMA 会把网络延迟算进时钟差里，等于宣称每一帧都是刚拍的，
        // 那样 CameraMotion 就永远算不出“已下发但画面还没体现”的手指位移，修正会反复过冲。
        let nowNs = Int64(clock_gettime_nsec_np(CLOCK_UPTIME_RAW))
        let sentNs = Double(frame.captureTsMs) * 1_000_000
        let offset = Double(nowNs) - sentNs
        offsetSamples.append(offset)
        if offsetSamples.count > offsetWindowSize {
            offsetSamples.removeFirst(offsetSamples.count - offsetWindowSize)
        }
        let minOffset = offsetSamples.min() ?? offset
        let meanOffset = offsetSamples.reduce(0, +) / Double(offsetSamples.count)
        clockOffsetNs = minOffset
        oneWayNs = max(0, meanOffset - minOffset)
        let captureNs = Int64(sentNs + clockOffsetNs)

        let bridge = bridgeFor(screenWidth: Float(frame.screenW), screenHeight: Float(frame.screenH))
        bridge.roiX = Float(frame.roiX)
        bridge.roiY = Float(frame.roiY)

        // 参数改动只在这里落地（与本帧 step 同线程）。
        settingsLock.lock()
        let pendingSettings = pendingAimSettings
        pendingAimSettings = nil
        settingsLock.unlock()
        if let pendingSettings {
            bridge.applyAimSettings(pendingSettings)
        }

        // 反转开关同样只在喂帧这条线程上改；值没变就不碰，避免反复重置 Y 的学习。
        if bridge.invertY != aimSettings.invertY {
            bridge.invertY = aimSettings.invertY
        }
        if bridge.invertX != aimSettings.invertX {
            bridge.invertX = aimSettings.invertX
        }

        settingsLock.lock()
        let resetCalibration = pendingCalibrationReset
        pendingCalibrationReset = false
        settingsLock.unlock()
        if resetCalibration {
            bridge.resetCalibration()
        }

        // 检测框从 320/416 空间搬到屏幕像素：只加 ROI 偏移，宽高不变。
        let screenDetections = output.detections.map { detection -> ABDetection in
            let item = ABDetection()
            item.x = detection.x1 + Float(frame.roiX)
            item.y = detection.y1 + Float(frame.roiY)
            item.width = detection.width
            item.height = detection.height
            item.score = detection.score
            item.classId = Int32(detection.classId)
            item.clipFlags = 0
            return item
        }

        var control: ABControlResult?
        output.rgba.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            control = bridge.step(
                withRGBA: base,
                side: Int32(output.inputSize),
                stride: Int32(output.inputSize * 4),
                detections: screenDetections,
                captureNs: captureNs,
                arrivalNs: nowNs,
                steering: frame.steering,
                appliedDX: frame.appliedDX,
                appliedDY: frame.appliedDY,
                appliedAtNs: nowNs - Int64(oneWayNs)
            )
        }
        guard let control else { return response }

        response.action = control.action
        response.targetId = control.targetId
        response.fingerX = control.fingerX
        response.fingerY = control.fingerY
        response.errorX = control.errorX
        response.errorY = control.errorY
        response.deadzone = control.deadzone
        response.stability = control.stability
        response.gainX = control.gainX
        response.gainY = control.gainY
        response.delayMs = control.delayMs
        response.shiftQ = control.shiftQuality

        var overlay = AimOverlay()
        overlay.roiX = Float(frame.roiX)
        overlay.roiY = Float(frame.roiY)
        overlay.side = Float(output.inputSize)
        overlay.screenW = Float(frame.screenW)
        overlay.screenH = Float(frame.screenH)
        overlay.crosshairX = Float(frame.screenW) * 0.5
        overlay.crosshairY = Float(frame.screenH) * 0.5
        overlay.aimX = overlay.crosshairX + control.errorX
        overlay.aimY = overlay.crosshairY + control.errorY
        overlay.fingerX = control.fingerX
        overlay.fingerY = control.fingerY
        overlay.targetId = control.targetId
        overlay.errorX = control.errorX
        overlay.errorY = control.errorY
        overlay.deadzone = control.deadzone
        overlay.stability = control.stability
        overlay.gainX = control.gainX
        overlay.gainY = control.gainY
        overlay.delayMs = control.delayMs
        overlay.action = control.action
        overlay.touching = control.touching
        overlay.shiftQ = control.shiftQuality

        DispatchQueue.main.async { [weak self] in
            self?.latestInferMs = output.inferMs
            self?.aimOverlay = overlay
        }
        return response
    }

    private func bridgeFor(screenWidth: Float, screenHeight: Float) -> AimCoreBridge {
        let size = CGSize(width: CGFloat(screenWidth), height: CGFloat(screenHeight))
        if let aimBridge, aimBridgeScreen == size {
            return aimBridge
        }
        let bridge = AimCoreBridge(screenWidth: screenWidth, screenHeight: screenHeight)
        // 新 bridge 用当前参数初始化（之后的改动按 pending 方式落地）。
        bridge.invertY = aimSettings.invertY
        bridge.invertX = aimSettings.invertX
        bridge.applyAimSettings(aimSettings.makeSettings(screenWidth: screenWidth, screenHeight: screenHeight))
        aimBridge = bridge
        aimBridgeScreen = size
        settingsLock.lock()
        pendingAimSettings = nil
        settingsLock.unlock()
        return bridge
    }

    /// 参数变了：算出这一份，等下一次 step 落地。
    private func queueAimSettingsApply() {
        settingsLock.lock()
        let screen = aimBridgeScreen
        settingsLock.unlock()
        guard screen.width > 0, screen.height > 0 else { return }
        let settings = aimSettings.makeSettings(
            screenWidth: Float(screen.width),
            screenHeight: Float(screen.height)
        )
        settingsLock.lock()
        pendingAimSettings = settings
        settingsLock.unlock()
    }

    /// 清空 tmp（旧 Core ML 编译缓存、临时导出文件）。
    private static func clearTemporaryDirectory() {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory
        guard let items = try? fm.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil) else {
            return
        }
        for item in items {
            try? fm.removeItem(at: item)
        }
    }

    private static func isJPEG(_ data: Data) -> Bool {
        data.count >= 3 && data.prefix(3).elementsEqual([0xFF, 0xD8, 0xFF])
    }

    private func apply(_ state: TCPServerState) {
        switch state {
        case .stopped:
            isListening = false
            listenerStatus = "未监听"
            clientDescription = "未连接"
            resetFrameStatistics()
        case .listening:
            isListening = true
            listenerStatus = "已监听"
            clientDescription = "未连接"
        case .clientConnected(let endpoint):
            isListening = true
            listenerStatus = "客户端已连接"
            clientDescription = endpoint
        case .clientDisconnected:
            listenerStatus = isListening ? "已监听" : "未监听"
            clientDescription = "未连接"
        case .error(let message):
            listenerStatus = "错误：\(message)"
            clientDescription = "未连接"
        }
    }

    private func record(_ frame: CSFRFrame) {
        receivedFrameCount += 1
        latestSequence = frame.seq
        latestFrameByteCount = ProtocolV2.csfrHeaderSize + Int(frame.payloadLen)
        latestCaptureTsMs = frame.captureTsMs

        framesInFPSWindow += 1
        let now = Date()
        let elapsed = now.timeIntervalSince(fpsWindowStartedAt)
        if elapsed >= 1 {
            framesPerSecond = Double(framesInFPSWindow) / elapsed
            framesInFPSWindow = 0
            fpsWindowStartedAt = now
        }
    }

    private func resetFrameStatistics() {
        receivedFrameCount = 0
        framesPerSecond = 0
        latestSequence = nil
        latestFrameByteCount = 0
        latestCaptureTsMs = nil
        latestInferMs = 0
        detectionCount = 0
        latestDetections = []
        latestFrame = nil
        aimOverlay = AimOverlay()
        aimBridge?.reset()
        clockOffsetNs = 0
        offsetSamples.removeAll()
        fpsWindowStartedAt = Date()
        framesInFPSWindow = 0
    }

    private static let fixedLocalIP = "172.20.10.1"
}
