package chat.fluffy.fluffychat.widgets

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Shader
import android.util.LruCache
import androidx.compose.ui.unit.Dp
import java.io.File
import kotlin.math.ceil

/**
 * Bilder aus dem Ordner der Widgets, rund und genau so groß wie angezeigt: Die
 * Dateien sind beliebig groß, und Android verwirft ein Widget, dessen Bilder
 * zusammen mehr als anderthalb Bildschirme belegen. Nicht auf dem Hauptthread
 * laden.
 */
class HomeWidgetImages(context: Context) {
    private val store = HomeWidgetStore(context)
    private val density = context.resources.displayMetrics.density

    /** null ohne Bild; dann stehen da die Buchstaben. */
    fun avatar(avatar: HomeWidgetAvatar, size: Dp): Bitmap? =
        avatar.file?.let { circle(store.avatar(it), size) }

    /** Das Logo zu [HomeWidgetRow.network]. */
    fun network(id: String?, size: Dp): Bitmap? =
        id?.let { circle(store.logo("$it.png"), size) }

    private fun circle(file: File, size: Dp): Bitmap? {
        val pixels = ceil(size.value * density).toInt()
        val key = "${file.path}|${file.lastModified()}|$pixels"
        cache.get(key)?.let { return it }
        val source = decode(file, pixels) ?: return null
        val scale = pixels / minOf(source.width, source.height).toFloat()
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        paint.shader = BitmapShader(source, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).apply {
            setLocalMatrix(
                Matrix().apply {
                    setScale(scale, scale)
                    postTranslate(
                        (pixels - source.width * scale) / 2,
                        (pixels - source.height * scale) / 2,
                    )
                },
            )
        }
        val circle = Bitmap.createBitmap(pixels, pixels, Bitmap.Config.ARGB_8888)
        val radius = pixels / 2f
        Canvas(circle).drawCircle(radius, radius, radius, paint)
        source.recycle()
        cache.put(key, circle)
        return circle
    }

    private fun decode(file: File, pixels: Int): Bitmap? {
        if (!file.isFile) return null
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, options)
        val shortest = minOf(options.outWidth, options.outHeight)
        if (shortest <= 0) return null
        options.inSampleSize = 1
        while (shortest / (options.inSampleSize * 2) >= pixels) options.inSampleSize *= 2
        options.inJustDecodeBounds = false
        return BitmapFactory.decodeFile(file.path, options)
    }

    private companion object {
        /** Im Vordergrund schreibt die App alle paar Sekunden, die Bilder bleiben gleich. */
        val cache = object : LruCache<String, Bitmap>(4 * 1024 * 1024) {
            override fun sizeOf(key: String, value: Bitmap) = value.byteCount
        }
    }
}
