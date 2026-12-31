package com.shawon.echoglass

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.view.KeyEvent
import android.widget.RemoteViews

/** Home-screen widget: current track + prev/play/next.
 *  State is written by MainActivity ("updateWidget" channel call)
 *  into SharedPreferences; buttons dispatch media-button events
 *  to audio_service's receiver, so they control the live media
 *  session without opening the app. Tapping the body opens it. */
class OrbitalWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        // Exported receiver: any app can broadcast bogus IDs;
        // updating unowned IDs can throw and skip real widgets.
        val owned = appWidgetManager.getAppWidgetIds(
            ComponentName(context, OrbitalWidgetProvider::class.java)
        ).toSet()
        for (id in appWidgetIds) {
            if (id !in owned) continue
            try {
                appWidgetManager.updateAppWidget(id, buildViews(context))
            } catch (_: Exception) {
                // One bad widget must not block the rest.
            }
        }
    }

    companion object {
        const val PREFS = "orbital_widget"

        // A "playing" state older than this is a dead process,
        // not live playback: while playing, Dart re-pushes the
        // state every 10 minutes (heartbeat in app.dart) and
        // every track/transport change pushes immediately, so
        // a fresh updatedAt is guaranteed unless the process
        // was killed mid-playback. The periodic onUpdate
        // (updatePeriodMillis 1800000, the Android minimum)
        // then flips the pause icon back to play instead of
        // leaving it claiming playback forever. Title/artist
        // stay for display; after process death the buttons
        // need a live session (app opened/played once).
        private const val STALE_PLAYING_MS = 25L * 60L * 1000L

        fun refresh(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(
                ComponentName(context, OrbitalWidgetProvider::class.java)
            )
            for (id in ids) {
                try {
                    manager.updateAppWidget(id, buildViews(context))
                } catch (_: Exception) {
                    // One bad widget must not block the rest
                    // (same guard as onUpdate).
                }
            }
        }

        private fun mediaButtonIntent(
            context: Context,
            keyCode: Int,
            requestCode: Int
        ): PendingIntent {
            val intent = Intent(Intent.ACTION_MEDIA_BUTTON).apply {
                setClassName(
                    context.packageName,
                    "com.ryanheise.audioservice.MediaButtonReceiver"
                )
                putExtra(
                    Intent.EXTRA_KEY_EVENT,
                    KeyEvent(KeyEvent.ACTION_DOWN, keyCode)
                )
            }
            return PendingIntent.getBroadcast(
                context,
                requestCode,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        }

        private fun buildViews(context: Context): RemoteViews {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val title = prefs.getString("title", "Orbital") ?: "Orbital"
            val artist = prefs.getString("artist", "Tap to open") ?: "Tap to open"
            val playing = prefs.getBoolean("playing", false)
            val updatedAt = prefs.getLong("updatedAt", 0L)
            // Missing updatedAt (state written by an older
            // build) counts as stale: that process is gone.
            // A future updatedAt (clock moved back) does not.
            val stalePlaying = playing && (updatedAt <= 0L ||
                System.currentTimeMillis() - updatedAt > STALE_PLAYING_MS)

            val views = RemoteViews(context.packageName, R.layout.orbital_widget)
            views.setTextViewText(R.id.widget_title, title)
            views.setTextViewText(R.id.widget_artist, artist)
            views.setImageViewResource(
                R.id.widget_play,
                if (playing && !stalePlaying)
                    android.R.drawable.ic_media_pause
                else android.R.drawable.ic_media_play
            )

            val openIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            views.setOnClickPendingIntent(
                R.id.widget_root,
                PendingIntent.getActivity(
                    context,
                    7101,
                    openIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or
                        PendingIntent.FLAG_IMMUTABLE
                )
            )
            views.setOnClickPendingIntent(
                R.id.widget_prev,
                mediaButtonIntent(
                    context,
                    KeyEvent.KEYCODE_MEDIA_PREVIOUS,
                    7102
                )
            )
            views.setOnClickPendingIntent(
                R.id.widget_play,
                mediaButtonIntent(
                    context,
                    KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
                    7103
                )
            )
            views.setOnClickPendingIntent(
                R.id.widget_next,
                mediaButtonIntent(context, KeyEvent.KEYCODE_MEDIA_NEXT, 7104)
            )
            return views
        }
    }
}
