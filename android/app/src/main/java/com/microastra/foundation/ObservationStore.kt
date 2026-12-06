package com.microastra.foundation

import java.io.File
import java.util.UUID

enum class Instrument { Microscope, Telescope }

/**
 * A saved observation. [file] is what the Laboratory shows (the stacked result when there is one, otherwise the
 * first original). Result sets keep every original untouched plus provenance.json; legacy single originals have
 * no provenance file.
 */
data class Observation(
    val id: String,
    val instrument: Instrument,
    val createdMillis: Long,
    val file: File,
    val originals: List<File> = listOf(file),
    val result: File? = null,
    val provenance: File? = null,
    /** B24: the recording of a video set ("<name>.video/video.mp4"); then [file] is the same file. */
    val video: File? = null,
)

/** B24: a recording in progress, written into "<name>.video.pending/video.mp4" until [ObservationStore.commitVideo]. */
class PendingVideo internal constructor(val directory: File, val instrument: Instrument, val createdMillis: Long, val id: String) {
    val file: File get() = File(directory, "video.mp4")
}

// Identity (instrument, time, id) is encoded in the name: a single original "<name>.jpg" or a result-set directory
// "<name>.result/" holding frame_N.jpg, optional result.png and provenance.json. One deletion removes everything.
class ObservationStore(private val root: File) {
    companion object {
        /** Largest capture set kept as one result (Stars and later modes take more frames than the burst stack). */
        const val MAX_ORIGINALS = 32
    }

    init {
        // Recover only our uncommitted files; never delete committed observations.
        root.listFiles()?.filter { (it.name.endsWith(".jpg.pending") || it.name.endsWith(".result.pending") || it.name.endsWith(".video.pending")) && runCatching { it.canonicalFile.parentFile == root.canonicalFile }.getOrDefault(false) }
            ?.forEach { it.deleteRecursively() }
    }
    private val namePattern = Regex("^(Microscope|Telescope)_([0-9]+)_([0-9a-f-]{36})\\.(jpg|result|video)$")
    private val framePattern = Regex("^frame_(0|[1-9][0-9]?)\\.jpg$")
    private fun isJpeg(bytes: ByteArray) = bytes.size >= 4 && bytes[0] == 0xff.toByte() && bytes[1] == 0xd8.toByte() &&
        bytes[bytes.size - 2] == 0xff.toByte() && bytes.last() == 0xd9.toByte()
    private fun isPng(bytes: ByteArray) = bytes.size >= 8 && bytes.copyOfRange(0, 8).contentEquals(byteArrayOf(-119, 80, 78, 71, 13, 10, 26, 10))
    private fun writeSynced(file: File, bytes: ByteArray) = file.outputStream().use { it.write(bytes); it.fd.sync() }

    /**
     * Saves one capture as a result set: every original byte-for-byte, the stacked [resultPng] when the engine
     * produced one, and [provenanceJson]. Written to a pending directory and committed by one rename.
     */
    @Synchronized fun saveResult(instrument: Instrument, originals: List<ByteArray>, resultPng: ByteArray?, provenanceJson: String, now: Long): Observation {
        require(now >= 0 && originals.size in 1..MAX_ORIGINALS && originals.all(::isJpeg)) { "Invalid originals" }
        require(resultPng == null || isPng(resultPng)) { "Invalid result image" }
        require(provenanceJson.startsWith("{") && provenanceJson.endsWith("}")) { "Invalid provenance" }
        if (!root.isDirectory && !root.mkdirs()) error("Local storage unavailable")
        val id = UUID.randomUUID().toString()
        val name = "${instrument.name}_${now}_$id.result"
        val temp = File(root, "$name.pending")
        val target = File(root, name)
        try {
            check(temp.mkdir()) { "Local storage unavailable" }
            originals.forEachIndexed { i, bytes -> writeSynced(File(temp, Provenance.originalName(i)), bytes) }
            if (resultPng != null) writeSynced(File(temp, "result.png"), resultPng)
            writeSynced(File(temp, "provenance.json"), provenanceJson.toByteArray(Charsets.UTF_8))
            check(temp.renameTo(target)) { "Could not commit observation" }
        } finally { if (temp.exists()) temp.deleteRecursively() }
        return resultSet(target, id, instrument, now) ?: error("Could not read saved observation")
    }

