package io.github.ezzyoneat.fuchsbau_messenger

import android.app.Activity
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaDataSource
import android.media.MediaPlayer
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.view.Gravity
import android.view.MotionEvent
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.WindowInsets
import android.view.WindowManager
import android.widget.Button
import android.widget.FrameLayout
import android.widget.MediaController
import android.widget.ProgressBar
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Spielt ein verschicktes Video fuer lib/filmgeraet.dart ab.
 *
 * Das Auspacken uebernimmt Android in eigenen, abgeschotteten Prozessen. Der
 * Player bekommt keine Datei, sondern fragt Dart nach jedem Stueck einzeln
 * ([Nachschub]).
 */
class FilmFenster : Activity(), SurfaceHolder.Callback, MediaController.MediaPlayerControl {
    private lateinit var flaeche: FrameLayout
    private lateinit var bild: SurfaceView
    private lateinit var vorhang: View // schwarz, bis man es sehen darf
    private lateinit var warten: ProgressBar
    private lateinit var knoepfe: MediaController
    private var nachschub: Nachschub? = null
    private var vorrang: AudioFocusRequest? = null

    // Der Player bekommt einen eigenen Thread. Fast jeder Aufruf kann warten, bis
    // neue Daten da sind, und die liefert der Haupt-Thread. Riefe er selbst an,
    // warteten beide ewig aufeinander.
    private val werk = HandlerThread("Film").apply { start() }
    private val amWerk = Handler(werk.looper)
    private var spieler: MediaPlayer? = null // nur am Werk benutzen
    private var geprueft = false // auch nur dort
    private val zuLangsam = Runnable { runOnUiThread { scheitern(GEHT_NICHT) } }

    // Was die Knoepfe wissen wollen
    private var bereit = false
    private var breite = 0
    private var hoehe = 0

