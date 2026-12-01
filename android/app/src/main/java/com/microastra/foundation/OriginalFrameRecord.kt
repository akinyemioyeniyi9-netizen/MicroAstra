package com.microastra.foundation

import java.io.InputStream
import java.io.OutputStream
import java.security.MessageDigest

// Byte-exact transport only. DNG/JPEG container and actual sensor provenance must be verified upstream.
// No decoder, capture activation, metadata fabrication, location or user/device serial number.
data class OriginalCopy(val length:Long,val sha256:String)
object OriginalFrameRecord {
    fun copyOriginal(input:InputStream,output:OutputStream,maximumBytes:Long):OriginalCopy {
        require(maximumBytes>0)
        val digest=MessageDigest.getInstance("SHA-256")
        val buffer=ByteArray(65536)
        var count=0L
        while(true){
            val n=input.read(buffer)
            if(n<0)break
            require(n>0){"Input made no progress"}
            count=Math.addExact(count,n.toLong())
            require(count<=maximumBytes){"Original exceeds declared storage budget"}
            digest.update(buffer,0,n);output.write(buffer,0,n)
        }
        require(count>0){"Empty original"}
        return OriginalCopy(count,digest.digest().joinToString(""){"%02x".format(it.toInt() and 255)})
    }
}
