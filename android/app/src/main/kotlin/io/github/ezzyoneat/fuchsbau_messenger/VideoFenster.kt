package io.github.ezzyoneat.fuchsbau_messenger

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.view.View
import android.view.WindowInsets
import android.view.WindowManager
import android.webkit.CookieManager
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebStorage
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Spielt ein Video von YouTube oder TikTok fuer lib/video.dart ab.
 *
 * Laeuft in einem EIGENEN Prozess (siehe Manifest). Selbst wenn eine Webseite
 * dort etwas anstellt, liegen Schluessel und Chats nicht in ihrem Speicher.
 */
class VideoFenster : Activity() {
    private lateinit var flaeche: FrameLayout
    private lateinit var web: WebView
    private var vollbild: View? = null

    @SuppressLint("SetJavaScriptEnabled") // Ohne geht kein Player.
    override fun onCreate(savedInstanceState: Bundle?) {
        window.addFlags(
            WindowManager.LayoutParams.FLAG_SECURE or
                WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON,
        )
        super.onCreate(savedInstanceState)
        val seite = intent.getStringExtra(SEITE) ?: return finish()

        CookieManager.getInstance().setAcceptCookie(false)
        web = WebView(this)
        web.setBackgroundColor(0xFF000000.toInt())
        web.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            mediaPlaybackRequiresUserGesture = false
            allowFileAccess = false
            allowContentAccess = false
            cacheMode = WebSettings.LOAD_NO_CACHE
        }
        web.webViewClient = object : WebViewClient() {
            // Links aus dem Player heraus fuehren nirgendwohin.
            override fun shouldOverrideUrlLoading(view: WebView, anfrage: WebResourceRequest) =
                anfrage.isForMainFrame

            override fun onRenderProcessGone(view: WebView, was: RenderProcessGoneDetail): Boolean {
                finish()
                return true
            }
        }
        web.webChromeClient = object : WebChromeClient() {
            override fun onShowCustomView(neu: View, fertig: CustomViewCallback) {
                vollbild = neu
                flaeche.addView(neu)
            }

            override fun onHideCustomView() {
                flaeche.removeView(vollbild)
                vollbild = null
            }
        }
        flaeche = FrameLayout(this).apply { addView(web) }
        setContentView(flaeche)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.insetsController?.hide(WindowInsets.Type.systemBars())
        }
        // YouTube verlangt, dass sich die App zu erkennen gibt. Die Adresse gibt
        // es nicht wirklich, von dort wird auch nichts geladen.
        val absender = "https://" + packageName.replace('_', '-') + "/"
        web.loadDataWithBaseURL(absender, seite, "text/html", "utf-8", null)
    }

    override fun onPause() {
        super.onPause()
        if (::web.isInitialized) web.onPause()
    }

    override fun onResume() {
        super.onResume()
        if (::web.isInitialized) web.onResume()
    }

    override fun onDestroy() {
        if (::web.isInitialized) {
            // Nichts aufheben, was verraet, welche Videos hier liefen.
            web.clearCache(true)
            WebStorage.getInstance().deleteAllData()
            flaeche.removeAllViews()
            web.destroy()
        }
        super.onDestroy()
    }

    companion object {
        private const val SEITE = "seite"

        fun anmelden(bote: BinaryMessenger) {
            MethodChannel(bote, "fuchsbau/video").setMethodCallHandler { aufruf, antwort ->
                if (aufruf.method == "abspielen") {
                    Melder.fenster?.let {
                        it.startActivity(
                            Intent(it, VideoFenster::class.java)
                                .putExtra(SEITE, aufruf.arguments as String),
                        )
                    }
                    antwort.success(null)
                } else {
                    antwort.notImplemented()
                }
            }
        }
    }
}