    @Volatile private var dauer = 0
    @Volatile private var stelle = 0
    @Volatile private var laeuft = false
    private val nachsehen = object : Runnable {
        override fun run() {
            spieler?.let {
                stelle = it.currentPosition
                laeuft = it.isPlaying
                amWerk.postDelayed(this, 200)
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        window.addFlags(
            WindowManager.LayoutParams.FLAG_SECURE or
                WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON,
        )
        super.onCreate(savedInstanceState)
        val kanal = kanal
        // Nach einem Absturz kann Android das Fenster allein wieder oeffnen.
        if (antwort == null || kanal == null) return finish()
        jetzt = this

        bild = SurfaceView(this).apply {
            setSecure(true)
            holder.addCallback(this@FilmFenster)
        }
        vorhang = View(this).apply { setBackgroundColor(0xFF000000.toInt()) }
        warten = ProgressBar(this)
        flaeche = FrameLayout(this).apply {
            setBackgroundColor(0xFF000000.toInt())
            addView(bild, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT, Gravity.CENTER))
            addView(vorhang, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))
            addView(warten, FrameLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT, Gravity.CENTER))
            addView(
                Button(this@FilmFenster).apply {
                    text = "✕"
                    textSize = 20f
                    contentDescription = tr("Schließen", "Close")
                    setTextColor(0xFFFFFFFF.toInt())
                    setBackgroundColor(0x66000000)
                    setOnClickListener { finish() }
                },
                FrameLayout.LayoutParams(dp(48), dp(48), Gravity.TOP or Gravity.START)
                    .apply { setMargins(dp(12), dp(36), 0, 0) },
            )
            addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> anpassen() }
        }
        setContentView(flaeche)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.insetsController?.hide(WindowInsets.Type.systemBars())
        }
        knoepfe = MediaController(this, false)
        vorbereiten(kanal)
    }

    private fun vorbereiten(kanal: MethodChannel) {
        val quelle = Nachschub(laenge, kanal)
        nachschub = quelle
        val art = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
            .build()
        // Musik anderer Apps macht so lange Pause.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            vorrang = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
                .setAudioAttributes(art)
                .build()
                .also { getSystemService(AudioManager::class.java).requestAudioFocus(it) }
        }
        amWerk.post {
            val neu = MediaPlayer()
            spieler = neu
            neu.setAudioAttributes(art)
            neu.setOnErrorListener { _, _, _ ->
                runOnUiThread { scheitern(GEHT_NICHT) }
                true
            }
            neu.setOnVideoSizeChangedListener { _, b, h -> runOnUiThread { anpassen(b, h) } }
            // Ob das Geraet die Bilder wirklich auspacken kann, zeigt erst der
            // Versuch. Er laeuft stumm und hinter dem Vorhang: Klappt er nicht,
            // ist nichts verloren.
            neu.setOnPreparedListener {
                dauer = it.duration
                it.setVolume(0f, 0f)
                it.start()
                amWerk.postDelayed(zuLangsam, GEDULD)
            }
            neu.setOnInfoListener { _, was, _ ->
                if (was == MediaPlayer.MEDIA_INFO_VIDEO_RENDERING_START) geklappt(kanal)
                if (was == BILD_FEHLER) runOnUiThread { scheitern(GEHT_NICHT) }
                true
            }
            try {
                neu.setDataSource(quelle)
                neu.prepareAsync()
            } catch (_: Exception) {
                runOnUiThread { scheitern(GEHT_NICHT) }
            }
        }
    }

    /** Laeuft am Werk. */
    private fun geklappt(kanal: MethodChannel) {
        val s = spieler ?: return
        if (geprueft) return
        geprueft = true
        amWerk.removeCallbacks(zuLangsam)
        s.pause()
        s.seekTo(0)
        s.setVolume(1f, 1f)
        // Erst fragen: Ab jetzt laeuft beim Absender und hier die Zeit.
        runOnUiThread {
            kanal.invokeMethod("bereit", null, object : MethodChannel.Result {
                override fun success(ergebnis: Any?) =
                    if (ergebnis == true) starten() else finish()
                override fun error(art: String, text: String?, mehr: Any?) = finish()
                override fun notImplemented() = finish()
            })
        }
    }

    private fun starten() {
        if (isFinishing) return
        bereit = true
        warten.visibility = View.GONE
        vorhang.visibility = View.GONE
        knoepfe.setMediaPlayer(this)
        knoepfe.setAnchorView(flaeche)
        knoepfe.isEnabled = true
        start()
        knoepfe.show()
    }

    /** So gross wie moeglich, aber nicht verzerrt. */
    private fun anpassen(b: Int = breite, h: Int = hoehe) {
        breite = b
        hoehe = h
        if (b == 0 || h == 0 || flaeche.width == 0) return
        val faktor = minOf(flaeche.width.toFloat() / b, flaeche.height.toFloat() / h)
        val neu = FrameLayout.LayoutParams(
            (b * faktor).toInt(), (h * faktor).toInt(), Gravity.CENTER,
        )
        if (bild.layoutParams.width != neu.width || bild.layoutParams.height != neu.height) {
            bild.post { bild.layoutParams = neu }
        }
    }

    private fun scheitern(grund: String) {
        fehler = grund
        finish()
    }

    @Suppress("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (event.action == MotionEvent.ACTION_DOWN && bereit) {
            if (knoepfe.isShowing) knoepfe.hide() else knoepfe.show()
        }
        return true
    }

    override fun surfaceCreated(holder: SurfaceHolder) {
        amWerk.post { runCatching { spieler?.setDisplay(holder) } }
    }

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, breite: Int, hoehe: Int) = Unit

    override fun surfaceDestroyed(holder: SurfaceHolder) {
        amWerk.post { runCatching { spieler?.setDisplay(null) } }
    }

    override fun onPause() {
        super.onPause()
        if (bereit && isPlaying) pause()
    }

    // Weggewischt oder Bildschirm aus: zumachen. Sonst laege das Video offen da,
    // auch wenn die App inzwischen gesperrt ist.
    override fun onStop() {
        super.onStop()
        if (!isChangingConfigurations) finish()
    }

    override fun onDestroy() {
        bereit = false
        if (::knoepfe.isInitialized) knoepfe.hide()
        // Zuerst der Nachschub: Sonst wartet der Player beim Aufhoeren auf uns
        // und wir auf ihn.
        nachschub?.close()
        nachschub = null
        amWerk.post {
            spieler?.release()
            spieler = null
        }
        werk.quitSafely()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            vorrang?.let { getSystemService(AudioManager::class.java).abandonAudioFocusRequest(it) }
        }
        if (jetzt === this) {
            jetzt = null
            beantworten()
        }
        super.onDestroy()
    }

    private fun dp(zahl: Int) = (zahl * resources.displayMetrics.density).toInt()

    // --- Fuer die Knoepfe ------------------------------------------------

    override fun start() = tun {
        it.start()
        laeuft = true
        amWerk.removeCallbacks(nachsehen)
        nachsehen.run()
    }

    override fun pause() = tun {
        it.pause()
        laeuft = false
    }

    override fun seekTo(ms: Int) {
        stelle = ms
        tun { it.seekTo(ms) }
    }

    private fun tun(was: (MediaPlayer) -> Unit) {
        if (bereit) amWerk.post { spieler?.let(was) }
    }

    override fun getDuration() = dauer
    override fun getCurrentPosition() = stelle
    override fun isPlaying() = laeuft
    override fun getBufferPercentage() = 0
    override fun canPause() = true
    override fun canSeekBackward() = true
    override fun canSeekForward() = true
    override fun getAudioSessionId() = 0

    companion object {
        private val GEHT_NICHT get() = tr(
            "Dieses Gerät kann das Video nicht abspielen.",
            "This device can't play the video.",
        )
        private const val BILD_FEHLER = 804 // MEDIA_INFO_PLAY_VIDEO_ERROR, in Android versteckt
        private const val GEDULD = 10_000L
        private var jetzt: FilmFenster? = null
        private var antwort: MethodChannel.Result? = null
        private var kanal: MethodChannel? = null
        private var fehler: String? = null
        private var laenge = 0L

        /** [ende] wird beantwortet, sobald das Fenster wieder zu ist. */
        fun oeffnen(laenge: Long, kanal: MethodChannel, ende: MethodChannel.Result) {
            val fenster = Melder.fenster
            if (fenster == null || antwort != null) return ende.success(null)
            this.laenge = laenge
            this.kanal = kanal
            fehler = null
            antwort = ende
            fenster.startActivity(Intent(fenster, FilmFenster::class.java))
        }

        fun schliessen() {
            jetzt?.finish()
        }

        /** Der Chat ist wieder vorne. Ging das Fenster nie auf, wartet sonst Dart ewig. */
        fun zurueck() {
            if (jetzt == null) beantworten()
        }

        private fun beantworten() {
            val a = antwort ?: return
            antwort = null
            kanal = null
            fehler?.let { a.error("film", it, null) } ?: a.success(null)
        }
    }
}

