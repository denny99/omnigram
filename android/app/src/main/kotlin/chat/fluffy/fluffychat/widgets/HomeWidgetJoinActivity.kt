package chat.fluffy.fluffychat.widgets

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle

/**
 * Tritt einem Sprachkanal in TeamSpeak bei. Der Umweg über eine unsichtbare
 * Activity muss sein: Aus einer Liste startet Glance fremde Apps selbst und
 * stürzt ab, wenn es keine passende gibt.
 */
class HomeWidgetJoinActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val url = intent.dataString
        if (savedInstanceState == null && isTeamspeakLink(url)) {
            try {
                startActivity(
                    Intent(Intent.ACTION_VIEW, Uri.parse(url))
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                )
            } catch (_: ActivityNotFoundException) {
                startActivity(HomeWidgetLink.intent(this, intent.getStringExtra(CHAT)))
            }
        }
        finish()
    }

    companion object {
        private const val CHAT = "chat"

        /** Ohne TeamSpeak öffnet sich [chatUrl], der Chat des Kanals. */
        fun intent(context: Context, joinUrl: String, chatUrl: String?): Intent =
            Intent(context, HomeWidgetJoinActivity::class.java)
                .setData(Uri.parse(joinUrl))
                .putExtra(CHAT, chatUrl)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }
}
