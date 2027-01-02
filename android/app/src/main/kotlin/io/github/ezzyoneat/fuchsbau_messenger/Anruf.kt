package io.github.ezzyoneat.fuchsbau_messenger

import android.annotation.SuppressLint
import android.app.Notification
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.media.Ringtone
import android.media.RingtoneManager
import android.media.audiofx.AcousticEchoCanceler
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.VibrationEffect
import android.os.Vibrator
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Klingeln und Sprechen fuer lib/anrufgeraet.dart. */
@SuppressLint("StaticFieldLeak") // Es ist der Context der App, nicht der eines Fensters.
object Anruf {
    const val RATE = 16000
    const val RAHMEN = 1280 // Bytes: 40 Millisekunden
    private const val MELDUNG = 4

    private lateinit var app: Context
    private lateinit var kanal: MethodChannel
    private val verwalter get() = app.getSystemService(AudioManager::class.java)

    @Suppress("DEPRECATION") // Der neue Weg geht erst ab Android 12.
    private val vibrator get() = app.getSystemService(Vibrator::class.java)

    private var klingel: Ringtone? = null
    private var freizeichen: AudioTrack? = null
    private var gespraech: Gespraech? = null
    private var vorrang: AudioFocusRequest? = null
    private var amOhr: PowerManager.WakeLock? = null // Bildschirm aus am Ohr
    private var laut = false

    private val art = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
        .build()

    fun anmelden(context: Context, bote: BinaryMessenger) {
        app = context
        kanal = MethodChannel(bote, "fuchsbau/anruf")
        kanal.setMethodCallHandler(::ausfuehren)
    }

    private fun ausfuehren(aufruf: MethodCall, antwort: MethodChannel.Result) {
        when (aufruf.method) {
            "erlauben" -> return Ton.mitErlaubnis(antwort) {
                // Schon jetzt, solange die App sicher im Vordergrund ist.
                app.startService(Intent(app, AnrufDienst::class.java))
                antwort.success(null)
            }
            "klingeln" -> klingeln(
                ton = aufruf.argument<ByteArray>("ton") != null,
                melden = aufruf.argument<Boolean>("melden") == true,
            )
            "freizeichen" -> tuten(aufruf.arguments as ByteArray)
            "ruhe" -> ruhe()
            "starten" -> try {
                ruhe()
                gespraech?.beenden()
                tonAn()
                gespraech = Gespraech(art) { kanal.invokeMethod("ton", it) }
            } catch (_: IllegalStateException) {
                return antwort.error("mikrofon", tr(
                    "Das Mikrofon ist gerade nicht verfügbar.",
                    "The microphone isn't available right now.",
                ), null)
            }
            "spielen" -> gespraech?.spielen(aufruf.arguments as ByteArray)
            "lautsprecher" -> {
                laut = aufruf.arguments == true
                tonAn()
            }
            "stopp" -> stopp()
            else -> return antwort.notImplemented()
        }
        antwort.success(null)
    }

    fun ablehnen(context: Context) {
        // Nach einem Absturz kann noch eine alte Meldung da sein.
        Melder.verwalter(context).cancel(MELDUNG)
        if (::kanal.isInitialized) kanal.invokeMethod("ablehnen", null)
    }

    // --- Klingeln -------------------------------------------------------

