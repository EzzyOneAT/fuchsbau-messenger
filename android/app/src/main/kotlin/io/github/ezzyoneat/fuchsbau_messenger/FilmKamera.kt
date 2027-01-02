package io.github.ezzyoneat.fuchsbau_messenger

import android.Manifest
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.params.StreamConfigurationMap
import android.media.MediaCodec
import android.media.MediaRecorder
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.system.Os
import android.util.Log
import android.util.Size
import android.view.Surface
import androidx.annotation.RequiresApi
import java.io.FileDescriptor

/**
 * Nimmt ein Video fuer Filmgeraet.kt auf, in Full HD und H.264, damit es jedes
 * Geraet abspielt. Es liegt nur im Arbeitsspeicher: Die Galerie, andere Apps und
 * Cloud-Sicherungen bekommen es nie zu sehen.
 *
 * Das Mikrofon ist nur an, solange die Aufnahme laeuft.
 */
@RequiresApi(Build.VERSION_CODES.R) // vorher gibt es keine Datei im Arbeitsspeicher
class FilmKamera : KnopfFenster() {
    /** Eine laufende Aufnahme. */
    private class Aufnahme(val rekorder: MediaRecorder, val datei: FileDescriptor) {
        val seit = SystemClock.elapsedRealtime()
        val dauer get() = SystemClock.elapsedRealtime() - seit
    }

    private var aufnahme: Aufnahme? = null
    private val uhr = Handler(Looper.getMainLooper())
    private var problem = "" // steht da, sobald die Kamera wieder laeuft

    override val zweck = tr("Video aufnehmen", "Record video")
    override val gefragt get() = Filmgeraet.wartet
    override val erlaubnisse = arrayOf(Manifest.permission.CAMERA, Manifest.permission.RECORD_AUDIO)
    override val vorlage = CameraDevice.TEMPLATE_RECORD
    override val ohneErlaubnis = tr(
        "Ohne die Erlaubnis für Kamera und Mikrofon geht das nicht. Du kannst aber ein " +
            "fertiges Video schicken.",
        "This doesn't work without permission to use the camera and microphone. But you can " +
            "send an existing video.",
    )

    override fun zielBauen(formate: StreamConfigurationMap): Ziel? {
        val groesse = formate.getOutputSizes(MediaRecorder::class.java)
            ?.filter { it.width <= 1920 && it.height <= 1080 }
            ?.maxByOrNull { it.width * it.height } ?: return null
        val flaeche = MediaCodec.createPersistentInputSurface()
        // Einmal zur Probe: Erst dabei erfaehrt die Flaeche, wie gross sie ist.
        val probe = Os.memfd_create("probe", 0)
        try {
            val rekorder = neuerRekorder(flaeche, groesse, probe, mitTon = false)
            try {
                rekorder.prepare()
            } finally {
                rekorder.release()
            }
        } catch (fehler: Exception) {
            Log.w("Fuchsbau", "Videokamera", fehler)
            flaeche.release()
            return null
        } finally {
            Os.close(probe)
        }
        return Ziel(flaeche, groesse) { flaeche.release() }
    }

