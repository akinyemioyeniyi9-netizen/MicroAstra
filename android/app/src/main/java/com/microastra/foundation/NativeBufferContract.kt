package com.microastra.foundation

import java.nio.ByteBuffer

// A validated, borrowed CPU-accessible plane. No pointer or buffer retained by the engine.
object NativeBufferContract {
    fun requiredBytes(width:Int,height:Int,rowStride:Int,pixelStride:Int,sampleBytes:Int):Long? {
        if(width<=0||height<=0||rowStride<=0||pixelStride<=0||sampleBytes<=0||pixelStride<sampleBytes)return null
        return try {
            val row=Math.addExact(Math.multiplyExact((width-1).toLong(),pixelStride.toLong()),sampleBytes.toLong())
            if(row>rowStride.toLong())null
            else Math.addExact(Math.multiplyExact((height-1).toLong(),rowStride.toLong()),row)
        }catch(_:ArithmeticException){null}
    }
    // Call only while the native owner is alive; do not hold the view beyond callback.
    fun <T> withBorrowedPlane(buffer:ByteBuffer,width:Int,height:Int,rowStride:Int,pixelStride:Int,sampleBytes:Int,consume:(ByteBuffer)->T):T {
        val required=requiredBytes(width,height,rowStride,pixelStride,sampleBytes)
        require(required!=null && required<=buffer.remaining().toLong() && buffer.isDirect){"Invalid direct plane extent"}
        val view=buffer.slice().asReadOnlyBuffer()
        view.limit(required.toInt())
        return consume(view)
    }
}
