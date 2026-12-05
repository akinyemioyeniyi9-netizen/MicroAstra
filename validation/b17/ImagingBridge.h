#import <Foundation/Foundation.h>
#import <TargetConditionals.h>
#if TARGET_OS_SIMULATOR
NS_ASSUME_NONNULL_BEGIN
@interface MARegistrationBridge : NSObject
+ (BOOL)runSimulatorControls NS_SWIFT_NAME(runSimulatorControls());
@end
NS_ASSUME_NONNULL_END
#endif
