package chat.fluffy.fluffychat.widgets

import android.content.Context
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.launch

/**
 * Der Kanal zu lib/home_widgets/home_widgets.dart. Er gehört zur Engine, nicht
 * zur Activity: Nach einem Push schreibt Dart den Snapshot ohne Oberfläche.
 */
class HomeWidgetsChannel(private val engine: FlutterEngine, private val context: Context) {
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, NAME)
    private val scope = MainScope()

    /**
     * Ob die Chatliste schon zuhört. Vorher darf nichts gesendet werden:
     * Flutter hebt Nachrichten ohne Empfänger selbst auf, zusammen mit
     * [pending] käme die Adresse zweimal an.
     */
    private var listening = false
    private var pending: String? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "directory" -> result.success(
                    HomeWidgetStore.directory(context).apply { mkdirs() }.path,
                )
                "reload" -> scope.launch {
                    try {
                        HomeWidgets.reload(context)
                    } catch (e: Exception) {
                        Log.w(NAME, "Widgets nicht neu gezeichnet", e)
                    }
                    result.success(null)
                }
                "takePending" -> {
                    listening = true
                    result.success(pending)
                    pending = null
                }
                else -> result.notImplemented()
            }
        }
    }

    /** Angetippt, während die Engine ohne Activity lief. */
    fun open(url: String) = deliver(url) { channel.invokeMethod("open", it) }

    /**
     * Angetippt bei offener App: gleich an den Router, wie Flutter es mit
     * jedem Link macht. `open` bliebe liegen, wenn gerade keine Chatliste da
     * ist (Einstellungen in der zweispaltigen Ansicht).
     */
    fun push(url: String) = deliver(url) { engine.navigationChannel.pushRouteInformation(it) }

    private fun deliver(url: String, send: (String) -> Unit) {
        if (listening) send(url) else pending = url
    }

    private companion object {
        const val NAME = "com.deltastone.chat/home_widgets"
    }
}
