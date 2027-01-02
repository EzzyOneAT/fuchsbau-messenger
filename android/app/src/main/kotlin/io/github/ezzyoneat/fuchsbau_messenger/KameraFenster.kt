package io.github.ezzyoneat.fuchsbau_messenger

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.pm.PackageManager
import android.graphics.Matrix
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraAccessException
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.params.StreamConfigurationMap
import android.media.ImageReader
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.util.Size
import android.view.Gravity
import android.view.MenuItem
import android.view.Surface
import android.view.TextureView
import android.view.View
import android.view.WindowManager
import android.widget.TextView
import kotlin.math.max
import kotlin.math.min

/**
 * Was QR-Scanner, Fotografieren und Filmen gemeinsam haben: die Erlaubnis,
 * die Kamera und das Vorschaubild. Nichts davon wird gespeichert.
 */
abstract class KameraFenster : Activity() {
    /** Wohin die Kamera ausser auf den Bildschirm noch liefert. */
    protected class Ziel(val flaeche: Surface, val groesse: Size, val schliessen: () -> Unit) {
        constructor(leser: ImageReader) :
            this(leser.surface, Size(leser.width, leser.height), leser::close)
    }

    protected lateinit var vorschau: TextureView
    protected lateinit var hinweis: TextView

    // Bilder verarbeiten dauert, darum nicht im Haupt-Thread.
    private val faden = HandlerThread("kamera").apply { start() }
    protected val nebenher = Handler(faden.looper)

    private var aktiv = false
    private var offen: Zustand? = null
    private var gehtZu = false
    private var danachOeffnen = false
    private var flaeche: Surface? = null
    private var groesse = Size(1, 1)
    protected var ziel: Ziel? = null
        private set
    protected var sitzung: CameraCaptureSession? = null
        private set
    protected var daten: CameraCharacteristics? = null
        private set

    protected val drehung // so ist die Kamera im Geraet eingebaut
        get() = daten?.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 0

    /** Wartet noch jemand auf das Ergebnis? */
    protected abstract val gefragt: Boolean
    protected abstract val ohneErlaubnis: String

    protected open val erlaubnisse = arrayOf(Manifest.permission.CAMERA)
    protected open val vorlage = CameraDevice.TEMPLATE_PREVIEW
    protected open val vorne = false

    /** true: Man sieht das ganze Bild. false: Es fuellt das Fenster. */
    protected open val ganz = false

    protected abstract fun aufbauen(rand: Int): View
    protected abstract fun zielBauen(formate: StreamConfigurationMap): Ziel?
    protected abstract fun vorschauGroesse(formate: StreamConfigurationMap, ziel: Ziel): Size?

    /** Was die Vorschau noch braucht, ausser der Flaeche am Bildschirm. */
    protected abstract fun ergaenzen(auftrag: CaptureRequest.Builder, ziel: Ziel)
    protected open fun bereit() = Unit

    /**
     * Was noch zu tun ist, sobald die Kamera zu ist und bevor [ziel] wegfaellt.
     * Das laeuft dann in [nebenher].
     */
    protected open fun beimSchliessen(): () -> Unit = {}

    override fun onCreate(savedInstanceState: Bundle?) {
        window.addFlags(
            WindowManager.LayoutParams.FLAG_SECURE or
                WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON,
        )
        super.onCreate(savedInstanceState)
        // Android hat die App inzwischen beendet. Niemand wartet mehr darauf.
        if (!gefragt) return finish()
        actionBar?.setDisplayHomeAsUpEnabled(true)
        vorschau = TextureView(this).apply {
            surfaceTextureListener = object : TextureView.SurfaceTextureListener {
                override fun onSurfaceTextureAvailable(t: SurfaceTexture, b: Int, h: Int) = starten()
                override fun onSurfaceTextureSizeChanged(t: SurfaceTexture, b: Int, h: Int) = ausrichten()
                override fun onSurfaceTextureDestroyed(t: SurfaceTexture) = true
                override fun onSurfaceTextureUpdated(t: SurfaceTexture) = Unit
            }
        }
        val rand = (24 * resources.displayMetrics.density).toInt()
        hinweis = TextView(this).apply {
            textSize = 17f
            gravity = Gravity.CENTER
            setTextColor(0xFFFFFFFF.toInt())
        }
        setContentView(aufbauen(rand).apply { setBackgroundColor(0xFF050D14.toInt()) })
        if (!erlaubt()) requestPermissions(erlaubnisse, 0)
    }

    private fun erlaubt() =
        erlaubnisse.all { checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }

    override fun onRequestPermissionsResult(nr: Int, was: Array<out String>, antworten: IntArray) {
        super.onRequestPermissionsResult(nr, was, antworten)
        if (!erlaubt()) hinweis.text = ohneErlaubnis
        starten()
    }

    override fun onOptionsItemSelected(item: MenuItem): Boolean {
        finish() // Es gibt nur den Pfeil zurueck.
        return true
    }

    override fun onResume() {
        super.onResume()
        aktiv = true
        starten()
    }

    override fun onPause() {
        aktiv = false
        schliessen()
        super.onPause()
    }

    override fun onDestroy() {
        faden.quitSafely()
        super.onDestroy()
    }

    // --- Kamera -----------------------------------------------------------

