package io.github.ezzyoneat.fuchsbau_messenger

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo

/** Android schliesst die App bei einem Update. Danach meldet sie sich hier. */
class Aktualisiert : BroadcastReceiver() {
    override fun onReceive(context: Context, meldung: Intent) {
        // Beim Start aus Android Studio stoert die Meldung nur.
        val test = context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0
        if (meldung.action == Intent.ACTION_MY_PACKAGE_REPLACED && !test) {
            Melder.aktualisiert(context)
        }
    }
}