    private fun klingeln(ton: Boolean, melden: Boolean) {
        ruhe()
        if (melden && Melder.erlaubt(app)) melden()
        if (!ton) return
        val art = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
        klingel = RingtoneManager.getRingtone(app, Settings.System.DEFAULT_RINGTONE_URI)?.apply {
            audioAttributes = art
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) isLooping = true
            play() // Auf lautlos bleibt es still.
        }
        if (verwalter.ringerMode == AudioManager.RINGER_MODE_SILENT) return
        val takt = longArrayOf(0, 800, 1200)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            vibrator?.vibrate(VibrationEffect.createWaveform(takt, 0), art)
        } else {
            @Suppress("DEPRECATION")
            vibrator?.vibrate(takt, 0, art)
        }
    }

    /** Ohne Namen, denn das steht auch auf dem Sperrbildschirm. */
    private fun melden() {
        val nein = PendingIntent.getBroadcast(
            app, 0, Intent(app, AnrufAblehnen::class.java), PendingIntent.FLAG_IMMUTABLE,
        )
        Melder.verwalter(app).notify(
            MELDUNG,
            Melder.bauen(app, Melder.KANAL_ANRUF)
                .setContentTitle(tr("Eingehender Anruf", "Incoming call"))
                .setContentText(tr("Antippen zum Annehmen", "Tap to answer"))
                .setCategory(Notification.CATEGORY_CALL)
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setOngoing(true)
                .addAction(Notification.Action.Builder(null, tr("Ablehnen", "Decline"), nein).build())
                .build(),
        )
    }

    private fun tuten(wav: ByteArray) {
        ruhe()
        tonAn()
        val bytes = wav.size - 44 // ohne den Kopf der WAV-Datei
        freizeichen = AudioTrack(
            AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION_SIGNALLING)
                .build(),
            format(AudioFormat.CHANNEL_OUT_MONO),
            bytes,
            AudioTrack.MODE_STATIC,
            AudioManager.AUDIO_SESSION_ID_GENERATE,
        ).apply {
            write(wav, 44, bytes)
            setLoopPoints(0, bytes / 2, -1)
            play()
        }
    }

    private fun ruhe() {
        klingel?.stop()
        klingel = null
        vibrator?.cancel()
        freizeichen?.release()
        freizeichen = null
        Melder.verwalter(app).cancel(MELDUNG)
    }

    // --- Sprechen -------------------------------------------------------

    fun format(kanaele: Int): AudioFormat = AudioFormat.Builder()
        .setSampleRate(RATE)
        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
        .setChannelMask(kanaele)
        .build()

    /** Schaltet das Handy auf Telefonieren, am Ohr oder ueber den Lautsprecher. */
    private fun tonAn() {
        verwalter.mode = AudioManager.MODE_IN_COMMUNICATION
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val wunsch = if (laut) {
                listOf(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER)
            } else {
                listOf(
                    AudioDeviceInfo.TYPE_BLE_HEADSET,
                    AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
                    AudioDeviceInfo.TYPE_WIRED_HEADSET,
                    AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
                    AudioDeviceInfo.TYPE_USB_HEADSET,
                    AudioDeviceInfo.TYPE_BUILTIN_EARPIECE,
                )
            }
            val da = verwalter.availableCommunicationDevices
            wunsch.firstNotNullOfOrNull { typ -> da.find { it.type == typ } }
                ?.let { verwalter.setCommunicationDevice(it) }
        } else {
            @Suppress("DEPRECATION")
            verwalter.isSpeakerphoneOn = laut
        }
        // Musik anderer Apps macht so lange Pause.
        if (vorrang == null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            vorrang = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
                .setAudioAttributes(art)
                .build()
                .also { verwalter.requestAudioFocus(it) }
        }
        ohrSchalter(!laut)
    }

    @SuppressLint("WakelockTimeout") // stopp() gibt ihn immer frei.
    private fun ohrSchalter(an: Boolean) {
        val art = PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK
        val strom = app.getSystemService(PowerManager::class.java)
        if (an && amOhr == null && strom.isWakeLockLevelSupported(art)) {
            amOhr = strom.newWakeLock(art, "fuchsbau:anruf").apply { acquire() }
        } else if (!an) {
            amOhr?.release()
            amOhr = null
        }
    }

    private fun stopp() {
        ruhe()
        gespraech?.beenden()
        gespraech = null
        laut = false
        ohrSchalter(false)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            vorrang?.let { verwalter.abandonAudioFocusRequest(it) }
            vorrang = null
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            verwalter.clearCommunicationDevice()
        } else {
            @Suppress("DEPRECATION")
            verwalter.isSpeakerphoneOn = false
        }
        verwalter.mode = AudioManager.MODE_NORMAL
        app.stopService(Intent(app, AnrufDienst::class.java))
    }
}

