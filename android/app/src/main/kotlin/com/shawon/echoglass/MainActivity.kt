package com.shawon.echoglass

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.ContentUris
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.util.Size
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File

/** EchoGlass v2 (rebase). Native side is deliberately thin: audio
 *  permission, MediaStore library query, artwork bytes, lyrics
 *  (sidecar + embedded USLT + .lrc picker). */
class MainActivity : AudioServiceActivity() {
    private var permissionResult: MethodChannel.Result? = null
    private var pickLrcResult: MethodChannel.Result? = null
    private var pickTextResult: MethodChannel.Result? = null
    private var saveTextResult: MethodChannel.Result? = null
    private var pendingSaveContent: String? = null

    private fun audioPermission(): String =
        if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_AUDIO
        else Manifest.permission.READ_EXTERNAL_STORAGE

    override fun onRequestPermissionsResult(
        requestCode: Int, permissions: Array<out String>, grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 7101) {
            permissionResult?.success(
                grantResults.isNotEmpty() &&
                    grantResults[0] == PackageManager.PERMISSION_GRANTED
            )
            permissionResult = null
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == 7102 || requestCode == 7103) {
            // pickLrc / pickTextFile: read picked document as UTF-8
            val result = if (requestCode == 7102) pickLrcResult else pickTextResult
            if (requestCode == 7102) pickLrcResult = null else pickTextResult = null
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                result?.success(null)
                return
            }
            Thread {
                val text = try {
                    contentResolver.openInputStream(uri)
                        ?.use { it.readBytes().toString(Charsets.UTF_8) }
                } catch (_: Exception) { null }
                runOnUiThread { result?.success(text) }
            }.start()
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "echoglass/media")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasPermission" -> result.success(
                        ContextCompat.checkSelfPermission(this, audioPermission()) ==
                            PackageManager.PERMISSION_GRANTED
                    )
                    "requestPermission" -> {
                        if (ContextCompat.checkSelfPermission(this, audioPermission()) ==
                            PackageManager.PERMISSION_GRANTED
                        ) result.success(true) else {
                            permissionResult = result
                            ActivityCompat.requestPermissions(
                                this, arrayOf(audioPermission()), 7101
                            )
                        }
                    }
                    "openUrl" -> {
                        val url = call.argument<String>("url") ?: ""
                        try {
                            startActivity(
                                Intent(Intent.ACTION_VIEW, Uri.parse(url))
                            )
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    "querySongs" -> Thread {
                        try {
                            val songs = querySongs()
                            runOnUiThread { result.success(songs) }
                        } catch (e: Exception) {
                            runOnUiThread { result.error("query_failed", e.message, null) }
                        }
                    }.start()
                    "artwork" -> Thread {
                        val bytes = artwork(
                            call.argument<String>("id") ?: "",
                            call.argument<Number>("albumId")?.toLong() ?: 0L
                        )
                        runOnUiThread { result.success(bytes) }
                    }.start()
                    "sidecarLyrics" -> Thread {
                        val text = sidecarLyrics(call.argument<String>("path") ?: "")
                        runOnUiThread { result.success(text) }
                    }.start()
                    "embeddedLyrics" -> Thread {
                        val text = embeddedLyrics(
                            call.argument<String>("path") ?: "",
                            call.argument<String>("uri") ?: ""
                        )
                        runOnUiThread { result.success(text) }
                    }.start()
                    "pickLrc" -> {
                        pickLrcResult?.success(null)
                        pickLrcResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                            putExtra(
                                Intent.EXTRA_MIME_TYPES,
                                arrayOf("text/plain", "application/octet-stream")
                            )
                        }
                        try {
                            @Suppress("DEPRECATION")
                            startActivityForResult(intent, 7102)
                        } catch (_: Exception) {
                            pickLrcResult = null
                            result.success(null)
                        }
                    }
                    "pickTextFile" -> {
                        pickTextResult?.success(null)
                        pickTextResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                            putExtra(
                                Intent.EXTRA_MIME_TYPES,
                                arrayOf("text/*", "application/octet-stream",
                                    "audio/x-mpegurl", "audio/mpegurl")
                            )
                        }
                        try {
                            @Suppress("DEPRECATION")
                            startActivityForResult(intent, 7103)
                        } catch (_: Exception) {
                            pickTextResult = null
                            result.success(null)
                        }
                    }
                    "saveTextFile" -> {
                        val name = call.argument<String>("name")
                            ?.takeIf { it.isNotBlank() } ?: "playlist.m3u"
                        saveTextResult?.success(false)
                        saveTextResult = result
                        pendingSaveContent = call.argument<String>("content") ?: ""
                        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = if (name.endsWith(".m3u", true))
                                "audio/x-mpegurl" else "text/plain"
                            putExtra(Intent.EXTRA_TITLE, name)
                        }
                        try {
                            @Suppress("DEPRECATION")
                            startActivityForResult(intent, 7104)
                        } catch (_: Exception) {
                            saveTextResult = null
                            pendingSaveContent = null
                            result.success(false)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun querySongs(): List<Map<String, Any>> {
        val collection = if (Build.VERSION.SDK_INT >= 29)
            MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL)
        else MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
        val projection = mutableListOf(
            MediaStore.Audio.Media._ID, MediaStore.Audio.Media.TITLE,
            MediaStore.Audio.Media.ARTIST, MediaStore.Audio.Media.ALBUM,
            MediaStore.Audio.Media.ALBUM_ID, MediaStore.Audio.Media.DURATION,
            MediaStore.Audio.Media.DATA, MediaStore.Audio.Media.DATE_ADDED,
            MediaStore.Audio.Media.YEAR
        )
        if (Build.VERSION.SDK_INT >= 30) projection.add(MediaStore.Audio.Media.GENRE)
        val songs = mutableListOf<Map<String, Any>>()
        contentResolver.query(
            collection, projection.toTypedArray(),
            "${MediaStore.Audio.Media.IS_MUSIC} != 0", null,
            "${MediaStore.Audio.Media.TITLE} COLLATE NOCASE ASC"
        )?.use { c ->
            fun col(name: String) = c.getColumnIndex(name)
            val idC = col(MediaStore.Audio.Media._ID)
            val titleC = col(MediaStore.Audio.Media.TITLE)
            val artistC = col(MediaStore.Audio.Media.ARTIST)
            val albumC = col(MediaStore.Audio.Media.ALBUM)
            val albumIdC = col(MediaStore.Audio.Media.ALBUM_ID)
            val durC = col(MediaStore.Audio.Media.DURATION)
            val dataC = col(MediaStore.Audio.Media.DATA)
            val dateC = col(MediaStore.Audio.Media.DATE_ADDED)
            val yearC = col(MediaStore.Audio.Media.YEAR)
            val genreC = if (Build.VERSION.SDK_INT >= 30)
                col(MediaStore.Audio.Media.GENRE) else -1
            while (c.moveToNext()) {
                val id = c.getLong(idC)
                val path = if (dataC >= 0) c.getString(dataC) ?: "" else ""
                songs.add(mapOf(
                    "id" to id.toString(),
                    "uri" to ContentUris.withAppendedId(collection, id).toString(),
                    "path" to path,
                    "title" to (c.getString(titleC) ?: "Unknown title"),
                    "artist" to (c.getString(artistC) ?: "Unknown artist"),
                    "album" to (c.getString(albumC) ?: "Unknown album"),
                    "albumId" to c.getLong(albumIdC),
                    "durationMs" to c.getLong(durC),
                    "folder" to path.substringBeforeLast('/', ""),
                    "dateAdded" to if (dateC >= 0) c.getLong(dateC) else 0L,
                    "genre" to if (genreC >= 0) (c.getString(genreC) ?: "") else "",
                    "year" to if (yearC >= 0 && !c.isNull(yearC)) c.getInt(yearC) else 0
                ))
            }
        }
        return songs
    }

    private fun artwork(id: String, albumId: Long): ByteArray? {
        val songId = id.toLongOrNull()
        if (songId != null && Build.VERSION.SDK_INT >= 29) {
            try {
                val uri = ContentUris.withAppendedId(
                    MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL), songId
                )
                val bmp = contentResolver.loadThumbnail(uri, Size(512, 512), null)
                val out = ByteArrayOutputStream()
                bmp.compress(Bitmap.CompressFormat.JPEG, 88, out)
                return out.toByteArray()
            } catch (_: Exception) { }
        }
        if (albumId > 0) {
            try {
                val uri = ContentUris.withAppendedId(
                    Uri.parse("content://media/external/audio/albumart"), albumId
                )
                contentResolver.openInputStream(uri)?.use { return it.readBytes() }
            } catch (_: Exception) { }
        }
        return null
    }

    private fun sidecarLyrics(path: String): String? {
        if (path.isEmpty()) return null
        val base = path.substringBeforeLast('.')
        for (ext in listOf(".lrc", ".LRC", ".txt")) {
            try {
                val f = File(base + ext)
                if (f.exists() && f.canRead()) return f.readText()
            } catch (_: Exception) { }
        }
        // Scoped-storage fallback: look the sibling file up in MediaStore.Files.
        try {
            val folder = path.substringBeforeLast('/', "")
            val name = base.substringAfterLast('/') + ".lrc"
            val filesUri = MediaStore.Files.getContentUri("external")
            contentResolver.query(
                filesUri,
                arrayOf(MediaStore.Files.FileColumns._ID, MediaStore.Files.FileColumns.DATA),
                "${MediaStore.Files.FileColumns.DISPLAY_NAME} = ?",
                arrayOf(name), null
            )?.use { cursor ->
                val idC = cursor.getColumnIndexOrThrow(MediaStore.Files.FileColumns._ID)
                val dataC = cursor.getColumnIndexOrThrow(MediaStore.Files.FileColumns.DATA)
                while (cursor.moveToNext()) {
                    val data = cursor.getString(dataC) ?: ""
                    if (data.substringBeforeLast('/', "") == folder) {
                        val uri = ContentUris.withAppendedId(filesUri, cursor.getLong(idC))
                        contentResolver.openInputStream(uri)?.use {
                            return it.readBytes().toString(Charsets.UTF_8)
                        }
                    }
                }
            }
        } catch (_: Exception) { }
        return null
    }

    /** Minimal ID3v2 USLT (unsynced lyrics) reader for MP3 files,
     *  ported from EchoGlass. */
    private fun embeddedLyrics(path: String, uri: String): String? {
        val bytes: ByteArray = try {
            when {
                uri.startsWith("content://") ->
                    contentResolver.openInputStream(Uri.parse(uri))
                        ?.use { it.readNBytes(2 * 1024 * 1024) } ?: return null
                path.isNotEmpty() -> File(path).inputStream()
                    .use { it.readNBytes(2 * 1024 * 1024) }
                else -> return null
            }
        } catch (_: Exception) {
            return null
        }
        if (bytes.size < 10 || bytes[0] != 'I'.code.toByte() ||
            bytes[1] != 'D'.code.toByte() || bytes[2] != '3'.code.toByte()
        ) return null
        val major = bytes[3].toInt()
        val tagSize = ((bytes[6].toInt() and 0x7F) shl 21) or
            ((bytes[7].toInt() and 0x7F) shl 14) or
            ((bytes[8].toInt() and 0x7F) shl 7) or
            (bytes[9].toInt() and 0x7F)
        var pos = 10
        val end = minOf(bytes.size, 10 + tagSize)
        while (pos + 10 <= end) {
            val frameId = String(bytes, pos, 4, Charsets.ISO_8859_1)
            if (frameId.trim('\u0000').isEmpty()) break
            val frameSize = if (major >= 4) {
                ((bytes[pos + 4].toInt() and 0x7F) shl 21) or
                    ((bytes[pos + 5].toInt() and 0x7F) shl 14) or
                    ((bytes[pos + 6].toInt() and 0x7F) shl 7) or
                    (bytes[pos + 7].toInt() and 0x7F)
            } else {
                ((bytes[pos + 4].toInt() and 0xFF) shl 24) or
                    ((bytes[pos + 5].toInt() and 0xFF) shl 16) or
                    ((bytes[pos + 6].toInt() and 0xFF) shl 8) or
                    (bytes[pos + 7].toInt() and 0xFF)
            }
            if (frameSize <= 0 || pos + 10 + frameSize > bytes.size) break
            if (frameId == "USLT") {
                val frame = bytes.copyOfRange(pos + 10, pos + 10 + frameSize)
                if (frame.isEmpty()) return null
                val encoding = frame[0].toInt()
                // skip encoding(1) + language(3) + descriptor(null-terminated)
                var start = 4
                if (encoding == 1 || encoding == 2) {
                    while (start + 1 < frame.size &&
                        !(frame[start] == 0.toByte() && frame[start + 1] == 0.toByte())
                    ) start += 2
                    start += 2
                } else {
                    while (start < frame.size && frame[start] != 0.toByte()) start++
                    start += 1
                }
                if (start >= frame.size) return null
                val textBytes = frame.copyOfRange(start, frame.size)
                val charset = when (encoding) {
                    1 -> Charsets.UTF_16
                    2 -> Charsets.UTF_16BE
                    3 -> Charsets.UTF_8
                    else -> Charsets.ISO_8859_1
                }
                return String(textBytes, charset).trim('\u0000', ' ', '\n', '\r')
                    .ifEmpty { null }
            }
            pos += 10 + frameSize
        }
        return null
    }
}
