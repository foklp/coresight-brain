import Combine
import Darwin
import Foundation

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

    let port: UInt16 = 9000

    private let server = TCPServer()
    private var fpsWindowStartedAt = Date()
    private var framesInFPSWindow = 0

    init() {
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
