package io.github.ezzyoneat.fuchsbau_messenger

import android.graphics.ImageFormat
import android.hardware.camera2.CameraAccessException
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CaptureFailure
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.params.StreamConfigurationMap
import android.media.Image
import android.media.ImageReader
import android.os.Handler

/**
 * Macht ein Foto fuer Bildwahl.kt. Es bleibt im Arbeitsspeicher: Die Galerie,
 * andere Apps und Cloud-Sicherungen bekommen es nie zu sehen.
 */
class FotoFenster : KnopfFenster() {
    override val zweck = "Foto aufnehmen"
    override val gefragt get() = Bildwahl.wartet
    override val ohneErlaubnis =
        "Ohne die Erlaubnis für die Kamera geht das nicht. Du kannst aber ein fertiges Bild schicken."

    override fun zielBauen(formate: StreamConfigurationMap): Ziel? =
        formate.getOutputSizes(ImageFormat.JPEG)
            ?.maxByOrNull { it.width.toLong() * it.height }
            ?.let { ImageReader.newInstance(it.width, it.height, ImageFormat.JPEG, 1) }
            ?.apply {
                setOnImageAvailableListener({ it.acquireNextImage()?.use(::fertig) }, nebenher)
            }
            ?.let(::Ziel)

    override fun ausloesen() {
        val s = sitzung ?: return
        val z = ziel ?: return
        val auftrag = neuerAuftrag(CameraDevice.TEMPLATE_STILL_CAPTURE) ?: return
        sperren()
        auftrag.addTarget(z.flaeche)
        ergaenzen(auftrag, z)
        auftrag.set(CaptureRequest.JPEG_QUALITY, 95)
        auftrag.set(CaptureRequest.JPEG_ORIENTATION, aufrecht)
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
}
