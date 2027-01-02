package io.github.ezzyoneat.fuchsbau_messenger

import android.graphics.SurfaceTexture
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLExt
import android.opengl.EGLSurface
import android.opengl.GLES11Ext
import android.opengl.GLES20
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.view.Surface
import androidx.annotation.RequiresApi
import java.io.FileDescriptor
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.Semaphore
import java.util.concurrent.TimeUnit

/**
 * Komprimiert die Bilder eines Videos neu: auspacken, auf der Grafikkarte
 * kleiner zeichnen, als H.264 wieder einpacken. Aus HDR werden dabei normale
 * Farben. Der Ton bleibt weg, den uebernimmt lib/mp4.dart unveraendert.
 *
 * Alles macht Android selbst, es kommt keine fremde Bibliothek dazu.
 */
@RequiresApi(Build.VERSION_CODES.R)
class Verkleinerer(
    private val quelle: FileDescriptor,
    private val breite: Int,
    private val hoehe: Int,
    private val bitrate: Int,
    private val von: Long, // Mikrosekunden
    private val bis: Long,
    private val fortschritt: (Double) -> Unit,
) {
    @Volatile
    var abgebrochen = false

    private val aufraeumen = ArrayDeque<() -> Unit>()
    private var gezeigt = 0

    fun laufen(ziel: FileDescriptor) {
        try {
            umwandeln(ziel)
        } finally {
            while (aufraeumen.isNotEmpty()) runCatching(aufraeumen.removeLast())
        }
    }

    private fun umwandeln(ziel: FileDescriptor) {
        val leser = MediaExtractor().also { aufraeumen += it::release }
        leser.setDataSource(quelle)
        val spur = (0 until leser.trackCount).first {
            leser.getTrackFormat(it).getString(MediaFormat.KEY_MIME)!!.startsWith("video/")
        }
        leser.selectTrack(spur)
        leser.seekTo(von, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
        val alt = leser.getTrackFormat(spur)
        val drehung = alt.zahl(MediaFormat.KEY_ROTATION) ?: 0
        alt.setInteger(MediaFormat.KEY_ROTATION, 0) // Das merkt sich die neue Datei.

        val einpacker = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
            .also { aufraeumen += it::release }
        einpacker.configure(
            MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, breite, hoehe).apply {
                setInteger(
                    MediaFormat.KEY_COLOR_FORMAT,
                    MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface,
                )
                setInteger(MediaFormat.KEY_BIT_RATE, bitrate)
                setInteger(MediaFormat.KEY_FRAME_RATE, 30) // nur ein Richtwert
                setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
                setInteger(MediaFormat.KEY_COLOR_STANDARD, MediaFormat.COLOR_STANDARD_BT709)
                setInteger(MediaFormat.KEY_COLOR_TRANSFER, MediaFormat.COLOR_TRANSFER_SDR_VIDEO)
                setInteger(MediaFormat.KEY_COLOR_RANGE, MediaFormat.COLOR_RANGE_LIMITED)
            },
            null, null, MediaCodec.CONFIGURE_FLAG_ENCODE,
        )
        val zeichner = Zeichner(einpacker.createInputSurface(), breite, hoehe)
        aufraeumen += zeichner::beenden
        einpacker.start()

        // Viele Handys rechnen HDR gleich beim Auspacken um. Sonst machen wir es.
        val hdr = alt.zahl(MediaFormat.KEY_COLOR_TRANSFER).istHdr()
        if (hdr && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            alt.setInteger(
                MediaFormat.KEY_COLOR_TRANSFER_REQUEST,
                MediaFormat.COLOR_TRANSFER_SDR_VIDEO,
            )
        }
        // Nicht jeder Auspacker fuer H.265 kann auch HDR. Android sucht einen passenden.
        val name = MediaCodecList(MediaCodecList.REGULAR_CODECS).findDecoderForFormat(alt)
        val auspacker = (
            if (name != null) {
                MediaCodec.createByCodecName(name)
            } else {
                MediaCodec.createDecoderByType(alt.getString(MediaFormat.KEY_MIME)!!)
            }
            ).also { aufraeumen += it::release }
        auspacker.configure(alt, zeichner.eingang, null, 0)
        auspacker.start()

        val schreiber = MediaMuxer(ziel, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            .also { aufraeumen += it::release }
        schreiber.setOrientationHint(drehung)

        var neueSpur = -1
        var gelesen = false
        var ausgepackt = false
        var letzte = -ABSTAND
        val info = MediaCodec.BufferInfo()
        var ruhe = System.nanoTime()
        while (true) {
            if (abgebrochen) return
            check(System.nanoTime() - ruhe < GEDULD) { "haengt" }

            if (!gelesen) {
                val platz = auspacker.dequeueInputBuffer(0)
                if (platz >= 0) {
                    val anzahl = leser.readSampleData(auspacker.getInputBuffer(platz)!!, 0)
                    // Etwas weiter lesen: Bilder kommen nicht immer der Reihe nach.
                    gelesen = anzahl < 0 || leser.sampleTime > bis + 1_000_000
                    if (gelesen) {
                        auspacker.queueInputBuffer(
                            platz, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                        )
                    } else {
                        auspacker.queueInputBuffer(platz, 0, anzahl, leser.sampleTime, 0)
                        leser.advance()
                    }
                }
            }

            if (!ausgepackt) {
                val platz = auspacker.dequeueOutputBuffer(info, WARTEN)
                if (platz == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    zeichner.farben(auspacker.outputFormat.zahl(MediaFormat.KEY_COLOR_TRANSFER))
                } else if (platz >= 0) {
                    val zeit = info.presentationTimeUs
                    // Zeitlupen haben 240 Bilder pro Sekunde, 60 reichen.
                    val zeigen = info.size > 0 && zeit >= von - 1000 && zeit < bis &&
                        zeit - letzte >= ABSTAND
                    auspacker.releaseOutputBuffer(platz, zeigen)
                    if (zeigen) {
                        letzte = zeit
                        zeichner.zeichnen((zeit - von).coerceAtLeast(0) * 1000)
                        gezeigt++
                        ruhe = System.nanoTime()
                        if (gezeigt % 10 == 0) fortschritt((zeit - von).toDouble() / (bis - von))
                    }
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) {
                        ausgepackt = true
                        check(gezeigt > 0) { "leer" }
                        einpacker.signalEndOfInputStream()
                    }
                }
            }

            while (true) {
                val platz = einpacker.dequeueOutputBuffer(info, if (ausgepackt) WARTEN else 0)
                if (platz == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    neueSpur = schreiber.addTrack(einpacker.outputFormat)
                    schreiber.start()
                    continue
                }
                if (platz < 0) break
                // Den Bauplan hat der Schreiber schon aus dem Format.
                val plan = info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0
                if (info.size > 0 && !plan) {
                    schreiber.writeSampleData(neueSpur, einpacker.getOutputBuffer(platz)!!, info)
                    ruhe = System.nanoTime()
                }
                einpacker.releaseOutputBuffer(platz, false)
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) {
                    schreiber.stop()
                    return
                }
            }
        }
    }

    private companion object {
        const val WARTEN = 5_000L // Mikrosekunden
        const val GEDULD = 20_000_000_000L // Nanosekunden
        const val ABSTAND = 15_000L // Mikrosekunden zwischen zwei Bildern
    }
}

