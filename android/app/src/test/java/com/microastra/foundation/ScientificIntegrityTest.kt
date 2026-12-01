package com.microastra.foundation
import org.junit.Assert.*
import org.junit.Test
import java.nio.file.Files
class ScientificIntegrityTest {
    @Test fun everyScientificOutputRemainsUnavailable(){
        for(o in ScientificOutput.entries)for(i in ImageOrigin.entries)assertFalse(ScientificIntegrity.outputAvailable(o,i))
        assertEquals(ImageOrigin.SYNTHETIC,ScientificIntegrity.origin(false))
        assertEquals(ImageOrigin.LOCAL_UNVERIFIED,ScientificIntegrity.origin(true))
    }
    @Test fun currentFingerprintIsReadOnlyAndChangesWithBytes(){
        val root=Files.createTempDirectory("ma-integrity").toFile()
        try{
            val store=ObservationStore(root)
            val bytes=byteArrayOf(-1,-40,1,2,-1,-39)
            val item=store.save(Instrument.Microscope,bytes,123)
            val first=store.inspectIntegrity(item.id,Instrument.Microscope)
            assertEquals(6L,first.length);assertEquals(123L,first.createdMillis)
            assertEquals(64,first.sha256.length)
            assertArrayEquals(bytes,item.file.readBytes())
            assertEquals(first,store.inspectIntegrity(item.id,Instrument.Microscope))
            assertThrows(IllegalStateException::class.java){store.inspectIntegrity(item.id,Instrument.Telescope)}
            item.file.writeBytes(byteArrayOf(-1,-40,3,2,-1,-39))
            assertNotEquals(first.sha256,store.inspectIntegrity(item.id,Instrument.Microscope).sha256)
            assertTrue(store.delete(item.id))
            assertThrows(IllegalStateException::class.java){store.inspectIntegrity(item.id,Instrument.Microscope)}
        }finally{root.deleteRecursively()}
    }
    @Test fun emptyAndOverBudgetRejected(){
        val root=Files.createTempDirectory("ma-integrity").toFile()
        try{
            val store=ObservationStore(root)
            val item=store.save(Instrument.Telescope,byteArrayOf(-1,-40,-1,-39))
            java.io.RandomAccessFile(item.file,"rw").use{it.setLength(ScientificIntegrity.MAX_INSPECTION_BYTES+1)}
            assertThrows(IllegalArgumentException::class.java){store.inspectIntegrity(item.id,Instrument.Telescope)}
            java.io.RandomAccessFile(item.file,"rw").use{it.setLength(0)}
            assertThrows(IllegalArgumentException::class.java){store.inspectIntegrity(item.id,Instrument.Telescope)}
        }finally{root.deleteRecursively()}
    }
}
