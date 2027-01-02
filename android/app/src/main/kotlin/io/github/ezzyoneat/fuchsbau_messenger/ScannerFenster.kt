package io.github.ezzyoneat.fuchsbau_messenger

import android.content.Intent
import android.graphics.ImageFormat
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.params.StreamConfigurationMap
import android.media.Image
import android.media.ImageReader
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.ReaderException
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlin.math.abs

/**
 * Kamerafenster fuer lib/scanner.dart. ZXing sucht den QR-Code hier auf dem
 * Handy. Kein Bild wird gespeichert oder verschickt.
 */
class ScannerFenster : KameraFenster() {
    private val zxing = QRCodeReader()

    @Volatile
    private var prueft = false // Dart prueft gerade einen gelesenen Text.

    override val gefragt get() = frage != null
    override val ohneErlaubnis =
        tr(
            "Ohne die Erlaubnis für die Kamera geht das nicht. Du kannst den Text aber auch " +
                "einfügen.",
            "This doesn't work without permission to use the camera. But you can also paste " +
                "the text.",
        )

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        title = intent.getStringExtra(TITEL)
    }

    override fun aufbauen(rand: Int): View {
        hinweis.text = tr("Halte die Kamera auf den QR-Code.", "Point the camera at the QR code.")
        hinweis.setBackgroundColor(0xB0050D14.toInt())
        hinweis.setPadding(rand, rand, rand, 3 * rand)
        return FrameLayout(this).apply {
            addView(vorschau)
            addView(
                hinweis,
                FrameLayout.LayoutParams(
                    FrameLayout.LayoutParams.MATCH_PARENT,
                    FrameLayout.LayoutParams.WRAP_CONTENT,
                    Gravity.BOTTOM,
                ),
            )
        }
    }

    override fun zielBauen(formate: StreamConfigurationMap): Ziel? =
        formate.getOutputSizes(ImageFormat.YUV_420_888)
            ?.minByOrNull { abs(it.width * it.height - 1280 * 720) }
            ?.let { ImageReader.newInstance(it.width, it.height, ImageFormat.YUV_420_888, 2) }
            ?.apply {
                setOnImageAvailableListener({ it.acquireLatestImage()?.use(::suchen) }, nebenher)
            }
            ?.let(::Ziel)

    override fun vorschauGroesse(formate: StreamConfigurationMap, ziel: Ziel) = ziel.groesse

    override fun ergaenzen(auftrag: CaptureRequest.Builder, ziel: Ziel) =
        auftrag.addTarget(ziel.flaeche)

    private fun suchen(bild: Image) {
        if (prueft) return
        val hell = bild.planes[0] // Farben braucht man dafuer nicht.
        val bytes = ByteArray(hell.rowStride * bild.height)
        hell.buffer.get(bytes, 0, minOf(hell.buffer.remaining(), bytes.size))
        val quelle = PlanarYUVLuminanceSource(
            bytes, hell.rowStride, bild.height, 0, 0, bild.width, bild.height, false,
        )
        val text = try {
            zxing.decode(BinaryBitmap(HybridBinarizer(quelle)), GRUENDLICH).text
        } catch (_: ReaderException) {
            return // kein QR-Code zu sehen
        }
        prueft = true
        runOnUiThread { fragen(text) }
    }

    private fun fragen(text: String) = kanal.invokeMethod(
        "gelesen",
        text,
        object : MethodChannel.Result {
            override fun success(passt: Any?) {
                if (passt == true) finish() else prueft = false
            }

            override fun error(code: String, meldung: String?, mehr: Any?) = notImplemented()

            override fun notImplemented() {
                prueft = false
            }
        },
    )

    companion object {
        const val FRAGE = 5
        private const val TITEL = "titel"
        private val GRUENDLICH = mapOf(DecodeHintType.TRY_HARDER to true)

        private lateinit var kanal: MethodChannel
        private var frage: MethodChannel.Result? = null

        fun anmelden(bote: BinaryMessenger) {
            kanal = MethodChannel(bote, "fuchsbau/scanner")
            kanal.setMethodCallHandler { aufruf, antwort ->
                val fenster = Melder.fenster
                if (aufruf.method != "scannen") {
                    antwort.notImplemented()
                } else if (fenster == null) {
                    antwort.success(null)
                } else {
                    geschlossen()
                    frage = antwort
                    @Suppress("DEPRECATION")
                    fenster.startActivityForResult(
                        Intent(fenster, ScannerFenster::class.java)
                            .putExtra(TITEL, aufruf.arguments as String),
                        FRAGE,
                    )
                }
            }
        }

        fun geschlossen() {
            frage?.success(null)
            frage = null
        }
    }
}
