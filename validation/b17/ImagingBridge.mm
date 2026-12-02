#import "ImagingBridge.h"
#include "../../core/imaging/registration.hpp"
#include <opencv2/core.hpp>
#include <chrono>
#include <mutex>
#include <mach/mach.h>
#if TARGET_OS_SIMULATOR
#include "../../core/imaging/registration_controls.hpp"
#endif

static NSString *str(const std::string& s) { return [NSString stringWithUTF8String:s.c_str()] ?: @""; }
static std::pair<uint64_t,uint64_t> memorySnapshot() {
    mach_task_basic_info_data_t info{};
    mach_msg_type_number_t n=MACH_TASK_BASIC_INFO_COUNT;
    if(task_info(mach_task_self(),MACH_TASK_BASIC_INFO,reinterpret_cast<task_info_t>(&info),&n)!=KERN_SUCCESS)return {0,0};
    return {info.resident_size,info.resident_size_max};
}
@implementation MARegistrationBridge
#if TARGET_OS_SIMULATOR
+ (BOOL)runSimulatorControls {
    try { ma::imaging::controls::run(); return YES; } catch(...) { return NO; }
}
#endif
+ (NSDictionary<NSString *,id> *)analyzeReference:(NSData *)reference
                                           moving:(NSData *)moving
                                            width:(NSInteger)width
                                           height:(NSInteger)height {
    if(width<64||height<64||width>1024||height>1024||
       reference.length!=(NSUInteger)(width*height)||moving.length!=reference.length)
        return @{@"reason":@"Native input bounds or dimensions rejected.",@"selected":@(-1)};
    try {
        static std::once_flag once;
        std::call_once(once,[]{cv::setNumThreads(2);});
        auto before=memorySnapshot();
        auto start=std::chrono::steady_clock::now();
        ma::imaging::ImageView a{static_cast<const std::uint8_t*>(reference.bytes),(int)width,(int)height,reference.length};
        ma::imaging::ImageView b{static_cast<const std::uint8_t*>(moving.bytes),(int)width,(int)height,moving.length};
        auto r=ma::imaging::registerWithControl(a,b);
        double total=std::chrono::duration<double>(std::chrono::steady_clock::now()-start).count();
        auto after=memorySnapshot();
        NSMutableArray *models=[NSMutableArray array];
        for(const auto& m:r.models){
            NSMutableArray *tiles=[NSMutableArray array],*matrix=[NSMutableArray array];
            for(double v:m.transform)[matrix addObject:@(v)];
            for(const auto& t:m.tiles)[tiles addObject:@{@"matches":@(t.matches),@"inliers":@(t.inliers),
                @"medianError":@(t.medianError),@"correlation":@(t.correlation),@"pass":@(t.pass)}];
            [models addObject:@{@"name":str(m.name),@"reason":str(m.reason),@"pass":@(m.pass),
                @"trainingInliers":@(m.trainingInliers),@"validationInliers":@(m.validationInliers),
                @"overlap":@(m.overlap),@"medianError":@(m.medianError),
                @"baselineRMSE":@(m.baselineRMSE),@"alignedRMSE":@(m.alignedRMSE),
                @"baselineCorrelation":@(m.baselineCorrelation),@"alignedCorrelation":@(m.alignedCorrelation),
                @"transform":matrix,@"tiles":tiles}];
        }
        NSMutableDictionary *result=[@{@"reason":str(r.reason),@"version":str(r.version),@"detector":str(r.detector),
            @"selected":@(r.selected),@"siftMatches":@(r.siftMatches),@"orbMatches":@(r.orbMatches),
            @"trainingMatches":@(r.trainingMatches),@"validationMatches":@(r.validationMatches),
            @"phaseAvailable":@(r.phaseAvailable),@"phaseX":@(r.phaseX),@"phaseY":@(r.phaseY),@"phaseResponse":@(r.phaseResponse),
            @"ecc":@(r.ecc),@"eccMedianError":@(r.eccMedianError),@"eccReason":str(r.eccReason),
            @"controlAccepted":@(r.controlAccepted),@"controlMaxError":@(r.controlMaxError),@"controlReason":str(r.controlReason),
            @"seconds":@(r.seconds),@"totalSeconds":@(total),@"residentBefore":@(before.first),@"residentAfter":@(after.first),@"processLifetimePeak":@(after.second),@"models":models} mutableCopy];
        if(r.selected>=0 && r.aligned.size()==reference.length && r.validMask.size()==reference.length){
            result[@"aligned"]=[NSData dataWithBytes:r.aligned.data() length:r.aligned.size()];
            result[@"validMask"]=[NSData dataWithBytes:r.validMask.data() length:r.validMask.size()];
        }
        return result;
    }catch(...){
        return @{@"reason":@"Native bridge rejected an imaging resource failure.",@"selected":@(-1)};
    }
}
@end
