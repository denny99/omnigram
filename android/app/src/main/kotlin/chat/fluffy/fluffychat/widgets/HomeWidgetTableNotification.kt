package chat.fluffy.fluffychat.widgets

import android.annotation.SuppressLint
import android.app.Notification
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.res.Configuration
import android.graphics.Typeface
import android.os.Build
import android.text.SpannableStringBuilder
import android.text.style.ForegroundColorSpan
import android.text.style.StyleSpan
import android.util.Log
import androidx.annotation.ColorInt
import androidx.annotation.ColorRes
import androidx.core.app.NotificationChannelCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.edit
import androidx.core.text.inSpans
import chat.fluffy.fluffychat.R

/**
 * Die Live-Anzeige des Spieltischs: eine laufende Mitteilung, ab Android 16
 * als „Live Update“ mit Chip in der Statusleiste. Wann sie steht, entscheidet
 * [tableLive]. Alles hier läuft im Haupt-Thread, also nie gleichzeitig.
 */
object HomeWidgetTableNotification {
    /**
     * flutter_local_notifications vergibt IDs aus Hashes, aber keinen Tag. Mit
     * einem Tag kann keine ihrer Mitteilungen diese ersetzen oder löschen.
     */
    private const val TAG = "home_widget_table"
    private const val ID = 1
    private const val CHANNEL = "home_widget_table"

    /**
     * Ob die App offen ist, gesetzt von MainActivity. Der Rang des Prozesses
     * taugt dafür nicht, ein Push hebt ihn auch ohne Oberfläche an.
     */
    var isForeground = false

    fun update(context: Context, snapshot: HomeWidgetSnapshot) {
        // Davor gibt es keine Frist (setTimeoutAfter): Nach dem Spielabend
        // bliebe die Mitteilung stehen, bis die App wieder läuft.
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = NotificationManagerCompat.from(context)
        val now = System.currentTimeMillis()
        val last = load(context)
        val state = snapshot.tableLive(last, now, isForeground, isAllowed(manager))
        if (state != last) save(context, state)
        val table = snapshot.table
        if (!state.isShown || table == null) return manager.cancel(TAG, ID)
        try {
            post(context, manager, snapshot, table, state, now)
        } catch (e: RuntimeException) {
            // Sie darf weder den Start der App noch die Widgets aufhalten.
            Log.w(TAG, "Live-Anzeige nicht gezeigt", e)
        }
    }

    /** Weggewischt oder abgelaufen, siehe [HomeWidgetTableLive.removed]. */
    fun removed(context: Context) {
        save(context, load(context).removed(System.currentTimeMillis()))
        // Kam inzwischen ein neuer Stand vom Tisch, steht sie schon wieder da.
        NotificationManagerCompat.from(context).cancel(TAG, ID)
    }

    private fun isAllowed(manager: NotificationManagerCompat): Boolean =
        manager.areNotificationsEnabled() &&
            manager.getNotificationChannelCompat(CHANNEL)?.importance !=
            NotificationManagerCompat.IMPORTANCE_NONE

    // Ohne Erlaubnis kommt es nicht bis hierher, siehe isAllowed.
    @SuppressLint("MissingPermission")
    private fun post(
        context: Context,
        manager: NotificationManagerCompat,
        snapshot: HomeWidgetSnapshot,
        table: HomeWidgetTable,
        state: HomeWidgetTableLive,
        now: Long,
    ) {
        val texts = snapshot.localized(context)
        // Jedes Mal: Mit der Sprache der App ändert sich auch der Name.
        manager.createNotificationChannel(
            NotificationChannelCompat.Builder(CHANNEL, NotificationManagerCompat.IMPORTANCE_LOW)
                .setName(texts.getString(R.string.home_widget_table_live_name))
                .setDescription(texts.getString(R.string.home_widget_table_live_description))
                .setSound(null, null)
                .setVibrationEnabled(false)
                .setShowBadge(false)
                .build(),
        )
        manager.notify(TAG, ID, notification(context, texts, snapshot, table, state, now))
    }

