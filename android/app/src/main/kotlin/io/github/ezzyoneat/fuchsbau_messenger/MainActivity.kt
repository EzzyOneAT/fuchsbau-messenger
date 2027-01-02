package io.github.ezzyoneat.fuchsbau_messenger

import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        Melder.fenster = this
        // Screenshots und Bildschirmaufnahmen sind gesperrt, und in der
        // App-Uebersicht bleibt das Bild leer. Schon vor dem ersten Bild.
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        super.onCreate(savedInstanceState)
        Melder.geoeffnet(this)
    }

    // Die App laeuft im "Motor" weiter, auch wenn das Fenster weggewischt wird.
    override fun provideFlutterEngine(context: Context): FlutterEngine = Melder.motor(context)

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun onResume() {
        super.onResume()
        VideoFenster.geschlossen()
        FilmFenster.zurueck()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == Melder.FRAGE) Melder.erlaubnisBeantwortet()
        if (requestCode == Ton.FRAGE) Ton.erlaubnisBeantwortet(this)
    }

    @Deprecated("FlutterActivity kennt den neuen Weg nicht")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        val ok = resultCode == RESULT_OK
        when (requestCode) {
            Bildwahl.FRAGE -> Bildwahl.ausgewaehlt(this, if (ok) data?.data else null)
            // Ein Foto ist da schon uebergeben. Dann passiert hier nichts mehr.
            Bildwahl.FOTO -> Bildwahl.beantworten(null)
            Filmgeraet.FRAGE -> Filmgeraet.ausgewaehlt(this, if (ok) data?.data else null)
            // Eine Aufnahme ist da schon uebergeben.
            Filmgeraet.FILMEN -> Filmgeraet.nichtAufgenommen()
            Dateiwahl.SPEICHERN, Dateiwahl.OEFFNEN ->
                Dateiwahl.ausgesucht(this, requestCode, if (ok) data?.data else null)
            ScannerFenster.FRAGE -> ScannerFenster.geschlossen()
            Sperre.FRAGE -> Sperre.beantworten(ok)
            else -> super.onActivityResult(requestCode, resultCode, data)
        }
    }

    override fun onDestroy() {
        if (Melder.fenster === this) Melder.fenster = null
        super.onDestroy()
    }
}
