#import "ImagingBridge.h"
#include "../../core/imaging/registration.hpp"
#include <opencv2/core.hpp>
#include <chrono>
#include <mutex>

static NSString *str(const std::string& s) { return [NSString stringWithUTF8String:s.c_str()] ?: @""; }
@implementation MARegistrationBridge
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
        auto start=std::chrono::steady_clock::now();
        ma::imaging::ImageView a{static_cast<const std::uint8_t*>(reference.bytes),(int)width,(int)height,reference.length};
        ma::imaging::ImageView b{static_cast<const std::uint8_t*>(moving.bytes),(int)width,(int)height,moving.length};
        auto r=ma::imaging::registerWithControl(a,b);
        double total=std::chrono::duration<double>(std::chrono::steady_clock::now()-start).count();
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
            @"seconds":@(r.seconds),@"totalSeconds":@(total),@"models":models} mutableCopy];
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
