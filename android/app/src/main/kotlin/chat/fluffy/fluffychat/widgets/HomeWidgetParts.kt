package chat.fluffy.fluffychat.widgets

import android.graphics.Bitmap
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
import androidx.glance.action.clickable
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.appwidget.appWidgetBackground
import androidx.glance.background
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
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

/** Öffnet [url], ohne Adresse die Chatliste. */
@Composable
fun GlanceModifier.opens(url: String?): GlanceModifier =
    clickable(actionStartActivity(HomeWidgetLink.intent(LocalContext.current, url)))

private fun GlanceModifier.circle(color: ColorProvider) =
    background(ImageProvider(R.drawable.home_widget_circle), colorFilter = ColorFilter.tint(color))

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

@Composable
fun HomeWidgetHeader(title: String, count: Int = 0, url: String? = null) {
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
        if (count > 0) HomeWidgetBadge(count.toString(), colors.primary, colors.onPrimary)
    }
}

@Composable
fun HomeWidgetBadge(text: String, background: ColorProvider, foreground: ColorProvider) {
    val shape = GlanceModifier.height(20.dp).background(
        ImageProvider(R.drawable.home_widget_pill),
        colorFilter = ColorFilter.tint(background),
    )
    Box(
        // Eine einzelne Ziffer im Kreis, sonst so breit wie nötig.
        modifier = if (text.length == 1) shape.width(20.dp) else shape.padding(horizontal = 6.dp),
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
    Box(GlanceModifier.size(size), contentAlignment = Alignment.BottomEnd) {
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
    val ago = if (row.time > 0) time.ago(row.time) else null
    val preview = row.preview ?: snapshot.strings["noPreview"].takeIf { isUnread }
    val description = listOfNotNull(
        row.title,
        snapshot.networks.firstOrNull { it.id == row.network }?.title,
        preview,
        ago,
        if (isUnread) "${snapshot.strings["unread"].orEmpty()}: ${row.unread}" else null,
    ).joinToString(", ")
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
            Row(GlanceModifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(
                    text = preview.orEmpty(),
                    modifier = GlanceModifier.defaultWeight(),
                    style = TextStyle(colors.onSurfaceVariant, 13.sp),
                    maxLines = 1,
                )
                if (isUnread) {
                    Spacer(GlanceModifier.width(6.dp))
                    HomeWidgetUnreadBadge(row)
                }
            }
        }
    }
}

/** Eine Erwähnung bleibt auch in einem stummen Chat farbig. */
@Composable
private fun HomeWidgetUnreadBadge(row: HomeWidgetRow) {
    val colors = LocalHomeWidgetColors.current
    when {
        row.mention -> HomeWidgetBadge("@", colors.primary, colors.onPrimary)
        else -> HomeWidgetBadge(
            if (row.unread > 99) "99+" else row.unread.toString(),
            if (row.muted) colors.outlineVariant else colors.primary,
            if (row.muted) colors.onSurfaceVariant else colors.onPrimary,
        )
    }
}

/** Ein Hinweis statt Inhalt, etwa „nicht angemeldet“ oder „keine Chats“. */
@Composable
fun HomeWidgetMessage(text: String) {
    Box(
        GlanceModifier.fillMaxSize().padding(16.dp).opens(null),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text,
            style = TextStyle(
                color = LocalHomeWidgetColors.current.onSurfaceVariant,
                fontSize = 14.sp,
                textAlign = TextAlign.Center,
            ),
        )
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
            snapshot.unreadChats.toString(),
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
