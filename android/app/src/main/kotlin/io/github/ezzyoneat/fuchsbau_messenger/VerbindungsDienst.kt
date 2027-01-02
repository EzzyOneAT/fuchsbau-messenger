package io.github.ezzyoneat.fuchsbau_messenger

import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * Haelt die App im Hintergrund am Leben, damit die Verbindung zum Server
 * bestehen bleibt. Android verlangt dafuer eine dauerhafte Meldung.
 */
class VerbindungsDienst : Service() {
    override fun onCreate() {
        super.onCreate()
        laeuft = true
        Sprache.laden(this)
    }

    override fun onDestroy() {
        laeuft = false
        super.onDestroy()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val meldung = Melder.bauen(this, Melder.KANAL_DIENST)
            .setContentTitle(tr("Fuchsbau wacht", "Fuchsbau is on watch"))
            .setContentText(tr(
                "Verbunden, um neue Nachrichten zu melden",
                "Connected to notify you about new messages",
            ))
            .setOngoing(true)
            .build()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startForeground(1, meldung, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
            } else {
                startForeground(1, meldung)
            }
        } catch (_: IllegalStateException) {
            stopSelf() // Android erlaubt es gerade nicht.
            return START_NOT_STICKY
        }
        // Hat Android die App beendet und den Dienst neu gestartet, muss auch
        // der Flutter-Teil wieder anlaufen.
        Melder.motor(this)
        return START_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        var laeuft = false
            private set
    }
}