    @SuppressLint("MissingPermission") // Prueft erlaubt().
    protected fun starten() {
        if (!aktiv || offen != null || !::vorschau.isInitialized || !vorschau.isAvailable ||
            !erlaubt()
        ) {
            return
        }
        if (gehtZu) {
            danachOeffnen = true
            return
        }
        val verwalter = getSystemService(CameraManager::class.java)
        val seite = if (vorne) {
            CameraCharacteristics.LENS_FACING_FRONT
        } else {
            CameraCharacteristics.LENS_FACING_BACK
        }
        try {
            val alle = verwalter.cameraIdList.map { it to verwalter.getCameraCharacteristics(it) }
            val (id, neu) = alle.firstOrNull { it.second[CameraCharacteristics.LENS_FACING] == seite }
                ?: alle.firstOrNull() ?: return gestoert()
            daten = neu
            val formate = neu[CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP]
                ?: return gestoert()
            val neues = zielBauen(formate) ?: return gestoert()
            ziel = neues
            groesse = vorschauGroesse(formate, neues) ?: return gestoert()
            val zustand = Zustand()
            offen = zustand
            verwalter.openCamera(id, zustand, Handler(mainLooper))
        } catch (_: CameraAccessException) {
            gestoert()
        } catch (_: IllegalArgumentException) {
            gestoert()
        }
    }

    protected fun gestoert() {
        schliessen()
        hinweis.text = tr(
            "Die Kamera ist gerade nicht verfügbar.",
            "The camera isn't available right now.",
        )
    }

    /** Gehoert zu genau einem Oeffnen. Was von frueher kommt, zaehlt nicht. */
    private inner class Zustand : CameraDevice.StateCallback() {
        var kamera: CameraDevice? = null

        override fun onOpened(k: CameraDevice) {
            kamera = k
            if (offen !== this) return zumachen(k)
            verbinden(k, this)
        }

        override fun onDisconnected(k: CameraDevice) {
            val neu = kamera == null
            kamera = k
            if (offen === this) gestoert() else if (neu) zumachen(k)
        }

        override fun onError(k: CameraDevice, fehler: Int) = onDisconnected(k)
    }

    private fun verbinden(k: CameraDevice, zustand: Zustand) {
        val textur = vorschau.surfaceTexture ?: return
        val auchDorthin = ziel ?: return
        textur.setDefaultBufferSize(groesse.width, groesse.height)
        ausrichten()
        val bild = Surface(textur)
        flaeche = bild
        try {
            @Suppress("DEPRECATION") // Den neuen Weg gibt es erst ab Android 9.
            k.createCaptureSession(
                listOf(bild, auchDorthin.flaeche),
                object : CameraCaptureSession.StateCallback() {
                    override fun onConfigured(s: CameraCaptureSession) {
                        if (offen !== zustand) return // inzwischen geschlossen
                        sitzung = s
                        zeigen()
                        bereit()
                    }

                    override fun onConfigureFailed(s: CameraCaptureSession) {
                        if (offen === zustand) gestoert()
                    }
                },
                Handler(mainLooper),
            )
        } catch (_: CameraAccessException) {
            gestoert()
        }
    }

    /** Startet die Vorschau, oder noch einmal mit anderen Einstellungen. */
    protected fun zeigen() {
        val s = sitzung ?: return
        val auftrag = neuerAuftrag(vorlage) ?: return
        auftrag.addTarget(flaeche ?: return)
        ergaenzen(auftrag, ziel ?: return)
        try {
            s.setRepeatingRequest(auftrag.build(), null, null)
        } catch (_: CameraAccessException) {
            gestoert()
        }
    }

    protected fun neuerAuftrag(vorlage: Int): CaptureRequest.Builder? = try {
        offen?.kamera?.createCaptureRequest(vorlage)?.apply {
            set(
                CaptureRequest.CONTROL_AF_MODE,
                CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE,
            )
        }
    } catch (_: CameraAccessException) {
        null
    }

    /** Das kann Sekunden dauern. Darauf darf das Fenster nicht warten. */
    protected fun schliessen() {
        val zustand = offen
        val altesZiel = ziel
        val alteFlaeche = flaeche
        sitzung = null
        offen = null
        ziel = null
        flaeche = null
        danachOeffnen = false
        if (zustand == null && altesZiel == null) return
        val rest = beimSchliessen()
        gehtZu = true
        nebenher.post {
            zustand?.kamera?.close()
            rest()
            altesZiel?.schliessen()
            alteFlaeche?.release()
            runOnUiThread {
                gehtZu = false
                if (danachOeffnen) starten()
            }
        }
    }

    /** Eine Kamera, die erst aufging, als sie niemand mehr brauchte. */
    private fun zumachen(k: CameraDevice) {
        if (!nebenher.post(k::close)) k.close()
    }

    /** Aufrecht und ohne Verzerrung, auch wenn das Geraet quer liegt. */
    private fun ausrichten() {
        val b = vorschau.width.toFloat()
        val h = vorschau.height.toFloat()
        val grad = (vorschau.display?.rotation ?: 0) * 90
        val quer = (drehung + grad) % 180 != 0
        // So viel groesser als das Kamerabild ist das Fenster.
        val x = b / if (quer) groesse.height else groesse.width
        val y = h / if (quer) groesse.width else groesse.height
        val mal = if (ganz) min(x, y) else max(x, y)
        val matrix = Matrix()
        if (quer) {
            matrix.setScale(mal / x, mal / y, b / 2, h / 2)
        } else {
            matrix.setScale(h / b / y * mal, b / h / x * mal, b / 2, h / 2)
        }
        matrix.postRotate(-grad.toFloat(), b / 2, h / 2)
        vorschau.setTransform(matrix)
    }
}
