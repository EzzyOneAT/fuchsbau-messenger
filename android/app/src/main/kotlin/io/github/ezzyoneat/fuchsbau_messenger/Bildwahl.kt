package io.github.ezzyoneat.fuchsbau_messenger

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.InputStream

/**
 * Oeffnet die Bildauswahl von Android oder das Kamerafenster der App. Die App
 * bekommt nur das eine Bild, das der Nutzer antippt oder macht, und braucht
 * keine Erlaubnis fuer die Galerie. Es geht nur durch den Arbeitsspeicher und
 * wird nie zwischengespeichert.
 */
object Bildwahl {
    const val FRAGE = 2
    const val FOTO = 8
    private const val HOECHSTENS = 60 * 1024 * 1024

    private var frage: MethodChannel.Result? = null
    val wartet get() = frage != null

    fun anmelden(bote: BinaryMessenger) {
        MethodChannel(bote, "fuchsbau/bilder").setMethodCallHandler { aufruf, antwort ->
            val fenster = Melder.fenster
            when {
                aufruf.method !in listOf("waehlen", "aufnehmen") -> antwort.notImplemented()
                fenster == null -> antwort.success(null)
                else -> {
                    beantworten(null) // Eine alte, nie beantwortete Frage
                    frage = antwort
                    if (aufruf.method == "waehlen") waehlen(fenster) else fotografieren(fenster)
                }
            }
        }
    }

    /** Auch fuer FotoFenster: null heisst, der Nutzer will doch nicht. */
    fun beantworten(bild: ByteArray?) {
        frage?.success(bild)
        frage = null
    }

    @Suppress("DEPRECATION")
    private fun fotografieren(fenster: Activity) =
        fenster.startActivityForResult(Intent(fenster, FotoFenster::class.java), FOTO)

    private fun waehlen(fenster: Activity) {
        val auswahl = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Intent(MediaStore.ACTION_PICK_IMAGES).setType("image/*")
        } else {
            Intent(Intent.ACTION_GET_CONTENT)
                .addCategory(Intent.CATEGORY_OPENABLE)
                .setType("image/*")
        }
        try {
            @Suppress("DEPRECATION")
            fenster.startActivityForResult(auswahl, FRAGE)
        } catch (_: ActivityNotFoundException) {
            frage?.error("keine_auswahl", tr(
                "Auf diesem Handy gibt es keine Bildauswahl.",
                "This phone has no picture picker.",
            ), null)
            frage = null
        }
    }

    fun ausgewaehlt(fenster: Activity, bild: Uri?) {
        val antwort = frage ?: return
        frage = null
        if (bild == null) {
            antwort.success(null)
            return
        }
        // Lesen kann dauern, darum nicht im Haupt-Thread.
        val inhalte = fenster.applicationContext.contentResolver
        Thread {
            val ergebnis = runCatching {
                inhalte.openInputStream(bild)!!.use { lesen(it, HOECHSTENS) }
            }
            fenster.runOnUiThread {
                val bytes = ergebnis.getOrNull()
                when {
                    ergebnis.isFailure -> antwort.error(
                        "lesen", tr(
                            "Das Bild konnte nicht geöffnet werden.",
                            "The picture couldn't be opened.",
                        ), null,
                    )
                    bytes == null -> antwort.error(
                        "gross", tr("Das Bild ist größer als 50 MB.", "The picture is larger than 50 MB."), null,
                    )
                    else -> antwort.success(bytes)
                }
            }
        }.start()
    }

    /** null, wenn es zu gross ist. */
    fun lesen(quelle: InputStream, hoechstens: Int): ByteArray? {
        val ziel = java.io.ByteArrayOutputStream(maxOf(quelle.available(), 64 * 1024))
        val puffer = ByteArray(64 * 1024)
        while (true) {
            val anzahl = quelle.read(puffer)
            if (anzahl < 0) return ziel.toByteArray()
            if (ziel.size() + anzahl > hoechstens) return null
            ziel.write(puffer, 0, anzahl)
        }
    }
}
