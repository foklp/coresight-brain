import Foundation

public struct CSFRFrame: Equatable {
    public let seq: UInt32
    public let captureTsMs: UInt64
    public let screenW: UInt16
    public let screenH: UInt16
    public let roiX: Int16
    public let roiY: Int16
    public let inputSize: UInt16
    public let fmt: UInt8
    public let flags: UInt8
    public let appliedDX: Float
    public let appliedDY: Float
    public let steering: Float
    public let payloadLen: UInt32
    public let payload: Data
}

/// CSCT 回包里随帧返回的控制结果。
public struct CSCTResponse: Equatable {
    /// 0 none / 1 down / 2 move / 3 up
    public var action: UInt8 = 0
    public var targetId: Int32 = 0
    public var fingerX: Float = 0
    public var fingerY: Float = 0
    public var errorX: Float = 0
    public var errorY: Float = 0
    public var deadzone: Float = 0
    public var stability: Float = 0
    public var gainX: Float = 0
    public var gainY: Float = 0
    public var delayMs: Float = 0
    public var inferMs: UInt32 = 0
    public var shiftQ: Float = 0

    public init() {}
}

public enum ProtocolV2 {
    public static let csfrHeaderSize = 44
    public static let csctSize = 60

    public static func decodeCSFR(_ body: [UInt8]) -> CSFRFrame? {
        guard body.count >= csfrHeaderSize,
              body.prefix(4).elementsEqual([0x43, 0x53, 0x46, 0x52]) else {
            return nil
        }

        let payloadLen = readUInt32(body, at: 40)
        guard Int(payloadLen) == body.count - csfrHeaderSize else {
            return nil
        }

        return CSFRFrame(
            seq: readUInt32(body, at: 4),
            captureTsMs: readUInt64(body, at: 8),
            screenW: readUInt16(body, at: 16),
            screenH: readUInt16(body, at: 18),
            roiX: Int16(bitPattern: readUInt16(body, at: 20)),
            roiY: Int16(bitPattern: readUInt16(body, at: 22)),
            inputSize: readUInt16(body, at: 24),
            fmt: body[26],
            flags: body[27],
            appliedDX: Float(bitPattern: readUInt32(body, at: 28)),
            appliedDY: Float(bitPattern: readUInt32(body, at: 32)),
            steering: Float(bitPattern: readUInt32(body, at: 36)),
            payloadLen: payloadLen,
            payload: Data(body[csfrHeaderSize...])
        )
    }

    public static func encodeCSCT(
        seq: UInt32,
        action: UInt8,
        targetId: Int32,
        fingerX: Float,
        fingerY: Float,
        errorX: Float,
        errorY: Float,
        deadzone: Float,
        stability: Float,
        gainX: Float,
        gainY: Float,
        delayMs: Float,
        inferMs: UInt32,
        shiftQ: Float
    ) -> Data {
        var data = Data(capacity: csctSize)
        data.append(contentsOf: [0x43, 0x53, 0x43, 0x54])
        appendLittleEndian(seq, to: &data)
        data.append(1)
        data.append(action)
        data.append(0)
        data.append(0)
        appendLittleEndian(targetId, to: &data)
        appendLittleEndian(fingerX.bitPattern, to: &data)
        appendLittleEndian(fingerY.bitPattern, to: &data)
        appendLittleEndian(errorX.bitPattern, to: &data)
        appendLittleEndian(errorY.bitPattern, to: &data)
        appendLittleEndian(deadzone.bitPattern, to: &data)
        appendLittleEndian(stability.bitPattern, to: &data)
        appendLittleEndian(gainX.bitPattern, to: &data)
        appendLittleEndian(gainY.bitPattern, to: &data)
        appendLittleEndian(delayMs.bitPattern, to: &data)
        appendLittleEndian(inferMs, to: &data)
        appendLittleEndian(shiftQ.bitPattern, to: &data)
        return data
    }

    private static func readUInt16(_ bytes: [UInt8], at offset: Int) -> UInt16 {
        UInt16(bytes[offset]) |
            (UInt16(bytes[offset + 1]) << 8)
    }

    private static func readUInt32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(bytes[offset]) |
            (UInt32(bytes[offset + 1]) << 8) |
            (UInt32(bytes[offset + 2]) << 16) |
            (UInt32(bytes[offset + 3]) << 24)
    }

    private static func readUInt64(_ bytes: [UInt8], at offset: Int) -> UInt64 {
        (0..<8).reduce(UInt64(0)) { result, index in
            result | (UInt64(bytes[offset + index]) << UInt64(index * 8))
        }
    }

    private static func appendLittleEndian<T: FixedWidthInteger>(
        _ value: T,
        to data: inout Data
    ) {
        var littleEndian = value.littleEndian
        withUnsafeBytes(of: &littleEndian) { bytes in
            data.append(contentsOf: bytes)
        }
    }
}
