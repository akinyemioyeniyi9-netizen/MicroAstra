package com.microastra.foundation

import org.junit.Assert.*
import org.junit.Test
import java.nio.ByteBuffer
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
class NativeBufferContractTest {
    @Test fun paddedStridedPlane(){
        assertEquals(18L,NativeBufferContract.requiredBytes(3,2,12,2,2))
        val data=ByteBuffer.allocateDirect(20)
        data.position(2)
        NativeBufferContract.withBorrowedPlane(data,3,2,12,2,2){assertEquals(18,it.remaining());assertTrue(it.isReadOnly)}
        assertEquals(2,data.position())
    }
    @Test fun rejectsShortOrNonDirect(){
        assertNull(NativeBufferContract.requiredBytes(3,2,5,2,2))
        assertNull(NativeBufferContract.requiredBytes(0,1,4,1,1))
        assertThrows(IllegalArgumentException::class.java){NativeBufferContract.withBorrowedPlane(ByteBuffer.allocate(18),3,2,12,2,2){}}
        assertThrows(IllegalArgumentException::class.java){NativeBufferContract.withBorrowedPlane(ByteBuffer.allocateDirect(17),3,2,12,2,2){}}
    }
    @Test fun originalBytesAndDigest(){
        val bytes="abc".toByteArray();val out=ByteArrayOutputStream()
        val r=OriginalFrameRecord.copyOriginal(ByteArrayInputStream(bytes),out,3)
        assertArrayEquals(bytes,out.toByteArray());assertEquals(3L,r.length)
        assertEquals("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",r.sha256)
        assertThrows(IllegalArgumentException::class.java){OriginalFrameRecord.copyOriginal(ByteArrayInputStream(bytes),ByteArrayOutputStream(),2)}
    }
}
