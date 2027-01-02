package io.github.ezzyoneat.fuchsbau_messenger

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/** Meldungen fuer den Flutter-Teil. Der Gegenpart steht in lib/melder.dart. */
@SuppressLint("StaticFieldLeak") // MainActivity.onDestroy raeumt "fenster" auf.
object Melder {
    const val FRAGE = 1
    const val KANAL_DIENST = "verbindung"
    const val KANAL_ANRUF = "anrufe"
    private const val KANAL_NEU = "nachrichten"
    private const val MOTOR = "fuchsbau"
    private const val MELDUNG = 2
    private const val UPDATE = 3

    var fenster: Activity? = null
    private var frage: MethodChannel.Result? = null

    /** Der Motor, in dem die Flutter-App laeuft. Es gibt immer nur einen. */
    fun motor(context: Context): FlutterEngine {
        FlutterEngineCache.getInstance().get(MOTOR)?.let { return it }
        val app = context.applicationContext
        Sprache.laden(app)
        val motor = FlutterEngine(app)
        MethodChannel(motor.dartExecutor.binaryMessenger, "fuchsbau/melder")
            .setMethodCallHandler { aufruf, antwort ->
                when (aufruf.method) {
                    "hintergrund" -> hintergrund(app, aufruf.arguments == true, antwort)
                    "melden" -> {
                        melden(app, MELDUNG, "Fuchsbau", aufruf.arguments as String)
                        antwort.success(null)
                    }
                    "weg" -> {
                        verwalter(app).cancel(MELDUNG)
                        antwort.success(null)
                    }
                    "akku_frei" -> antwort.success(
                        app.getSystemService(PowerManager::class.java)
                            .isIgnoringBatteryOptimizations(app.packageName),
                    )
                    "akku_fragen" -> {
                        akkuFragen(app)
                        antwort.success(null)
                    }
                    "dienst_sichtbar" -> antwort.success(dienstSichtbar(app))
                    "dienst_ausblenden" -> {
                        dienstAusblenden(app)
                        antwort.success(null)
                    }
                    "webseite" -> antwort.success(browser(aufruf.arguments as String))
                    else -> antwort.notImplemented()
                }
            }
        Sprache.anmelden(app, motor.dartExecutor.binaryMessenger)
        Bildwahl.anmelden(motor.dartExecutor.binaryMessenger)
        Dateiwahl.anmelden(motor.dartExecutor.binaryMessenger)
        Ton.anmelden(app, motor.dartExecutor.binaryMessenger)
        Anruf.anmelden(app, motor.dartExecutor.binaryMessenger)
        Installateur.anmelden(app, motor.dartExecutor.binaryMessenger)
        Filmgeraet.anmelden(app, motor.dartExecutor.binaryMessenger)
        VideoFenster.anmelden(motor.dartExecutor.binaryMessenger)
        Sperre.anmelden(motor.dartExecutor.binaryMessenger)
        ScannerFenster.anmelden(motor.dartExecutor.binaryMessenger)
        motor.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint.createDefault(),
        )
        FlutterEngineCache.getInstance().put(MOTOR, motor)
        return motor
    }

    fun verwalter(context: Context): NotificationManager =
        context.getSystemService(NotificationManager::class.java)

    // --- Im Hintergrund verbunden bleiben -------------------------------

    private fun hintergrund(context: Context, an: Boolean, antwort: MethodChannel.Result) {
        val dienst = Intent(context, VerbindungsDienst::class.java)
        if (!an) {
            context.stopService(dienst)
            verwalter(context).cancel(MELDUNG)
            antwort.success(true)
            return
        }
        val f = fenster
        if (!erlaubt(context) && f != null && frage == null &&
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU
        ) {
            frage = antwort
            f.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), FRAGE)
            return
        }
        antwort.success(starten(context))
    }

    fun erlaubnisBeantwortet() {
        val antwort = frage ?: return
        frage = null
        antwort.success(fenster?.let { starten(it.applicationContext) } ?: false)
    }

    fun erlaubt(context: Context): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED

    fun starten(context: Context): Boolean {
        if (!erlaubt(context)) return false
        val dienst = Intent(context, VerbindungsDienst::class.java)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(dienst)
            } else {
                context.startService(dienst)
            }
        } catch (_: IllegalStateException) {
            // Android erlaubt den Start gerade nicht (App im Hintergrund).
            // Beim naechsten Oeffnen der App klappt es wieder.
        }
        return true
    }

    @SuppressLint("BatteryLife") // Kein Google-Push, darum noetig.
    private fun akkuFragen(context: Context) {
        val intent = Intent(
            Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
            Uri.parse("package:${context.packageName}"),
        )
        fenster?.startActivity(intent)
    }

    // --- Die Dauermeldung "Fuchsbau wacht" --------------------------------
    // Android verlangt sie fuer den Dienst. Eine App darf sie nicht selbst
    // verstecken, aber der Nutzer darf ihre Kategorie ausschalten. Der
    // Dienst laeuft dann unsichtbar weiter.

    private fun dienstSichtbar(context: Context): Boolean? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return null
        val kanal = verwalter(context).getNotificationChannel(KANAL_DIENST) ?: return false
        return kanal.importance != NotificationManager.IMPORTANCE_NONE
    }

    private fun dienstAusblenden(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        fenster?.startActivity(
            Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                .putExtra(Settings.EXTRA_CHANNEL_ID, KANAL_DIENST),
        )
    }

    /** Oeffnet eine Webseite ausserhalb der App. false: Es gibt keinen Browser. */
    private fun browser(adresse: String): Boolean {
        val ziel = Uri.parse(adresse)
        // Alles andere koennte eine App starten oder eine Datei oeffnen.
        if (ziel.scheme != "https" && ziel.scheme != "http") return false
        val f = fenster ?: return false
        return try {
            f.startActivity(
                Intent(Intent.ACTION_VIEW, ziel).addCategory(Intent.CATEGORY_BROWSABLE),
            )
            true
        } catch (_: ActivityNotFoundException) {
            false
        }
    }

    // --- Meldungen ------------------------------------------------------

    fun bauen(context: Context, kanal: String): Notification.Builder {
        val oeffnen = PendingIntent.getActivity(
            context,
            0,
            // Genau wie beim Tippen auf das Symbol. Sonst haelt Android es fuer
            // eine zweite App und zeigt sie doppelt in der Uebersicht.
            Intent(Intent.ACTION_MAIN)
                .addCategory(Intent.CATEGORY_LAUNCHER)
                .setClass(context, MainActivity::class.java)
                .addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED,
                ),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val bau = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            verwalter(context).createNotificationChannels(
                listOf(
                    NotificationChannel(
                        KANAL_DIENST,
                        tr("Im Hintergrund verbunden", "Connected in the background"),
                        NotificationManager.IMPORTANCE_MIN,
                    ).apply { setShowBadge(false) },
                    NotificationChannel(
                        KANAL_NEU,
                        tr("Neue Nachrichten", "New messages"),
                        NotificationManager.IMPORTANCE_HIGH,
                    ),
                    NotificationChannel(
                        KANAL_ANRUF,
                        tr("Anrufe", "Calls"),
                        NotificationManager.IMPORTANCE_HIGH,
                    ).apply { setSound(null, null) }, // Es klingelt schon Anruf.kt.
                ),
            )
            Notification.Builder(context, kanal)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }
        return bau
            .setSmallIcon(R.drawable.ic_melder)
            .setColor(0xFFFF8A3D.toInt())
            .setContentIntent(oeffnen)
    }

    fun aktualisiert(context: Context) {
        Sprache.laden(context)
        melden(
            context,
            UPDATE,
            tr("Fuchsbau wurde aktualisiert", "Fuchsbau was updated"),
            tr("Antippen zum Öffnen", "Tap to open"),
        )
    }

    fun geoeffnet(context: Context) = verwalter(context).cancel(UPDATE)

    /** Der Text enthaelt nie einen Namen oder Inhalt, nur die Anzahl. */
    private fun melden(context: Context, nummer: Int, titel: String, text: String) {
        if (!erlaubt(context)) return
        verwalter(context).notify(
            nummer,
            bauen(context, KANAL_NEU)
                .setContentTitle(titel)
                .setContentText(text)
                .setCategory(Notification.CATEGORY_MESSAGE)
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setAutoCancel(true)
                .build(),
        )
    }
}
