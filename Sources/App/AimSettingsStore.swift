import Combine
import Foundation

/// 自瞄参数：界面可调、UserDefaults 持久化、改动后防抖 50ms 应用到控制核心。
final class AimSettingsStore: ObservableObject {

    /// 防抖结束后触发，由 BrainViewModel 负责把参数交给当前 bridge。
    var onChange: (() -> Void)?

    @Published var zone: Int { didSet { schedule() } }
    @Published var strength: Float { didSet { schedule() } }
    @Published var fovRadiusPx: Float { didSet { schedule() } }
    @Published var priority: Int { didSet { schedule() } }
    @Published var yieldWhileLooking: Bool { didSet { schedule() } }
    @Published var afterLanding: Int { didSet { schedule() } }
    @Published var switching: Int { didSet { schedule() } }
    /// 锚点以屏幕宽高的比例保存（0.5…0.9），应用时再乘屏幕尺寸。
    @Published var anchorXFraction: Float { didSet { schedule() } }
    @Published var anchorYFraction: Float { didSet { schedule() } }
    @Published var anchorRadiusPx: Float { didSet { schedule() } }
    @Published var maxFingerSpeedPxS: Float { didSet { schedule() } }
    @Published var deadzoneMinPx: Float { didSet { schedule() } }
    @Published var deadzoneBoxFraction: Float { didSet { schedule() } }
    @Published var lockLossSeconds: Float { didSet { schedule() } }
    @Published var switchRatio: Float { didSet { schedule() } }
    @Published var switchHoldSeconds: Float { didSet { schedule() } }
    /// 反转上下 / 左右，默认关。
    @Published var invertY: Bool { didSet { schedule() } }
    @Published var invertX: Bool { didSet { schedule() } }

    private enum Key {
        static let zone = "aim.zone"
        static let strength = "aim.strength"
        static let fov = "aim.fovRadiusPx"
        static let priority = "aim.priority"
        static let yield = "aim.yieldWhileLooking"
        static let afterLanding = "aim.afterLanding"
        static let switching = "aim.switching"
        static let anchorX = "aim.anchorXFraction"
        static let anchorY = "aim.anchorYFraction"
        static let anchorRadius = "aim.anchorRadiusPx"
        static let maxSpeed = "aim.maxFingerSpeedPxS"
        static let deadzoneMin = "aim.deadzoneMinPx"
        static let deadzoneBox = "aim.deadzoneBoxFraction"
        static let lockLoss = "aim.lockLossSeconds"
        static let switchRatio = "aim.switchRatio"
        static let switchHold = "aim.switchHoldSeconds"
        static let invertY = "aim.invertY"
        static let invertX = "aim.invertX"
    }

