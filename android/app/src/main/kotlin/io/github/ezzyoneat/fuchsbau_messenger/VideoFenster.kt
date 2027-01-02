package io.github.ezzyoneat.fuchsbau_messenger

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.WindowInsets
import android.view.WindowManager
import android.webkit.CookieManager
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebStorage
import android.webkit.WebView
import android.webkit.WebViewClient
import android.webkit.WebViewRenderProcess
import android.webkit.WebViewRenderProcessClient
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Spielt ein Video von YouTube, TikTok, Facebook oder Instagram fuer
 * lib/video.dart ab.
 *
 * Laeuft in einem EIGENEN Prozess (siehe Manifest). Selbst wenn eine Webseite
 * dort etwas anstellt, liegen Schluessel und Chats nicht in ihrem Speicher.
 *
 * Haengt oder stirbt der Player, bleibt der Knopf zum Schliessen bedienbar.
 * Ist das Netz weg, merkt das Fenster es selbst: Mancher Player dreht dann nur
 * endlos seinen Kreis.
 */
class VideoFenster : Activity() {
    private lateinit var flaeche: FrameLayout
    private lateinit var warten: ProgressBar
    private var web: WebView? = null
    private var vollbild: View? = null
    private var haenger = 0
    private val uhr = Handler(Looper.getMainLooper())
    private val zuLangsam = Runnable { scheitern(tr(
        "Das Video lädt nicht. Hast du Internet?",
        "The video isn't loading. Do you have internet?",
    )) }

    // Alle Netze ausser VPN: Ein VPN bleibt auch im Flugmodus "verbunden".
    private val netze = mutableSetOf<Network>()
    private val ohneNetz = Runnable { scheitern(tr(
        "Kein Internet. Ist der Flugmodus an?",
        "No internet. Is airplane mode on?",
    )) }
    private val netzWache = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(netz: Network) = runOnUiThread {
            netze += netz
            uhr.removeCallbacks(ohneNetz)
        }

