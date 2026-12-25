package chat.fluffy.fluffychat.widgets

import android.content.Context
import android.content.Intent
import android.net.Uri
import chat.fluffy.fluffychat.MainActivity

/**
 * Adressen, die ein Widget beim Antippen öffnet. Die App baut sie und löst sie
 * auf (lib/home_widgets/home_widget_link.dart).
 */
object HomeWidgetLink {
    private const val SCHEME = "com.deltastone.chat-dev"
    private const val HOST = "widget"

    /** Für alles ohne eigenes Ziel. Abgemeldet landet die App damit in der Anmeldung. */
    const val CHATS = "$SCHEME://$HOST/chats"
    const val NEW_CHAT = "$SCHEME://$HOST/new"
    const val NETWORKS = "$SCHEME://$HOST/networks"

    /**
     * Immer mit Adresse: Ohne setzt Glance eine eigene (`glance-action:`), und
     * Flutter nähme sie als Startroute.
     */
    fun intent(context: Context, url: String?): Intent =
        Intent(Intent.ACTION_VIEW, Uri.parse(url ?: CHATS))
            .setClass(context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

    /** Die Adresse aus [intent]; null, wenn er nicht von einem Widget kommt. */
    fun urlOf(intent: Intent): String? = intent.data
        ?.takeIf { intent.action == Intent.ACTION_VIEW && it.scheme == SCHEME && it.host == HOST }
        ?.toString()
}
