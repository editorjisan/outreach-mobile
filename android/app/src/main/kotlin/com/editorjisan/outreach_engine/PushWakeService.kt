package com.editorjisan.outreach_engine

import android.content.Context
import android.content.Intent
import android.util.Log
import androidx.core.content.ContextCompat
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage

/**
 * Wake-up by Firebase push. XOS "Hiber" freezes the app, but always lets Google push messages through,
 * so a high-priority push from the cloud timer thaws the app and starts / kicks the 24/7 engine.
 */
class PushWakeService : FirebaseMessagingService() {
    override fun onMessageReceived(message: RemoteMessage) {
        Log.i(TAG, "push wake-up (${message.data})")
        wakeEngine(applicationContext)
    }

    override fun onNewToken(token: String) {
        saveToken(applicationContext, token)
    }

    companion object {
        private const val TAG = "PushWake"
        private const val ENGINE = "id.flutter.flutter_background_service.BackgroundService"

        fun wakeEngine(ctx: Context) {
            try {
                // A user-pressed "Stop engine" stays stopped (the service checks this flag itself too)
                val p = ctx.getSharedPreferences("id.flutter.background_service", Context.MODE_PRIVATE)
                if (p.getBoolean("is_manually_stopped", false)) return
                ContextCompat.startForegroundService(ctx, Intent().setClassName(ctx.packageName, ENGINE).putExtra("fromPush", true))
            } catch (e: Exception) {
                Log.w(TAG, "could not wake engine: $e")
            }
        }

        /** The Dart side uploads it to the cloud (settings key "androidFcmToken"). */
        fun saveToken(ctx: Context, token: String) {
            ctx.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE).edit()
                .putString("flutter.fcm_token", token).apply()
        }

        fun refreshToken(ctx: Context) {
            try {
                FirebaseMessaging.getInstance().token.addOnSuccessListener { t -> if (!t.isNullOrBlank()) saveToken(ctx.applicationContext, t) }
            } catch (e: Exception) {
                Log.w(TAG, "token fetch failed: $e")
            }
        }
    }
}
