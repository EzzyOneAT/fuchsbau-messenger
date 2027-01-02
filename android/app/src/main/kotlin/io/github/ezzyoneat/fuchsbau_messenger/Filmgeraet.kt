package io.github.ezzyoneat.fuchsbau_messenger

import android.app.Activity
import android.app.ActivityManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import android.system.Os
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.FileDescriptor
import java.nio.ByteBuffer
import java.util.concurrent.Executors

/**
 * Holt fuer lib/filmgeraet.dart ein Video (Auswahl oder Kamera), liest daraus, zeigt Standbilder
 * und verkleinert es. Die App bekommt nur dieses eine Video und braucht keine
 * Erlaubnis fuer die Galerie.
 *
 * Auch ein aufgenommenes oder verkleinertes Video landet nie auf der Festplatte, sondern in einer
 * Datei, die es nur im Arbeitsspeicher gibt.
 */
object Filmgeraet {
    const val FRAGE = 9
    const val FILMEN = 10
    val ZU_VOLL get() =
        tr(
            "Dafür ist gerade zu wenig Arbeitsspeicher frei. Schließe andere Apps und " +
                "versuch es noch einmal.",
            "There isn't enough free memory for this right now. Close other apps and try " +
                "again.",
        )
    private const val MEHR_FREI = 300L * 1024 * 1024

    private lateinit var kanal: MethodChannel
    private val haupt = Handler(Looper.getMainLooper())

    // Lesen und Verkleinern dauert. Beides getrennt, und nie im Haupt-Thread.
    private val leser = Executors.newSingleThreadExecutor()
    private val werkstatt = Executors.newSingleThreadExecutor()

    private var frage: MethodChannel.Result? = null
    val wartet get() = frage != null
    private var gewaehlt: ParcelFileDescriptor? = null
    private var klein: FileDescriptor? = null
    private var arbeit: Verkleinerer? = null

    // Dafuer braucht es Dateien, die es nur im Arbeitsspeicher gibt.
    private val neuGenug get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.R

    fun anmelden(context: Context, bote: BinaryMessenger) {
        kanal = MethodChannel(bote, "fuchsbau/film")
        kanal.setMethodCallHandler { aufruf, antwort ->
            when (aufruf.method) {
                "waehlen" -> waehlen(antwort)
                "aufnehmen" -> aufnehmen(antwort)
                "lesen" -> lesen(aufruf, antwort) { gewaehlt?.fileDescriptor }
                "kleinLesen" -> lesen(aufruf, antwort) { klein }
                "standbild" -> standbild((aufruf.arguments as Number).toLong(), antwort)
                "verkleinern" -> verkleinern(context, aufruf, antwort)
                "abbrechen" -> {
                    arbeit?.abgebrochen = true
                    antwort.success(null)
                }
                "freigeben" -> {
                    freigeben()
                    antwort.success(null)
                }
                "abspielen" ->
                    FilmFenster.oeffnen((aufruf.arguments as Number).toLong(), kanal, antwort)
                "schliessen" -> {
                    FilmFenster.schliessen()
                    antwort.success(null)
                }
                else -> antwort.notImplemented()
            }
        }
    }

    private fun freigeben() {
        arbeit?.abgebrochen = true
        // Hinten anstellen: Vielleicht wird gerade noch daraus gelesen.
        werkstatt.execute {
            leser.execute {
                gewaehlt?.close()
                gewaehlt = null
                klein?.let { runCatching { Os.close(it) } }
                klein = null
            }
        }
    }