private fun MediaFormat.zahl(name: String): Int? = if (containsKey(name)) getInteger(name) else null

private fun Int?.istHdr() =
    this == MediaFormat.COLOR_TRANSFER_ST2084 || this == MediaFormat.COLOR_TRANSFER_HLG

/** Zeichnet jedes ausgepackte Bild in der neuen Groesse. */
private class Zeichner(private val ziel: Surface, private val breite: Int, private val hoehe: Int) {
    private val bildschirm = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
    private val flaeche: EGLSurface
    private val rahmen = HandlerThread("Film").apply { start() }
    private val neuesBild = Semaphore(0)
    private val textur: SurfaceTexture
    val eingang: Surface
    private var programm = 0
    private val lage = FloatArray(16)
    private val ecken: ByteBuffer = ByteBuffer.allocateDirect(32).order(ByteOrder.nativeOrder())
        .apply { asFloatBuffer().put(floatArrayOf(-1f, -1f, 1f, -1f, -1f, 1f, 1f, 1f)) }

    init {
        val fassung = IntArray(2)
        check(EGL14.eglInitialize(bildschirm, fassung, 0, fassung, 1))
        val wahl = arrayOfNulls<EGLConfig>(1)
        val anzahl = IntArray(1)
        val wuensche = intArrayOf(
            EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8,
            EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT,
            EGLExt.EGL_RECORDABLE_ANDROID, 1, EGL14.EGL_NONE,
        )
        check(
            EGL14.eglChooseConfig(bildschirm, wuensche, 0, wahl, 0, 1, anzahl, 0) && anzahl[0] > 0,
        )
        val kontext = EGL14.eglCreateContext(
            bildschirm, wahl[0], EGL14.EGL_NO_CONTEXT,
            intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE), 0,
        )
        flaeche = EGL14.eglCreateWindowSurface(
            bildschirm, wahl[0], ziel, intArrayOf(EGL14.EGL_NONE), 0,
        )
        check(EGL14.eglMakeCurrent(bildschirm, flaeche, flaeche, kontext))

