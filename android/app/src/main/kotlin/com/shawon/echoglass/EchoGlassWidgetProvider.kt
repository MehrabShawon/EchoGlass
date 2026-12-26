package com.shawon.echoglass

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.AudioManager
import android.view.KeyEvent
import android.widget.RemoteViews
import java.io.File

/**
 * Home-screen "now playing" widget.
 *
 * Display data comes from the [PREFS_NAME] SharedPreferences, written by the
 * Flutter side through MainActivity's `updateWidget` method-channel call
 * (title / artist / playing, plus an optional artwork file path). Artwork is
 * not transferred as a bitmap: unless Flutter sends `artworkPath` pointing at
 * an image file on disk, the widget shows a gradient music-note placeholder.
 *
 * Transport buttons dispatch media key events through [AudioManager], which
 * routes them to the active media session (audio_service's). This needs no
 * special permission and works even when the Flutter UI is not running, as
 * long as the playback service/session is alive. (MediaSessionManager
 * .getActiveSessions would require an enabled notification-listener
 * component, so it is deliberately not used.)
 */
class EchoGlassWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (id in appWidgetIds) {
            appWidgetManager.updateAppWidget(id, buildViews(context))
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        when (intent.action) {
            ACTION_PLAY_PAUSE -> {
                dispatchMediaKey(context, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE)
                // Optimistically flip the stored state so the icon reacts
                // immediately; Flutter's next updateWidget call (driven by
                // the real playback state) corrects it if the key event did
                // not actually toggle playback.
                val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                prefs.edit()
                    .putBoolean(KEY_PLAYING, !prefs.getBoolean(KEY_PLAYING, false))
                    .apply()
                refreshAll(context)
            }
            ACTION_NEXT -> dispatchMediaKey(context, KeyEvent.KEYCODE_MEDIA_NEXT)
            ACTION_PREVIOUS -> dispatchMediaKey(context, KeyEvent.KEYCODE_MEDIA_PREVIOUS)
        }
    }

    private fun refreshAll(context: Context) {
        val manager = AppWidgetManager.getInstance(context)
        val ids = manager.getAppWidgetIds(
            ComponentName(context, EchoGlassWidgetProvider::class.java)
        )
        for (id in ids) {
            manager.updateAppWidget(id, buildViews(context))
        }
    }

    private fun dispatchMediaKey(context: Context, keyCode: Int) {
        val audioManager =
            context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        audioManager.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, keyCode))
        audioManager.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_UP, keyCode))
    }

    private fun buildViews(context: Context): RemoteViews {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val title = prefs.getString(KEY_TITLE, null)?.takeIf { it.isNotBlank() }
        val artist = prefs.getString(KEY_ARTIST, null)?.takeIf { it.isNotBlank() }
        val playing = prefs.getBoolean(KEY_PLAYING, false)
        val artworkPath = prefs.getString(KEY_ARTWORK_PATH, null)

        val views = RemoteViews(context.packageName, R.layout.widget_echoglass)
        views.setTextViewText(R.id.widget_title, title ?: "EchoGlass")
        views.setTextViewText(
            R.id.widget_artist,
            artist ?: if (title == null) "Nothing playing" else "Unknown artist"
        )
        views.setImageViewResource(
            R.id.widget_play_pause,
            if (playing) R.drawable.ic_widget_pause else R.drawable.ic_widget_play
        )

        val artwork = artworkPath?.let { decodeArtwork(it) }
        if (artwork != null) {
            views.setImageViewBitmap(R.id.widget_artwork, artwork)
        } else {
            views.setImageViewResource(
                R.id.widget_artwork, R.drawable.widget_artwork_placeholder
            )
        }

        val pendingFlags =
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE

        // Tapping anywhere except the transport buttons opens the app.
        val openApp = Intent(context, MainActivity::class.java).apply {
            this.flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        views.setOnClickPendingIntent(
            R.id.widget_root,
            PendingIntent.getActivity(context, 7201, openApp, pendingFlags)
        )
        views.setOnClickPendingIntent(
            R.id.widget_previous,
            PendingIntent.getBroadcast(
                context, 7202,
                Intent(context, EchoGlassWidgetProvider::class.java)
                    .setAction(ACTION_PREVIOUS),
                pendingFlags
            )
        )
        views.setOnClickPendingIntent(
            R.id.widget_play_pause,
            PendingIntent.getBroadcast(
                context, 7203,
                Intent(context, EchoGlassWidgetProvider::class.java)
                    .setAction(ACTION_PLAY_PAUSE),
                pendingFlags
            )
        )
        views.setOnClickPendingIntent(
            R.id.widget_next,
            PendingIntent.getBroadcast(
                context, 7204,
                Intent(context, EchoGlassWidgetProvider::class.java)
                    .setAction(ACTION_NEXT),
                pendingFlags
            )
        )
        return views
    }

    /**
     * Decodes [path] downsampled to roughly 256px so the bitmap stays well
     * under the RemoteViews binder transaction limit. Returns null (and the
     * placeholder is shown) if the file is missing or not a decodable image.
     */
    private fun decodeArtwork(path: String): Bitmap? {
        return try {
            if (!File(path).isFile) return null
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(path, bounds)
            if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
            var sample = 1
            while (bounds.outWidth / (sample * 2) >= 256 &&
                bounds.outHeight / (sample * 2) >= 256
            ) {
                sample *= 2
            }
            BitmapFactory.decodeFile(
                path, BitmapFactory.Options().apply { inSampleSize = sample }
            )
        } catch (_: Exception) {
            null
        }
    }

    companion object {
        const val PREFS_NAME = "echoglass_widget"
        const val KEY_TITLE = "title"
        const val KEY_ARTIST = "artist"
        const val KEY_PLAYING = "playing"
        const val KEY_ARTWORK_PATH = "artworkPath"

        const val ACTION_PLAY_PAUSE = "com.shawon.echoglass.widget.PLAY_PAUSE"
        const val ACTION_NEXT = "com.shawon.echoglass.widget.NEXT"
        const val ACTION_PREVIOUS = "com.shawon.echoglass.widget.PREVIOUS"
    }
}
