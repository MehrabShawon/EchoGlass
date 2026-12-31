package com.shawon.echoglass

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.ContentUris
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.util.Size
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.nio.charset.CodingErrorAction
import java.util.concurrent.Executors

/** Orbital native side, deliberately thin: audio permission,
 *  MediaStore library query, artwork bytes, lyrics (sidecar +
 *  embedded USLT + .lrc picker), CUE sidecars, widget state. */
class MainActivity : AudioServiceActivity() {
    // Pending channel state is process-wide, not per-activity:
    // audio_service caches the Flutter engine, so the engine (and
    // its Dart futures) outlives this activity. Android routinely
    // destroys the activity behind the SAF picker / permission
    // dialog on low-memory phones and delivers the result to a
    // NEW MainActivity instance — instance fields there are null,
    // the result was dropped, and the Dart future hung forever.
    companion object {
        // Every concurrent audio-permission caller waits on the
        // one system dialog; overwriting a single slot left the
        // first Dart future hanging forever.
        private val permissionResults = mutableListOf<MethodChannel.Result>()
        private var notificationRequestPending = false
        private var notificationRequestDeferred = false

        // Bounded background pool: artwork asks arrive per visible
        // row, and a raw Thread per call meant a fast scroll could
        // spawn a hundred threads doing loadThumbnail binder calls.
        // Static so activity recreation cannot leak a pool per
        // instance or strand a queued SAF write.
        private val ioExecutor = Executors.newFixedThreadPool(4) { runnable ->
            Thread(runnable, "orbital-io").apply { isDaemon = true }
        }
        private var pickLrcResult: MethodChannel.Result? = null
        private var pickTextResult: MethodChannel.Result? = null
        private var saveTextResult: MethodChannel.Result? = null
        private var pendingSaveContent: String? = null
        private var saveTaggedResult: MethodChannel.Result? = null
        private var pendingTaggedHeader: ByteArray? = null
        private var pendingTaggedOffset: Long = 0
        private var pendingTaggedUri: String = ""
        private var pendingTaggedPath: String = ""
    }

    private fun audioPermission(): String =
        if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_AUDIO
        else Manifest.permission.READ_EXTERNAL_STORAGE

    /** Reply on the main thread, swallowing the failure if the
     *  Flutter engine detached while background work ran. Posted
     *  via the main looper, not runOnUiThread: the activity that
     *  started the work may already be destroyed (cached engine)
     *  while the Dart future is still waiting. */
    private fun reply(result: MethodChannel.Result?, value: Any?) {
        if (result == null) return
        Handler(Looper.getMainLooper()).post {
            try { result.success(value) } catch (_: Throwable) { }
        }
    }

    /** Run [block] on the bounded pool and always complete
     *  [result] — a throwing artwork/lyrics read used to kill
     *  its thread and leave the Dart future (and the artwork
     *  in-flight entry) pending forever. Throwable, not just
     *  Exception: an OOM decoding a huge cover or a linkage
     *  error on an old API level must still complete the
     *  future. Null on failure, which every caller already
     *  treats as "not available". */
    private fun async(result: MethodChannel.Result, block: () -> Any?) {
        ioExecutor.execute {
            val value = try { block() } catch (_: Throwable) { null }
            reply(result, value)
        }
    }

    /** The cached engine outlives this activity, so a channel
     *  call can land on a finishing/destroyed instance.
     *  Launching a permission dialog or SAF picker from one
     *  throws (or silently never shows), and the pending Dart
     *  future hung forever. Check liveness before every
     *  launch and drain the pending reply instead. */
    private fun activityAlive(): Boolean = !isFinishing && !isDestroyed