        val nummer = IntArray(1)
        GLES20.glGenTextures(1, nummer, 0)
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, nummer[0])
        for ((was, wert) in listOf(
            GLES20.GL_TEXTURE_MIN_FILTER to GLES20.GL_LINEAR,
            GLES20.GL_TEXTURE_MAG_FILTER to GLES20.GL_LINEAR,
            GLES20.GL_TEXTURE_WRAP_S to GLES20.GL_CLAMP_TO_EDGE,
            GLES20.GL_TEXTURE_WRAP_T to GLES20.GL_CLAMP_TO_EDGE,
        )) GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, was, wert)
        textur = SurfaceTexture(nummer[0])
        textur.setOnFrameAvailableListener({ neuesBild.release() }, Handler(rahmen.looper))
        eingang = Surface(textur)
        farben(null)
    }

    /** Welche Farben wirklich aus dem Auspacker kommen. */
    fun farben(art: Int?) {
        GLES20.glDeleteProgram(programm)
        programm = GLES20.glCreateProgram()
        val umrechnen = when (art) {
            MediaFormat.COLOR_TRANSFER_ST2084 -> PQ + HDR
            MediaFormat.COLOR_TRANSFER_HLG -> HLG + HDR
            else -> "vec3 farbe(vec3 e) { return e; }\n"
        }
        for ((sorte, text) in listOf(
            GLES20.GL_VERTEX_SHADER to ECKE,
            GLES20.GL_FRAGMENT_SHADER to KOPF + umrechnen + PUNKT,
        )) {
            val teil = GLES20.glCreateShader(sorte)
            GLES20.glShaderSource(teil, text)
            GLES20.glCompileShader(teil)
            GLES20.glAttachShader(programm, teil)
        }
        GLES20.glLinkProgram(programm)
        val ok = IntArray(1)
        GLES20.glGetProgramiv(programm, GLES20.GL_LINK_STATUS, ok, 0)
        check(ok[0] == GLES20.GL_TRUE) { GLES20.glGetProgramInfoLog(programm) }
        GLES20.glUseProgram(programm)
        GLES20.glViewport(0, 0, breite, hoehe)
        val ecke = GLES20.glGetAttribLocation(programm, "ecke")
        GLES20.glEnableVertexAttribArray(ecke)
        GLES20.glVertexAttribPointer(ecke, 2, GLES20.GL_FLOAT, false, 0, ecken)
    }

    fun zeichnen(zeit: Long) {
        check(neuesBild.tryAcquire(5, TimeUnit.SECONDS)) { "kein Bild" }
        textur.updateTexImage()
        textur.getTransformMatrix(lage)
        GLES20.glUniformMatrix4fv(GLES20.glGetUniformLocation(programm, "lage"), 1, false, lage, 0)
        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
        EGLExt.eglPresentationTimeANDROID(bildschirm, flaeche, zeit)
        check(EGL14.eglSwapBuffers(bildschirm, flaeche))
    }

    fun beenden() {
        eingang.release()
        textur.release()
        rahmen.quit()
        val kontext = EGL14.eglGetCurrentContext()
        EGL14.eglMakeCurrent(
            bildschirm, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT,
        )
        EGL14.eglDestroySurface(bildschirm, flaeche)
        EGL14.eglDestroyContext(bildschirm, kontext)
        EGL14.eglReleaseThread()
        ziel.release()
    }

    private companion object {
        const val ECKE = """
attribute vec2 ecke;
uniform mat4 lage;
varying vec2 stelle;
void main() {
  gl_Position = vec4(ecke, 0.0, 1.0);
  stelle = (lage * vec4(ecke * 0.5 + 0.5, 0.0, 1.0)).xy;
}
"""
        const val KOPF = """
#extension GL_OES_EGL_image_external : require
precision highp float;
uniform samplerExternalOES bild;
varying vec2 stelle;
"""
        const val PUNKT = """
void main() { gl_FragColor = vec4(farbe(texture2D(bild, stelle).rgb), 1.0); }
"""

        // Wie hell ein Punkt wirklich sein soll. 1.0 ist weisses Papier (203 Nits).
        const val PQ = """
vec3 licht(vec3 e) {
  vec3 p = pow(clamp(e, 0.0, 1.0), vec3(1.0 / 78.84375));
  return pow(max(p - 0.8359375, 0.0) / (18.8515625 - 18.6875 * p),
             vec3(1.0 / 0.1593017578125)) * (10000.0 / 203.0);
}
"""
        const val HLG = """
vec3 licht(vec3 e) {
  vec3 l = mix(e * e / 3.0, (exp((e - 0.55991073) / 0.17883277) + 0.28466892) / 12.0,
               step(0.5, e));
  float y = dot(l, vec3(0.2627, 0.6780, 0.0593));
  return l * pow(max(y, 0.00001), 0.2) * (1000.0 / 203.0);
}
"""

        // Helles sanft zusammendruecken, Farbraum BT.2020 nach BT.709.
        const val HDR = """
vec3 farbe(vec3 e) {
  vec3 l = licht(e);
  float m = max(max(l.r, l.g), max(l.b, 0.00001));
  if (m > 0.6) l *= (0.6 + 0.4 * (1.0 - exp((0.6 - m) / 0.4))) / m;
  l = vec3(dot(l, vec3(1.6605, -0.5876, -0.0728)),
           dot(l, vec3(-0.1246, 1.1329, -0.0083)),
           dot(l, vec3(-0.0182, -0.1006, 1.1187)));
  return pow(clamp(l, 0.0, 1.0), vec3(1.0 / 2.2));
}
"""
    }
}