/** Mikrofon und Lautsprecher ab dem Erzeugen, bis [beenden] aufgerufen wird. */
private class Gespraech(art: AudioAttributes, private val aufgenommen: (ByteArray) -> Unit) {
    @SuppressLint("MissingPermission") // Prueft Ton.mitErlaubnis().
    private val mikrofon = AudioRecord(
        MediaRecorder.AudioSource.VOICE_COMMUNICATION,
        Anruf.RATE,
        AudioFormat.CHANNEL_IN_MONO,
        AudioFormat.ENCODING_PCM_16BIT,
        maxOf(
            AudioRecord.getMinBufferSize(
                Anruf.RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT,
            ),
            Anruf.RAHMEN * 4,
        ),
    )
    private val lautsprecher = AudioTrack(
        art,
        Anruf.format(AudioFormat.CHANNEL_OUT_MONO),
        maxOf(
            AudioTrack.getMinBufferSize(
                Anruf.RATE, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT,
            ),
            Anruf.RAHMEN * 2,
        ),
        AudioTrack.MODE_STREAM,
        AudioManager.AUDIO_SESSION_ID_GENERATE,
    )
    private val echo: AcousticEchoCanceler?
    private val haupt = Handler(Looper.getMainLooper())
    private val wartend = ArrayDeque<ByteArray>()

    @Volatile private var laeuft = true

    init {
        try {
            check(mikrofon.state == AudioRecord.STATE_INITIALIZED) { "Mikrofon" }
            mikrofon.startRecording()
            check(mikrofon.recordingState == AudioRecord.RECORDSTATE_RECORDING) { "Mikrofon" }
        } catch (fehler: IllegalStateException) {
            mikrofon.release()
            lautsprecher.release()
            throw fehler
        }
        // Sonst hoert sich der andere selbst. Kann nicht jedes Geraet.
        echo = AcousticEchoCanceler.create(mikrofon.audioSessionId)?.apply { enabled = true }
        Thread(::zuhoeren).start()
        Thread(::abspielen).start()
    }

    private fun zuhoeren() {
        while (laeuft) {
            val rahmen = ByteArray(Anruf.RAHMEN)
            if (mikrofon.read(rahmen, 0, rahmen.size) != rahmen.size) break
            haupt.post { if (laeuft) aufgenommen(rahmen) }
        }
        echo?.release()
        mikrofon.stop()
        mikrofon.release()
    }

    fun spielen(rahmen: ByteArray) {
        synchronized(wartend) {
            wartend.add(rahmen)
            // Nach einer Stockung kommt alles auf einmal. Dann das Alte weglassen,
            // sonst spraeche man ab jetzt immer mit Verspaetung.
            if (wartend.size > HOECHSTENS) while (wartend.size > VORRAT) wartend.removeFirst()
        }
    }

    private fun abspielen() {
        val stille = ByteArray(Anruf.RAHMEN)
        var sammeln = true // Erst ein kleiner Vorrat, damit es nicht ruckelt.
        lautsprecher.play()
        while (laeuft) {
            val rahmen = synchronized(wartend) {
                if (wartend.size >= VORRAT) sammeln = false
                if (wartend.isEmpty()) sammeln = true
                if (sammeln) null else wartend.removeFirst()
            }
            // Wartet hier, bis wieder Platz ist: Das gibt den Takt vor.
            if (lautsprecher.write(rahmen ?: stille, 0, stille.size) < 0) break
        }
        lautsprecher.release()
    }

    /** Beide Faeden raeumen selbst auf. Warten wuerde das Fenster anhalten. */
    fun beenden() {
        laeuft = false
    }

    private companion object {
        const val VORRAT = 3 // Rahmen: 120 Millisekunden
        const val HOECHSTENS = 10
    }
}
