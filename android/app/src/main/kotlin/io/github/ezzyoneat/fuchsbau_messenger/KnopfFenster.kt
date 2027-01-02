package io.github.ezzyoneat.fuchsbau_messenger

import android.content.res.Configuration
import android.graphics.SurfaceTexture
import android.graphics.drawable.GradientDrawable
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.params.StreamConfigurationMap
import android.os.Bundle
import android.util.Size
import android.view.Gravity
import android.view.OrientationEventListener
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import kotlin.math.abs

/** Was Fotografieren und Filmen gemeinsam haben: Ausloeser, Wenden und Licht. */
abstract class KnopfFenster : KameraFenster() {
    private lateinit var alles: LinearLayout
    private lateinit var bild: FrameLayout
    private lateinit var leiste: LinearLayout
    protected lateinit var ausloeser: View
        private set
    protected lateinit var wenden: Button
        private set
    private lateinit var licht: Button
    private lateinit var lage: OrientationEventListener
    private var grad = 0 // So haelt man das Handy, auch bei gesperrter Drehung.
    private var hell = false
    private var dicke = 0

    /** Steht oben im Fenster und wird beim Ausloeser vorgelesen. */
    protected abstract val zweck: String
    protected abstract fun ausloesen()

    final override var vorne = false
        private set
    override val ganz = true

    /** So weit muss man das Aufgenommene drehen, damit es aufrecht steht. */
    protected val aufrecht // Die Frontkamera schaut in die andere Richtung.
        get() = (drehung + (if (vorne) -grad else grad) + 360) % 360

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        title = zweck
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
        dicke = rand / 4
        wenden = knopf(tr("Wenden", "Flip")) {
            vorne = !vorne
            hell = false
            schliessen()
            sperren()
            starten()
        }
        licht = knopf(tr("Licht an", "Light on")) {
            hell = !hell
            zeigen()
            bereit()
        }
        ausloeser = View(this).apply { setOnClickListener { ausloesen() } }
        ausloeserZeigen(WEISS, zweck)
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

    protected fun ausloeserZeigen(farbe: Int, text: String) {
        ausloeser.contentDescription = text
        ausloeser.background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(farbe)
            setStroke(dicke, 0xFFFF6B35.toInt())
        }
    }

    override fun onConfigurationChanged(neu: Configuration) {
        super.onConfigurationChanged(neu)
        if (::alles.isInitialized) anordnen(neu)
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
        setTextColor(WEISS)
        setBackgroundColor(0)
        setOnClickListener { tun() }
    }

    protected fun sperren() {
        for (k in listOf(wenden, ausloeser, licht)) bedienbar(k, false)
    }

    /** Was gerade nicht geht, ist blass. */
    protected fun bedienbar(k: View, ja: Boolean) {
        k.isEnabled = ja
        k.alpha = if (ja) 1f else 0.4f
    }

    override fun bereit() {
        hinweis.text = ""
        bedienbar(ausloeser, true)
        bedienbar(wenden, true)
        bedienbar(licht, daten?.get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true)
        licht.visibility = if (licht.isEnabled) View.VISIBLE else View.INVISIBLE
        licht.text = if (hell) tr("Licht aus", "Light off") else tr("Licht an", "Light on")
    }

    /** Dieselbe Form wie die Aufnahme, damit man genau das sieht, was man schickt. */
    override fun vorschauGroesse(formate: StreamConfigurationMap, ziel: Ziel): Size? {
        val form = ziel.groesse.width.toFloat() / ziel.groesse.height
        return formate.getOutputSizes(SurfaceTexture::class.java)
            ?.filter { it.width <= 1920 && it.height <= 1440 }
            ?.minWithOrNull(
                compareBy(
                    { (abs(it.width.toFloat() / it.height - form) * 20).toInt() },
                    { -it.width * it.height },
                ),
            )
    }

    override fun ergaenzen(auftrag: CaptureRequest.Builder, ziel: Ziel) {
        if (hell) auftrag.set(CaptureRequest.FLASH_MODE, CaptureRequest.FLASH_MODE_TORCH)
    }

    protected companion object {
        const val WEISS = 0xFFFFFFFF.toInt()
        private const val VOLL = ViewGroup.LayoutParams.MATCH_PARENT
        private const val KNAPP = ViewGroup.LayoutParams.WRAP_CONTENT
    }
}
