package com.microastra.foundation
import org.junit.Assert.*
import org.junit.Test
import java.nio.file.Files
class ObservationStoreTest {
    @Test fun originalBytesAndDeletion() {
        val root=Files.createTempDirectory("ma-test").toFile()
        try {
            val store=ObservationStore(root)
            val bytes=byteArrayOf(0xff.toByte(),0xd8.toByte(),1,2,0xff.toByte(),0xd9.toByte())
            val a=store.save(Instrument.Microscope,bytes,123)
            val b=store.save(Instrument.Telescope,bytes,124)
            assertArrayEquals(bytes,a.file.readBytes())
            assertEquals(listOf(b.id,a.id),ObservationStore(root).list().map { it.id })
            assertTrue(store.delete(a.id)); assertFalse(a.file.exists())
            assertFalse(store.delete("../outside")); assertFalse(store.delete(a.id))
            assertEquals(1,store.list().size)
        } finally { root.deleteRecursively() }
    }
    @Test fun invalidAndStorageFailure() {
        val root=Files.createTempFile("ma-test",".file").toFile()
        try {
            assertThrows(IllegalArgumentException::class.java) { ObservationStore(root).save(Instrument.Telescope,byteArrayOf(1)) }
            val bytes=byteArrayOf(-1,-40,-1,-39)
            assertThrows(IllegalStateException::class.java) { ObservationStore(root).save(Instrument.Telescope,bytes) }
        } finally { root.delete() }
    }
    @Test fun gateRequiresEveryCondition() {
        for (bits in 0..15) assertEquals(bits==15,CaptureGate.canOpen(bits and 1!=0,bits and 2!=0,bits and 4!=0,bits and 8!=0))
    }
}