    private fun notification(
        context: Context,
        texts: Context,
        snapshot: HomeWidgetSnapshot,
        table: HomeWidgetTable,
        state: HomeWidgetTableLive,
        now: Long,
    ): Notification {
        val content = snapshot.tableLiveContent(table)
        val neutral = texts.getString(R.string.home_widget_table_name)
        val accent = snapshot.color(context, "primary", R.color.home_widget_primary)
        val warning = snapshot.color(context, "error", R.color.home_widget_error)

        fun builder() = NotificationCompat.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.notifications_icon)
            .setColor(accent)
            .setCategory(NotificationCompat.CATEGORY_STATUS)

        return builder()
            // Ohne Titel gibt es kein Live Update.
            .setContentTitle(content.title.ifBlank { neutral })
            .setContentText(content.status)
            // Mit InboxStyle oder eigenen RemoteViews gäbe es kein Live Update.
            .setStyle(NotificationCompat.BigTextStyle().bigText(content.expanded(warning)))
            // Im Hintergrund kommt nicht jede Änderung an: Man sieht, wie alt der Stand ist.
            .setWhen(state.updatedAt)
            .setShowWhen(true)
            .setContentIntent(
                PendingIntent.getActivity(
                    context,
                    ID,
                    HomeWidgetLink.intent(context, table.url),
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                ),
            )
            .setDeleteIntent(
                PendingIntent.getBroadcast(
                    context,
                    ID,
                    Intent(context, HomeWidgetTableRemovedReceiver::class.java),
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                ),
            )
            .setTimeoutAfter(state.endsAt - now)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(builder().setContentTitle(neutral).build())
            // Beides wirkt erst ab Android 16, davor bleibt es eine normale Mitteilung.
            .setRequestPromotedOngoing(true)
            .setShortCriticalText(content.turn)
            .build()
    }

    /** Niedriges Leben auch fett, damit es nicht nur an der Farbe hängt. */
    private fun HomeWidgetTableLiveContent.expanded(@ColorInt warning: Int): CharSequence {
        val text = SpannableStringBuilder(status.orEmpty())
        for (hero in heroes) {
            if (text.isNotEmpty()) text.append('\n')
            if (hero.isLow) {
                text.inSpans(StyleSpan(Typeface.BOLD), ForegroundColorSpan(warning)) {
                    append(hero.text)
                }
            } else {
                text.append(hero.text)
            }
        }
        return text
    }

    /** Eine Mitteilung kennt nur eine Farbe, also die zum Modus des Systems. */
    @ColorInt
    private fun HomeWidgetSnapshot.color(
        context: Context,
        key: String,
        @ColorRes fallback: Int,
    ): Int {
        val mode = context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
        val colors = if (mode == Configuration.UI_MODE_NIGHT_YES) darkColors else lightColors
        return colors[key] ?: context.getColor(fallback)
    }

    private fun preferences(context: Context): SharedPreferences =
        context.getSharedPreferences("home_widget_table_live", Context.MODE_PRIVATE)

    private fun load(context: Context): HomeWidgetTableLive = preferences(context).run {
        HomeWidgetTableLive(
            table = getString("table", null),
            endsAt = getLong("endsAt", 0),
            dismissed = if (contains("dismissed")) getLong("dismissed", 0) else null,
        )
    }

    private fun save(context: Context, state: HomeWidgetTableLive) = preferences(context).edit {
        clear()
        putString("table", state.table)
        putLong("endsAt", state.endsAt)
        state.dismissed?.let { putLong("dismissed", it) }
    }
}

/** Android ruft ihn, wenn jemand die Mitteilung wegwischt oder ihre Frist abläuft. */
class HomeWidgetTableRemovedReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) =
        HomeWidgetTableNotification.removed(context.applicationContext)
}
