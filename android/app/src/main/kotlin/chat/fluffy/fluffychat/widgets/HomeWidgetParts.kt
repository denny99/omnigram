package chat.fluffy.fluffychat.widgets

import android.graphics.Bitmap
import androidx.annotation.DrawableRes
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.ColorFilter
import androidx.glance.GlanceModifier
import androidx.glance.Image
import androidx.glance.ImageProvider
import androidx.glance.LocalContext
import androidx.glance.LocalSize
import androidx.glance.action.clickable
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.appwidget.appWidgetBackground
import androidx.glance.background
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxHeight
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.layout.size
import androidx.glance.layout.width
import androidx.glance.semantics.contentDescription
import androidx.glance.semantics.semantics
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextAlign
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import chat.fluffy.fluffychat.R

// Bausteine für alle Widgets. Runde Formen sind gefärbte Drawables, denn
// cornerRadius wirkt erst ab Android 12.

val HOME_WIDGET_AVATAR = 40.dp
val HOME_WIDGET_LOGO = 14.dp

/** Schmaler (1×1) bricht ein Hinweis mitten im Wort um. */
private val MESSAGE_WIDTH = 110.dp

/** Öffnet [url], ohne Adresse die Chatliste. */
@Composable
fun GlanceModifier.opens(url: String?): GlanceModifier =
    clickable(actionStartActivity(HomeWidgetLink.intent(LocalContext.current, url)))

private fun GlanceModifier.circle(color: ColorProvider) =
    background(ImageProvider(R.drawable.home_widget_circle), colorFilter = ColorFilter.tint(color))

/** Eine Kachel mit runden Ecken. */
fun GlanceModifier.card(color: ColorProvider) =
    background(ImageProvider(R.drawable.home_widget_card), colorFilter = ColorFilter.tint(color))

/** Für Knöpfe und Abzeichen. */
fun GlanceModifier.pill(color: ColorProvider) =
    background(ImageProvider(R.drawable.home_widget_pill), colorFilter = ColorFilter.tint(color))

/** [text] für eine leere Liste; sind Namen ausgeblendet, steht das da. */
fun HomeWidgetSnapshot.emptyText(text: String?): String =
    (if (privacy == HomeWidgetPrivacy.COUNTS) strings["hidden"] else text).orEmpty()

/** „Stand 21:00“, für alles, was auf dem Homescreen veralten kann. */
fun HomeWidgetSnapshot.updatedText(updatedAt: Long, time: HomeWidgetTime): String? =
    strings["updated"]?.replace("{time}", time.clock(updatedAt))?.takeIf { updatedAt > 0 }

/** Zum Vorlesen: Name, Netz, [details] und wie viel ungelesen ist. */
fun HomeWidgetSnapshot.describe(
    title: String,
    vararg details: String?,
    network: String? = null,
    unread: Int = 0,
): String = listOfNotNull(
    title,
    networks.firstOrNull { it.id == network }?.title,
    *details,
    if (unread > 0) "${strings["unread"].orEmpty()}: $unread" else null,
).joinToString(", ")

@Composable
fun HomeWidgetFrame(content: @Composable () -> Unit) {
    Box(
        modifier = GlanceModifier.fillMaxSize().appWidgetBackground().background(
            ImageProvider(R.drawable.home_widget_background),
            colorFilter = ColorFilter.tint(LocalHomeWidgetColors.current.background),
        ),
        content = content,
    )
}

/** [note] steht klein daneben, nur mit genug Breite. */
@Composable
fun HomeWidgetHeader(title: String, count: Int = 0, url: String? = null, note: String? = null) {
    val colors = LocalHomeWidgetColors.current
    Row(
        modifier = GlanceModifier.fillMaxWidth()
            .padding(start = 16.dp, top = 12.dp, end = 12.dp, bottom = 6.dp)
            .opens(url),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = title,
            modifier = GlanceModifier.defaultWeight(),
            style = TextStyle(colors.onSurface, 16.sp, FontWeight.Bold),
            maxLines = 1,
        )
        if (note != null) {
            Text(
                text = note,
                modifier = GlanceModifier.padding(horizontal = 4.dp),
                style = TextStyle(colors.onSurfaceVariant, 11.sp),
                maxLines = 1,
            )
        }
        if (count > 0) HomeWidgetBadge(count.toString(), colors.primary, colors.onPrimary)
    }
}

/** Eine kleine Überschrift in einer Liste. */
@Composable
fun HomeWidgetSection(title: String) {
    Text(
        text = title,
        modifier = GlanceModifier.fillMaxWidth()
            .padding(start = 16.dp, top = 8.dp, end = 12.dp, bottom = 2.dp),
        style = TextStyle(
            LocalHomeWidgetColors.current.onSurfaceVariant, 12.sp, FontWeight.Medium,
        ),
        maxLines = 1,
    )
}

