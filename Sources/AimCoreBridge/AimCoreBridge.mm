//
// AimCoreBridge.mm
// 把 AimBuddy 的纯 C++ 控制核心接成一步可调用的接口。
//

#import "AimCoreBridge.h"

#include <algorithm>
#include <cmath>
#include <string>
#include <vector>

#include "aim_controller.h"
#include "camera_motion.h"
#include "global_motion.h"
#include "model_profile.h"
#include "tracker.h"

using namespace aimbuddy;

namespace {

/// 实测出来的相机响应先验：横纵一致，12.24 像素场景位移 / 像素手指位移。
constexpr float kPriorGainX = 12.24f;
constexpr float kPriorGainY = 12.24f;
constexpr float kPriorDelayS = 0.12f;
/// 上次启动学到的响应，用于跨启动热身。
constexpr float kSeedConfidence = 0.35f;

NSString *const kCalibGainXKey = @"aim.calib.gainX";
NSString *const kCalibGainYKey = @"aim.calib.gainY";
NSString *const kCalibDelayKey = @"aim.calib.delayS";

int clampInt(int32_t value, int low, int high) {
    if (value < low) return low;
    if (value > high) return high;
    return static_cast<int>(value);
}

/// 由 switchRatio / switchHoldSeconds 反推界面上的三档，仅用于回填。
int switchingOf(const AimSettings &settings) {
    if (settings.switchHoldSeconds <= 0.05f) return 2;
    if (settings.switchRatio <= 0.5f) return 2;
    if (settings.switchRatio >= 0.85f) return 0;
    return 1;
}

AimSettings makeSettings(float screenWidth, float screenHeight) {
    AimSettings settings;
    settings.zone = AimZone::kHead;
    settings.strength = 0.6f;
    settings.fovRadiusPx = 220.0f;
    settings.anchorX = 0.75f * screenWidth;
    settings.anchorY = 0.55f * screenHeight;
    settings.anchorRadiusPx = 250.0f;
    return settings;
}

}  // namespace

@implementation ABDetection
@end

@implementation ABControlResult
@end

@implementation ABSettings
@end

@implementation AimCoreBridge {
    AimSettings _settings;
    GlobalMotionEstimator _globalMotion;
    CameraMotion _cameraMotion;
    Tracker _tracker;
    ModelProfile _profile;
    /// AimController 没有默认构造，用指针持有。
    AimController *_controller;

    int64_t _previousNs;
    int64_t _lastCalibrationSaveNs;
    BOOL _hasSavedCalibration;
    float _savedGainX;
    float _savedGainY;
    float _savedDelayS;
    BOOL _invertY;
    BOOL _invertX;
    float _screenWidth;
    float _screenHeight;
}

- (instancetype)initWithScreenWidth:(float)screenWidth screenHeight:(float)screenHeight {
    self = [super init];
    if (!self) {
        return nil;
    }

    _previousNs = 0;
    _lastCalibrationSaveNs = 0;
    _hasSavedCalibration = NO;
    _savedGainX = 0.0f;
    _savedGainY = 0.0f;
    _savedDelayS = 0.0f;
    _invertY = NO;
    _invertX = NO;
    _screenWidth = screenWidth;
    _screenHeight = screenHeight;

    _settings = makeSettings(screenWidth, screenHeight);
    _controller = new AimController(_settings, &_cameraMotion);

    // 相机响应的先验：实测值，横纵 12.24，延迟 120ms。
    _cameraMotion.setPrior(CameraResponse{kPriorGainX, kPriorGainY, kPriorDelayS, _invertY}, true);
    // 手指位移由平板回传的真实位移记录（命令值会被平板节流/裁剪），所以关掉核里的自动记录。
    _cameraMotion.setRecordingFingers(false);
    [self seedCalibrationFromDefaults];

    _tracker.setConfig(TrackerConfig::forConfidence(0.75f));
    _tracker.setEgoMotion(&_cameraMotion);

    _profile = ModelProfile::parseRoles(
        "body,head,ignore,ignore,ignore,ignore,ignore,body,ignore", 9);

    _controller->setSettings(_settings);
    _controller->setCrosshair(screenWidth * 0.5f, screenHeight * 0.5f);

    _roiX = 0.0f;
    _roiY = 0.0f;
    return self;
}

