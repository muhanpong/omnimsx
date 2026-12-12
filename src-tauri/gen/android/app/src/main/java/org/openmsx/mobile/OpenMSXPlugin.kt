package org.openmsx.mobile

import android.app.Activity
import android.content.Intent
import app.tauri.annotation.Command
import app.tauri.annotation.InvokeArg
import app.tauri.annotation.TauriPlugin
import app.tauri.plugin.Invoke
import app.tauri.plugin.JSObject
import app.tauri.plugin.Plugin

@InvokeArg
class LaunchArgs {
    lateinit var machine: String
    var cart: String? = null
    var disk: String? = null
    var commands: Array<String>? = null
}

/** Bridge from the Tauri webview to the native openMSX game screen. */
@TauriPlugin
class OpenMSXPlugin(private val activity: Activity) : Plugin(activity) {

    /** Starts OpenMSXActivity (own process, OpenGL ES 3.0 via SDL3). */
    @Command
    fun launch(invoke: Invoke) {
        val args = invoke.parseArgs(LaunchArgs::class.java)
        val intent = Intent(activity, OpenMSXActivity::class.java).apply {
            putExtra("machine", args.machine)
            args.cart?.let { putExtra("cart", it) }
            args.disk?.let { putExtra("disk", it) }
            args.commands?.let { putExtra("commands", it) }
            putExtra("romDir", romDirFile().absolutePath)
            // A new emulator run each time: SDL keeps global state per process.
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
        }
        activity.startActivity(intent)
        invoke.resolve()
    }

    private fun romDirFile(): java.io.File {
        val dir = activity.getExternalFilesDir("roms") ?: activity.filesDir.resolve("roms")
        dir.mkdirs()
        return dir
    }

    /** Folder the library scans for the user's own ROM / disk / tape files. */
    @Command
    fun romDir(invoke: Invoke) {
        val dir = romDirFile()
        val ret = JSObject()
        ret.put("path", dir.absolutePath)
        invoke.resolve(ret)
    }
}