/** Ein einfarbiges Symbol; was es heißt, steht im Text oder der Beschreibung daneben. */
@Composable
fun HomeWidgetIcon(@DrawableRes icon: Int, color: ColorProvider, size: Dp = 16.dp) {
    Image(
        ImageProvider(icon),
        contentDescription = null,
        modifier = GlanceModifier.size(size),
        colorFilter = ColorFilter.tint(color),
    )
}

@Composable
fun HomeWidgetBadge(text: String, background: ColorProvider, foreground: ColorProvider) {
    Box(
        // Immer derselbe Aufbau: Android benutzt Zeilen wieder, und die behalten,
        // was ein Modifier einmal gesetzt hat. Mit eigener Breite für eine
        // Ziffer stand nach dem Sprung von 9 auf 12 nur „…“ da.
        modifier = GlanceModifier.height(20.dp).pill(background).padding(horizontal = 6.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(text, style = TextStyle(foreground, 12.sp, FontWeight.Bold), maxLines = 1)
    }
}

/** Rundes Bild, sonst die Buchstaben; mit [logo] das Netz klein in der Ecke. */
@Composable
fun HomeWidgetAvatarImage(
    avatar: HomeWidgetAvatar,
    image: Bitmap?,
    logo: Bitmap? = null,
    size: Dp = HOME_WIDGET_AVATAR,
) {
    val colors = LocalHomeWidgetColors.current
    // Das Logo links unten wie in der App, rechts verdeckt es den zweiten Buchstaben.
    Box(GlanceModifier.size(size), contentAlignment = Alignment.BottomStart) {
        if (image != null) {
            Image(ImageProvider(image), null, GlanceModifier.size(size))
        } else {
            val background = avatar.background?.let { ColorProvider(Color(it)) }
            val foreground = avatar.foreground?.let { ColorProvider(Color(it)) }
            Box(
                GlanceModifier.size(size).circle(background ?: colors.primaryContainer),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = avatar.initials,
                    style = TextStyle(
                        foreground ?: colors.onPrimaryContainer,
                        (size.value * 0.38f).sp,
                        FontWeight.Medium,
                    ),
                    maxLines = 1,
                )
            }
        }
        if (logo != null) {
            // Der Rand in der Farbe des Widgets trennt das Logo vom Bild.
            Box(
                GlanceModifier.size(HOME_WIDGET_LOGO + 4.dp).circle(colors.background),
                contentAlignment = Alignment.Center,
            ) {
                Image(ImageProvider(logo), null, GlanceModifier.size(HOME_WIDGET_LOGO))
            }
        }
    }
}

/** Eine Zeile aus `chats` oder `people` mit ihren schon geladenen Bildern. */
data class HomeWidgetRowItem(val row: HomeWidgetRow, val avatar: Bitmap?, val logo: Bitmap?) {
    constructor(row: HomeWidgetRow, images: HomeWidgetImages) : this(
        row,
        images.avatar(row.avatar, HOME_WIDGET_AVATAR),
        images.network(row.network, HOME_WIDGET_LOGO),
    )
}

/** [compact]: ohne Zeit, für schmale Widgets. */
@Composable
fun HomeWidgetChatRow(
    item: HomeWidgetRowItem,
    snapshot: HomeWidgetSnapshot,
    time: HomeWidgetTime,
    compact: Boolean,
) {
    val colors = LocalHomeWidgetColors.current
    val row = item.row
    val isUnread = row.unread > 0
    val ago = if (row.time > 0) time.since(row.time) else null
    val preview = row.preview ?: snapshot.strings["noPreview"].takeIf { isUnread }
    val description =
        snapshot.describe(row.title, preview, ago, network = row.network, unread = row.unread)
    Row(
        modifier = GlanceModifier.fillMaxWidth()
            .padding(horizontal = 12.dp, vertical = 6.dp)
            .opens(row.url)
            .semantics { contentDescription = description },
        verticalAlignment = Alignment.CenterVertically,
    ) {
        HomeWidgetAvatarImage(row.avatar, item.avatar, item.logo)
        Spacer(GlanceModifier.width(10.dp))
        Column(GlanceModifier.defaultWeight()) {
            Row(GlanceModifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(
                    text = row.title,
                    modifier = GlanceModifier.defaultWeight(),
                    style = TextStyle(
                        colors.onSurface,
                        14.sp,
                        if (isUnread) FontWeight.Bold else FontWeight.Normal,
                    ),
                    maxLines = 1,
                )
                if (!compact && ago != null) {
                    Text(
                        text = ago,
                        modifier = GlanceModifier.padding(start = 6.dp),
                        style = TextStyle(colors.onSurfaceVariant, 11.sp),
                        maxLines = 1,
                    )
                }
            }
            // Gelesen und ohne Vorschau („Nur Namen“): der Name allein, in der Mitte.
            if (preview != null || isUnread) Row(
                GlanceModifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = preview.orEmpty(),
                    modifier = GlanceModifier.defaultWeight(),
                    style = TextStyle(colors.onSurfaceVariant, 13.sp),
                    maxLines = 1,
                )
                if (isUnread) {
                    Spacer(GlanceModifier.width(6.dp))
                    HomeWidgetUnreadBadge(row.unread, row.mention, row.muted)
                }
            }
        }
    }
}