    /** B24: free bytes on the volume that holds observations (VideoPolicy keeps a reserve above this). */
    fun freeBytes(): Long = (if (root.isDirectory) root else root.parentFile ?: root).usableSpace

    /** B24: starts a video set; the recorder writes [PendingVideo.file]. Uncommitted sets are removed on next start. */
    @Synchronized fun beginVideo(instrument: Instrument, now: Long): PendingVideo {
        require(now >= 0) { "Invalid date" }
        if (!root.isDirectory && !root.mkdirs()) error("Local storage unavailable")
        val id = UUID.randomUUID().toString()
        val dir = File(root, "${instrument.name}_${now}_$id.video.pending")
        check(dir.mkdir()) { "Local storage unavailable" }
        return PendingVideo(dir, instrument, now, id)
    }

    /** B24: commits a finished recording (must be an MP4: "ftyp" box first) with its provenance by one rename. */
    @Synchronized fun commitVideo(pending: PendingVideo, provenanceJson: String): Observation {
        require(provenanceJson.startsWith("{") && provenanceJson.endsWith("}")) { "Invalid provenance" }
        val header = ByteArray(8)
        val read = runCatching {
            pending.file.inputStream().use { input ->
                var n = 0
                while (n < 8) { val r = input.read(header, n, 8 - n); if (r < 0) break; n += r }
                n
            }
        }.getOrDefault(0)
        require(read == 8 && String(header, 4, 4, Charsets.US_ASCII) == "ftyp") { "Invalid recording" }
        writeSynced(File(pending.directory, "provenance.json"), provenanceJson.toByteArray(Charsets.UTF_8))
        val target = File(root, pending.directory.name.removeSuffix(".pending"))
        check(pending.directory.renameTo(target)) { "Could not commit observation" }
        return videoSet(target, pending.id, pending.instrument, pending.createdMillis) ?: error("Could not read saved observation")
    }

    fun discardVideo(pending: PendingVideo) { pending.directory.deleteRecursively() }

    private fun videoSet(dir: File, id: String, instrument: Instrument, created: Long): Observation? {
        val video = File(dir, "video.mp4").takeIf { it.isFile } ?: return null
        return Observation(id, instrument, created, video, listOf(video), null, File(dir, "provenance.json").takeIf { it.isFile }, video)
    }

    private fun resultSet(dir: File, id: String, instrument: Instrument, created: Long): Observation? {
        val files = dir.listFiles() ?: return null
        val frames = files.mapNotNull { f -> framePattern.matchEntire(f.name)?.let { it.groupValues[1].toInt() to f } }
            .filter { it.second.isFile }.sortedBy { it.first }.map { it.second }
        if (frames.isEmpty()) return null
        val result = File(dir, "result.png").takeIf { it.isFile }
        val provenance = File(dir, "provenance.json").takeIf { it.isFile }
        return Observation(id, instrument, created, result ?: frames.first(), frames, result, provenance)
    }
    @Synchronized fun save(instrument: Instrument, bytes: ByteArray, now: Long = System.currentTimeMillis()): Observation {
        require(now >= 0 && isJpeg(bytes)) { "Invalid JPEG envelope" }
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
            if (f.canonicalFile.parentFile != root.canonicalFile) return@mapNotNull null
            val date = m.groupValues[2].toLongOrNull() ?: return@mapNotNull null
            val instrument = Instrument.valueOf(m.groupValues[1])
            when {
                m.groupValues[4] == "jpg" && f.isFile -> Observation(m.groupValues[3], instrument, date, f)
                m.groupValues[4] == "result" && f.isDirectory -> resultSet(f, m.groupValues[3], instrument, date)
                m.groupValues[4] == "video" && f.isDirectory -> videoSet(f, m.groupValues[3], instrument, date)
                else -> null
            }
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
        val set = item.file.parentFile?.takeIf { (it.name.endsWith(".result") || it.name.endsWith(".video")) && it.parentFile?.canonicalFile == root.canonicalFile }
        return set?.deleteRecursively() ?: item.file.delete()
    }
}