- (void)dealloc {
    delete _controller;
}

- (void)reset {
    _globalMotion.reset();
    _cameraMotion.clear();
    _tracker.reset();
    _controller->release();
    _controller->forgetScene();
    _previousNs = 0;
}

/// 上次运行学到的响应：按 0.35 的置信度起手，省掉重新收敛的时间。
- (void)seedCalibrationFromDefaults {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if ([defaults objectForKey:kCalibGainXKey] == nil) {
        return;
    }
    CameraResponse earlier;
    earlier.gainX = [defaults floatForKey:kCalibGainXKey];
    earlier.gainY = [defaults floatForKey:kCalibGainYKey];
    earlier.delayS = [defaults objectForKey:kCalibDelayKey] == nil
        ? kPriorDelayS
        : [defaults floatForKey:kCalibDelayKey];
    earlier.invertY = _invertY;
    if (earlier.gainX > 0.1f && earlier.gainY > 0.1f) {
        _cameraMotion.seed(earlier, kSeedConfidence);
        _savedGainX = earlier.gainX;
        _savedGainY = earlier.gainY;
        _savedDelayS = earlier.delayS;
        _hasSavedCalibration = YES;
    }
}

/// 节流存盘：每 2 秒，或变化超过 5% 时写一次（后者最少间隔 0.5 秒）。
- (void)saveCalibrationIfNeeded:(const CameraResponse &)response at:(int64_t)nowNs {
    const int64_t elapsed = nowNs - _lastCalibrationSaveNs;
    if (_hasSavedCalibration && elapsed < 2'000'000'000LL) {
        const float gainDelta = std::max(
            std::fabs(response.gainX - _savedGainX) / std::max(std::fabs(_savedGainX), 1e-3f),
            std::fabs(response.gainY - _savedGainY) / std::max(std::fabs(_savedGainY), 1e-3f)
        );
        const bool delayMoved = std::fabs(response.delayS - _savedDelayS) > 0.01f;
        if (gainDelta <= 0.05f && !delayMoved) {
            return;
        }
        if (elapsed < 500'000'000LL) {
            return;
        }
    }

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setFloat:response.gainX forKey:kCalibGainXKey];
    [defaults setFloat:response.gainY forKey:kCalibGainYKey];
    [defaults setFloat:response.delayS forKey:kCalibDelayKey];

    _lastCalibrationSaveNs = nowNs;
    _hasSavedCalibration = YES;
    _savedGainX = response.gainX;
    _savedGainY = response.gainY;
    _savedDelayS = response.delayS;
}

- (void)resetCalibration {
    _cameraMotion.clear();
    _cameraMotion.setPrior(CameraResponse{kPriorGainX, kPriorGainY, kPriorDelayS, _invertY}, true);

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults removeObjectForKey:kCalibGainXKey];
    [defaults removeObjectForKey:kCalibGainYKey];
    [defaults removeObjectForKey:kCalibDelayKey];

    _hasSavedCalibration = NO;
    _lastCalibrationSaveNs = 0;
    _savedGainX = 0.0f;
    _savedGainY = 0.0f;
    _savedDelayS = 0.0f;
}

- (BOOL)invertY {
    return _invertY;
}

- (void)setInvertY:(BOOL)invertY {
    _invertY = invertY;
    // 重设先验会把之前学到的 Y 比例清掉，这是反转上下后的预期行为。
    _cameraMotion.setPrior(CameraResponse{kPriorGainX, kPriorGainY, kPriorDelayS, _invertY}, true);
}

- (BOOL)invertX {
    return _invertX;
}

