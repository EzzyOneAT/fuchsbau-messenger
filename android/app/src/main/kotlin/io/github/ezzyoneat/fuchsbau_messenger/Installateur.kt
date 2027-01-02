package io.github.ezzyoneat.fuchsbau_messenger

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.provider.Settings
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException

/**
 * Uebergibt ein Update fuer lib/updater.dart an Android. Android fragt den
 * Nutzer und installiert nur, wenn das Update denselben App-Schluessel hat.
 */
object Installateur {
    private const val AKTION = "io.github.ezzyoneat.fuchsbau_messenger.UPDATE"

    private var frage: MethodChannel.Result? = null

    fun anmelden(context: Context, bote: BinaryMessenger) {
        val empfaenger = object : BroadcastReceiver() {
            override fun onReceive(c: Context, meldung: Intent) = rueckmeldung(meldung)
        }
        // Andere Apps duerfen hier nichts hinschicken, auch auf altem Android.
        ContextCompat.registerReceiver(
            context, empfaenger, IntentFilter(AKTION), ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        MethodChannel(bote, "fuchsbau/update").setMethodCallHandler { aufruf, antwort ->
            when (aufruf.method) {
                "erlaubt" -> antwort.success(erlaubt(context))
                "erlauben" -> {
                    Melder.fenster?.startActivity(
                        Intent(
                            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:${context.packageName}"),
                        ),
                    )
                    antwort.success(null)
                }
                "installieren" ->
                    installieren(context, File(aufruf.arguments as String), antwort)
                else -> antwort.notImplemented()
            }
        }
    }

    /** Vor Android 8 gab es dafuer nur eine Einstellung fuer das ganze Handy. */
    private fun erlaubt(context: Context) = Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
        context.packageManager.canRequestPackageInstalls()

    private fun installieren(context: Context, datei: File, antwort: MethodChannel.Result) {
        frage?.success(null)
        frage = antwort
        // Das Kopieren dauert etwas, darum nicht im Haupt-Thread.
        Thread {
            try {
                val installer = context.packageManager.packageInstaller
                val nummer = installer.createSession(
                    PackageInstaller.SessionParams(
                        PackageInstaller.SessionParams.MODE_FULL_INSTALL,
                    ).apply { setAppPackageName(context.packageName) },
                )
                installer.openSession(nummer).use { sitzung ->
                    sitzung.openWrite("update", 0, datei.length()).use { ziel ->
                        datei.inputStream().use { it.copyTo(ziel) }
                        sitzung.fsync(ziel)
                    }
                    val veraenderbar = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        PendingIntent.FLAG_MUTABLE // Android traegt das Ergebnis ein.
                    } else {
                        0
                    }
                    val melden = PendingIntent.getBroadcast(
                        context,
                        nummer,
                        Intent(AKTION).setPackage(context.packageName),
                        PendingIntent.FLAG_UPDATE_CURRENT or veraenderbar,
                    )
                    sitzung.commit(melden.intentSender)
                }
            } catch (_: IOException) {
                Handler(context.mainLooper).post {
                    fehler(tr("Das Update konnte nicht kopiert werden.", "The update couldn't be copied."))
                }
            }
        }.start()
    }

    private fun rueckmeldung(meldung: Intent) {
        val stand = meldung.getIntExtra(PackageInstaller.EXTRA_STATUS, -1)
        when (stand) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                @Suppress("DEPRECATION")
                val nachfrage = meldung.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
                nachfrage?.let { Melder.fenster?.startActivity(it) }
            }
            // Vom Nutzer abgebrochen, oder vom Handy verhindert. Das laesst sich
            // nicht sicher unterscheiden.
            PackageInstaller.STATUS_FAILURE_ABORTED,
            PackageInstaller.STATUS_FAILURE_BLOCKED,
            -> fehler(
                meldung.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE) ?: "",
                "blockiert",
            )
            PackageInstaller.STATUS_SUCCESS -> {
                frage?.success(null)
                frage = null
            }
            PackageInstaller.STATUS_FAILURE_CONFLICT,
            PackageInstaller.STATUS_FAILURE_INCOMPATIBLE,
            -> fehler(tr(
                "Android lehnt das Update ab: Es hat einen anderen App-Schlüssel.",
                "Android rejects the update: It has a different app key.",
            ))
            else -> fehler(tr(
                "Die Installation hat nicht geklappt (Fehler $stand).",
                "The installation didn't work (error $stand).",
            ))
        }
    }

    private fun fehler(text: String, art: String = "update") {
        frage?.error(art, text, null)
        frage = null
    }
}
