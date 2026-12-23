import Combine
import Darwin
import Foundation
import UIKit

final class BrainViewModel: ObservableObject {
    @Published private(set) var isListening = false
    @Published private(set) var listenerStatus = "未监听"
    @Published private(set) var localIP = BrainViewModel.localIPv4Address() ?? "未知"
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

    let port: UInt16 = 9000

    private let server = TCPServer()
    private var fpsWindowStartedAt = Date()
    private var framesInFPSWindow = 0

    private let coreLock = NSLock()
    private var inferCore = InferCore(engine: nil)

    init() {
        ModelStore.shared.ensureDirectory()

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

        // 推理必须在本帧回包前完成，因此直接跑在 TCPServer 的接收队列上。
        server.inferFrame = { [weak self] frame in
            self?.infer(frame) ?? 0
        }

        installEngine()
    }

    deinit {
        server.stop()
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

    private func infer(_ frame: CSFRFrame) -> UInt32 {
        // 只有 JPEG 载荷需要解码推理，其余格式保持 inferMs=0。
        guard Self.isJPEG(frame.payload) else { return 0 }

        coreLock.lock()
        let core = inferCore
        coreLock.unlock()

        let output = core.run(jpeg: frame.payload)
        DispatchQueue.main.async { [weak self] in
            self?.latestInferMs = output.inferMs
        }
        return output.inferMs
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
        fpsWindowStartedAt = Date()
        framesInFPSWindow = 0
    }

    private static func localIPv4Address() -> String? {
        var addressList: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addressList) == 0 else { return nil }
        defer { freeifaddrs(addressList) }

        var fallback: String?
        var current = addressList

        while let interface = current {
            defer { current = interface.pointee.ifa_next }

            guard let address = interface.pointee.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET) else {
                continue
            }

            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(
                address,
                socklen_t(MemoryLayout<sockaddr_in>.size),
                &host,
                socklen_t(host.count),
                nil,
                0,
                NI_NUMERICHOST
            ) == 0 else {
                continue
            }

            let interfaceName = String(cString: interface.pointee.ifa_name)
            let ipAddress = String(cString: host)
            if interfaceName == "en0" {
                return ipAddress
            }
            if fallback == nil, interfaceName != "lo0" {
                fallback = ipAddress
            }
        }

        return fallback
    }
}