/**
 * Holt Stuecke des Videos aus Dart, wo sie entschluesselt werden. Der Player
 * ruft das aus seinen eigenen Threads auf und wartet darauf.
 */
private class Nachschub(private val laenge: Long, private val kanal: MethodChannel) : MediaDataSource() {
    private val haupt = Handler(Looper.getMainLooper())

    @Volatile
    private var zu = false

    // Die zuletzt geholten Stuecke. Bild und Ton liegen an verschiedenen Stellen.
    private val da = object : LinkedHashMap<Long, ByteArray>(8, 0.75f, true) {
        override fun removeEldestEntry(alt: MutableMap.MutableEntry<Long, ByteArray>) = size > 6
    }

    override fun getSize() = laenge

    @Synchronized
    override fun readAt(stelle: Long, puffer: ByteArray, ab: Int, anzahl: Int): Int {
        if (stelle >= laenge || anzahl == 0) return if (anzahl == 0) 0 else -1
        val nr = stelle / STUECK
        val stueck = da[nr] ?: holen(nr)?.also { da[nr] = it } ?: return -1
        val innen = (stelle - nr * STUECK).toInt()
        val menge = minOf(anzahl, stueck.size - innen)
        System.arraycopy(stueck, innen, puffer, ab, menge)
        return menge
    }

    private fun holen(nr: Long): ByteArray? {
        val ab = nr * STUECK
        val fertig = CountDownLatch(1)
        var ergebnis: ByteArray? = null
        haupt.post {
            if (zu) return@post fertig.countDown()
            val anzahl = minOf(STUECK, laenge - ab)
            kanal.invokeMethod("daten", listOf(ab, anzahl), object : MethodChannel.Result {
                override fun success(bytes: Any?) {
                    ergebnis = bytes as? ByteArray
                    fertig.countDown()
                }

                override fun error(art: String, text: String?, mehr: Any?) = fertig.countDown()
                override fun notImplemented() = fertig.countDown()
            })
        }
        // In kleinen Schritten, damit das Schliessen nie lange dauert.
        repeat(200) {
            if (zu) return null
            if (fertig.await(100, TimeUnit.MILLISECONDS)) return ergebnis
        }
        return null
    }

    override fun close() {
        zu = true
    }

    private companion object {
        const val STUECK = 512L * 1024
    }
}
