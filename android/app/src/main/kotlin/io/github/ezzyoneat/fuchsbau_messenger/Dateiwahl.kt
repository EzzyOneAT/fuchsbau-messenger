package io.github.ezzyoneat.fuchsbau_messenger

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Speichert und oeffnet Sicherungen und Dokumente fuer lib/dateiwahl.dart.
 * Android zeigt dafuer sein eigenes Fenster. Die App braucht keine Erlaubnis
 * und bekommt nur die eine Datei, die der Nutzer aussucht.
 */
object Dateiwahl {
    const val SPEICHERN = 6
    const val OEFFNEN = 7
    private const val HOECHSTENS = 20 * 1024 * 1024
    private val ARTEN = mapOf(
        "pdf" to "application/pdf",
        "docx" to "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "xlsx" to "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
    )

    private var frage: MethodChannel.Result? = null
    private var inhalt: ByteArray? = null

    fun anmelden(bote: BinaryMessenger) {
        MethodChannel(bote, "fuchsbau/datei").setMethodCallHandler { aufruf, antwort ->
            when (aufruf.method) {
                "speichern" -> {
                    inhalt = aufruf.argument("inhalt")
                    fragen(
                        SPEICHERN,
                        Intent(Intent.ACTION_CREATE_DOCUMENT)
                            .setType(ARTEN[aufruf.argument<String>("endung") ?: ""] ?: "application/octet-stream")
                            .putExtra(Intent.EXTRA_TITLE, aufruf.argument<String>("name")),
                        antwort,
                    )
                }
                // Alle Arten: Fuer die eigene Endung kennt Android keine, und
                // manche Apps geben auch bei einem PDF keine an.
                "oeffnen" ->
                    fragen(OEFFNEN, Intent(Intent.ACTION_OPEN_DOCUMENT).setType("*/*"), antwort)
                else -> antwort.notImplemented()
            }
        }
    }

    private fun fragen(nummer: Int, was: Intent, antwort: MethodChannel.Result) {
        frage?.success(null) // Eine alte, nie beantwortete Frage
        frage = antwort
        try {
            @Suppress("DEPRECATION")
            Melder.fenster?.startActivityForResult(
                was.addCategory(Intent.CATEGORY_OPENABLE), nummer,
            ) ?: beantworten(null)
        } catch (fehler: ActivityNotFoundException) {
            beantworten(Result.failure<Any>(fehler))
        }
    }

    fun ausgesucht(fenster: Activity, nummer: Int, datei: Uri?) {
        val daten = inhalt
        inhalt = null
        if (datei == null) return beantworten(null)
        val dateien = fenster.applicationContext.contentResolver
        // Der Ort kann im Internet liegen. Darum nicht im Haupt-Thread.
        Thread {
            val ergebnis = runCatching<Any> {
                if (nummer == SPEICHERN) {
                    // "wt": Eine laengere alte Datei wird vorher geleert.
                    dateien.openOutputStream(datei, "wt")!!.use { it.write(daten!!) }
                    true
                } else {
                    mapOf(
                        "name" to name(dateien, datei),
                        "inhalt" to
                            dateien.openInputStream(datei)!!.use { Bildwahl.lesen(it, HOECHSTENS)!! },
                    )
                }
            }
            fenster.runOnUiThread { beantworten(ergebnis) }
        }.start()
    }

    private fun name(dateien: ContentResolver, datei: Uri): String =
        dateien.query(datei, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { if (it.moveToFirst()) it.getString(0) else null } ?: ""

    private fun beantworten(ergebnis: Result<Any>?) {
        val antwort = frage ?: return
        frage = null
        if (ergebnis?.isFailure == true) {
            antwort.error("datei", null, null)
        } else {
            antwort.success(ergebnis?.getOrNull())
        }
    }
}
