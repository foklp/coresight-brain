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

@interface AimCoreBridge : NSObject

- (instancetype)initWithScreenWidth:(float)screenWidth screenHeight:(float)screenHeight;

/// ROI 在屏幕上的左上角，用于告诉 Tracker 这一帧扫过的是哪块区域。
@property (nonatomic) float roiX;
@property (nonatomic) float roiY;

- (void)reset;

/// 跑一步控制：`rgba` 必须是真正的 RGBA（不是 BGRA）。
- (ABControlResult *)stepWithRGBA:(const uint8_t *)rgba
                             side:(int)side
                           stride:(int)stride
                       detections:(NSArray<ABDetection *> *)detections
                        captureNs:(int64_t)captureNs
                        arrivalNs:(int64_t)arrivalNs
                         steering:(float)steering;

@end

NS_ASSUME_NONNULL_END
