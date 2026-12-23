//
// AimCoreBridge.h
// AimBuddy C++ 控制核心（检测 → GlobalMotion → Tracker → CameraMotion → AimController）的 ObjC++ 封装。
// 纯 Foundation 接口，Swift 侧通过 Bridging Header 使用。
//

#import <Foundation/Foundation.h>
#include <stdint.h>

NS_ASSUME_NONNULL_BEGIN

/// 一个检测框，屏幕像素坐标（已加上 ROI 偏移），(x, y) 为左上角。
@interface ABDetection : NSObject
@property (nonatomic) float x;
@property (nonatomic) float y;
@property (nonatomic) float width;
@property (nonatomic) float height;
@property (nonatomic) float score;
@property (nonatomic) int classId;
@property (nonatomic) uint8_t clipFlags;
@end

/// 一次控制步的输出，同时带上给回显用的遥测。
@interface ABControlResult : NSObject
/// 0 none / 1 down / 2 move / 3 up
@property (nonatomic) uint8_t action;
@property (nonatomic) float fingerX;
@property (nonatomic) float fingerY;
@property (nonatomic) int targetId;
@property (nonatomic) float errorX;
@property (nonatomic) float errorY;
@property (nonatomic) float deadzone;
@property (nonatomic) float stability;
@property (nonatomic) BOOL touching;
@property (nonatomic) float gainX;
@property (nonatomic) float gainY;
@property (nonatomic) float delayMs;
@property (nonatomic) BOOL responseLearned;
/// 这一帧画面全局位移的可信度（0~1），写进 CSCT 的 shiftQ。
@property (nonatomic) float shiftQuality;
@end

/// 可调的 AimSettings，字段与 C++ AimSettings 一一对应。
/// 枚举（整数）取值：
///   zone: 0 头 / 1 胸 / 2 中心
///   priority: 0 最近 / 1 最大 / 2 最确定
///   afterLanding: 0 继续跟 / 1 松手
///   switching: 0 粘 / 1 平衡 / 2 快
@interface ABSettings : NSObject
@property (nonatomic) int32_t aimZone;
@property (nonatomic) float strength;
@property (nonatomic) float fovRadiusPx;
@property (nonatomic) int32_t priority;
@property (nonatomic) BOOL yieldWhileLooking;
@property (nonatomic) int32_t afterLanding;
@property (nonatomic) int32_t switching;
@property (nonatomic) float anchorX;
@property (nonatomic) float anchorY;
@property (nonatomic) float anchorRadiusPx;
@property (nonatomic) float maxFingerSpeedPxS;
@property (nonatomic) float deadzoneMinPx;
@property (nonatomic) float deadzoneBoxFraction;
@property (nonatomic) float lockLossSeconds;
@property (nonatomic) float switchRatio;
@property (nonatomic) float switchHoldSeconds;
@end

@interface AimCoreBridge : NSObject

- (instancetype)initWithScreenWidth:(float)screenWidth screenHeight:(float)screenHeight;

/// 清掉学到的相机响应与本地存档，回到出厂先验。
- (void)resetCalibration;

/// 反转上下：改的是相机响应先验里的 Y 符号（会清掉之前学到的 Y）。
@property (nonatomic) BOOL invertY;

/// 反转左右：不改进 C++ 核，只在桥里做镜像（检测框 X、扫描区、锚点、shift.dx、输出 fingerX/errorX）。
/// 切换时会 reset 一次。
@property (nonatomic) BOOL invertX;

/// ROI 在屏幕上的左上角，用于告诉 Tracker 这一帧扫过的是哪块区域。
@property (nonatomic) float roiX;
@property (nonatomic) float roiY;

- (void)reset;

/// 应用一组参数（拷进 C++ AimSettings 后 setSettings）。须与 step 同线程调用。
- (void)applyAimSettings:(ABSettings *)settings;

/// 当前生效的参数，供界面回填。
- (ABSettings *)currentSettings;

/// 跑一步控制：`rgba` 必须是真正的 RGBA（不是 BGRA）。
- (ABControlResult *)stepWithRGBA:(const uint8_t *)rgba
                             side:(int)side
                           stride:(int)stride
                       detections:(NSArray<ABDetection *> *)detections
                        captureNs:(int64_t)captureNs
                        arrivalNs:(int64_t)arrivalNs
                         steering:(float)steering
                        appliedDX:(float)appliedDX
                        appliedDY:(float)appliedDY
                      appliedAtNs:(int64_t)appliedAtNs;

@end

NS_ASSUME_NONNULL_END
