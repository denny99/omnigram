package chat.fluffy.fluffychat

import io.flutter.embedding.android.FlutterFragment
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor.DartEntrypoint

import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.result.contract.ActivityResultContracts
import androidx.lifecycle.lifecycleScope
import chat.fluffy.fluffychat.widgets.HomeWidgetLink
import chat.fluffy.fluffychat.widgets.HomeWidgetTableNotification
import chat.fluffy.fluffychat.widgets.HomeWidgets
import chat.fluffy.fluffychat.widgets.HomeWidgetsChannel
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.launch

class MainActivity : FlutterFragmentActivity() {

    // Upstream-PR #3063: App-Umschalter-Schutz (lib/utils/app_switcher_privacy.dart).
    private var appSwitcherPrivacyEnabled = false
    private var appSwitcherPrivacyForeground = true

    // Adressbuch (ContactsChannel): die Systemabfrage braucht die Activity.
    private var contacts: ContactsChannel? = null
    private var contactsAnswer: ((Boolean) -> Unit)? = null
    private val contactsPermission = registerForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions()
    ) { granted ->
        contactsAnswer?.invoke(granted.isNotEmpty() && granted.values.all { it })
        contactsAnswer = null
    }

    // Startroute aus einem angetippten Homescreen-Widget.
    private var widgetRoute: String? = null
    private var fragmentArguments: Bundle? = null

    override fun attachBaseContext(base: Context) {
        super.attachBaseContext(base)
    }

    /**
     * Vor super.onCreate, denn dort lesen die Plugins den Intent. Läuft Dart
     * noch nicht, wird die Adresse zur Startroute, sonst übergeht Flutter sie
     * und sie muss über den Kanal.
     *
     * Beim Wiederherstellen und aus der Liste der letzten Apps kommt der alte
     * Intent noch einmal; sein Chat ist längst geöffnet worden.
     */
    override fun onCreate(savedInstanceState: Bundle?) {
        val repeated = savedInstanceState != null ||
            intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        HomeWidgetLink.urlOf(intent)?.let { url ->
            intent = withoutLink(intent)
            when {
                repeated -> {}
                engine?.dartExecutor?.isExecutingDart == true -> widgets?.open(url)
                else -> widgetRoute = url
            }
        }
        super.onCreate(savedInstanceState)
    }

    override fun getInitialRoute(): String? = widgetRoute ?: super.getInitialRoute()

    override fun onStart() {
        super.onStart()
        // Ab hier hat Dart die Startroute. Android sichert die Argumente des
        // Fragments und öffnete den Chat sonst nach dem Beenden des Prozesses
        // noch einmal.
        fragmentArguments?.remove("initial_route")
        // Dart meldet sich nur, wenn sich etwas geändert hat. Die Live-Anzeige
        // des Spieltischs darf aber erst jetzt anfangen, und nach einem
        // cancelAll() muss sie wieder her.
        HomeWidgetTableNotification.isForeground = true
        lifecycleScope.launch {
            HomeWidgetTableNotification.update(
                applicationContext,
                HomeWidgets.refresh(applicationContext),
            )
        }
    }

    override fun onStop() {
        HomeWidgetTableNotification.isForeground = false
        super.onStop()
    }

    override fun onNewIntent(intent: Intent) {
        val url = HomeWidgetLink.urlOf(intent)
        super.onNewIntent(if (url == null) intent else withoutLink(intent))
        if (url != null) widgets?.push(url)
    }

    /**
     * Die Adresse eines Widgets bekommt nur Dart, nicht Flutter und die
     * Plugins: receive_sharing_intent hält sie für etwas Geteiltes und öffnet
     * das Teilen-Fenster, und im Release verwirft Flutter jede Adresse, die in
     * keinem Intent-Filter steht (IntentUtils; im Debug fällt das nicht auf).
     */
    private fun withoutLink(intent: Intent): Intent =
        Intent(intent).setAction(Intent.ACTION_MAIN).setData(null)

    override fun provideFlutterEngine(context: Context): FlutterEngine? {
        return provideEngine(getApplicationContext())
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        // The engine was configured in provideEngine; only the
        // activity-bound channel is registered here.
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            APP_SWITCHER_PRIVACY_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "setState" -> {
                    appSwitcherPrivacyEnabled = call.argument<Boolean>("enabled") ?: false
                    appSwitcherPrivacyForeground = call.argument<Boolean>("foreground") ?: true
                    applyAppSwitcherPrivacy()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        WebCookiesChannel.register(messenger, applicationContext)
        contacts?.dispose()
        contacts = ContactsChannel(messenger, applicationContext) { answer ->
            contactsAnswer?.invoke(false)
            contactsAnswer = answer
            contactsPermission.launch(ContactsChannel.PERMISSIONS)
        }
    }

    override fun onDestroy() {
        contacts?.dispose()
        contacts = null
        super.onDestroy()
    }

    private fun applyAppSwitcherPrivacy() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            setRecentsScreenshotEnabled(!appSwitcherPrivacyEnabled)
            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
            return
        }

        if (appSwitcherPrivacyEnabled && !appSwitcherPrivacyForeground) {
            window.setFlags(
                WindowManager.LayoutParams.FLAG_SECURE,
                WindowManager.LayoutParams.FLAG_SECURE
            )
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }

    // Prevent Flutter engine gets destroyed on back button close.
    override fun createFlutterFragment(): FlutterFragment =
        super.createFlutterFragment().apply {
            arguments?.putBoolean("destroy_engine_with_fragment", false)
            fragmentArguments = arguments
        }

    companion object {
        private const val APP_SWITCHER_PRIVACY_CHANNEL =
            "chat.fluffy/app_switcher_privacy"

        var engine: FlutterEngine? = null

        // Hängt an der Engine, damit er auch nach einem Push da ist.
        private var widgets: HomeWidgetsChannel? = null

        fun provideEngine(context: Context): FlutterEngine {
            val eng = engine ?: FlutterEngine(context, emptyArray(), true, false).also {
                widgets = HomeWidgetsChannel(it, context)
            }
            engine = eng
            return eng
        }

        // Make push services run in the same engine.
        // https://codeberg.org/UnifiedPush/flutter-connector/src/branch/main/unifiedpush_android/android/src/main/kotlin/org/unifiedpush/flutter/connector/UnifiedPushService.kt#L17-L32
        fun provideRunningEngine(context: Context): FlutterEngine {
            var eng = engine
            if (eng == null) {
                eng = provideEngine(context)
                eng.getLocalizationPlugin().sendLocalesToFlutter(
                    context.getResources().getConfiguration())
                eng.getDartExecutor().executeDartEntrypoint(
                    DartEntrypoint.createDefault())
            }
            return eng
        }
    }
}