    private let defaults: UserDefaults
    private var pendingApply: DispatchWorkItem?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // 构造期间赋值不会触发 didSet，直接按存储值或默认值填。
        zone = Self.intValue(defaults, Key.zone, 0)
        strength = Self.floatValue(defaults, Key.strength, 0.6)
        fovRadiusPx = Self.floatValue(defaults, Key.fov, 220)
        priority = Self.intValue(defaults, Key.priority, 0)
        yieldWhileLooking = defaults.object(forKey: Key.yield) == nil
            ? true
            : defaults.bool(forKey: Key.yield)
        afterLanding = Self.intValue(defaults, Key.afterLanding, 0)
        switching = Self.intValue(defaults, Key.switching, 1)
        anchorXFraction = Self.floatValue(defaults, Key.anchorX, 0.75)
        anchorYFraction = Self.floatValue(defaults, Key.anchorY, 0.55)
        anchorRadiusPx = Self.floatValue(defaults, Key.anchorRadius, 250)
        maxFingerSpeedPxS = Self.floatValue(defaults, Key.maxSpeed, 3200)
        deadzoneMinPx = Self.floatValue(defaults, Key.deadzoneMin, 2)
        deadzoneBoxFraction = Self.floatValue(defaults, Key.deadzoneBox, 0.04)
        lockLossSeconds = Self.floatValue(defaults, Key.lockLoss, 0.15)
        switchRatio = Self.floatValue(defaults, Key.switchRatio, 0.7)
        switchHoldSeconds = Self.floatValue(defaults, Key.switchHold, 0.15)
        invertY = defaults.object(forKey: Key.invertY) == nil
            ? false
            : defaults.bool(forKey: Key.invertY)
        invertX = defaults.object(forKey: Key.invertX) == nil
            ? false
            : defaults.bool(forKey: Key.invertX)
    }

    // MARK: - 应用

    /// 生成一份可交给 bridge 的参数（锚点已换算成屏幕像素）。
    func makeSettings(screenWidth: Float, screenHeight: Float) -> ABSettings {
        let settings = ABSettings()
        settings.aimZone = Int32(zone)
        settings.strength = strength
        settings.fovRadiusPx = fovRadiusPx
        settings.priority = Int32(priority)
        settings.yieldWhileLooking = yieldWhileLooking
        settings.afterLanding = Int32(afterLanding)
        settings.switching = Int32(switching)
        settings.anchorX = anchorXFraction * screenWidth
        settings.anchorY = anchorYFraction * screenHeight
        settings.anchorRadiusPx = anchorRadiusPx
        settings.maxFingerSpeedPxS = maxFingerSpeedPxS
        settings.deadzoneMinPx = deadzoneMinPx
        settings.deadzoneBoxFraction = deadzoneBoxFraction
        settings.lockLossSeconds = lockLossSeconds
        settings.switchRatio = switchRatio
        settings.switchHoldSeconds = switchHoldSeconds
        return settings
    }

    func resetToDefaults() {
        zone = 0
        strength = 0.6
        fovRadiusPx = 220
        priority = 0
        yieldWhileLooking = true
        afterLanding = 0
        switching = 1
        anchorXFraction = 0.75
        anchorYFraction = 0.55
        anchorRadiusPx = 250
        maxFingerSpeedPxS = 3200
        deadzoneMinPx = 2
        deadzoneBoxFraction = 0.04
        lockLossSeconds = 0.15
        switchRatio = 0.7
        switchHoldSeconds = 0.15
        invertY = false
        invertX = false
    }

    // MARK: - 内部

    private func schedule() {
        persist()
        pendingApply?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.onChange?()
        }
        pendingApply = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: item)
    }

    private func persist() {
        defaults.set(zone, forKey: Key.zone)
        defaults.set(Double(strength), forKey: Key.strength)
        defaults.set(Double(fovRadiusPx), forKey: Key.fov)
        defaults.set(priority, forKey: Key.priority)
        defaults.set(yieldWhileLooking, forKey: Key.yield)
        defaults.set(afterLanding, forKey: Key.afterLanding)
        defaults.set(switching, forKey: Key.switching)
        defaults.set(Double(anchorXFraction), forKey: Key.anchorX)
        defaults.set(Double(anchorYFraction), forKey: Key.anchorY)
        defaults.set(Double(anchorRadiusPx), forKey: Key.anchorRadius)
        defaults.set(Double(maxFingerSpeedPxS), forKey: Key.maxSpeed)
        defaults.set(Double(deadzoneMinPx), forKey: Key.deadzoneMin)
        defaults.set(Double(deadzoneBoxFraction), forKey: Key.deadzoneBox)
        defaults.set(Double(lockLossSeconds), forKey: Key.lockLoss)
        defaults.set(Double(switchRatio), forKey: Key.switchRatio)
        defaults.set(Double(switchHoldSeconds), forKey: Key.switchHold)
        defaults.set(invertY, forKey: Key.invertY)
        defaults.set(invertX, forKey: Key.invertX)
    }

    private static func intValue(_ defaults: UserDefaults, _ key: String, _ fallback: Int) -> Int {
        defaults.object(forKey: key) == nil ? fallback : defaults.integer(forKey: key)
    }

    private static func floatValue(_ defaults: UserDefaults, _ key: String, _ fallback: Float) -> Float {
        defaults.object(forKey: key) == nil ? fallback : defaults.float(forKey: key)
    }
}
