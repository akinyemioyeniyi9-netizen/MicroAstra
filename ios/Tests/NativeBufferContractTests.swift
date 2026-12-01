import XCTest
import Foundation
#if canImport(CoreVideo)
import CoreVideo
#endif
@testable import MicroAstraFoundation
final class NativeBufferContractTests:XCTestCase{
    func testPaddedExtent()throws{
        XCTAssertEqual(NativeBufferContract.requiredBytes(width:3,height:2,rowStride:12,pixelStride:2,sampleBytes:2),18)
        let data=Data(repeating:0,count:18)
        try data.withUnsafeBytes{b in
            try NativeBufferContract.withBorrowedPlane(b,width:3,height:2,rowStride:12,pixelStride:2,sampleBytes:2){XCTAssertEqual($0.count,18)}
        }
    }
    func testInvalidExtent()throws{
        XCTAssertNil(NativeBufferContract.requiredBytes(width:3,height:2,rowStride:5,pixelStride:2,sampleBytes:2))
        XCTAssertNil(NativeBufferContract.requiredBytes(width:Int.max,height:2,rowStride:Int.max,pixelStride:2,sampleBytes:2))
        try Data(repeating:0,count:17).withUnsafeBytes{b in
            XCTAssertThrowsError(try NativeBufferContract.withBorrowedPlane(b,width:3,height:2,rowStride:12,pixelStride:2,sampleBytes:2){_ in ()})
        }
    }
    func testOriginalDigest()throws{
        let data=Data("abc".utf8);let (original,r)=try OriginalFrameRecord.copyOriginal(data,maximumBytes:3)
        XCTAssertEqual(original,data);XCTAssertEqual(r.length,3)
        XCTAssertEqual(r.sha256,"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertThrowsError(try OriginalFrameRecord.copyOriginal(data,maximumBytes:2))
    }
    #if canImport(CoreVideo)
    func testNativeBGRABuffer()throws{
        var pixel:CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault,8,4,kCVPixelFormatType_32BGRA,nil,&pixel),kCVReturnSuccess)
        let buffer=try XCTUnwrap(pixel)
        let stride=CVPixelBufferGetBytesPerRow(buffer)
        try NativeBufferContract.withLockedPixelPlane(buffer,plane:0){view in XCTAssertEqual(view.count,3*stride+32)}
        XCTAssertThrowsError(try NativeBufferContract.withLockedPixelPlane(buffer,plane:1){_ in })
    }
    #endif
}
