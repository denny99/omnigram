package chat.fluffy.fluffychat.widgets

import android.graphics.Bitmap
import androidx.compose.runtime.Composable
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.datastore.preferences.core.Preferences
import androidx.glance.GlanceModifier
import androidx.glance.LocalContext
import androidx.glance.LocalSize
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.SizeMode
import androidx.glance.appwidget.action.actionStartActivity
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
import androidx.glance.layout.size
import androidx.glance.layout.width
import androidx.glance.semantics.contentDescription
import androidx.glance.semantics.semantics
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import chat.fluffy.fluffychat.R

class GamingWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget = GamingWidget()
}

/** Wer was spielt und wer im Sprachkanal ist. */
class GamingWidget : HomeWidget<GamingWidget.Present>() {
    data class Player(val friend: HomeWidgetFriend, val image: Bitmap?)
    data class Present(val players: List<Player>, val voice: List<HomeWidgetVoice>)

    override val sizeMode = SizeMode.Responsive(setOf(NARROW, WIDE))

    override fun load(
        snapshot: HomeWidgetSnapshot,
        settings: Preferences,
        images: HomeWidgetImages,
    ) = Present(
        players = snapshot.gaming?.playing.orEmpty()
            .map { Player(it, images.avatar(it.avatar, HOME_WIDGET_AVATAR)) },
        voice = snapshot.gaming?.voice.orEmpty().filter { it.people.isNotEmpty() },
    )

    @Composable
    override fun Content(snapshot: HomeWidgetSnapshot, data: Present) {
        val updated = snapshot.gaming?.let {
            snapshot.updatedText(it.updatedAt, HomeWidgetTime(snapshot))
        }
        val isWide = LocalSize.current.width >= WIDE.width
        Column(GlanceModifier.fillMaxSize()) {
            HomeWidgetHeader(
                snapshot.strings["gaming"].orEmpty(),
                note = updated.takeIf { isWide },
            )
            if (data.players.isEmpty() && data.voice.isEmpty()) {
                HomeWidgetMessage(
                    snapshot.emptyText(snapshot.strings["nobodyPlaying"]),
                    note = updated.takeUnless { isWide },
                )
            } else {
                LazyColumn(GlanceModifier.fillMaxWidth().defaultWeight()) {
                    items(data.players) { PlayerRow(it, snapshot) }
                    if (data.voice.isNotEmpty()) {
                        item { HomeWidgetSection(snapshot.strings["voice"].orEmpty()) }
                        items(data.voice) { Channel(it, snapshot) }
                    }
                    if (!isWide && updated != null) item { HomeWidgetSection(updated) }
                }
            }
        }
    }

    @Composable
    private fun PlayerRow(player: Player, snapshot: HomeWidgetSnapshot) {
        val colors = LocalHomeWidgetColors.current
        val friend = player.friend
        val description = snapshot.describe(friend.title, friend.game)
        Row(
            modifier = GlanceModifier.fillMaxWidth()
                .padding(horizontal = 12.dp, vertical = 4.dp)
                .opens(friend.url)
                .semantics { contentDescription = description },
            verticalAlignment = Alignment.CenterVertically,
        ) {
            HomeWidgetAvatarImage(friend.avatar, player.image)
            Spacer(GlanceModifier.width(10.dp))
            Column(GlanceModifier.defaultWeight()) {
                Text(friend.title, style = TextStyle(colors.onSurface, 14.sp), maxLines = 1)
                Text(
                    friend.game.orEmpty(),
                    style = TextStyle(colors.primary, 13.sp, FontWeight.Medium),
                    maxLines = 1,
                )
            }
        }
    }

    @Composable
    private fun Channel(voice: HomeWidgetVoice, snapshot: HomeWidgetSnapshot) {
        val colors = LocalHomeWidgetColors.current
        val people = voice.people.joinToString(", ")
        val description = snapshot.describe(voice.title, people)
        Box(GlanceModifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 2.dp)) {
            Row(
                modifier = GlanceModifier.fillMaxWidth().card(colors.surface).padding(start = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(
                    GlanceModifier.defaultWeight()
                        .padding(vertical = 8.dp)
                        .opens(voice.url)
                        .semantics { contentDescription = description },
                ) {
                    Text(
                        voice.title,
                        style = TextStyle(colors.onSurface, 14.sp, FontWeight.Medium),
                        maxLines = 1,
                    )
                    Text(people, style = TextStyle(colors.onSurfaceVariant, 13.sp), maxLines = 2)
                }
                voice.joinUrl?.takeIf(::isTeamspeakLink)?.let { Join(it, voice, snapshot) }
            }
        }
    }

    @Composable
    private fun Join(url: String, voice: HomeWidgetVoice, snapshot: HomeWidgetSnapshot) {
        val colors = LocalHomeWidgetColors.current
        val context = LocalContext.current
        val join = snapshot.localized(context).getString(R.string.home_widget_gaming_join)
        val description = snapshot.describe(join, voice.title)
        // Größer als der sichtbare Knopf, damit man ihn trifft.
        Box(
            GlanceModifier.size(48.dp)
                .clickable(
                    actionStartActivity(HomeWidgetJoinActivity.intent(context, url, voice.url)),
                )
                .semantics { contentDescription = description },
            contentAlignment = Alignment.Center,
        ) {
            Box(
                GlanceModifier.size(36.dp).pill(colors.primary),
                contentAlignment = Alignment.Center,
            ) { HomeWidgetIcon(R.drawable.home_widget_headset, colors.onPrimary, 20.dp) }
        }
    }

    private companion object {
        val NARROW = DpSize(110.dp, 110.dp)
        val WIDE = DpSize(220.dp, 110.dp)
    }
}
