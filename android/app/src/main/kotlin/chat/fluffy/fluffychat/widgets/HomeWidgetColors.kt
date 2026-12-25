package chat.fluffy.fluffychat.widgets

import androidx.annotation.ColorRes
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.glance.color.ColorProvider
import androidx.glance.unit.ColorProvider
import chat.fluffy.fluffychat.R

/**
 * Die Farben der App, hell und dunkel nach dem System. Fehlt eine, etwa vor
 * dem ersten Start, gilt die aus res/values(-night)/home_widget_colors.xml.
 */
class HomeWidgetColors(private val snapshot: HomeWidgetSnapshot) {
    val background = color("background", R.color.home_widget_background)
    val surface = color("surface", R.color.home_widget_surface)
    val onSurface = color("onSurface", R.color.home_widget_on_surface)
    val onSurfaceVariant = color("onSurfaceVariant", R.color.home_widget_on_surface_variant)
    val primary = color("primary", R.color.home_widget_primary)
    val onPrimary = color("onPrimary", R.color.home_widget_on_primary)
    val primaryContainer = color("primaryContainer", R.color.home_widget_primary_container)
    val onPrimaryContainer = color("onPrimaryContainer", R.color.home_widget_on_primary_container)
    val error = color("error", R.color.home_widget_error)
    val onError = color("onError", R.color.home_widget_on_error)
    val success = color("success", R.color.home_widget_success)
    val warning = color("warning", R.color.home_widget_warning)
    val outlineVariant = color("outlineVariant", R.color.home_widget_outline_variant)

    private fun color(key: String, @ColorRes fallback: Int): ColorProvider {
        val light = snapshot.lightColors[key]
        val dark = snapshot.darkColors[key]
        if (light == null || dark == null) return ColorProvider(fallback)
        return ColorProvider(day = Color(light), night = Color(dark))
    }
}

val LocalHomeWidgetColors = staticCompositionLocalOf { HomeWidgetColors(HomeWidgetSnapshot()) }