    private fun neuerRekorder(
        flaeche: Surface,
        groesse: Size,
        datei: FileDescriptor,
        mitTon: Boolean,
    ): MediaRecorder {
        @Suppress("DEPRECATION") // Den neuen Weg gibt es erst ab Android 12.
        val neu =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) MediaRecorder(this) else MediaRecorder()
        return neu.apply {
            if (mitTon) setAudioSource(MediaRecorder.AudioSource.CAMCORDER)
            setVideoSource(MediaRecorder.VideoSource.SURFACE)
            setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            setOutputFile(datei)
            setVideoSize(groesse.width, groesse.height)
            setVideoFrameRate(30)
            setVideoEncodingBitRate(BITRATE)
            setVideoEncoder(MediaRecorder.VideoEncoder.H264)
            if (mitTon) {
                setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
                setAudioSamplingRate(48_000)
                setAudioChannels(2)
                setAudioEncodingBitRate(TON)
            }
            setInputSurface(flaeche)
            setMaxFileSize(HOECHSTENS)
        }
    }

    override fun ergaenzen(auftrag: CaptureRequest.Builder, ziel: Ziel) {
        super.ergaenzen(auftrag, ziel)
        if (aufnahme != null) auftrag.addTarget(ziel.flaeche)
        val kann = daten ?: return
        // Bei wenig Licht darf es etwas langsamer werden, dafuer heller.
        kann[CameraCharacteristics.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES]
            ?.filter { it.upper == 30 && it.lower >= 15 }?.minByOrNull { it.lower }
            ?.let { auftrag.set(CaptureRequest.CONTROL_AE_TARGET_FPS_RANGE, it) }
        val scharf = CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_VIDEO
        if (kann[CameraCharacteristics.CONTROL_AF_AVAILABLE_MODES]?.contains(scharf) == true) {
            auftrag.set(CaptureRequest.CONTROL_AF_MODE, scharf)
        }
        val ruhig = CaptureRequest.CONTROL_VIDEO_STABILIZATION_MODE_ON
        if (kann[CameraCharacteristics.CONTROL_AVAILABLE_VIDEO_STABILIZATION_MODES]
                ?.contains(ruhig) == true
        ) {
            auftrag.set(CaptureRequest.CONTROL_VIDEO_STABILIZATION_MODE, ruhig)
        }
    }

    override fun bereit() {
        super.bereit()
        hinweis.text = problem
        // Beim Wenden muesste man die Aufnahme unterbrechen.
        if (aufnahme != null) bedienbar(wenden, false)
    }

    override fun ausloesen() {
        val jetzt = aufnahme ?: return beginnen()
        // Ein versehentlicher Doppeltipp soll sie nicht gleich wieder beenden.
        if (jetzt.dauer >= KUERZESTENS) schliessen()
    }

    private fun beginnen() {
        val z = ziel ?: return
        if (sitzung == null) return
        problem = ""
        if (!Filmgeraet.genugPlatz(this, HOECHSTENS)) {
            hinweis.text = Filmgeraet.ZU_VOLL
            return
        }
        val datei = Os.memfd_create("aufnahme", 0)
        val rekorder = neuerRekorder(z.flaeche, z.groesse, datei, mitTon = true)
        val neu = Aufnahme(rekorder, datei)
        try {
            rekorder.setOrientationHint(aufrecht)
            rekorder.setOnInfoListener { _, was, _ ->
                if (was == MediaRecorder.MEDIA_RECORDER_INFO_MAX_FILESIZE_REACHED) schliessen()
            }
            rekorder.setOnErrorListener { _, _, _ -> schliessen() }
            rekorder.prepare()
            aufnahme = neu
            zeigen() // ab jetzt auch in die Aufnahme
            rekorder.start()
        } catch (fehler: Exception) {
            Log.w("Fuchsbau", "Videoaufnahme", fehler)
            aufnahme = neu
            return schliessen()
        }
        ausloeserZeigen(ROT, tr("Aufnahme beenden", "Stop recording"))
        bereit()
        ticken()
    }

    private fun ticken() {
        val s = (aufnahme ?: return).dauer / 1000
        val rest = (HOECHSTENS * 8 / (BITRATE + TON) - s).coerceAtLeast(0)
        val text = tr("● ${zeit(s)}   noch etwa ${zeit(rest)}", "● ${zeit(s)}   about ${zeit(rest)} left")
        if (hinweis.text.toString() != text) hinweis.text = text
        uhr.postDelayed(::ticken, 250)
    }

    private fun zeit(s: Long) = "${s / 60}:${(s % 60).toString().padStart(2, '0')}"

    /**
     * Beendet die Aufnahme, aber erst, wenn die Kamera zu ist: Sonst schickt sie
     * weiter Bilder, die niemand mehr abholt, und haengt.
     *
     * Zurueck heisst: doch nicht. Kommt aber nur etwas dazwischen, zum Beispiel
     * ein Anruf, bleibt das bisher Gefilmte erhalten.
     */
    override fun beimSchliessen(): () -> Unit {
        val a = aufnahme ?: return {}
        aufnahme = null
        uhr.removeCallbacksAndMessages(null)
        sperren()
        hinweis.text = tr("Einen Moment …", "One moment …")
        val behalten = !isFinishing
        return {
            val ok = runCatching { a.rekorder.stop() }.isSuccess // dauert etwas
            a.rekorder.release()
            uhr.post {
                if (ok && behalten) {
                    Filmgeraet.aufgenommen(a.datei)
                    finish()
                } else {
                    Os.close(a.datei)
                    wiederVonVorne()
                }
            }
        }
    }

    private fun wiederVonVorne() {
        if (isFinishing) return
        ausloeserZeigen(WEISS, zweck)
        problem = tr(
            "Die Aufnahme hat nicht geklappt. Versuch es noch einmal.",
            "The recording didn't work. Try again.",
        )
        starten()
    }

    private companion object {
        const val HOECHSTENS = 195L * 1000 * 1000 // Bytes, verschicken kann man 200 MB
        const val BITRATE = 12_000_000
        const val TON = 192_000
        const val KUERZESTENS = 1000 // Millisekunden
        const val ROT = 0xFFE53935.toInt()
    }
}
