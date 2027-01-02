package io.github.ezzyoneat.fuchsbau_messenger

import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

/** Waehlt den Text in der Sprache der App. */
fun tr(deutsch: String, englisch: String) = if (Sprache.englisch) englisch else deutsch

/**
 * Welche Sprache gilt, entscheidet lib/geraetesprache.dart. Android merkt es
 * sich, denn manche Meldung erscheint, bevor der Flutter-Teil laeuft.
 */
object Sprache {
    private const val ENGLISCH = "englisch"

    var englisch = Locale.getDefault().language != "de"
        private set

    private fun ablage(context: Context) =
        context.getSharedPreferences("sprache", Context.MODE_PRIVATE)

    fun laden(context: Context) {
        englisch = ablage(context).getBoolean(ENGLISCH, englisch)
    }

    fun anmelden(app: Context, bote: BinaryMessenger) {
        MethodChannel(bote, "fuchsbau/sprache").setMethodCallHandler { aufruf, antwort ->
            if (aufruf.method != ENGLISCH) return@setMethodCallHandler antwort.notImplemented()
            val neu = aufruf.arguments == true
            ablage(app).edit().putBoolean(ENGLISCH, neu).apply()
            if (neu != englisch) {
                englisch = neu
                // Die Dauermeldung steht sonst noch in der alten Sprache da.
                if (VerbindungsDienst.laeuft) Melder.starten(app)
            }
            antwort.success(null)
        }
    }
}
