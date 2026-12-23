//
// AimCoreBridge.mm
// 把 AimBuddy 的纯 C++ 控制核心接成一步可调用的接口。
//

#import "AimCoreBridge.h"

#include <string>
#include <vector>

#include "aim_controller.h"
#include "camera_motion.h"
#include "global_motion.h"
#include "model_profile.h"
#include "tracker.h"

using namespace aimbuddy;

namespace {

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

@implementation AimCoreBridge {
    AimSettings _settings;
    GlobalMotionEstimator _globalMotion;
    CameraMotion _cameraMotion;
    Tracker _tracker;
    ModelProfile _profile;
    /// AimController 没有默认构造，用指针持有。
    AimController *_controller;

    int64_t _previousNs;
    float _lastFingerX;
    float _lastFingerY;
}

- (instancetype)initWithScreenWidth:(float)screenWidth screenHeight:(float)screenHeight {
    self = [super init];
    if (!self) {
        return nil;
    }

    _screenWidth = screenWidth;
    _screenHeight = screenHeight;
    _previousNs = 0;
    _lastFingerX = 0.0f;
    _lastFingerY = 0.0f;

    _settings = makeSettings(screenWidth, screenHeight);
    _controller = new AimController(_settings, &_cameraMotion);

    // 相机响应的先验：横纵各 0.55 像素场景位移 / 像素手指位移，延迟 120ms，不反转 Y。
    _cameraMotion.setPrior(CameraResponse{0.55f, 0.55f, 0.12f, false}, true);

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
    _lastFingerX = 0.0f;
    _lastFingerY = 0.0f;
}

- (ABControlResult *)stepWithRGBA:(const uint8_t *)rgba
                             side:(int)side
                           stride:(int)stride
                       detections:(NSArray<ABDetection *> *)detections
                        captureNs:(int64_t)captureNs
                        arrivalNs:(int64_t)arrivalNs
                         steering:(float)steering {
    const NSUInteger count = detections.count;
    std::vector<Detection> boxes;
    std::vector<MovingBox> movers;
    boxes.reserve(count);
    movers.reserve(count);

    for (ABDetection *item in detections) {
        Detection box;
        box.x = item.x;
        box.y = item.y;
        box.width = item.width;
        box.height = item.height;
        box.score = item.score;
        box.classId = item.classId;
        box.clipFlags = item.clipFlags;
        boxes.push_back(box);

        MovingBox mover;
        mover.left = item.x;
        mover.top = item.y;
        mover.right = item.x + item.width;
        mover.bottom = item.y + item.height;
        movers.push_back(mover);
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
            _cameraMotion.addMeasurement(fromNs, captureNs, shift.dx, shift.dy, shift.quality);
        }
    }
    _previousNs = captureNs;

    // b. 跟踪：告诉它这一帧扫过的是 ROI 在屏幕上的矩形
    ScanRegion region;
    region.left = _roiX;
    region.top = _roiY;
    region.right = _roiX + static_cast<float>(side);
    region.bottom = _roiY + static_cast<float>(side);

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

    // d. 手指位移回灌给相机，让响应估计能学到实际灵敏度
    if (output.action == AimAction::kTouchMove) {
        const float dx = output.x - _lastFingerX;
        const float dy = output.y - _lastFingerY;
        _cameraMotion.recordFinger(arrivalNs, 2'000'000, dx, dy);
        _lastFingerX = output.x;
        _lastFingerY = output.y;
    } else if (output.action == AimAction::kTouchDown) {
        _lastFingerX = output.x;
        _lastFingerY = output.y;
    }

    // e. 结果
    ABControlResult *result = [[ABControlResult alloc] init];
    result.action = static_cast<uint8_t>(output.action);
    result.fingerX = telemetry.fingerX;
    result.fingerY = telemetry.fingerY;
    result.targetId = telemetry.targetId;
    result.errorX = telemetry.errorX;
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
