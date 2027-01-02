package io.github.ezzyoneat.fuchsbau_messenger

import android.app.Activity
import android.app.KeyguardManager
import android.hardware.biometrics.BiometricManager.Authenticators
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * App-Sperre fuer lib/sperre.dart. Android prueft selbst Gesicht, Finger oder
 * die PIN des Geraets und sagt uns nur, ob es gepasst hat.
 */
object Sperre {
    const val FRAGE = 4
    private val TITEL get() = tr("Fuchsbau entsperren", "Unlock Fuchsbau")

    private var frage: MethodChannel.Result? = null
    private var abbruch: CancellationSignal? = null

    fun anmelden(bote: BinaryMessenger) {
        MethodChannel(bote, "fuchsbau/sperre").setMethodCallHandler { aufruf, antwort ->
            if (aufruf.method != "fragen") return@setMethodCallHandler antwort.notImplemented()
            // Hoechstens eine Frage auf einmal.
            abbruch?.cancel()
            beantworten(false)
            val fenster = Melder.fenster
                ?: return@setMethodCallHandler antwort.success("nein")
            val schloss = fenster.getSystemService(KeyguardManager::class.java)
            if (!schloss.isDeviceSecure) return@setMethodCallHandler antwort.success("fehlt")
            frage = antwort
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                fragen(fenster, antwort)
            } else {
                @Suppress("DEPRECATION")
                fenster.startActivityForResult(
                    schloss.createConfirmDeviceCredentialIntent(TITEL, null), FRAGE,
                )
            }
        }
    }

    @RequiresApi(Build.VERSION_CODES.R)
    private fun fragen(fenster: Activity, antwort: MethodChannel.Result) {
        val signal = CancellationSignal()
        abbruch = signal
        BiometricPrompt.Builder(fenster)
            .setTitle(TITEL)
            .setAllowedAuthenticators(
                Authenticators.BIOMETRIC_WEAK or Authenticators.DEVICE_CREDENTIAL,
            )
            // Nach der Gesichtserkennung nicht noch einmal bestaetigen
            .setConfirmationRequired(false)
            .build()
            .authenticate(
                signal,
                fenster.mainExecutor,
                object : BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(e: BiometricPrompt.AuthenticationResult) {
                        if (frage === antwort) beantworten(true)
                    }

                    override fun onAuthenticationError(nummer: Int, text: CharSequence) {
                        if (frage === antwort) beantworten(false)
                    }
                },
            )
    }

    fun beantworten(ok: Boolean) {
        val antwort = frage ?: return
        frage = null
        abbruch = null
        antwort.success(if (ok) "ja" else "nein")
    }
}
