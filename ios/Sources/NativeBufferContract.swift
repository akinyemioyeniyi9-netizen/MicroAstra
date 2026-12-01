import Foundation
import CryptoKit

enum NativeBufferError:Error {case invalidExtent,invalidBuffer,overBudget,emptyOriginal}
enum NativeBufferContract {
    static func requiredBytes(width:Int,height:Int,rowStride:Int,pixelStride:Int,sampleBytes:Int)->Int? {
        guard width>0,height>0,rowStride>0,pixelStride>0,sampleBytes>0,pixelStride>=sampleBytes else{return nil}
        let (pixels,o1)=(width-1).multipliedReportingOverflow(by:pixelStride)
        let (row,o2)=pixels.addingReportingOverflow(sampleBytes)
        guard !o1,!o2,row<=rowStride else{return nil}
        let (rows,o3)=(height-1).multipliedReportingOverflow(by:rowStride)
        let (total,o4)=rows.addingReportingOverflow(row)
        return o3 || o4 ? nil:total
    }
    static func withBorrowedPlane(_ buffer:UnsafeRawBufferPointer,width:Int,height:Int,rowStride:Int,pixelStride:Int,sampleBytes:Int,consume:(UnsafeRawBufferPointer)throws->Void)throws{
        guard let n=requiredBytes(width:width,height:height,rowStride:rowStride,pixelStride:pixelStride,sampleBytes:sampleBytes) else{throw NativeBufferError.invalidExtent}
        guard n<=buffer.count,let p=buffer.baseAddress else{throw NativeBufferError.invalidBuffer}
        try consume(UnsafeRawBufferPointer(start:p,count:n))
    }
}
// Byte-exact transport only. Container verification and actual capture metadata are separate.
struct OriginalCopy:Equatable {let length:Int;let sha256:String}
enum OriginalFrameRecord {
    static func copyOriginal(_ data:Data,maximumBytes:Int)throws->(Data,OriginalCopy){
        guard !data.isEmpty else{throw NativeBufferError.emptyOriginal}
        guard maximumBytes>0,data.count<=maximumBytes else{throw NativeBufferError.overBudget}
        let hash=SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
        return (data,OriginalCopy(length:data.count,sha256:hash))
    }
}
#if canImport(CoreVideo)
import CoreVideo
extension NativeBufferContract {
    // Caller must own the CVPixelBuffer for the full synchronous call.
    // No base address escapes by contract; callback must not retain the borrowed view.
    static func withLockedPixelPlane(_ buffer:CVPixelBuffer,plane:Int,consume:(UnsafeRawBufferPointer)throws->Void)throws {
        guard plane>=0, CVPixelBufferLockBaseAddress(buffer,.readOnly)==kCVReturnSuccess else{throw NativeBufferError.invalidBuffer}
        defer{CVPixelBufferUnlockBaseAddress(buffer,.readOnly)}
        let planar=CVPixelBufferIsPlanar(buffer)
        let format=CVPixelBufferGetPixelFormatType(buffer)
        let pixelStride:Int
        if format==kCVPixelFormatType_32BGRA && !planar && plane==0 {pixelStride=4}
        else if format==kCVPixelFormatType_OneComponent8 && !planar && plane==0 {pixelStride=1}
        else if (format==kCVPixelFormatType_420YpCbCr8BiPlanarFullRange || format==kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) && planar && plane==0 {pixelStride=1}
        else{throw NativeBufferError.invalidBuffer}
        guard planar ? plane<CVPixelBufferGetPlaneCount(buffer):plane==0 else{throw NativeBufferError.invalidBuffer}
        let width=planar ? CVPixelBufferGetWidthOfPlane(buffer,plane):CVPixelBufferGetWidth(buffer)
        let height=planar ? CVPixelBufferGetHeightOfPlane(buffer,plane):CVPixelBufferGetHeight(buffer)
        let stride=planar ? CVPixelBufferGetBytesPerRowOfPlane(buffer,plane):CVPixelBufferGetBytesPerRow(buffer)
        let address=planar ? CVPixelBufferGetBaseAddressOfPlane(buffer,plane):CVPixelBufferGetBaseAddress(buffer)
        guard let addr=address,let extent=requiredBytes(width:width,height:height,rowStride:stride,pixelStride:pixelStride,sampleBytes:pixelStride),extent<=CVPixelBufferGetDataSize(buffer) else{throw NativeBufferError.invalidExtent}
        // The platform owns the plane until unlock; callback must not retain the pointer.
        try consume(UnsafeRawBufferPointer(start:addr,count:extent))
    }
}
#endif
