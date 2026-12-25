package chat.fluffy.fluffychat.widgets

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.LocalContext
import androidx.glance.LocalSize
import androidx.glance.action.ActionParameters
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.SizeMode
import androidx.glance.appwidget.action.ActionCallback
import androidx.glance.appwidget.action.actionRunCallback
import androidx.glance.appwidget.state.updateAppWidgetState
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.padding
import androidx.glance.semantics.contentDescription
import androidx.glance.semantics.semantics
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import chat.fluffy.fluffychat.R

class DiceWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget = DiceWidget()
}

private val ROLLS = stringPreferencesKey("rolls")

private val Preferences.dice: HomeWidgetDice
    get() {
        val sides = choice.firstOrNull()?.toIntOrNull()?.takeIf { it in HomeWidgetDice.SIDES }
        return HomeWidgetDice.decode(this[ROLLS], sides ?: HomeWidgetDice.DEFAULT)
    }

/** Ein Würfel, der ohne die App auskommt, auch abgemeldet. */
class DiceWidget : HomeWidget<HomeWidgetDice>() {
    override val sizeMode = SizeMode.Responsive(setOf(TINY, SMALL, LARGE))
    override val needsAccount = false

    override fun options(context: Context, snapshot: HomeWidgetSnapshot) = HomeWidgetOptions(
        title = R.string.home_widget_dice_name,
        hint = R.string.home_widget_dice_hint,
        items = HomeWidgetDice.SIDES.map { HomeWidgetOption("$it", name(context, it)) },
        default = "${HomeWidgetDice.DEFAULT}",
    )

    override fun load(
        snapshot: HomeWidgetSnapshot,
        settings: Preferences,
        images: HomeWidgetImages,
    ) = settings.dice

    @Composable
    override fun Content(snapshot: HomeWidgetSnapshot, data: HomeWidgetDice) {
        val colors = LocalHomeWidgetColors.current
        val context = LocalContext.current
        val size = LocalSize.current
        val name = name(snapshot.localized(context), data.sides)
        // Vor dem ersten Start der App gibt es noch keine Texte.
        val roll = snapshot.strings["roll"] ?: context.getString(R.string.home_widget_roll)
        val result = data.rolls.firstOrNull()?.toString()
        val description = listOfNotNull(name, result, roll).joinToString(", ")
        // Die ganze Fläche würfelt, der Knopf zeigt nur, dass man es kann.
        Box(
            GlanceModifier.fillMaxSize()
                .clickable(actionRunCallback<RollDiceAction>())
                .semantics { contentDescription = description },
            contentAlignment = Alignment.Center,
        ) {
            val resultStyle = TextStyle(
                color = when {
                    data.isCritical -> colors.success
                    data.isFumble -> colors.error
                    else -> colors.primary
                },
                fontSize = when (size) {
                    TINY -> if (result == null) 18.sp else 28.sp
                    SMALL -> 36.sp
                    else -> 60.sp
                },
                fontWeight = FontWeight.Bold,
            )
            if (size == TINY) {
                Text(result ?: name, style = resultStyle, maxLines = 1)
                return@Box
            }
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                if (result != null) {
                    Text(name, style = TextStyle(colors.onSurfaceVariant, 12.sp), maxLines = 1)
                }
                Text(result ?: name, style = resultStyle, maxLines = 1)
                if (size == LARGE && data.rolls.size > 1) {
                    Text(
                        data.rolls.drop(1).joinToString("  "),
                        style = TextStyle(colors.onSurfaceVariant, 12.sp),
                        maxLines = 1,
                    )
                }
                Box(GlanceModifier.padding(top = 6.dp)) {
                    Text(
                        roll,
                        modifier = GlanceModifier.pill(colors.primary)
                            .padding(horizontal = 14.dp, vertical = 5.dp),
                        style = TextStyle(colors.onPrimary, 13.sp, FontWeight.Medium),
                        maxLines = 1,
                    )
                }
            }
        }
    }

    private fun name(context: Context, sides: Int) =
        context.getString(R.string.home_widget_die, sides)

    private companion object {
        val TINY = DpSize(40.dp, 40.dp)
        val SMALL = DpSize(110.dp, 110.dp)
        val LARGE = DpSize(150.dp, 150.dp)
    }
}

/**
 * Glance legt sie über ihren Klassennamen an und bringt die R8-Regel dafür mit;
 * die gilt nur für öffentliche Klassen.
 */
class RollDiceAction : ActionCallback {
    override suspend fun onAction(
        context: Context,
        glanceId: GlanceId,
        parameters: ActionParameters,
    ) {
        updateAppWidgetState(context, glanceId) { it[ROLLS] = it.dice.roll().encode() }
        DiceWidget().update(context, glanceId)
    }
}