- (void)setInvertX:(BOOL)invertX {
    if (_invertX == invertX) {
        return;
    }
    _invertX = invertX;
    [self reset];
}

- (void)applyAimSettings:(ABSettings *)settings {
    if (settings == nil) {
        return;
    }
    AimSettings next = _settings;

    next.zone = static_cast<AimZone>(clampInt(settings.aimZone, 0, 2));
    next.strength = std::min(1.0f, std::max(0.0f, settings.strength));
    next.fovRadiusPx = std::max(20.0f, settings.fovRadiusPx);
    next.priority = clampInt(settings.priority, 0, 2);
    // 开关：开 = 玩家自己转向时保留 40% 辅助，关 = 不谦让。
    next.yieldWhileLooking = settings.yieldWhileLooking ? 0.4f : 1.0f;
    next.afterLanding = static_cast<AfterLanding>(clampInt(settings.afterLanding, 0, 1));
    // setSwitching 会同时改写 switchRatio / switchHoldSeconds，之后再覆盖成滑杆的值。
    next.setSwitching(static_cast<Switching>(clampInt(settings.switching, 0, 2)));

    next.anchorX = _invertX ? _screenWidth - settings.anchorX : settings.anchorX;
    next.anchorY = settings.anchorY;
    next.anchorRadiusPx = std::max(20.0f, settings.anchorRadiusPx);
    next.maxFingerSpeedPxS = std::max(100.0f, settings.maxFingerSpeedPxS);
    next.deadzoneMinPx = std::max(0.0f, settings.deadzoneMinPx);
    next.deadzoneBoxFraction = std::min(0.5f, std::max(0.0f, settings.deadzoneBoxFraction));
    next.lockLossSeconds = std::min(2.0f, std::max(0.02f, settings.lockLossSeconds));
    next.switchRatio = std::min(1.0f, std::max(0.05f, settings.switchRatio));
    next.switchHoldSeconds = std::min(2.0f, std::max(0.0f, settings.switchHoldSeconds));

    _settings = next;
    _controller->setSettings(_settings);
}

- (ABSettings *)currentSettings {
    ABSettings *settings = [[ABSettings alloc] init];
    settings.aimZone = static_cast<int32_t>(_settings.zone);
    settings.strength = _settings.strength;
    settings.fovRadiusPx = _settings.fovRadiusPx;
    settings.priority = static_cast<int32_t>(_settings.priority);
    settings.yieldWhileLooking = _settings.yieldWhileLooking < 0.99f ? YES : NO;
    settings.afterLanding = static_cast<int32_t>(_settings.afterLanding);
    settings.switching = static_cast<int32_t>(switchingOf(_settings));
    settings.anchorX = _settings.anchorX;
    settings.anchorY = _settings.anchorY;
    settings.anchorRadiusPx = _settings.anchorRadiusPx;
    settings.maxFingerSpeedPxS = _settings.maxFingerSpeedPxS;
    settings.deadzoneMinPx = _settings.deadzoneMinPx;
    settings.deadzoneBoxFraction = _settings.deadzoneBoxFraction;
    settings.lockLossSeconds = _settings.lockLossSeconds;
    settings.switchRatio = _settings.switchRatio;
    settings.switchHoldSeconds = _settings.switchHoldSeconds;
    return settings;
}

