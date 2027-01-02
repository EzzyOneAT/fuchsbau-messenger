package io.github.ezzyoneat.fuchsbau_messenger

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.os.Build
import android.os.SystemClock
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import kotlin.math.abs

/**
 * Mikrofon und Lautsprecher fuer lib/tongeraet.dart. Der Ton bleibt im
 * Arbeitsspeicher und wird nie in eine Datei geschrieben.
 */
object Ton {
    const val FRAGE = 3
    const val RATE = 48000
    const val LAENGSTENS = RATE * 2 * 60 * 5 // 5 Minuten

    private var frage: MethodChannel.Result? = null
    private var danach: () -> Unit = {}
    private var aufnahme: Aufnahme? = null
    private var wiedergabe: Wiedergabe? = null

    fun anmelden(context: Context, bote: BinaryMessenger) {
        MethodChannel(bote, "fuchsbau/ton").setMethodCallHandler { aufruf, antwort ->
            when (aufruf.method) {
                "aufnehmen" -> mitErlaubnis(antwort) { starten(antwort) }
                "stand" -> antwort.success(aufnahme?.let { listOf(it.laenge, it.pegel) })
                "stopp" -> {
                    antwort.success(aufnahme?.beenden())
                    aufnahme = null
                }
                "verwerfen" -> {
                    aufnahme?.beenden()
                    aufnahme = null
                    antwort.success(null)
                }
                "abspielen" -> {
                    wiedergabe?.beenden()
                    wiedergabe = Wiedergabe(context, aufruf.arguments as ByteArray)
                    antwort.success(null)
                }
                "stelle" -> antwort.success(wiedergabe?.stelle())
                "anhalten" -> {
                    wiedergabe?.beenden()
                    wiedergabe = null
                    antwort.success(null)
                }
                else -> antwort.notImplemented()
            }
        }
    }

    private fun erlaubt(context: Context) =
        context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED

    /** Fragt, wenn noetig, nach dem Mikrofon. [dann] laeuft nur bei einem Ja. */
    fun mitErlaubnis(antwort: MethodChannel.Result, dann: () -> Unit) {
        val fenster = Melder.fenster
        if (fenster == null) {
            // Ohne sichtbare App wird niemals aufgenommen.
            antwort.error("fenster", tr(
                "Die App ist nicht im Vordergrund.",
                "The app is not in the foreground.",
            ), null)
        } else if (erlaubt(fenster)) {
            dann()
        } else {
            frage?.error("abgebrochen", "Abgebrochen.", null)
            frage = antwort
            danach = dann
            fenster.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), FRAGE)
        }
    }

    fun erlaubnisBeantwortet(fenster: Activity) {
        val antwort = frage ?: return
        frage = null
        if (erlaubt(fenster)) {
            danach()
        } else {
            antwort.error(
                "erlaubnis",
                tr(
                    "Ohne Erlaubnis für das Mikrofon geht das nicht. Du kannst sie in den " +
                        "Android-Einstellungen geben.",
                    "This doesn't work without permission to use the microphone. You can " +
                        "grant it in the Android settings.",
                ),
                null,
            )
        }
    }

    private fun starten(antwort: MethodChannel.Result) {
        aufnahme?.beenden()
        aufnahme = null
        try {
            aufnahme = Aufnahme()
            antwort.success(null)
        } catch (_: IllegalStateException) {
            antwort.error("mikrofon", tr(
                "Das Mikrofon ist gerade nicht verfügbar.",
                "The microphone isn't available right now.",
            ), null)
        }
    }
}

/** Nimmt ab dem Erzeugen auf, bis [beenden] aufgerufen wird. */
private class Aufnahme {
    @SuppressLint("MissingPermission") // Prueft Ton.aufnehmen().
    private val mikrofon = AudioRecord(
        MediaRecorder.AudioSource.MIC,
        Ton.RATE,
        AudioFormat.CHANNEL_IN_MONO,
        AudioFormat.ENCODING_PCM_16BIT,
        maxOf(
            AudioRecord.getMinBufferSize(
                Ton.RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT,
            ),
            Ton.RATE / 2,
        ),
    )
    private val daten = ByteArrayOutputStream(Ton.RATE * 2 * 10)