/** Nichts, wenn alles gelesen ist. Eine Erwähnung bleibt auch in einem stummen Chat farbig. */
@Composable
fun HomeWidgetUnreadBadge(unread: Int, mention: Boolean = false, muted: Boolean = false) {
    val colors = LocalHomeWidgetColors.current
    when {
        unread <= 0 -> Unit
        mention -> HomeWidgetBadge("@", colors.primary, colors.onPrimary)
        else -> HomeWidgetBadge(
            homeWidgetCount(unread),
            if (muted) colors.outlineVariant else colors.primary,
            if (muted) colors.onSurfaceVariant else colors.onPrimary,
        )
    }
}

/**
 * Verteilt [items] gleichmäßig über die Fläche. Glance zeigt höchstens zehn je
 * Zeile und zehn Zeilen und lässt den Rest still weg.
 */
@Composable
fun <T> HomeWidgetGrid(items: List<T>, columns: Int, cell: @Composable (T) -> Unit) {
    Column(GlanceModifier.fillMaxSize().padding(8.dp)) {
        for (line in items.chunked(columns)) {
            Row(GlanceModifier.fillMaxWidth().defaultWeight()) {
                for (item in line) {
                    Box(
                        GlanceModifier.defaultWeight().fillMaxHeight(),
                        contentAlignment = Alignment.Center,
                    ) { cell(item) }
                }
                repeat(columns - line.size) { Spacer(GlanceModifier.defaultWeight()) }
            }
        }
    }
}

/**
 * Ein Hinweis statt Inhalt, etwa „nicht angemeldet“ oder „keine Chats“; [note]
 * klein darunter. Bei 1×1 nur das Symbol der App, der Text wird vorgelesen.
 */
@Composable
fun HomeWidgetMessage(text: String, url: String? = null, note: String? = null) {
    val color = LocalHomeWidgetColors.current.onSurfaceVariant
    val isTiny = LocalSize.current.width < MESSAGE_WIDTH
    Column(
        GlanceModifier.fillMaxSize().padding(if (isTiny) 4.dp else 16.dp).opens(url),
        verticalAlignment = Alignment.CenterVertically,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        if (isTiny) {
            Image(
                ImageProvider(R.mipmap.ic_launcher),
                contentDescription = listOfNotNull(text, note).joinToString(", "),
                modifier = GlanceModifier.size(32.dp),
            )
            return@Column
        }
        Text(
            text,
            style = TextStyle(color = color, fontSize = 14.sp, textAlign = TextAlign.Center),
        )
        if (note != null) {
            Text(
                note,
                modifier = GlanceModifier.padding(top = 4.dp),
                style = TextStyle(color = color, fontSize = 11.sp, textAlign = TextAlign.Center),
            )
        }
    }
}

/** Bei `privacy: "counts"`: nur die Zahl, keine Namen. */
@Composable
fun HomeWidgetCountOnly(snapshot: HomeWidgetSnapshot) {
    val colors = LocalHomeWidgetColors.current
    Column(
        GlanceModifier.fillMaxSize().padding(12.dp).opens(null),
        verticalAlignment = Alignment.CenterVertically,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(
            homeWidgetCount(snapshot.unreadChats),
            style = TextStyle(colors.primary, 40.sp, FontWeight.Bold),
            maxLines = 1,
        )
        Text(
            snapshot.strings["unread"].orEmpty(),
            style = TextStyle(colors.onSurface, 14.sp, FontWeight.Medium),
            maxLines = 1,
        )
        Text(
            snapshot.strings["hidden"].orEmpty(),
            modifier = GlanceModifier.padding(top = 4.dp),
            style = TextStyle(
                color = colors.onSurfaceVariant,
                fontSize = 12.sp,
                textAlign = TextAlign.Center,
            ),
            maxLines = 2,
        )
    }
}
