#import "ImagingBridge.h"
#if TARGET_OS_SIMULATOR
#include "../../core/imaging/registration_controls.hpp"
@implementation MARegistrationBridge
+ (BOOL)runSimulatorControls {
    try {
        ma::imaging::controls::run();
        return YES;
    } catch (...) {
        return NO;
    }
}
@end
#endif
