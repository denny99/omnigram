package chat.fluffy.fluffychat.widgets

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import androidx.compose.runtime.Composable
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.datastore.preferences.core.Preferences
import androidx.glance.GlanceModifier
import androidx.glance.LocalSize
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.SizeMode
import androidx.glance.appwidget.lazy.LazyColumn
import androidx.glance.appwidget.lazy.items
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.padding
import androidx.glance.layout.width
import androidx.glance.semantics.contentDescription
import androidx.glance.semantics.semantics
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import java.time.LocalDate
import java.time.ZoneId

class BirthdaysWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget = BirthdaysWidget()

    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            ACTION_NEW_DAY, Intent.ACTION_TIME_CHANGED, Intent.ACTION_TIMEZONE_CHANGED -> {
                val manager = AppWidgetManager.getInstance(context)
                val ids = manager.getAppWidgetIds(ComponentName(context, javaClass))
                // Ohne Widget auch kein neuer Wecker.
                if (ids.isNotEmpty()) onUpdate(context, manager, ids)
            }
            else -> super.onReceive(context, intent)
        }
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        super.onUpdate(context, appWidgetManager, appWidgetIds)
        redrawTomorrow(context)
    }

    /**
     * „morgen“ wird um Mitternacht zu „heute“. Den Broadcast zum Tageswechsel
     * bekommt ein Receiver im Manifest nicht mehr. Der Wecker holt das Gerät
     * nicht aus dem Schlaf, er kommt dann beim nächsten Aufwachen.
     */
    private fun redrawTomorrow(context: Context) {
        val newDay = PendingIntent.getBroadcast(
            context,
            0,
            Intent(ACTION_NEW_DAY).setClass(context, javaClass),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        // Eine Minute Abstand: Ein kurz vorher gezeichnetes Widget ist sonst
        // noch offen und nähme den neuen Tag nicht wahr.
        val midnight = LocalDate.now().plusDays(1).atStartOfDay(ZoneId.systemDefault())
        context.getSystemService(AlarmManager::class.java).setWindow(
            AlarmManager.RTC,
            midnight.plusMinutes(1).toInstant().toEpochMilli(),
            WINDOW_MILLIS,
            newDay,
        )
    }

    private companion object {
        const val ACTION_NEW_DAY = "chat.fluffy.fluffychat.widgets.NEW_DAY"

        /** Kürzer lässt Android ohne eigene Berechtigung nicht zu. */
        const val WINDOW_MILLIS = 10 * 60 * 1000L
    }
}

/** Die nächsten Geburtstage. */
class BirthdaysWidget : HomeWidget<List<BirthdaysWidget.Entry>>() {
    data class Entry(val next: HomeWidgetNextBirthday, val image: Bitmap?)

    override val sizeMode = SizeMode.Responsive(setOf(NARROW, WIDE))

    override fun load(
        snapshot: HomeWidgetSnapshot,
        settings: Preferences,
        images: HomeWidgetImages,
    ) = HomeWidgetNextBirthday.all(snapshot.birthdays, LocalDate.now())
        .map { Entry(it, images.avatar(it.birthday.avatar, HOME_WIDGET_AVATAR)) }

    @Composable
    override fun Content(snapshot: HomeWidgetSnapshot, data: List<Entry>) {
        val time = HomeWidgetTime(snapshot)
        val showDate = LocalSize.current.width >= WIDE.width
        Column(GlanceModifier.fillMaxSize()) {
            HomeWidgetHeader(snapshot.strings["birthdays"].orEmpty())
            if (data.isEmpty()) {
                HomeWidgetMessage(snapshot.emptyText(snapshot.strings["noBirthdays"]))
            } else {
                LazyColumn(
                    GlanceModifier.fillMaxWidth().defaultWeight().padding(horizontal = 4.dp),
                ) {
                    items(data) { Birthday(it, snapshot, time, showDate) }
                }
            }
        }
    }

    @Composable
    private fun Birthday(
        entry: Entry,
        snapshot: HomeWidgetSnapshot,
        time: HomeWidgetTime,
        showDate: Boolean,
    ) {
        val colors = LocalHomeWidgetColors.current
        val (birthday, date, days, age) = entry.next
        val isToday = days == 0
        val turnsAge = age?.let { snapshot.strings["turnsAge"]?.replace("{age}", "$it") }
        val whenText = listOfNotNull(time.until(days), turnsAge)
        val description =
            snapshot.describe(birthday.title, time.date(date), *whenText.toTypedArray())
        val row = GlanceModifier.fillMaxWidth()
        val primary = if (isToday) colors.onPrimaryContainer else colors.onSurface
        val secondary = if (isToday) colors.onPrimaryContainer else colors.onSurfaceVariant
        Box(GlanceModifier.fillMaxWidth().padding(vertical = 2.dp)) {
            Row(
                modifier = (if (isToday) row.card(colors.primaryContainer) else row)
                    .padding(horizontal = 8.dp, vertical = 4.dp)
                    .opens(birthday.url)
                    .semantics { contentDescription = description },
                verticalAlignment = Alignment.CenterVertically,
            ) {
                HomeWidgetAvatarImage(birthday.avatar, entry.image)
                Spacer(GlanceModifier.width(10.dp))
                Column(GlanceModifier.defaultWeight()) {
                    Text(
                        text = birthday.title,
                        style = TextStyle(
                            primary,
                            14.sp,
                            if (isToday) FontWeight.Bold else FontWeight.Normal,
                        ),
                        maxLines = 1,
                    )
                    Text(
                        text = whenText.joinToString(" · "),
                        style = TextStyle(secondary, 13.sp),
                        maxLines = 1,
                    )
                }
                if (showDate) {
                    Text(
                        text = time.date(date),
                        modifier = GlanceModifier.padding(start = 6.dp),
                        style = TextStyle(secondary, 12.sp),
                        maxLines = 1,
                    )
                }
            }
        }
    }

    private companion object {
        val NARROW = DpSize(110.dp, 110.dp)
        val WIDE = DpSize(220.dp, 110.dp)
    }
}
