package com.shawon.echoglass

import android.Manifest
import android.app.Activity
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ContentUris
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.media.audiofx.BassBoost
import android.media.audiofx.Equalizer
import android.media.audiofx.LoudnessEnhancer
import android.media.audiofx.Virtualizer
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import android.util.Size
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File

class MainActivity : AudioServiceActivity() {
    private var permissionResult: MethodChannel.Result? = null
    private var pickLrcResult: MethodChannel.Result? = null
    private var pickTextResult: MethodChannel.Result? = null
    private var saveTextResult: MethodChannel.Result? = null
    private var pendingSaveContent: String? = null
    private var equalizer: Equalizer? = null
    private var bassBoost: BassBoost? = null
    private var virtualizer: Virtualizer? = null
    private var loudness: LoudnessEnhancer? = null

    private fun audioPermission(): String =
        if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_AUDIO
        else Manifest.permission.READ_EXTERNAL_STORAGE

    override fun onRequestPermissionsResult(
        requestCode: Int, permissions: Array<out String>, grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 7101) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            permissionResult?.success(granted)
            permissionResult = null
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        when (requestCode) {
            // 7102 = pickLrc, 7103 = pickTextFile: both read the picked
            // document as UTF-8 text (null on cancel/error).
            7102, 7103 -> {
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
                    } catch (_: Exception) {
                        null
                    }
                    runOnUiThread { result?.success(text) }
                }.start()
            }
            // 7104 = saveTextFile: write the pending content to the document
            // the user created/picked, truncating any existing content.
            7104 -> {
                val result = saveTextResult
                val content = pendingSaveContent
                saveTextResult = null
                pendingSaveContent = null
                val uri = data?.data
                if (resultCode != Activity.RESULT_OK || uri == null || content == null) {
                    result?.success(false)
                    return
                }
                Thread {
                    val ok = try {
                        contentResolver.openOutputStream(uri, "wt")?.use { stream ->
                            stream.write(content.toByteArray(Charsets.UTF_8))
                            true
                        } ?: false
                    } catch (_: Exception) {
                        false
                    }
                    runOnUiThread { result?.success(ok) }
                }.start()
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        MethodChannel(messenger, "com.shawon.echoglass/media")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "dynamicColors" -> {
                        // Material You (Android 12+): system dynamic accent
                        // colors derived from the wallpaper. Returns the
                        // accent1 seed for Dart-side ColorScheme.fromSeed,
                        // or null on older Android so the app falls back
                        // to its palette seed.
                        if (android.os.Build.VERSION.SDK_INT >= 31) {
                            val seed = ContextCompat.getColor(
                                this, android.R.color.system_accent1_300
                            )
                            val neutral = ContextCompat.getColor(
                                this, android.R.color.system_neutral1_800
                            )
                            result.success(
                                mapOf("seed" to seed, "neutral" to neutral)
                            )
                        } else {
                            result.success(null)
                        }
                    }
                    "hasPermission" -> result.success(
                        ContextCompat.checkSelfPermission(this, audioPermission()) ==
                            PackageManager.PERMISSION_GRANTED
                    )
                    "requestPermission" -> {
                        if (ContextCompat.checkSelfPermission(this, audioPermission()) ==
                            PackageManager.PERMISSION_GRANTED
                        ) {
                            result.success(true)
                        } else {
                            permissionResult = result
                            ActivityCompat.requestPermissions(
                                this, arrayOf(audioPermission()), 7101
                            )
                        }
                    }
                    "querySongs" -> Thread {
                        try {
                            val songs = querySongs()
                            runOnUiThread { result.success(songs) }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.error("query_failed", e.message, null)
                            }
                        }
                    }.start()
                    "artwork" -> Thread {
                        val bytes = artwork(
                            call.argument<String>("id") ?: "",
                            (call.argument<Number>("albumId")?.toLong() ?: 0L)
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
                        pickLrcResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                            putExtra(
                                Intent.EXTRA_MIME_TYPES,
                                arrayOf("text/plain", "application/octet-stream")
                            )
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, 7102)
                    }
                    "updateWidget" -> {
                        // {title, artist, playing, artworkPath?} — artworkPath
                        // is optional and not sent by Flutter yet; without it
                        // the widget shows its placeholder artwork. Only touch
                        // the stored path when the argument is present, so a
                        // plain title/artist update cannot clear it.
                        updateWidget(
                            call.argument<String>("title"),
                            call.argument<String>("artist"),
                            call.argument<Boolean>("playing") ?: false,
                            if (call.hasArgument("artworkPath"))
                                call.argument<String>("artworkPath") else null,
                            call.hasArgument("artworkPath")
                        )
                        result.success(null)
                    }
                    "pickTextFile" -> {
                        // M3U import: same document-picker pattern as pickLrc,
                        // with M3U mime types added (providers report .m3u
                        // files inconsistently).
                        pickTextResult?.success(null)
                        pickTextResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                            putExtra(
                                Intent.EXTRA_MIME_TYPES,
                                arrayOf(
                                    "text/*",
                                    "application/octet-stream",
                                    "audio/x-mpegurl",
                                    "audio/mpegurl",
                                    "application/x-mpegurl",
                                    "application/vnd.apple.mpegurl"
                                )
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
                        // {name, content} -> Boolean. M3U export via
                        // ACTION_CREATE_DOCUMENT; the actual write happens in
                        // onActivityResult (7104).
                        val name = call.argument<String>("name")
                            ?.takeIf { it.isNotBlank() } ?: "playlist.m3u"
                        val content = call.argument<String>("content") ?: ""
                        saveTextResult?.success(false)
                        saveTextResult = result
                        pendingSaveContent = content
                        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            // Matching the mime type to the extension stops
                            // providers appending e.g. ".txt" to "name.m3u".
                            type = if (name.endsWith(".m3u", true) ||
                                name.endsWith(".m3u8", true)
                            ) "audio/x-mpegurl" else "text/plain"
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

        MethodChannel(messenger, "com.shawon.echoglass/eq")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "init" -> {
                            val sessionId =
                                call.argument<Number>("sessionId")?.toInt() ?: 0
                            result.success(initEq(sessionId))
                        }
                        "setEnabled" -> {
                            val on = call.argument<Boolean>("enabled") ?: true
                            equalizer?.enabled = on
                            bassBoost?.enabled = on
                            virtualizer?.enabled = on
                            loudness?.enabled = on
                            result.success(null)
                        }
                        "setBand" -> {
                            val band = call.argument<Number>("band")?.toInt() ?: 0
                            val db = call.argument<Number>("db")?.toDouble() ?: 0.0
                            equalizer?.setBandLevel(
                                band.toShort(), (db * 100).toInt().toShort()
                            )
                            result.success(null)
                        }
                        "usePreset" -> {
                            val name = call.argument<String>("name") ?: ""
                            val eq = equalizer
                            if (eq != null) {
                                for (i in 0 until eq.numberOfPresets) {
                                    if (eq.getPresetName(i.toShort()) == name) {
                                        eq.usePreset(i.toShort())
                                        break
                                    }
                                }
                                result.success(bandLevelsDb(eq))
                            } else result.success(null)
                        }
                        "setBassBoost" -> {
                            val s = call.argument<Number>("strength")?.toInt() ?: 0
                            bassBoost?.setStrength(s.toShort())
                            result.success(null)
                        }
                        "setVirtualizer" -> {
                            val s = call.argument<Number>("strength")?.toInt() ?: 0
                            virtualizer?.setStrength(s.toShort())
                            result.success(null)
                        }
                        "setLoudness" -> {
                            val mb = call.argument<Number>("mb")?.toInt() ?: 0
                            loudness?.setTargetGain(mb)
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("eq_failed", e.message, null)
                }
            }
    }

    /**
     * Persists now-playing data for the home-screen widget and asks the
     * widget provider to redraw. [artworkPath] is only applied when
     * [updateArtwork] is true (i.e. Flutter actually sent the argument);
     * a null/blank path then clears it back to the placeholder.
     */
    private fun updateWidget(
        title: String?,
        artist: String?,
        playing: Boolean,
        artworkPath: String?,
        updateArtwork: Boolean
    ) {
        val editor = getSharedPreferences(
            EchoGlassWidgetProvider.PREFS_NAME, Context.MODE_PRIVATE
        ).edit()
        if (title != null) editor.putString(EchoGlassWidgetProvider.KEY_TITLE, title)
        else editor.remove(EchoGlassWidgetProvider.KEY_TITLE)
        if (artist != null) editor.putString(EchoGlassWidgetProvider.KEY_ARTIST, artist)
        else editor.remove(EchoGlassWidgetProvider.KEY_ARTIST)
        editor.putBoolean(EchoGlassWidgetProvider.KEY_PLAYING, playing)
        if (updateArtwork) {
            if (artworkPath.isNullOrBlank()) {
                editor.remove(EchoGlassWidgetProvider.KEY_ARTWORK_PATH)
            } else {
                editor.putString(EchoGlassWidgetProvider.KEY_ARTWORK_PATH, artworkPath)
            }
        }
        editor.apply()

        val manager = AppWidgetManager.getInstance(this)
        val ids = manager.getAppWidgetIds(
            ComponentName(this, EchoGlassWidgetProvider::class.java)
        )
        if (ids.isNotEmpty()) {
            sendBroadcast(
                Intent(AppWidgetManager.ACTION_APPWIDGET_UPDATE).apply {
                    component = ComponentName(
                        this@MainActivity, EchoGlassWidgetProvider::class.java
                    )
                    putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids)
                }
            )
        }
    }

    private fun bandLevelsDb(eq: Equalizer): List<Double> =
        (0 until eq.numberOfBands).map {
            eq.getBandLevel(it.toShort()) / 100.0
        }

    private fun initEq(sessionId: Int): Map<String, Any> {
        equalizer?.release(); bassBoost?.release()
        virtualizer?.release(); loudness?.release()
        val eq = Equalizer(0, sessionId)
        eq.enabled = true
        equalizer = eq
        bassBoost = BassBoost(0, sessionId).apply { enabled = true }
        virtualizer = Virtualizer(0, sessionId).apply { enabled = true }
        loudness = LoudnessEnhancer(sessionId).apply { enabled = true }
        val range = eq.bandLevelRange
        return mapOf(
            "available" to true,
            "freqsHz" to (0 until eq.numberOfBands).map {
                eq.getCenterFreq(it.toShort()) / 1000
            },
            "levelsDb" to bandLevelsDb(eq),
            "minDb" to range[0] / 100.0,
            "maxDb" to range[1] / 100.0,
            "presets" to (0 until eq.numberOfPresets).map {
                eq.getPresetName(it.toShort())
            }
        )
    }

    private fun querySongs(): List<Map<String, Any>> {
        val collection = if (Build.VERSION.SDK_INT >= 29)
            MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL)
        else MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
        val projectionList = mutableListOf(
            MediaStore.Audio.Media._ID,
            MediaStore.Audio.Media.TITLE,
            MediaStore.Audio.Media.ARTIST,
            MediaStore.Audio.Media.ALBUM,
            MediaStore.Audio.Media.ALBUM_ID,
            MediaStore.Audio.Media.DURATION,
            MediaStore.Audio.Media.DATA,
            MediaStore.Audio.Media.SIZE,
            MediaStore.Audio.Media.DATE_ADDED,
            MediaStore.Audio.Media.IS_MUSIC,
            MediaStore.Audio.Media.YEAR
        )
        // GENRE was only added in API 30; including it in the projection on
        // older versions would make the whole query fail.
        if (Build.VERSION.SDK_INT >= 30) {
            projectionList.add(MediaStore.Audio.Media.GENRE)
        }
        val projection = projectionList.toTypedArray()
        val songs = mutableListOf<Map<String, Any>>()
        contentResolver.query(
            collection, projection,
            "${MediaStore.Audio.Media.IS_MUSIC} != 0",
            null,
            "${MediaStore.Audio.Media.TITLE} COLLATE NOCASE ASC"
        )?.use { cursor ->
            val idC = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media._ID)
            val titleC = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.TITLE)
            val artistC = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ARTIST)
            val albumC = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM)
            val albumIdC = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM_ID)
            val durC = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DURATION)
            val dataC = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DATA)
            val sizeC = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.SIZE)
            val dateC = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DATE_ADDED)
            // Optional columns: use getColumnIndex (not OrThrow) and guard
            // against -1, since GENRE is absent before API 30 and either
            // column may be missing on some OEM providers.
            val yearC = cursor.getColumnIndex(MediaStore.Audio.Media.YEAR)
            val genreC = if (Build.VERSION.SDK_INT >= 30)
                cursor.getColumnIndex(MediaStore.Audio.Media.GENRE) else -1
            while (cursor.moveToNext()) {
                val id = cursor.getLong(idC)
                val path = cursor.getString(dataC) ?: ""
                val folder = path.substringBeforeLast('/', "")
                // genre: "" when unknown/null; year: 0 when unknown/null.
                val genre = if (genreC >= 0) cursor.getString(genreC) else null
                val year = if (yearC >= 0 && !cursor.isNull(yearC))
                    cursor.getInt(yearC) else 0
                songs.add(
                    mapOf(
                        "id" to id.toString(),
                        "uri" to ContentUris.withAppendedId(collection, id).toString(),
                        "path" to path,
                        "title" to (cursor.getString(titleC) ?: "Unknown title"),
                        "artist" to (cursor.getString(artistC) ?: "Unknown artist"),
                        "album" to (cursor.getString(albumC) ?: "Unknown album"),
                        "albumId" to cursor.getLong(albumIdC),
                        "durationMs" to cursor.getLong(durC),
                        "folder" to folder,
                        "sizeBytes" to cursor.getLong(sizeC),
                        "dateAdded" to cursor.getLong(dateC),
                        "genre" to (genre ?: ""),
                        "year" to year
                    )
                )
            }
        }
        return songs
    }

    private fun artwork(id: String, albumId: Long): ByteArray? {
        // Prefer embedded art via loadThumbnail on the song itself.
        val songId = id.toLongOrNull()
        if (songId != null && Build.VERSION.SDK_INT >= 29) {
            try {
                val uri = ContentUris.withAppendedId(
                    MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL),
                    songId
                )
                val bmp = contentResolver.loadThumbnail(uri, Size(512, 512), null)
                return bitmapBytes(bmp)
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

    private fun bitmapBytes(bmp: Bitmap): ByteArray {
        val out = ByteArrayOutputStream()
        bmp.compress(Bitmap.CompressFormat.JPEG, 88, out)
        return out.toByteArray()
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

    /** Minimal ID3v2 USLT (unsynced lyrics) reader for MP3 files. */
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