    @Volatile private var laeuft = true

    @Volatile var laenge = 0
        private set

    @Volatile var pegel = 0
        private set

    private val faden: Thread

    init {
        try {
            check(mikrofon.state == AudioRecord.STATE_INITIALIZED) { "Mikrofon" }
            mikrofon.startRecording()
            check(mikrofon.recordingState == AudioRecord.RECORDSTATE_RECORDING) { "Mikrofon" }
        } catch (fehler: IllegalStateException) {
            mikrofon.release()
            throw fehler
        }
        faden = Thread(::lesen).apply { start() }
    }

    private fun lesen() {
        val puffer = ByteArray(Ton.RATE * 2 / 20) // 50 Millisekunden
        while (laeuft && laenge < Ton.LAENGSTENS) {
            val platz = minOf(puffer.size, Ton.LAENGSTENS - laenge)
            val anzahl = mikrofon.read(puffer, 0, platz) and 1.inv()
            if (anzahl <= 0) break
            daten.write(puffer, 0, anzahl)
            var lauteste = 0
            for (i in 0 until anzahl step 2) {
                val wert = (puffer[i + 1].toInt() shl 8) or (puffer[i].toInt() and 0xFF)
                lauteste = maxOf(lauteste, abs(wert))
            }
            pegel = lauteste
            laenge += anzahl
        }
        // Mikrofon sofort frei, auch wenn die 5 Minuten voll sind.
        mikrofon.stop()
        mikrofon.release()
    }

    fun beenden(): ByteArray {
        laeuft = false
        faden.join()
        return daten.toByteArray()
    }
}

/** Spielt ab dem Erzeugen ab, bis zum Ende oder bis [beenden]. */
private class Wiedergabe(context: Context, private val ton: ByteArray) {
    private val verwalter = context.getSystemService(AudioManager::class.java)
    private val art = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA)
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
        .build()

    // Musik und Videos anderer Apps machen so lange Pause.
    private val vorrang = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
        AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
            .setAudioAttributes(art)
            .build()
            .also { verwalter.requestAudioFocus(it) }
    } else {
        null
    }

    private val lautsprecher = AudioTrack(
        art,
        AudioFormat.Builder()
            .setSampleRate(Ton.RATE)
            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
            .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
            .build(),
        Ton.RATE / 2,
        AudioTrack.MODE_STREAM,
        AudioManager.AUDIO_SESSION_ID_GENERATE,
    )

    @Volatile private var laeuft = true

    @Volatile private var gehoert = 0

    private val faden = Thread(::spielen).apply { start() }

    private fun spielen() {
        lautsprecher.play()
        var geschrieben = 0
        val block = Ton.RATE / 10 // 50 Millisekunden
        while (laeuft && geschrieben < ton.size) {
            val anzahl = lautsprecher.write(ton, geschrieben, minOf(block, ton.size - geschrieben))
            if (anzahl <= 0) break
            geschrieben += anzahl
            gehoert = lautsprecher.playbackHeadPosition * 2
        }
        if (laeuft) {
            // Spielt den Rest im Puffer zu Ende. Android nennt die Stelle ab
            // hier nicht mehr, darum zaehlt die Uhr weiter.
            lautsprecher.stop()
            val vorher = gehoert
            val beginn = SystemClock.elapsedRealtime()
            while (laeuft && gehoert < geschrieben) {
                Thread.sleep(25)
                val millis = (SystemClock.elapsedRealtime() - beginn).toInt()
                gehoert = minOf(geschrieben, vorher + millis * (Ton.RATE * 2 / 1000))
            }
        }
        if (!laeuft) {
            lautsprecher.pause()
            lautsprecher.flush()
        }
        lautsprecher.release()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            vorrang?.let { verwalter.abandonAudioFocusRequest(it) }
        }
        laeuft = false
    }

    /** Gehoerte Bytes, oder null am Ende. */
    fun stelle(): Int? = if (laeuft) gehoert else null

    fun beenden() {
        laeuft = false
        faden.join()
    }
}
