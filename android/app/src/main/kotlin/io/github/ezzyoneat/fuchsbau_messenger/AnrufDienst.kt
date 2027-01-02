package io.github.ezzyoneat.fuchsbau_messenger

import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * Laeuft nur waehrend eines Anrufs. Ohne ihn schaltet Android das Mikrofon ab,
 * sobald man die App wechselt. Die Meldung zeigt, dass es an ist.
 */
class AnrufDienst : Service() {
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val meldung = Melder.bauen(this, Melder.KANAL_DIENST)
            .setContentTitle(tr("Anruf", "Call"))
            .setContentText(tr("Antippen zum Zurückkehren", "Tap to return"))
            .setOngoing(true)
            .build()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                startForeground(5, meldung, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
            } else {
                startForeground(5, meldung)
            }
        } catch (_: IllegalStateException) {
            stopSelf() // Dann geht der Anruf nur, solange die App offen ist.
        }
        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null
}

/** Der Knopf "Ablehnen" in der Meldung. */
class AnrufAblehnen : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = Anruf.ablehnen(context)
}