- (ABControlResult *)stepWithRGBA:(const uint8_t *)rgba
                             side:(int)side
                           stride:(int)stride
                       detections:(NSArray<ABDetection *> *)detections
                        captureNs:(int64_t)captureNs
                        arrivalNs:(int64_t)arrivalNs
                         steering:(float)steering
                        appliedDX:(float)appliedDX
                        appliedDY:(float)appliedDY
                      appliedAtNs:(int64_t)appliedAtNs {
    const NSUInteger count = detections.count;
    std::vector<Detection> boxes;
    std::vector<MovingBox> movers;
    boxes.reserve(count);
    movers.reserve(count);

    for (ABDetection *item in detections) {
        Detection box;
        // 反转左右时给控制核心喂镜像后的框；movers 仍用原框（要跟画面像素对齐）。
        box.x = _invertX ? _screenWidth - (item.x + item.width) : item.x;
        box.y = item.y;
        box.width = item.width;
        box.height = item.height;
        box.score = item.score;
        box.classId = item.classId;
        box.clipFlags = item.clipFlags;
        boxes.push_back(box);

        // 全局位移在 ROI 图像空间上算，movers 也要用 ROI 内坐标。
        MovingBox mover;
        mover.left = item.x - _roiX;
        mover.top = item.y - _roiY;
        mover.right = mover.left + item.width;
        mover.bottom = mover.top + item.height;
        movers.push_back(mover);
    }

    // a0. 平板实际施加的手指位移，先记进手指日志（估计器要用真实值）
    if (std::fabs(appliedDX) + std::fabs(appliedDY) > 0.5f && appliedAtNs > 0) {
        _cameraMotion.recordFinger(appliedAtNs, 2'000'000, appliedDX, appliedDY);
    }

    // a. 画面全局位移 -> 相机运动测量
    GlobalShift shift = _globalMotion.push(
        rgba,
        side,
        stride,
        movers.empty() ? nullptr : movers.data(),
        static_cast<int>(movers.size())
    );

    if (shift.quality > 0.0f) {
        const int64_t fromNs = _previousNs > 0 ? _previousNs : captureNs;
        if (captureNs > fromNs) {
            const float shiftDx = _invertX ? -shift.dx : shift.dx;
            _cameraMotion.addMeasurement(fromNs, captureNs, shiftDx, shift.dy, shift.quality);
        }
    }
    _previousNs = captureNs;

    // b. 跟踪：告诉它这一帧扫过的是 ROI 在屏幕上的矩形
    ScanRegion region;
    region.top = _roiY;
    region.bottom = _roiY + static_cast<float>(side);
    if (_invertX) {
        region.left = _screenWidth - (_roiX + static_cast<float>(side));
        region.right = _screenWidth - _roiX;
    } else {
        region.left = _roiX;
        region.right = _roiX + static_cast<float>(side);
    }

    _tracker.update(
        boxes.empty() ? nullptr : boxes.data(),
        static_cast<int>(boxes.size()),
        captureNs,
        &region,
        arrivalNs
    );

    // c. 控制
    PlayerInput player;
    player.steering = steering;
    AimOutput output = _controller->step(arrivalNs, _tracker, _profile, player);

    const AimTelemetry &telemetry = _controller->telemetry();
    const CameraResponse response = _cameraMotion.response();

    // 学到的响应跨启动保存（节流）。
    [self saveCalibrationIfNeeded:response at:arrivalNs];

    // 手指位移已经由 AimController::moveFinger 喂给 CameraMotion，这里不再重复上报。

    // e. 结果（反转左右时把输出镜像回屏幕坐标）
    float fingerX = telemetry.fingerX;
    float errorX = telemetry.errorX;
    if (_invertX) {
        fingerX = _screenWidth - fingerX;
        errorX = -errorX;
    }

    ABControlResult *result = [[ABControlResult alloc] init];
    result.action = static_cast<uint8_t>(output.action);
    result.fingerX = fingerX;
    result.fingerY = telemetry.fingerY;
    result.targetId = telemetry.targetId;
    result.errorX = errorX;
    result.errorY = telemetry.errorY;
    result.deadzone = telemetry.deadzone;
    result.stability = telemetry.stability;
    result.touching = telemetry.touching ? YES : NO;
    result.gainX = response.gainX;
    result.gainY = response.gainY;
    result.delayMs = response.delayS * 1000.0f;
    result.responseLearned = _cameraMotion.hasLearned() ? YES : NO;
    result.shiftQuality = shift.quality;
    return result;
}

@end
