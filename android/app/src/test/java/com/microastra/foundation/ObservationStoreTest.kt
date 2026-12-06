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
    @Test fun resultSetsKeepOriginalsAndDeleteAsOne() {
        val root=Files.createTempDirectory("ma-test").toFile()
        try {
            val store=ObservationStore(root)
            val a=byteArrayOf(-1,-40,1,-1,-39); val b=byteArrayOf(-1,-40,2,2,-1,-39)
            val png=byteArrayOf(-119,80,78,71,13,10,26,10,0)
            val stacked=store.saveResult(Instrument.Telescope,listOf(a,b),png,"{\"format\":\"x\"}",200)
            val single=store.saveResult(Instrument.Microscope,listOf(a),null,"{}",201)
            val legacy=store.save(Instrument.Microscope,a,100)
            assertEquals(listOf(single.id,stacked.id,legacy.id),ObservationStore(root).list().map { it.id })
            val listed=ObservationStore(root).list().first { it.id==stacked.id }
            assertEquals(listOf(a.toList(),b.toList()),listed.originals.map { it.readBytes().toList() })
            assertEquals(png.toList(),listed.result!!.readBytes().toList()); assertEquals(listed.result,listed.file)
            assertEquals("{\"format\":\"x\"}",listed.provenance!!.readText())
            assertNull(single.result); assertEquals(single.originals.first(),single.file)
            assertTrue(store.delete(stacked.id)); assertFalse(listed.originals.first().parentFile!!.exists())
            assertEquals(listOf(single.id,legacy.id),store.list().map { it.id })
            // Invalid inputs are rejected before anything is written; stale pending sets are cleaned on open.
            assertThrows(IllegalArgumentException::class.java) { store.saveResult(Instrument.Microscope,listOf(byteArrayOf(1)),null,"{}",1) }
            assertThrows(IllegalArgumentException::class.java) { store.saveResult(Instrument.Microscope,listOf(a),byteArrayOf(1,2,3,4,5,6,7,8),"{}",1) }
            assertThrows(IllegalArgumentException::class.java) { store.saveResult(Instrument.Microscope,emptyList(),null,"{}",1) }
            // A 16-frame Stars set saves; more than MAX_ORIGINALS is refused.
            val stars=store.saveResult(Instrument.Telescope,List(16){a},png,"{}",202)
            assertEquals(16,stars.originals.size); assertTrue(store.delete(stars.id))
            assertThrows(IllegalArgumentException::class.java) { store.saveResult(Instrument.Telescope,List(ObservationStore.MAX_ORIGINALS+1){a},null,"{}",1) }
            java.io.File(root,"Microscope_1_00000000-0000-0000-0000-000000000000.result.pending").mkdir()
            ObservationStore(root)
            assertFalse(java.io.File(root,"Microscope_1_00000000-0000-0000-0000-000000000000.result.pending").exists())
            assertEquals(2,store.list().size)
        } finally { root.deleteRecursively() }
    }
}