    /** Launch a SAF picker/save. False when the activity is
     *  dead or the launch throws — Throwable, not just
     *  Exception: a linkage/OOM error here used to escape the
     *  handler with the pending result still registered, so
     *  every later picker was refused as "concurrent" and the
     *  first Dart future never completed. Callers clear their
     *  pending fields and reply on false. */
    private fun launchSaf(intent: Intent, requestCode: Int): Boolean {
        if (!activityAlive()) return false
        return try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, requestCode)
            true
        } catch (_: Throwable) {
            false
        }
    }

    /** Delete a document SAF already created for a save whose
     *  pending state was lost (process death while the picker
     *  was open) or whose result came back cancelled with a
     *  URI: otherwise an empty file is left behind looking
     *  like a real backup/tagged copy. Off the main thread —
     *  deleteDocument is provider IPC. */
    private fun deleteCreatedDocument(uri: Uri) {
        val resolver = applicationContext.contentResolver
        ioExecutor.execute {
            try {
                DocumentsContract.deleteDocument(resolver, uri)
            } catch (_: Throwable) { }
        }
    }

    /** Complete every waiting audio-permission caller with the
     *  current grant state and run a deferred notification
     *  prompt. Used when the dialog result lands AND when the
     *  dialog could not be launched at all: without the drain,
     *  one failed launch poisoned permissionResults — later
     *  callers saw a non-empty list, never relaunched the
     *  dialog, and hung forever. */
    private fun drainPermissionResults() {
        val waiting = permissionResults.toList()
        permissionResults.clear()
        val granted = ContextCompat.checkSelfPermission(
            this, audioPermission()
        ) == PackageManager.PERMISSION_GRANTED
        for (result in waiting) reply(result, granted)
        // A notification prompt asked for while the audio
        // dialog was up would have cancelled it; run it now.
        if (notificationRequestDeferred) {
            notificationRequestDeferred = false
            requestNotificationPermissionNow()
        }
    }

    private fun launchAudioPermission() {
        if (!activityAlive()) {
            drainPermissionResults()
            return
        }
        try {
            ActivityCompat.requestPermissions(
                this, arrayOf(audioPermission()), 7101
            )
        } catch (_: Throwable) {
            drainPermissionResults()
        }
    }

    /** A playlist/backup/tagged-copy name comes from user text:
     *  strip any path separators or leading dots before it
     *  becomes the SAF document title. */
    private fun safeDocumentName(name: String?, fallback: String): String {
        val clean = (name ?: "")
            .substringAfterLast('/').substringAfterLast('\\')
            .filter { it.code >= 0x20 && it.code != 0x7F }
            .trim().trimStart('.').trim().trimEnd('.', ' ')
        if (clean.isBlank()) return fallback
        if (clean.length <= 180) return clean
        // Truncating blindly could cut the extension off a long
        // playlist name; the save MIME is chosen from the
        // extension, so losing it made providers append .txt.
        val dot = clean.lastIndexOf('.')
        val ext = if (dot > 0) clean.substring(dot) else ""
        return if (ext.length in 2..10) {
            clean.take(180 - ext.length).trimEnd('.', ' ') + ext
        } else clean.take(180)
    }

    private fun requestNotificationPermissionNow() {
        if (Build.VERSION.SDK_INT < 33 || notificationRequestPending) return
        if (ContextCompat.checkSelfPermission(
                this, Manifest.permission.POST_NOTIFICATIONS
            ) == PackageManager.PERMISSION_GRANTED
        ) return
        if (!activityAlive()) {
            // Do not mark pending for a dialog that will never
            // show: pending stuck true suppressed every later
            // ask for the life of the process. Defer to the
            // next live resume instead.
            notificationRequestDeferred = true
            return
        }
        notificationRequestPending = true
        try {
            ActivityCompat.requestPermissions(
                this, arrayOf(Manifest.permission.POST_NOTIFICATIONS), 7106
            )
        } catch (_: Throwable) {
            // Same stuck-pending trap as above: reset and defer
            // so onResume retries from a live activity.
            notificationRequestPending = false
            notificationRequestDeferred = true
        }
    }

    override fun onResume() {
        super.onResume()
        // A notification prompt deferred because the activity
        // was dead (or its launch threw) gets its retry here,
        // once a live activity exists again. Never while the
        // audio dialog is outstanding: a second
        // requestPermissions would cancel it, and the audio
        // result drain runs the deferred prompt itself.
        if (notificationRequestDeferred && permissionResults.isEmpty()) {
            notificationRequestDeferred = false
            requestNotificationPermissionNow()
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int, permissions: Array<out String>, grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 7106) {
            notificationRequestPending = false
        }
        if (requestCode == 7101) {
            // Rechecked grant state inside the drain also
            // covers an empty grantResults (dialog cancelled).
            drainPermissionResults()
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == 7104) {
            val result = saveTextResult; saveTextResult = null
            // Null content means the pending save was lost
            // (process death while the picker was open), not a
            // legitimately empty file: a real save always sets
            // a non-null string, even "".
            val content = pendingSaveContent; pendingSaveContent = null
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                // Some providers create the document before a
                // cancel lands; do not leave the empty file.
                if (uri != null) deleteCreatedDocument(uri)
                reply(result, false); return
            }
            if (result == null || content == null) {
                // SAF already created the empty document, but
                // there is nothing left to write into it.
                deleteCreatedDocument(uri)
                reply(result, false); return
            }
            val body = content
            ioExecutor.execute {
                val ok = try {
                    contentResolver.openOutputStream(uri, "wt")?.use {
                        it.write(body.toByteArray(Charsets.UTF_8))
                    } != null
                } catch (_: Throwable) { false }
                if (!ok) {
                    // Never leave a half-written backup/playlist
                    // behind looking like a good one.
                    try {
                        DocumentsContract.deleteDocument(contentResolver, uri)
                    } catch (_: Throwable) { }
                }
                reply(result, ok)
            }
        }
        if (requestCode == 7105) {
            // saveTaggedCopy: SAF created the destination; stream
            // new header + untouched audio payload. Original file
            // is only READ — it stays as the backup.
            val result = saveTaggedResult; saveTaggedResult = null
            val header = pendingTaggedHeader; pendingTaggedHeader = null
            val offset = pendingTaggedOffset; pendingTaggedOffset = 0
            val srcUri = pendingTaggedUri; pendingTaggedUri = ""
            val srcPath = pendingTaggedPath; pendingTaggedPath = ""
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                if (uri != null) deleteCreatedDocument(uri)
                reply(result, false); return
            }
            if (result == null || header == null) {
                // Pending state lost (process death in the
                // picker): SAF already created the empty
                // destination; delete it instead of leaving a
                // zero-byte "tagged copy" behind.
                deleteCreatedDocument(uri)
                reply(result, false); return
            }
            ioExecutor.execute {
                var written = 0L
                val ok = try {
                    val input = when {
                        srcUri.startsWith("content://") ->
                            contentResolver.openInputStream(Uri.parse(srcUri))
                        srcPath.isNotEmpty() -> File(srcPath).inputStream()
                        else -> null
                    }
                    if (input == null) false else input.use { ins ->
                        var skipped = 0L
                        while (skipped < offset) {
                            val n = ins.skip(offset - skipped)
                            if (n <= 0) {
                                if (ins.read() < 0) break
                                skipped++
                            } else skipped += n
                        }
                        if (skipped < offset) false else {
                            contentResolver.openOutputStream(uri, "wt")?.use { out ->
                                out.write(header); written += header.size
                                val buf = ByteArray(65536)
                                while (true) {
                                    val n = ins.read(buf)
                                    if (n < 0) break
                                    out.write(buf, 0, n); written += n
                                }
                                out.flush()
                            } != null && written > header.size
                        }
                    }
                } catch (_: Throwable) { false }
                if (!ok) {
                    // Never leave a half-written tagged copy behind.
                    try {
                        DocumentsContract.deleteDocument(contentResolver, uri)
                    } catch (_: Throwable) { }
                }
                reply(result, ok)
            }
        }
        if (requestCode == 7102 || requestCode == 7103) {
            // pickLrc / pickTextFile: read picked document as UTF-8
            val result = if (requestCode == 7102) pickLrcResult else pickTextResult
            if (requestCode == 7102) pickLrcResult = null else pickTextResult = null
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                // reply(), not result.success: the engine may
                // have detached while the picker was up, and a
                // direct success on a dead result throws here.
                reply(result, null)
                return
            }
            ioExecutor.execute {
                val text = try {
                    contentResolver.openInputStream(uri)?.use {
                        // 16MB cap; oversize rejects (null) rather
                        // than silently truncating a backup/playlist
                        // into a partial import.
                        val bytes = readUpTo(it, 16 * 1024 * 1024 + 1)
                        if (bytes.size > 16 * 1024 * 1024) null
                        else decodeText(bytes)
                    }
                } catch (_: Throwable) { null }
                reply(result, text)
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "echoglass/media")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "sdkInt" -> result.success(Build.VERSION.SDK_INT)
                    "hasPermission" -> result.success(
                        ContextCompat.checkSelfPermission(this, audioPermission()) ==
                            PackageManager.PERMISSION_GRANTED
                    )
                    "requestPermission" -> {
                        if (ContextCompat.checkSelfPermission(this, audioPermission()) ==
                            PackageManager.PERMISSION_GRANTED
                        ) result.success(true) else {
                            // This dialog cancels a notification
                            // prompt already on screen; re-ask for
                            // it once the audio result lands
                            // instead of losing it for the process.
                            if (notificationRequestPending) {
                                notificationRequestDeferred = true
                            }
                            val first = permissionResults.isEmpty()
                            permissionResults.add(result)
                            // Liveness + Throwable inside: a dead
                            // activity or a throwing launch drains
                            // every waiting caller instead of
                            // poisoning the list for later callers.
                            if (first) launchAudioPermission()
                        }
                    }
                    "requestNotificationPermission" -> {
                        // Android 13+: without this the playback
                        // notification never appears in the shade.
                        // Fire-and-forget; denial just keeps the
                        // media session controls in Quick Settings.
                        // Never stack it on the audio dialog: a
                        // second requestPermissions cancels the
                        // first. (7105 is saveTaggedCopy's activity
                        // result code; this uses its own, 7106.)
                        if (permissionResults.isNotEmpty()) {
                            notificationRequestDeferred = true
                        } else {
                            requestNotificationPermissionNow()
                        }
                        result.success(true)
                    }
                    "openUrl" -> {
                        // Web links only: an ACTION_VIEW on an
                        // arbitrary scheme (intent:, file:,
                        // content:) is not this channel's job.
                        val uri = Uri.parse(call.argument<String>("url") ?: "")
                        val ok = try {
                            if (uri.scheme == "https" || uri.scheme == "http") {
                                startActivity(Intent(Intent.ACTION_VIEW, uri))
                                true
                            } else false
                        } catch (_: Throwable) { false }
                        result.success(ok)
                    }
                    "openAppSettings" -> {
                        // Permanently-denied permission escape
                        // hatch: the system prompt will never
                        // show again, Settings is the only route.
                        val ok = try {
                            startActivity(
                                Intent(
                                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                    Uri.fromParts("package", packageName, null)
                                )
                            )
                            true
                        } catch (_: Throwable) { false }
                        result.success(ok)
                    }
                    "querySongs" -> ioExecutor.execute {
                        // Error, not null: Dart keeps the current
                        // library on a channel error, while an
                        // empty result would blank it.
                        try {
                            reply(result, querySongs())
                        } catch (e: Throwable) {
                            Handler(Looper.getMainLooper()).post {
                                try {
                                    result.error("query_failed", e.message, null)
                                } catch (_: Throwable) { }
                            }
                        }
                    }
                    "artwork" -> async(result) {
                        artwork(
                            call.argument<String>("id") ?: "",
                            call.argument<Number>("albumId")?.toLong() ?: 0L
                        )
                    }
                    "sidecarCues" -> async(result) {
                        @Suppress("UNCHECKED_CAST")
                        val paths = (call.argument<List<String>>("paths")
                            ?: emptyList())
                        sidecarCues(paths)
                    }
                    "sidecarLyrics" -> async(result) {
                        sidecarLyrics(
                            call.argument<String>("path") ?: "",
                            call.argument<String>("uri") ?: ""
                        )
                    }
                    "embeddedLyrics" -> async(result) {
                        embeddedLyrics(
                            call.argument<String>("path") ?: "",
                            call.argument<String>("uri") ?: ""
                        )
                    }
                    "pickLrc" -> {
                        if (pickLrcResult != null) {
                            result.success(null)
                        } else {
                        pickLrcResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                            putExtra(
                                Intent.EXTRA_MIME_TYPES,
                                arrayOf("text/*", "application/octet-stream")
                            )
                        }
                        if (!launchSaf(intent, 7102)) {
                            pickLrcResult = null
                            reply(result, null)
                        }
                        }
                    }
                    "pickTextFile" -> {
                        if (pickTextResult != null) {
                            result.success(null)
                        } else {
                        pickTextResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                            putExtra(
                                Intent.EXTRA_MIME_TYPES,
                                // application/json included: a
                                // backup .json is greyed out in
                                // the picker without it.
                                arrayOf("text/*", "application/octet-stream",
                                    "application/json",
                                    "audio/x-mpegurl", "audio/mpegurl",
                                    "application/x-mpegurl",
                                    "application/vnd.apple.mpegurl")
                            )
                        }
                        if (!launchSaf(intent, 7103)) {
                            pickTextResult = null
                            reply(result, null)
                        }
                        }
                    }
                    "saveTextFile" -> {
                        val name = safeDocumentName(
                            call.argument<String>("name"), "playlist.m3u"
                        )
                        if (saveTextResult != null) {
                            result.success(false)
                        } else {
                        saveTextResult = result
                        pendingSaveContent = call.argument<String>("content") ?: ""
                        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            // MIME must match the extension or
                            // providers append their own (.json
                            // saved as text/plain came back as
                            // orbital-backup.json.txt).
                            type = when {
                                name.endsWith(".json", true) ->
                                    "application/json"
                                name.endsWith(".m3u", true) ||
                                    name.endsWith(".m3u8", true) ->
                                    "audio/x-mpegurl"
                                else -> "text/plain"
                            }
                            putExtra(Intent.EXTRA_TITLE, name)
                        }
                        if (!launchSaf(intent, 7104)) {
                            saveTextResult = null
                            pendingSaveContent = null
                            reply(result, false)
                        }
                        }
                    }
                    "readFilePrefix" -> async(result) {
                        // Tag editing only needs the header, but
                        // this used to return up to 32 MB — for a
                        // small MP3 the whole song — copied through
                        // the channel into Dart on low-RAM phones.
                        // readHeaderPrefix stops at the end of the
                        // ID3 tag / FLAC metadata blocks.
                        val max = (call.argument<Number>("max")?.toInt()
                            ?: (32 * 1024 * 1024)).coerceIn(1024, 32 * 1024 * 1024)
                        val uri = call.argument<String>("uri") ?: ""
                        val path = call.argument<String>("path") ?: ""
                        try {
                            when {
                                uri.startsWith("content://") ->
                                    contentResolver.openInputStream(Uri.parse(uri))
                                        ?.use { readHeaderPrefix(it, max) }
                                path.isNotEmpty() ->
                                    File(path).inputStream()
                                        .use { readHeaderPrefix(it, max) }
                                else -> null
                            }
                        } catch (_: Exception) { null }
                    }
                    "saveTaggedCopy" -> {
                        // Validate before opening the picker: a
                        // missing header / bad offset used to send
                        // the user through SAF only to fail.
                        val header = call.argument<ByteArray>("header")
                        val offset =
                            call.argument<Number>("audioOffset")?.toLong() ?: 0L
                        if (header == null || header.isEmpty() || offset < 0) {
                            result.success(false)
                        } else {
                        if (saveTaggedResult != null) {
                            result.success(false)
                        } else {
                        saveTaggedResult = result
                        pendingTaggedHeader = header
                        pendingTaggedOffset = offset
                        pendingTaggedUri = call.argument<String>("uri") ?: ""
                        pendingTaggedPath = call.argument<String>("path") ?: ""
                        val name = safeDocumentName(
                            call.argument<String>("name"), "tagged.mp3"
                        )
                        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = if (name.endsWith(".flac", true))
                                "audio/flac" else "audio/mpeg"
                            putExtra(Intent.EXTRA_TITLE, name)
                        }
                        if (!launchSaf(intent, 7105)) {
                            // Clear every pending field, not just
                            // result/header: a stale offset/src
                            // must not pair with a later save.
                            saveTaggedResult = null
                            pendingTaggedHeader = null
                            pendingTaggedOffset = 0
                            pendingTaggedUri = ""
                            pendingTaggedPath = ""
                            reply(result, false)
                        }
                        }
                        }
                    }
                    "updateWidget" -> {
                        // commit(), not apply(): this state must
                        // survive the process being killed right
                        // after a pause/track change, and the
                        // provider's periodic stale check reads
                        // it from a fresh process. updatedAt is
                        // that stale check's freshness stamp
                        // (see OrbitalWidgetProvider).
                        val committed = try {
                            getSharedPreferences(
                                OrbitalWidgetProvider.PREFS, MODE_PRIVATE
                            ).edit()
                                // Cap tag text: RemoteViews parcels
                                // through Binder, and a spam-length
                                // title can fail the widget update.
                                .putString(
                                    "title",
                                    (call.argument<String>("title") ?: "Orbital")
                                        .take(200)
                                )
                                .putString(
                                    "artist",
                                    (call.argument<String>("artist") ?: "")
                                        .take(200)
                                )
                                .putBoolean(
                                    "playing",
                                    call.argument<Boolean>("playing") ?: false
                                )
                                .putLong(
                                    "updatedAt", System.currentTimeMillis()
                                )
                                .commit()
                        } catch (_: Throwable) {
                            false
                        }
                        try {
                            OrbitalWidgetProvider.refresh(this)
                        } catch (_: Throwable) { }
                        result.success(committed)
                    }
                    "audioInfo" -> async(result) {
                        audioInfo(
                            call.argument<String>("path") ?: "",
                            call.argument<String>("uri") ?: ""
                        )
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
            MediaStore.Audio.Media.YEAR, MediaStore.Audio.Media.TRACK,
            MediaStore.Audio.Media.COMPOSER, MediaStore.Audio.Media.SIZE,
            MediaStore.Audio.Media.MIME_TYPE
        )
        if (Build.VERSION.SDK_INT >= 30) {
            projection.add(MediaStore.Audio.Media.GENRE)
            projection.add(MediaStore.Audio.Media.ALBUM_ARTIST)
        }
        if (Build.VERSION.SDK_INT >= 29) {
            // Scoped storage can blank DATA; RELATIVE_PATH and
            // DISPLAY_NAME still identify folder and file.
            projection.add(MediaStore.Audio.Media.RELATIVE_PATH)
            projection.add(MediaStore.Audio.Media.DISPLAY_NAME)
        }
        // Trashed/pending rows are not playable library songs:
        // without this a deleted copy kept appearing (and
        // duplicating its replacement) for 30 days.
        val selection = StringBuilder("${MediaStore.Audio.Media.IS_MUSIC} != 0")
        if (Build.VERSION.SDK_INT >= 29) {
            selection.append(" AND ${MediaStore.MediaColumns.IS_PENDING} = 0")
        }
        if (Build.VERSION.SDK_INT >= 30) {
            selection.append(" AND ${MediaStore.MediaColumns.IS_TRASHED} = 0")
        }
        val songs = mutableListOf<Map<String, Any>>()
        // A null cursor is a provider failure, not an empty
        // library: throw so Dart keeps the current library
        // (an empty result would blank it).
        val cursor = contentResolver.query(
            collection, projection.toTypedArray(),
            selection.toString(), null,
            "${MediaStore.Audio.Media.TITLE} COLLATE NOCASE ASC"
        ) ?: throw IllegalStateException("MediaStore query returned no cursor")
        cursor.use { c ->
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
            val trackC = col(MediaStore.Audio.Media.TRACK)
            val composerC = col(MediaStore.Audio.Media.COMPOSER)
            val sizeC = col(MediaStore.Audio.Media.SIZE)
            val mimeC = col(MediaStore.Audio.Media.MIME_TYPE)
            val albumArtistC = if (Build.VERSION.SDK_INT >= 30)
                col(MediaStore.Audio.Media.ALBUM_ARTIST) else -1
            val relativePathC = if (Build.VERSION.SDK_INT >= 29)
                col(MediaStore.Audio.Media.RELATIVE_PATH) else -1
            val displayNameC = if (Build.VERSION.SDK_INT >= 29)
                col(MediaStore.Audio.Media.DISPLAY_NAME) else -1
            // OEM MediaStore providers can drop/rename columns;
            // a -1 index must skip the field, not kill the scan.
            fun strAt(i: Int, fallback: String) =
                if (i >= 0) c.getString(i) ?: fallback else fallback
            fun longAt(i: Int) = if (i >= 0 && !c.isNull(i)) c.getLong(i) else 0L
            while (c.moveToNext()) {
                val id = longAt(idC)
                val path = strAt(dataC, "")
                songs.add(mapOf(
                    "id" to id.toString(),
                    "uri" to ContentUris.withAppendedId(collection, id).toString(),
                    "path" to path,
                    "title" to strAt(titleC, "Unknown title"),
                    "artist" to strAt(artistC, "Unknown artist"),
                    "album" to strAt(albumC, "Unknown album"),
                    "albumId" to longAt(albumIdC),
                    "durationMs" to longAt(durC),
                    "folder" to path.substringBeforeLast('/', ""),
                    "relativePath" to strAt(relativePathC, "").trim('/'),
                    "displayName" to strAt(displayNameC, ""),
                    "dateAdded" to longAt(dateC),
                    "genre" to strAt(genreC, ""),
                    "year" to if (yearC >= 0 && !c.isNull(yearC)) c.getInt(yearC) else 0,
                    "track" to longAt(trackC),
                    "composer" to strAt(composerC, ""),
                    "sizeBytes" to longAt(sizeC),
                    "mimeType" to strAt(mimeC, ""),
                    "albumArtist" to strAt(albumArtistC, "")
                ))
            }
        }
        return songs
    }

    private fun artwork(id: String, albumId: Long): ByteArray? {
        val songId = id.toLongOrNull()
        if (songId != null && songId > 0 && Build.VERSION.SDK_INT >= 29) {
            try {
                val uri = ContentUris.withAppendedId(
                    MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL), songId
                )
                val bmp = contentResolver.loadThumbnail(uri, Size(512, 512), null)
                val out = ByteArrayOutputStream()
                if (bmp.compress(Bitmap.CompressFormat.JPEG, 88, out)) {
                    return out.toByteArray()
                }
            } catch (_: Exception) { }
        }
        if (albumId > 0) {
            try {
                val uri = ContentUris.withAppendedId(
                    Uri.parse("content://media/external/audio/albumart"), albumId
                )
                // Decode sampled to ~512px and re-encode, like
                // the loadThumbnail path. Returning raw bytes
                // capped at 4 MB handed Dart a truncated,
                // undecodable image for big embedded covers —
                // and a full-size decode for the rest.
                val bounds = BitmapFactory.Options()
                    .apply { inJustDecodeBounds = true }
                contentResolver.openInputStream(uri)?.use {
                    BitmapFactory.decodeStream(it, null, bounds)
                }
                if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
                // Sample by the longest side: requiring both
                // sides >= 512 left a panoramic cover decoded
                // at full width.
                var sample = 1
                while (maxOf(bounds.outWidth, bounds.outHeight) /
                    (sample * 2) >= 512
                ) sample *= 2
                val options = BitmapFactory.Options()
                    .apply { inSampleSize = sample }
                val bmp = contentResolver.openInputStream(uri)?.use {
                    BitmapFactory.decodeStream(it, null, options)
                } ?: return null
                val out = ByteArrayOutputStream()
                return if (bmp.compress(Bitmap.CompressFormat.JPEG, 88, out)) {
                    out.toByteArray()
                } else null
            } catch (_: Exception) { }
        }
        return null
    }

    /** Batched sibling .cue lookup for CUE virtual tracks:
     *  direct file first, then one MediaStore.Files scan for
     *  scoped storage. Returns song path -> cue text. */

    /** Bounded read (InputStream.readNBytes needs API 33;
     *  minSdk is lower, so it would crash older phones). */
    /** Decode an imported text file (.m3u/.lrc/.cue/backup).
     *  Windows tools emit UTF-16 or ANSI (windows-1252) as often
     *  as UTF-8; decoding those as UTF-8 mangles every non-ASCII
     *  filename/lyric into replacement chars that never match.
     *  BOM sniffing first, strict UTF-8 next, ANSI fallback. */
    private fun decodeText(bytes: ByteArray): String {
        if (bytes.size >= 2 &&
            bytes[0] == 0xFF.toByte() && bytes[1] == 0xFE.toByte()
        ) return String(bytes, Charsets.UTF_16LE).trimStart('\uFEFF')
        if (bytes.size >= 2 &&
            bytes[0] == 0xFE.toByte() && bytes[1] == 0xFF.toByte()
        ) return String(bytes, Charsets.UTF_16BE).trimStart('\uFEFF')
        if (bytes.size >= 3 &&
            bytes[0] == 0xEF.toByte() && bytes[1] == 0xBB.toByte() &&
            bytes[2] == 0xBF.toByte()
        ) return String(bytes, 3, bytes.size - 3, Charsets.UTF_8)
        // BOM-less UTF-16 (some Windows tools): NUL is valid
        // UTF-8, so strict decoding "succeeds" into text full
        // of NULs that never parses or matches a filename.
        // ASCII-heavy UTF-16 has NULs on one parity only.
        if (bytes.size >= 4) {
            var evenNul = 0
            var oddNul = 0
            val pairs = minOf(bytes.size / 2, 512)
            for (i in 0 until pairs) {
                if (bytes[i * 2] == 0.toByte()) evenNul++
                if (bytes[i * 2 + 1] == 0.toByte()) oddNul++
            }
            if (oddNul > pairs / 4 && evenNul == 0) {
                return String(bytes, Charsets.UTF_16LE)
            }
            if (evenNul > pairs / 4 && oddNul == 0) {
                return String(bytes, Charsets.UTF_16BE)
            }
        }
        return try {
            Charsets.UTF_8.newDecoder()
                .onMalformedInput(CodingErrorAction.REPORT)
                .onUnmappableCharacter(CodingErrorAction.REPORT)
                .decode(ByteBuffer.wrap(bytes)).toString()
        } catch (_: Exception) {
            try {
                String(bytes, charset("windows-1252"))
            } catch (_: Exception) {
                String(bytes, Charsets.ISO_8859_1)
            }
        }
    }

    private fun readUpTo(input: java.io.InputStream, max: Int): ByteArray {
        val out = ByteArrayOutputStream()
        val buf = ByteArray(8192)
        var remaining = max
        while (remaining > 0) {
            val n = input.read(buf, 0, minOf(buf.size, remaining))
            if (n < 0) break
            out.write(buf, 0, n)
            remaining -= n
        }
        return out.toByteArray()
    }

    /** Header-only prefix for tag editing: stop at the end of
     *  the ID3 tag or the FLAC metadata blocks instead of
     *  returning up to [max] bytes of audio Dart never looks at.
     *  Anything else (untagged MP3, unsupported container) is
     *  decided from the first bytes, so 64 KB is plenty. A header
     *  larger than [max] still returns [max] bytes and Dart
     *  rejects it as truncated, exactly as before. */
    private fun readHeaderPrefix(input: java.io.InputStream, max: Int): ByteArray {
        var buf = ByteArray(minOf(max, 65536))
        var size = 0
        fun headerEnd(): Int {
            if (size < 4) return -1
            if (buf[0] == 'I'.code.toByte() && buf[1] == 'D'.code.toByte() &&
                buf[2] == '3'.code.toByte()
            ) {
                if (size < 10) return -1
                val tagSize = ((buf[6].toInt() and 0x7F) shl 21) or
                    ((buf[7].toInt() and 0x7F) shl 14) or
                    ((buf[8].toInt() and 0x7F) shl 7) or
                    (buf[9].toInt() and 0x7F)
                val footer = if (buf[5].toInt() and 0x10 != 0) 10 else 0
                return 10 + tagSize + footer
            }
            if (buf[0] == 'f'.code.toByte() && buf[1] == 'L'.code.toByte() &&
                buf[2] == 'a'.code.toByte() && buf[3] == 'C'.code.toByte()
            ) {
                var pos = 4
                while (true) {
                    if (pos + 4 > size) return -1
                    val last = buf[pos].toInt() and 0x80 != 0
                    val len = ((buf[pos + 1].toInt() and 0xFF) shl 16) or
                        ((buf[pos + 2].toInt() and 0xFF) shl 8) or
                        (buf[pos + 3].toInt() and 0xFF)
                    pos += 4 + len
                    if (last) return pos
                    if (pos > max) return pos
                }
            }
            return 65536
        }
        while (size < max) {
            if (size == buf.size) {
                buf = buf.copyOf(minOf(max, buf.size * 2))
            }
            val n = input.read(buf, size, minOf(65536, buf.size - size))
            if (n < 0) break
            size += n
            val end = headerEnd()
            if (end in 1..size) return buf.copyOf(end)
        }
        return buf.copyOf(size)
    }

    private fun sidecarCues(paths: List<String>): Map<String, String> {
        val out = mutableMapOf<String, String>()
        val missing = mutableListOf<String>()
        for (path in paths.distinct()) {
            if (path.isEmpty()) continue
            val base = if ('.' in path.substringAfterLast('/'))
                path.substringBeforeLast('.') else path
            var found: String? = null
            for (ext in listOf(".cue", ".CUE")) {
                try {
                    val f = File(base + ext)
                    if (f.exists() && f.canRead() && f.length() < 1024 * 1024) {
                        val text = f.inputStream().use {
                            decodeText(readUpTo(it, 1024 * 1024))
                        }
                        // An empty .cue must not shadow a real
                        // one in the MediaStore fallback below.
                        if (text.isNotBlank()) {
                            found = text
                            break
                        }
                    }
                } catch (_: Exception) { }
            }
            if (found != null) out[path] = found else missing.add(path)
        }
        if (missing.isEmpty()) return out
        try {
            // Both extensions: the MediaStore scan matches .CUE
            // too (LIKE is ASCII case-insensitive), and a sheet
            // named ALBUM.CUE must still map back to its song.
            // List-valued: song.mp3 + song.flac share a stem and
            // both must receive the fallback cue.
            val wanted = mutableMapOf<String, MutableList<String>>()
            for (path in missing) {
                val base = if ('.' in path.substringAfterLast('/'))
                    path.substringBeforeLast('.') else path
                wanted.getOrPut(base + ".cue") { mutableListOf() }.add(path)
                wanted.getOrPut(base + ".CUE") { mutableListOf() }.add(path)
            }
            val filesUri = MediaStore.Files.getContentUri("external")
            contentResolver.query(
                filesUri,
                arrayOf(
                    MediaStore.Files.FileColumns._ID,
                    MediaStore.Files.FileColumns.DATA
                ),
                "${MediaStore.Files.FileColumns.DISPLAY_NAME} LIKE ?",
                arrayOf("%.cue"), null
            )?.use { cursor ->
                val idC = cursor.getColumnIndexOrThrow(
                    MediaStore.Files.FileColumns._ID)
                // OEM providers can drop DATA; without it rows
                // cannot be matched to songs, but direct hits
                // already found must still be returned.
                val dataC = cursor.getColumnIndex(
                    MediaStore.Files.FileColumns.DATA)
                if (dataC < 0) return out
                while (cursor.moveToNext()) {
                    val data = cursor.getString(dataC) ?: continue
                    val songPaths = wanted[data] ?: continue
                    val uri = ContentUris.withAppendedId(
                        filesUri, cursor.getLong(idC))
                    try {
                        contentResolver.openInputStream(uri)?.use {
                            val bytes = readUpTo(it, 1024 * 1024)
                            val text = decodeText(bytes)
                            if (text.isNotBlank()) {
                                for (p in songPaths) out[p] = text
                            }
                        }
                    } catch (_: Exception) { }
                }
            }
        } catch (_: Exception) { }
        return out
    }

    private fun sidecarLyrics(path: String, uri: String): String? {
        // DATA can be blank under scoped storage while the song
        // URI still resolves: recover folder + file name from
        // MediaStore instead of giving up (Dart always sent the
        // URI; the native side used to ignore it).
        var effectivePath = path
        var relativeFolder = ""
        if (uri.startsWith("content://")) {
            try {
                val projection = mutableListOf(
                    MediaStore.Audio.Media.DATA,
                    MediaStore.Audio.Media.DISPLAY_NAME
                )
                if (Build.VERSION.SDK_INT >= 29) {
                    projection.add(MediaStore.Audio.Media.RELATIVE_PATH)
                }
                contentResolver.query(
                    Uri.parse(uri), projection.toTypedArray(), null, null, null
                )?.use { c ->
                    if (c.moveToFirst()) {
                        fun str(name: String): String {
                            val i = c.getColumnIndex(name)
                            return if (i >= 0) c.getString(i) ?: "" else ""
                        }
                        if (effectivePath.isEmpty()) {
                            effectivePath = str(MediaStore.Audio.Media.DATA)
                        }
                        if (effectivePath.isEmpty()) {
                            val display =
                                str(MediaStore.Audio.Media.DISPLAY_NAME)
                            if (display.isNotEmpty()) effectivePath = display
                        }
                        relativeFolder =
                            str(MediaStore.Audio.Media.RELATIVE_PATH).trim('/')
                    }
                }
            } catch (_: Exception) { }
        }
        if (effectivePath.isEmpty()) return null
        val filePart = effectivePath.substringAfterLast('/')
        val base = if ('.' in filePart) {
            effectivePath.substringBeforeLast('.')
        } else effectivePath
        if (effectivePath.contains('/')) {
            for (ext in listOf(".lrc", ".LRC", ".txt", ".TXT")) {
                try {
                    val f = File(base + ext)
                    if (f.exists() && f.canRead()) {
                        val text = f.inputStream().use {
                            decodeText(readUpTo(it, 1024 * 1024))
                        }
                        // An empty .lrc must not shadow a real
                        // .txt (or the MediaStore fallback).
                        if (text.isNotBlank()) return text
                    }
                } catch (_: Exception) { }
            }
        }
        // Scoped-storage fallback: look the sibling file up in
        // MediaStore.Files, matching any case/extension variant
        // and the same folder (absolute or relative path).
        // Note: READ_MEDIA_AUDIO does not expose other apps'
        // document files here, so this finds Orbital's own and
        // legacy-visible sidecars; a folder grant would be the
        // full fix and is a user-facing feature, not a patch.
        try {
            val folder = effectivePath.substringBeforeLast('/', "")
            val stem = base.substringAfterLast('/')
            val names = listOf("$stem.lrc", "$stem.LRC", "$stem.txt", "$stem.TXT")
            val filesUri = MediaStore.Files.getContentUri("external")
            val projection = mutableListOf(
                MediaStore.Files.FileColumns._ID,
                MediaStore.Files.FileColumns.DATA
            )
            if (Build.VERSION.SDK_INT >= 29) {
                projection.add(MediaStore.Files.FileColumns.RELATIVE_PATH)
            }
            val placeholders = names.joinToString(",") { "?" }
            contentResolver.query(
                filesUri, projection.toTypedArray(),
                "${MediaStore.Files.FileColumns.DISPLAY_NAME} IN ($placeholders)",
                names.toTypedArray(), null
            )?.use { cursor ->
                val idC = cursor.getColumnIndexOrThrow(
                    MediaStore.Files.FileColumns._ID)
                val dataC = cursor.getColumnIndex(
                    MediaStore.Files.FileColumns.DATA)
                val relC = if (Build.VERSION.SDK_INT >= 29) {
                    cursor.getColumnIndex(
                        MediaStore.Files.FileColumns.RELATIVE_PATH)
                } else -1
                while (cursor.moveToNext()) {
                    val data = if (dataC >= 0) cursor.getString(dataC) ?: "" else ""
                    val rel = if (relC >= 0) {
                        (cursor.getString(relC) ?: "").trim('/')
                    } else ""
                    val sameFolder =
                        (folder.isNotEmpty() &&
                            data.substringBeforeLast('/', "") == folder) ||
                            (relativeFolder.isNotEmpty() && rel == relativeFolder)
                    if (sameFolder) {
                        val fileUri = ContentUris.withAppendedId(
                            filesUri, cursor.getLong(idC))
                        val text = contentResolver.openInputStream(fileUri)
                            ?.use { decodeText(readUpTo(it, 1024 * 1024)) }
                        if (!text.isNullOrBlank()) return text
                    }
                }
            }
        } catch (_: Exception) { }
        return null
    }

    /** Real file quality (Qobuz-style labelling): bitrate,
     *  sample rate, bits per sample, mime, size — read from the
     *  file itself, never guessed. */
    private fun audioInfo(path: String, uri: String): Map<String, Any> {
        val out = mutableMapOf<String, Any>()
        // Size first, independently of the retriever: a file the
        // retriever cannot parse still has a size, and the old
        // order lost the size label whenever setDataSource threw.
        // Via the content URI first: the raw path is not readable
        // for every file under scoped storage.
        var size = -1L
        if (uri.startsWith("content://")) {
            try {
                contentResolver.query(
                    Uri.parse(uri),
                    arrayOf(OpenableColumns.SIZE), null, null, null
                )?.use { c ->
                    if (c.moveToFirst() && !c.isNull(0)) size = c.getLong(0)
                }
            } catch (_: Exception) { }
            if (size < 0) {
                try {
                    contentResolver.openFileDescriptor(
                        Uri.parse(uri), "r"
                    )?.use { size = it.statSize }
                } catch (_: Exception) { }
            }
        }
        if (size < 0 && path.isNotEmpty()) {
            val f = File(path)
            if (f.exists()) size = f.length()
        }
        if (size >= 0) out["sizeBytes"] = size
        if (!uri.startsWith("content://") && path.isEmpty()) return out
        val retriever = MediaMetadataRetriever()
        try {
            if (uri.startsWith("content://")) {
                retriever.setDataSource(this, Uri.parse(uri))
            } else {
                retriever.setDataSource(path)
            }
            fun meta(key: Int): String? = retriever.extractMetadata(key)
            meta(MediaMetadataRetriever.METADATA_KEY_BITRATE)
                ?.toIntOrNull()?.let { out["bitrateKbps"] = it / 1000 }
            if (Build.VERSION.SDK_INT >= 31) {
                meta(MediaMetadataRetriever.METADATA_KEY_SAMPLERATE)
                    ?.toIntOrNull()?.let { out["sampleRateHz"] = it }
                meta(MediaMetadataRetriever.METADATA_KEY_BITS_PER_SAMPLE)
                    ?.toIntOrNull()?.let { out["bitsPerSample"] = it }
            }
            meta(MediaMetadataRetriever.METADATA_KEY_MIMETYPE)
                ?.let { out["mime"] = it }
        } catch (_: Exception) {
        } finally {
            try { retriever.release() } catch (_: Exception) { }
        }
        return out
    }

    /** Minimal ID3v2 USLT (unsynced lyrics) reader for MP3
     *  files, ported from EchoGlass. Reads the whole tag (the
     *  header says how big it is, capped at 32 MB like the tag
     *  editor): the old fixed 2 MB prefix missed USLT sitting
     *  behind a large APIC cover, and read 2 MB of every FLAC
     *  before discovering there was no ID3 header at all. */
    private fun embeddedLyrics(path: String, uri: String): String? {
        val input = try {
            when {
                uri.startsWith("content://") ->
                    contentResolver.openInputStream(Uri.parse(uri))
                path.isNotEmpty() -> File(path).inputStream()
                else -> null
            }
        } catch (_: Exception) { null } ?: return null
        val bytes: ByteArray = try {
            input.use { stream ->
                val header = readUpTo(stream, 10)
                if (header.size < 10 ||
                    header[0] != 'I'.code.toByte() ||
                    header[1] != 'D'.code.toByte() ||
                    header[2] != '3'.code.toByte()
                ) return null
                val tagSize = ((header[6].toInt() and 0x7F) shl 21) or
                    ((header[7].toInt() and 0x7F) shl 14) or
                    ((header[8].toInt() and 0x7F) shl 7) or
                    (header[9].toInt() and 0x7F)
                val body = readUpTo(
                    stream, minOf(tagSize, 32 * 1024 * 1024 - 10)
                )
                header + body
            }
        } catch (_: Exception) {
            return null
        }
        val major = bytes[3].toInt() and 0xFF
        val flags = bytes[5].toInt() and 0xFF
        val tagSize = ((bytes[6].toInt() and 0x7F) shl 21) or
            ((bytes[7].toInt() and 0x7F) shl 14) or
            ((bytes[8].toInt() and 0x7F) shl 7) or
            (bytes[9].toInt() and 0x7F)
        val end = minOf(bytes.size, 10 + tagSize)
        var pos = 10
        // Extended header (flag 0x40): v2.3 stores its size as a
        // plain 32-bit count of the bytes after the size field;
        // v2.4 as syncsafe including the size field itself.
        // Skipping it wrong made every frame after it garbage.
        if (flags and 0x40 != 0 && major >= 3 && pos + 4 <= end) {
            val extSize = if (major >= 4) {
                ((bytes[pos].toInt() and 0x7F) shl 21) or
                    ((bytes[pos + 1].toInt() and 0x7F) shl 14) or
                    ((bytes[pos + 2].toInt() and 0x7F) shl 7) or
                    (bytes[pos + 3].toInt() and 0x7F)
            } else {
                4 + (((bytes[pos].toInt() and 0xFF) shl 24) or
                    ((bytes[pos + 1].toInt() and 0xFF) shl 16) or
                    ((bytes[pos + 2].toInt() and 0xFF) shl 8) or
                    (bytes[pos + 3].toInt() and 0xFF))
            }
            if (extSize <= 0 || pos + extSize > end) return null
            pos += extSize
        }
        // ID3v2.2 frames: 3-char id (ULT = USLT), 3-byte size.
        val headerSize = if (major == 2) 6 else 10
        while (pos + headerSize <= end) {
            val frameId: String
            val frameSize: Int
            if (major == 2) {
                frameId = String(bytes, pos, 3, Charsets.ISO_8859_1)
                frameSize = ((bytes[pos + 3].toInt() and 0xFF) shl 16) or
                    ((bytes[pos + 4].toInt() and 0xFF) shl 8) or
                    (bytes[pos + 5].toInt() and 0xFF)
            } else {
                frameId = String(bytes, pos, 4, Charsets.ISO_8859_1)
                frameSize = if (major >= 4) {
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
            }
            if (frameId.trim('\u0000').isEmpty()) break
            if (frameSize <= 0 || frameSize > end - pos - headerSize) break
            if (frameId == "USLT" || frameId == "ULT") {
                // A tag can carry several USLT frames (one per
                // language); an empty or malformed first frame
                // must not hide a real one behind it, so only a
                // non-empty decode returns — otherwise scanning
                // continues with the next frame.
                val frame = bytes.copyOfRange(
                    pos + headerSize, pos + headerSize + frameSize
                )
                if (frame.size >= 5) {
                    val encoding = frame[0].toInt() and 0xFF
                    // skip encoding(1) + language(3) +
                    // descriptor (null-terminated)
                    var start = 4
                    if (encoding == 1 || encoding == 2) {
                        while (start + 1 < frame.size &&
                            !(frame[start] == 0.toByte() &&
                                frame[start + 1] == 0.toByte())
                        ) start += 2
                        start += 2
                    } else {
                        while (start < frame.size &&
                            frame[start] != 0.toByte()
                        ) start++
                        start += 1
                    }
                    if (start < frame.size) {
                        val textBytes = frame.copyOfRange(start, frame.size)
                        val charset = when (encoding) {
                            1 -> Charsets.UTF_16
                            2 -> Charsets.UTF_16BE
                            3 -> Charsets.UTF_8
                            else -> Charsets.ISO_8859_1
                        }
                        val text = String(textBytes, charset)
                            .trim('\u0000', ' ', '\n', '\r')
                        if (text.isNotEmpty()) return text
                    }
                }
            }
            pos += headerSize + frameSize
        }
        return null
    }
}
