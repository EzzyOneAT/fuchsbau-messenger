package io.github.ezzyoneat.fuchsbau_messenger

import android.content.res.Configuration
import android.graphics.ImageFormat
import android.graphics.SurfaceTexture
import android.graphics.drawable.GradientDrawable
import android.hardware.camera2.CameraAccessException
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CaptureFailure
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.params.StreamConfigurationMap
import android.media.Image
import android.media.ImageReader
import android.os.Bundle
import android.os.Handler
import android.util.Size
import android.view.Gravity
import android.view.OrientationEventListener
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import kotlin.math.abs

/**
 * Macht ein Foto fuer Bildwahl.kt. Es bleibt im Arbeitsspeicher: Die Galerie,
 * andere Apps und Cloud-Sicherungen bekommen es nie zu sehen.
 */
class FotoFenster : KameraFenster() {
    private lateinit var alles: LinearLayout
    private lateinit var bild: FrameLayout
    private lateinit var leiste: LinearLayout
    private lateinit var ausloeser: View
    private lateinit var wenden: Button
    private lateinit var licht: Button
    private lateinit var lage: OrientationEventListener
    private var grad = 0 // So haelt man das Handy, auch bei gesperrter Drehung.
    private var hell = false

    override var vorne = false
    override val ganz = true
    override val gefragt get() = Bildwahl.wartet
    override val ohneErlaubnis =
        "Ohne die Erlaubnis für die Kamera geht das nicht. Du kannst aber ein fertiges Bild schicken."

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        title = "Foto aufnehmen"
        lage = object : OrientationEventListener(this) {
            override fun onOrientationChanged(genau: Int) {
                if (genau != ORIENTATION_UNKNOWN) grad = (genau + 45) / 90 * 90 % 360
            }
        }
    }

    override fun onResume() {
        super.onResume()
        lage.enable()
    }

    override fun onPause() {
        lage.disable()
        super.onPause()
    }

    override fun aufbauen(rand: Int): View {
        wenden = knopf("Wenden") {
            vorne = !vorne
            hell = false
            schliessen()
            sperren()
            starten()
        }
        licht = knopf("Licht an") {
            hell = !hell
            zeigen()
            bereit()
        }
        ausloeser = View(this).apply {
            contentDescription = "Foto aufnehmen"
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(0xFFFFFFFF.toInt())
                setStroke(rand / 4, 0xFFFF6B35.toInt())
            }
            setOnClickListener { ausloesen() }
        }
        sperren()
        bild = FrameLayout(this).apply {
            addView(vorschau)
            addView(hinweis, FrameLayout.LayoutParams(VOLL, KNAPP, Gravity.BOTTOM))
        }
        leiste = LinearLayout(this).apply {
            gravity = Gravity.CENTER
            setPadding(rand / 2, rand / 2, rand / 2, rand / 2)
            addView(wenden)
            addView(ausloeser, LinearLayout.LayoutParams(3 * rand, 3 * rand))
            addView(licht)
        }
        alles = LinearLayout(this).apply {
            fitsSystemWindows = true
            addView(bild)
            addView(leiste)
        }
        anordnen(resources.configuration)
        return alles
    }

    override fun onConfigurationChanged(neu: Configuration) {
        super.onConfigurationChanged(neu)
        if (gefragt) anordnen(neu)
    }

    /** Hochkant sind die Knoepfe unten, quer rechts. */
    private fun anordnen(lage: Configuration) {
        val quer = lage.orientation == Configuration.ORIENTATION_LANDSCAPE
        val rest = if (quer) {
            LinearLayout.LayoutParams(0, VOLL, 1f)
        } else {
            LinearLayout.LayoutParams(VOLL, 0, 1f)
        }
        val teil = if (quer) {
            LinearLayout.LayoutParams(KNAPP, 0, 1f)
        } else {
            LinearLayout.LayoutParams(0, KNAPP, 1f)
        }
        alles.orientation = if (quer) LinearLayout.HORIZONTAL else LinearLayout.VERTICAL
        leiste.orientation = if (quer) LinearLayout.VERTICAL else LinearLayout.HORIZONTAL
        bild.layoutParams = rest
        leiste.layoutParams =
            if (quer) LinearLayout.LayoutParams(KNAPP, VOLL) else LinearLayout.LayoutParams(VOLL, KNAPP)
        wenden.layoutParams = teil
        licht.layoutParams = LinearLayout.LayoutParams(teil)
    }

    private fun knopf(text: String, tun: () -> Unit) = Button(this).apply {
        this.text = text
        isAllCaps = false
        setTextColor(0xFFFFFFFF.toInt())
        setBackgroundColor(0)
        setOnClickListener { tun() }
    }

    private fun sperren() {
        for (k in listOf(wenden, ausloeser, licht)) k.isEnabled = false
    }

    override fun bereit() {
        hinweis.text = ""
        ausloeser.isEnabled = true
        wenden.isEnabled = true
        licht.isEnabled = daten?.get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true
        licht.visibility = if (licht.isEnabled) View.VISIBLE else View.INVISIBLE
        licht.text = if (hell) "Licht aus" else "Licht an"
    }

    override fun leserBauen(formate: StreamConfigurationMap): ImageReader? =
        formate.getOutputSizes(ImageFormat.JPEG)
            ?.maxByOrNull { it.width.toLong() * it.height }
            ?.let { ImageReader.newInstance(it.width, it.height, ImageFormat.JPEG, 1) }
            ?.apply {
                setOnImageAvailableListener({ it.acquireNextImage()?.use(::fertig) }, nebenher)
            }

    /** Dieselbe Form wie das Foto, damit man genau das sieht, was man schickt. */
    override fun vorschauGroesse(formate: StreamConfigurationMap, leser: ImageReader): Size? {
        val form = leser.width.toFloat() / leser.height
        return formate.getOutputSizes(SurfaceTexture::class.java)
            ?.filter { it.width <= 1920 && it.height <= 1440 }
            ?.minWithOrNull(
                compareBy(
                    { (abs(it.width.toFloat() / it.height - form) * 20).toInt() },
                    { -it.width * it.height },
                ),
            )
    }

    override fun ergaenzen(auftrag: CaptureRequest.Builder, leser: ImageReader) {
        if (hell) auftrag.set(CaptureRequest.FLASH_MODE, CaptureRequest.FLASH_MODE_TORCH)
    }

    private fun ausloesen() {
        val s = sitzung ?: return
        val ziel = leser ?: return
        val auftrag = neuerAuftrag(CameraDevice.TEMPLATE_STILL_CAPTURE) ?: return
        sperren()
        auftrag.addTarget(ziel.surface)
        ergaenzen(auftrag, ziel)
        auftrag.set(CaptureRequest.JPEG_QUALITY, 95)
        // Die Frontkamera schaut in die andere Richtung, also dreht sie auch so.
        auftrag.set(
            CaptureRequest.JPEG_ORIENTATION,
            (drehung + (if (vorne) -grad else grad) + 360) % 360,
        )
        try {
            s.capture(
                auftrag.build(),
                object : CameraCaptureSession.CaptureCallback() {
                    override fun onCaptureFailed(
                        s: CameraCaptureSession,
                        r: CaptureRequest,
                        f: CaptureFailure,
                    ) {
                        if (sitzung !== s) return
                        bereit()
                        hinweis.text = "Das hat nicht geklappt. Versuch es noch einmal."
                    }
                },
                Handler(mainLooper),
            )
        } catch (_: CameraAccessException) {
            gestoert()
        }
    }

    private fun fertig(bild: Image) {
        val inhalt = bild.planes[0].buffer
        val bytes = ByteArray(inhalt.remaining()).also(inhalt::get)
        runOnUiThread {
            if (isFinishing) return@runOnUiThread
            Bildwahl.beantworten(bytes)
            finish()
        }
    }

    private companion object {
        const val VOLL = ViewGroup.LayoutParams.MATCH_PARENT
        const val KNAPP = ViewGroup.LayoutParams.WRAP_CONTENT
    }
}
