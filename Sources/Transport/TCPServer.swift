import Foundation
import Network

public enum TCPServerState: Equatable {
    case stopped
    case listening(port: UInt16)
    case clientConnected(endpoint: String)
    case clientDisconnected
    case error(String)
}

public enum TCPServerStartError: LocalizedError {
    case invalidPort(UInt16)

    public var errorDescription: String? {
        switch self {
        case .invalidPort(let port):
            return "无效端口：\(port)"
        }
    }
}

public final class TCPServer {
    public var onFrame: ((CSFRFrame) -> Void)?
    /// 回包前同步跑推理与控制，结果直接写进 CSCT。
    public var processFrame: ((CSFRFrame) -> CSCTResponse)?
    public var onStateChange: ((TCPServerState) -> Void)?

    private let queue = DispatchQueue(label: "com.coresight.brain.transport")
    private let maximumMessageSize = 16 * 1024 * 1024
    private var listener: NWListener?
    private var connection: NWConnection?
    private var receiveBuffer = Data()
    private var expectedBodyLength: Int?

    public init() {}

    public func start(port: UInt16 = 9000) throws {
        stop()

        guard let endpointPort = NWEndpoint.Port(rawValue: port) else {
            let error = TCPServerStartError.invalidPort(port)
            onStateChange?(.error(error.localizedDescription))
            throw error
        }

        do {
            let listener = try NWListener(using: .tcp, on: endpointPort)
            self.listener = listener

            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    self.onStateChange?(.listening(port: endpointPort.rawValue))
                case .failed(let error):
                    self.listenerFailed(error)
                default:
                    break
                }
            }

            listener.newConnectionHandler = { [weak self] newConnection in
                self?.accept(newConnection)
            }

            listener.start(queue: queue)
        } catch {
            onStateChange?(.error(error.localizedDescription))
            throw error
        }
    }

    public func stop() {
        listener?.cancel()
        connection?.cancel()
        listener = nil
        connection = nil
        receiveBuffer.removeAll(keepingCapacity: false)
        expectedBodyLength = nil
        onStateChange?(.stopped)
    }

    private func accept(_ newConnection: NWConnection) {
        if connection != nil {
            NSLog("拒绝额外客户端：\(String(describing: newConnection.endpoint))")
            newConnection.cancel()
            return
        }

        connection = newConnection
        receiveBuffer.removeAll(keepingCapacity: false)
        expectedBodyLength = nil

        newConnection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                guard self.connection === newConnection else { return }
                self.onStateChange?(.clientConnected(endpoint: String(describing: newConnection.endpoint)))
                self.receive(on: newConnection)
            case .failed(let error):
                self.handleConnectionError(error, on: newConnection)
            case .cancelled:
                self.handleDisconnection(on: newConnection)
            default:
                break
            }
        }

        newConnection.start(queue: queue)
    }

    private func receive(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) {
            [weak self] data, _, isComplete, error in
            guard let self, self.connection === connection else { return }

            if let data {
                self.receiveBuffer.append(data)
                self.processBuffer(for: connection)
            }

            if let error {
                self.handleConnectionError(error, on: connection)
                return
            }

            if isComplete {
                self.handleDisconnection(on: connection)
            } else if self.connection === connection {
                self.receive(on: connection)
            }
        }
    }

    private func processBuffer(for connection: NWConnection) {
        while self.connection === connection {
            if expectedBodyLength == nil {
                guard receiveBuffer.count >= 4 else { return }
                let bodyLength = receiveBuffer.prefix(4).reduce(UInt32(0)) {
                    ($0 << 8) | UInt32($1)
                }
                receiveBuffer.removeFirst(4)

                guard Int(bodyLength) <= maximumMessageSize else {
                    NSLog("消息体过大，断开客户端：\(bodyLength) 字节")
                    handleDisconnection(on: connection)
                    return
                }
                expectedBodyLength = Int(bodyLength)
            }

            guard let bodyLength = expectedBodyLength,
                  receiveBuffer.count >= bodyLength else { return }

            let body = Array(receiveBuffer.prefix(bodyLength))
            receiveBuffer.removeFirst(bodyLength)
            expectedBodyLength = nil

            guard let frame = ProtocolV2.decodeCSFR(body) else {
                NSLog("已丢弃无效 CSFR 帧（\(body.count) 字节）")
                continue
            }

            onFrame?(frame)
            // 推理与控制都在接收队列上同步完成，保证回包描述的就是这一帧。
            let result = processFrame?(frame) ?? CSCTResponse()
            let response = ProtocolV2.encodeCSCT(
                seq: frame.seq,
                action: result.action,
                targetId: result.targetId,
                fingerX: result.fingerX,
                fingerY: result.fingerY,
                errorX: result.errorX,
                errorY: result.errorY,
                deadzone: result.deadzone,
                stability: result.stability,
                gainX: result.gainX,
                gainY: result.gainY,
                delayMs: result.delayMs,
                inferMs: result.inferMs,
                shiftQ: result.shiftQ
            )
            send(response, on: connection)
        }
    }

    private func send(_ body: Data, on connection: NWConnection) {
        var length = UInt32(body.count).bigEndian
        var packet = Data(capacity: 4 + body.count)
        withUnsafeBytes(of: &length) { bytes in
            packet.append(contentsOf: bytes)
        }
        packet.append(body)

        connection.send(content: packet, completion: .contentProcessed { [weak self] error in
            if let error {
                self?.handleConnectionError(error, on: connection)
            }
        })
    }

    private func handleDisconnection(on connection: NWConnection) {
        guard self.connection === connection else { return }
        self.connection = nil
        receiveBuffer.removeAll(keepingCapacity: false)
        expectedBodyLength = nil
        connection.cancel()
        onStateChange?(.clientDisconnected)
    }

    private func handleConnectionError(_ error: Error, on connection: NWConnection) {
        guard self.connection === connection else { return }
        self.connection = nil
        receiveBuffer.removeAll(keepingCapacity: false)
        expectedBodyLength = nil
        connection.cancel()
        NSLog("客户端错误：\(error.localizedDescription)")
        onStateChange?(.error(error.localizedDescription))
    }

    private func listenerFailed(_ error: Error) {
        listener?.cancel()
        listener = nil
        connection?.cancel()
        connection = nil
        receiveBuffer.removeAll(keepingCapacity: false)
        expectedBodyLength = nil
        NSLog("监听错误：\(error.localizedDescription)")
        onStateChange?(.error(error.localizedDescription))
    }
}
