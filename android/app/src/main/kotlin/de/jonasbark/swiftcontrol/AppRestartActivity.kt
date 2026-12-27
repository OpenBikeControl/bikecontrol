package de.jonasbark.swiftcontrol

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.Process
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Restarts the app in a new process, so a downloaded Shorebird patch loads.
 *
 * Runs in its own process (":restart" in the manifest): it ends the app's
 * process, then opens the app again from here, where Android still lets it
 * start an activity, and ends itself.
 */
class AppRestartActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val appPid = intent.getIntExtra(EXTRA_APP_PID, -1)
        if (appPid > 0) Process.killProcess(appPid)
        packageManager.getLaunchIntentForPackage(packageName)?.let {
            it.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
            startActivity(it)
        }
        finish()
        Process.killProcess(Process.myPid())
    }

    companion object {
        private const val CHANNEL = "de.jonasbark.swiftcontrol/app_restart"
        private const val EXTRA_APP_PID = "appPid"

        fun register(messenger: BinaryMessenger, context: Context) {
            MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
                if (call.method != "restart") return@setMethodCallHandler result.notImplemented()
                try {
                    context.startActivity(
                        Intent(context, AppRestartActivity::class.java)
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            .putExtra(EXTRA_APP_PID, Process.myPid()),
                    )
                    result.success(true)
                } catch (e: Exception) {
                    result.error("restart_failed", e.message, null)
                }
            }
        }
    }
}