        override fun onLost(netz: Network) = runOnUiThread {
            netze -= netz
            // Etwas Zeit, falls das Handy nur von WLAN zu Mobilfunk wechselt.
            if (netze.isEmpty()) uhr.postDelayed(ohneNetz, WECHSEL)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        window.addFlags(
            WindowManager.LayoutParams.FLAG_SECURE or
                WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON,
        )
        super.onCreate(savedInstanceState)
        val seite = intent.getStringExtra(SEITE) ?: return finish()

        warten = ProgressBar(this)
        flaeche = FrameLayout(this).apply {
            addView(warten, FrameLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT, Gravity.CENTER))
            addView(
                Button(this@VideoFenster).apply {
                    text = "✕"
                    textSize = 20f
                    contentDescription = tr("Schließen", "Close")
                    setTextColor(WEISS)
                    setBackgroundColor(0x66000000)
                    setOnClickListener { finish() }
                },
                FrameLayout.LayoutParams(dp(48), dp(48), Gravity.TOP or Gravity.START)
                    .apply { setMargins(dp(12), dp(36), 0, 0) },
            )
        }
        setContentView(flaeche)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.insetsController?.hide(WindowInsets.Type.systemBars())
        }
        uhr.postDelayed(zuLangsam, GEDULD)
        uhr.postDelayed(ohneNetz, SOFORT) // ausser es meldet sich gleich ein Netz
        getSystemService(ConnectivityManager::class.java).registerNetworkCallback(
            NetworkRequest.Builder().addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET).build(),
            netzWache,
        )
        laden(seite)
    }

    @SuppressLint("SetJavaScriptEnabled") // Ohne geht kein Player.
    private fun laden(seite: String) {
        CookieManager.getInstance().setAcceptCookie(false)
        val neu = WebView(this)
        web = neu
        neu.setBackgroundColor(0)
        neu.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            mediaPlaybackRequiresUserGesture = false
            allowFileAccess = false
            allowContentAccess = false
            cacheMode = WebSettings.LOAD_NO_CACHE
        }
        neu.webViewClient = object : WebViewClient() {
            // Links aus dem Player heraus fuehren nirgendwohin. TikTok versucht
            // auch, seine eigene App zu oeffnen ("snssdk...").
            override fun shouldOverrideUrlLoading(view: WebView, anfrage: WebResourceRequest) =
                anfrage.isForMainFrame || anfrage.url.scheme !in setOf("https", "about", "blob")

            // Erst wenn auch der Player in der Seite geladen ist.
            override fun onPageFinished(view: WebView, url: String) = geladen()

            override fun onReceivedError(
                view: WebView,
                anfrage: WebResourceRequest,
                fehler: WebResourceError,
            ) {
                // Fehlt nur ein Bild oder eine Statistik, laeuft das Video trotzdem.
                if (seite.contains("\"${anfrage.url}\"")) {
                    // Nicht sofort: Die WebView ist hier noch mitten in der Arbeit.
                    uhr.post(zuLangsam)
                }
            }

            override fun onRenderProcessGone(view: WebView, was: RenderProcessGoneDetail): Boolean {
                scheitern(tr(
                    "Der Player ist abgestürzt. Vielleicht ist gerade zu wenig Speicher frei.",
                    "The player crashed. Maybe there isn't enough memory right now.",
                ))
                return true
            }
        }
        neu.webChromeClient = object : WebChromeClient() {
            // Sonst zeigt Android vor dem Abspielen ein graues Bild.
            override fun getDefaultVideoPoster(): Bitmap =
                Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888)

            override fun onShowCustomView(bild: View, fertig: CustomViewCallback) {
                vollbild = bild
                flaeche.addView(bild, 1) // unter dem Knopf
            }

            override fun onHideCustomView() {
                flaeche.removeView(vollbild)
                vollbild = null
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            neu.webViewRenderProcessClient = object : WebViewRenderProcessClient() {
                // Kommt etwa alle 5 Sekunden, solange die Webseite haengt.
                override fun onRenderProcessUnresponsive(view: WebView, player: WebViewRenderProcess?) {
                    if (++haenger >= 2) player?.terminate() // dann onRenderProcessGone
                }

                override fun onRenderProcessResponsive(view: WebView, player: WebViewRenderProcess?) {
                    haenger = 0
                }
            }
        }
        flaeche.addView(neu, 0, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))
        // YouTube verlangt, dass sich die App zu erkennen gibt. Die Adresse gibt
        // es nicht wirklich, von dort wird auch nichts geladen.
        val absender = "https://" + packageName.replace('_', '-') + "/"
        neu.loadDataWithBaseURL(absender, seite, "text/html", "utf-8", null)
    }

    private fun geladen() {
        uhr.removeCallbacks(zuLangsam)
        warten.visibility = View.GONE
    }

    /** Statt eines schwarzen Bildes: sagen, was los ist, und neu versuchen lassen. */
    private fun scheitern(grund: String) {
        if (web == null) return // steht schon da
        geladen()
        wegwerfen()
        flaeche.addView(
            LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER
                setPadding(dp(32), 0, dp(32), 0)
                addView(TextView(context).apply {
                    text = grund
                    textSize = 16f
                    gravity = Gravity.CENTER
                    setTextColor(WEISS)
                })
                addView(
                    Button(context).apply {
                        text = tr("Nochmal", "Try again")
                        setOnClickListener { recreate() }
                    },
                    LinearLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT)
                        .apply { topMargin = dp(16) },
                )
            },
            0,
            FrameLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT, Gravity.CENTER),
        )
    }

    private fun wegwerfen() {
        val alt = web ?: return
        web = null
        flaeche.removeView(vollbild)
        flaeche.removeView(alt)
        vollbild = null
        // Nichts aufheben, was verraet, welche Videos hier liefen.
        alt.clearCache(true)
        WebStorage.getInstance().deleteAllData()
        alt.destroy()
    }

    private fun dp(zahl: Int) = (zahl * resources.displayMetrics.density).toInt()

    override fun onPause() {
        super.onPause()
        web?.onPause()
    }

    override fun onResume() {
        super.onResume()
        web?.onResume()
    }

    // Weggewischt oder Bildschirm aus: Der Player braucht viel Speicher. Bliebe
    // er liegen, stuende man spaeter vor einem alten, schwarzen Fenster.
    override fun onStop() {
        super.onStop()
        if (!isChangingConfigurations) finish()
    }

    override fun onDestroy() {
        uhr.removeCallbacksAndMessages(null)
        if (::warten.isInitialized) {
            getSystemService(ConnectivityManager::class.java).unregisterNetworkCallback(netzWache)
        }
        wegwerfen()
        super.onDestroy()
    }

    companion object {
        private const val SEITE = "seite"
        private const val GEDULD = 15_000L
        private const val SOFORT = 1_500L
        private const val WECHSEL = 8_000L
        private const val WEISS = 0xFFFFFFFF.toInt()

        // Zweimal schnell getippt: Es soll trotzdem nur EIN Player laufen.
        private var offen = false

        /** Der Chat ist wieder vorne. */
        fun geschlossen() {
            offen = false
        }

        fun anmelden(bote: BinaryMessenger) {
            MethodChannel(bote, "fuchsbau/video").setMethodCallHandler { aufruf, antwort ->
                if (aufruf.method == "abspielen") {
                    Melder.fenster?.takeUnless { offen }?.let {
                        it.startActivity(
                            Intent(it, VideoFenster::class.java)
                                .putExtra(SEITE, aufruf.arguments as String),
                        )
                        offen = true
                    }
                    antwort.success(null)
                } else {
                    antwort.notImplemented()
                }
            }
        }
    }
}
