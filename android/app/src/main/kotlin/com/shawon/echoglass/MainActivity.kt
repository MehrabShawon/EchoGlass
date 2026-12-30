package com.shawon.echoglass

import android.Manifest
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
 *  permission, MediaStore library query, artwork bytes, sidecar lyrics. */
class MainActivity : AudioServiceActivity() {
    private var permissionResult: MethodChannel.Result? = null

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
        return null
    }
}
