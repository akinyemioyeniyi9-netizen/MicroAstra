#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@interface MARegistrationBridge : NSObject
+ (NSDictionary<NSString *,id> *)analyzeReference:(NSData *)reference
                                           moving:(NSData *)moving
                                            width:(NSInteger)width
                                           height:(NSInteger)height
    NS_SWIFT_NAME(analyze(reference:moving:width:height:));
@end
NS_ASSUME_NONNULL_END
