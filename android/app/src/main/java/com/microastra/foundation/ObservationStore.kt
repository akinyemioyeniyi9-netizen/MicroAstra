package com.microastra.foundation

import java.io.File
import java.util.UUID

enum class Instrument { Microscope, Telescope }
data class Observation(val id: String, val instrument: Instrument, val createdMillis: Long, val file: File)

// Metadata is encoded in the original's filename; one deletion removes both.
class ObservationStore(private val root: File) {
    init {
        // Recover only our uncommitted files; never delete committed observations.
        root.listFiles()?.filter { it.name.endsWith(".jpg.pending") && it.isFile && runCatching { it.canonicalFile.parentFile == root.canonicalFile }.getOrDefault(false) }?.forEach { it.delete() }
    }
    private val namePattern = Regex("^(Microscope|Telescope)_([0-9]+)_([0-9a-f-]{36})\\.jpg$")
    @Synchronized fun save(instrument: Instrument, bytes: ByteArray, now: Long = System.currentTimeMillis()): Observation {
        require(now >= 0 && bytes.size >= 4 && bytes[0] == 0xff.toByte() && bytes[1] == 0xd8.toByte() &&
            bytes[bytes.size - 2] == 0xff.toByte() && bytes.last() == 0xd9.toByte()) { "Invalid JPEG envelope" }
        if (!root.isDirectory && !root.mkdirs()) error("Local storage unavailable")
        val id = UUID.randomUUID().toString()
        val name = "${instrument.name}_${now}_$id.jpg"
        val temp = File(root, "$name.pending")
        val target = File(root, name)
        try {
            temp.outputStream().use { it.write(bytes); it.fd.sync() }
            check(temp.renameTo(target)) { "Could not commit observation" }
        } finally { temp.delete() }
        return Observation(id, instrument, now, target)
    }
    @Synchronized fun list(): List<Observation> {
        if (!root.exists()) return emptyList()
        val files = root.listFiles() ?: error("Local storage unavailable")
        return files.mapNotNull { f ->
            val m = namePattern.matchEntire(f.name) ?: return@mapNotNull null
            if (!f.isFile || f.canonicalFile.parentFile != root.canonicalFile) return@mapNotNull null
            val date = m.groupValues[2].toLongOrNull() ?: return@mapNotNull null
            Observation(m.groupValues[3], Instrument.valueOf(m.groupValues[1]), date, f)
        }.sortedByDescending { it.createdMillis }
    }
    // Read-only current-byte fingerprint, not a capture-time hash or authenticity claim.
    @Synchronized fun inspectIntegrity(id:String,instrument:Instrument):IntegritySnapshot {
        val item=list().singleOrNull{it.id==id&&it.instrument==instrument} ?: error("Observation unavailable")
        val initialLength=item.file.length()
        require(initialLength in 1..ScientificIntegrity.MAX_INSPECTION_BYTES)
        val initialModified=item.file.lastModified()
        val result=item.file.inputStream().use{input->
            OriginalFrameRecord.copyOriginal(input,object:java.io.OutputStream(){
                override fun write(b:Int){}
                override fun write(b:ByteArray,off:Int,len:Int){}
            },ScientificIntegrity.MAX_INSPECTION_BYTES)
        }
        check(result.length==initialLength&&item.file.length()==initialLength&&item.file.lastModified()==initialModified)
        return IntegritySnapshot(result.length,result.sha256,item.createdMillis,item.instrument)
    }
    @Synchronized fun delete(id: String): Boolean {
        val item = list().singleOrNull { it.id == id } ?: return false
        return item.file.delete()
    }
}
object CaptureGate {
    fun canOpen(validationEnabled: Boolean, acknowledged: Boolean, permissionGranted: Boolean, available: Boolean): Boolean =
        validationEnabled && acknowledged && permissionGranted && available
}