    private fun waehlen(antwort: MethodChannel.Result) {
        val fenster = Melder.fenster ?: return antwort.success(null)
        frage?.success(null) // Eine alte, nie beantwortete Frage
        frage = antwort
        val auswahl = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Intent(MediaStore.ACTION_PICK_IMAGES).setType("video/*")
        } else {
            Intent(Intent.ACTION_GET_CONTENT)
                .addCategory(Intent.CATEGORY_OPENABLE)
                .setType("video/*")
        }
        try {
            @Suppress("DEPRECATION")
            fenster.startActivityForResult(auswahl, FRAGE)
        } catch (_: ActivityNotFoundException) {
            frage = null
            antwort.error("keine_auswahl", tr(
                "Auf diesem Handy gibt es keine Videoauswahl.",
                "This phone has no video picker.",
            ), null)
        }
    }

    private fun aufnehmen(antwort: MethodChannel.Result) {
        val fenster = Melder.fenster ?: return antwort.success(null)
        if (!neuGenug) {
            return antwort.error(
                "zu_alt",
                tr(
                    "Videos aufnehmen geht in der App erst ab Android 11. Film mit deiner " +
                        "Kamera-App und wähle das Video dann aus.",
                    "Recording videos in the app needs Android 11 or newer. Film with your " +
                        "camera app and then choose the video.",
                ),
                null,
            )
        }
        frage?.success(null)
        frage = antwort
        @Suppress("DEPRECATION")
        fenster.startActivityForResult(Intent(fenster, FilmKamera::class.java), FILMEN)
    }

    /** Aus FilmKamera. Ab jetzt ist es dasselbe wie ein ausgewaehltes Video. */
    fun aufgenommen(datei: FileDescriptor) {
        val antwort = frage
        frage = null
        leser.execute {
            val laenge = runCatching {
                gewaehlt?.close()
                gewaehlt = if (antwort == null) null else ParcelFileDescriptor.dup(datei)
                Os.close(datei)
                gewaehlt?.statSize
            }.getOrNull() ?: 0L
            haupt.post {
                if (laenge > 0) {
                    antwort?.success(mapOf("laenge" to laenge, "verkleinerbar" to true))
                } else {
                    antwort?.error("aufnahme", tr(
                        "Die Aufnahme hat nicht geklappt.",
                        "The recording didn't work.",
                    ), null)
                }
            }
        }
    }

    fun nichtAufgenommen() {
        frage?.success(null)
        frage = null
    }

    fun genugPlatz(context: Context, bytes: Long): Boolean {
        val speicher = ActivityManager.MemoryInfo().also {
            context.getSystemService(ActivityManager::class.java).getMemoryInfo(it)
        }
        return speicher.availMem - speicher.threshold >= bytes + MEHR_FREI
    }

    fun ausgewaehlt(fenster: Activity, video: Uri?) {
        val antwort = frage ?: return
        frage = null
        if (video == null) return antwort.success(null)
        val inhalte = fenster.applicationContext.contentResolver
        leser.execute {
            val laenge = runCatching {
                gewaehlt?.close()
                gewaehlt = inhalte.openFileDescriptor(video, "r")
                // Manche Apps geben nur einen Datenstrom her. Darin kann man
                // nicht springen, und die Laenge ist -1.
                gewaehlt!!.statSize
            }.getOrDefault(-1L)
            haupt.post {
                if (laenge > 0) {
                    antwort.success(mapOf("laenge" to laenge, "verkleinerbar" to neuGenug))
                } else {
                    antwort.error(
                        "lesen",
                        tr(
                            "Das Video konnte nicht geöffnet werden. Liegt es nur in der " +
                                "Cloud? Dann lade es zuerst auf dein Handy.",
                            "The video couldn't be opened. Is it only in the cloud? Then " +
                                "download it to your phone first.",
                        ),
                        null,
                    )
                }
            }
        }
    }

    private fun lesen(aufruf: MethodCall, antwort: MethodChannel.Result, datei: () -> FileDescriptor?) {
        val (ab, anzahl) = (aufruf.arguments as List<*>).map { (it as Number).toLong() }
        leser.execute {
            val bytes = runCatching {
                val puffer = ByteBuffer.allocate(anzahl.toInt())
                val quelle = datei()!!
                while (puffer.hasRemaining()) {
                    // pread: laesst die Stelle in der Datei, wo sie ist.
                    if (Os.pread(quelle, puffer, ab + puffer.position()) <= 0) break
                }
                puffer.array().takeUnless { puffer.hasRemaining() }
            }.getOrNull()
            haupt.post { antwort.success(bytes) }
        }
    }

    private fun standbild(ms: Long, antwort: MethodChannel.Result) = leser.execute {
        val bytes = runCatching {
            val leser = MediaMetadataRetriever()
            try {
                leser.setDataSource(gewaehlt!!.fileDescriptor)
                val art = MediaMetadataRetriever.OPTION_CLOSEST_SYNC
                val bild = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                    leser.getScaledFrameAtTime(ms * 1000, art, 960, 960)
                } else {
                    leser.getFrameAtTime(ms * 1000, art)
                }
                ByteArrayOutputStream().also {
                    bild!!.compress(Bitmap.CompressFormat.JPEG, 80, it)
                }.toByteArray()
            } finally {
                leser.release()
            }
        }.onFailure { Log.w("Fuchsbau", "Standbild", it) }.getOrNull()
        haupt.post { antwort.success(bytes) }
    }

    private fun verkleinern(context: Context, aufruf: MethodCall, antwort: MethodChannel.Result) {
        fun zahl(name: String) = aufruf.argument<Number>(name)!!.toLong()
        val quelle = gewaehlt
        if (!neuGenug || quelle == null) {
            return antwort.error("zu_alt", tr(
                "Verkleinern geht erst ab Android 11.",
                "Shrinking needs Android 11 or newer.",
            ), null)
        }
        val bitrate = zahl("bitrate")
        val erwartet = bitrate / 8 * (zahl("bis") - zahl("von")) / 1_000_000
        if (!genugPlatz(context, erwartet)) return antwort.error("speicher", ZU_VOLL, null)
        val auftrag = Verkleinerer(
            quelle.fileDescriptor,
            breite = zahl("breite").toInt(),
            hoehe = zahl("hoehe").toInt(),
            bitrate = bitrate.toInt(),
            von = zahl("von"),
            bis = zahl("bis"),
        ) { wert -> haupt.post { kanal.invokeMethod("fortschritt", wert) } }
        arbeit = auftrag
        werkstatt.execute {
            val ergebnis = runCatching {
                klein?.let { Os.close(it) }
                klein = null
                val ziel = Os.memfd_create("film", 0)
                klein = ziel
                auftrag.laufen(ziel)
                Os.fstat(ziel).st_size
            }.onFailure { Log.w("Fuchsbau", "Verkleinern", it) }
            haupt.post {
                when {
                    auftrag.abgebrochen -> antwort.success(null)
                    ergebnis.isSuccess -> antwort.success(ergebnis.getOrNull())
                    else -> antwort.error(
                        "verkleinern",
                        tr(
                            "Dein Handy kann dieses Video nicht verkleinern. Kürzen geht " +
                                "aber.",
                            "Your phone can't shrink this video. But trimming works.",
                        ),
                        null,
                    )
                }
            }
        }
    }
}
