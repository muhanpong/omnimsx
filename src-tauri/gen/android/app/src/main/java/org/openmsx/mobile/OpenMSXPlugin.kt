package org.openmsx.mobile

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import androidx.activity.result.ActivityResult
import app.tauri.annotation.ActivityCallback
import app.tauri.annotation.Command
import app.tauri.annotation.InvokeArg
import app.tauri.annotation.TauriPlugin
import app.tauri.plugin.Invoke
import app.tauri.plugin.JSArray
import app.tauri.plugin.JSObject
import app.tauri.plugin.Plugin
import java.io.File

@InvokeArg
class LaunchArgs {
    lateinit var machine: String
    var cart: String? = null
    var disk: String? = null
    var commands: Array<String>? = null
    var resume: Boolean = false
}

/**
 * Bridge from the Tauri webview to the native openMSX game screen and to
 * the user folder Documents/OmniMSX (one folder granted through the system
 * folder picker; see OmniStorage).
 */
@TauriPlugin
class OpenMSXPlugin(private val activity: Activity) : Plugin(activity) {

    private fun bg(invoke: Invoke, work: () -> Unit) {
        Thread({
            try { work() } catch (e: Exception) { invoke.reject(e.message ?: e.toString()) }
        }, "omnimsx-plugin").start()
    }

    /**
     * Copies the user folder down to the private mirror (new or changed
     * files only), then starts OpenMSXActivity (own process, GLES via SDL3).
     * cart / disk are paths relative to the user folder.
     */
    @Command
    fun launch(invoke: Invoke) {
        val args = invoke.parseArgs(LaunchArgs::class.java)
        bg(invoke) {
            val home = File(activity.filesDir, "home")
            OmniStorage.DIRS.forEach { File(home, it).mkdirs() }
            if (OmniStorage.hasAccess(activity)) {
                for (rel in OmniStorage.DOWN) OmniStorage.syncDown(activity, rel, File(home, rel))
            }
            val intent = Intent(activity, OpenMSXActivity::class.java).apply {
                putExtra("machine", args.machine)
                args.cart?.let { putExtra("cart", it) }
                args.disk?.let { putExtra("disk", it) }
                args.commands?.let { putExtra("commands", it) }
                putExtra("resume", args.resume)
                // A new emulator run each time: SDL keeps global state per process.
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
            }
            activity.runOnUiThread { activity.startActivity(intent) }
            invoke.resolve()
        }
    }

    /** Where the user folder is, for display. */
    @Command
    fun romDir(invoke: Invoke) {
        val ret = JSObject()
        ret.put("path", OmniStorage.displayPath(activity))
        invoke.resolve(ret)
    }

    /** Whether the folder is connected, and whether share/systemroms is empty. */
    @Command
    fun storageStatus(invoke: Invoke) {
        bg(invoke) {
            val granted = OmniStorage.ensureFolders(activity)
            val ret = JSObject()
            ret.put("granted", granted)
            ret.put("root", OmniStorage.displayPath(activity))
            ret.put("needsBios", granted && OmniStorage.isEmpty(activity, "share/systemroms"))
            invoke.resolve(ret)
        }
    }

    /** System folder picker, opened at Documents/OmniMSX. */
    @Command
    fun requestStorage(invoke: Invoke) {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            putExtra(DocumentsContract.EXTRA_INITIAL_URI, OmniStorage.initialUri())
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                    or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
        }
        startActivityForResult(invoke, intent, "storagePicked")
    }

    @ActivityCallback
    fun storagePicked(invoke: Invoke, result: ActivityResult) {
        val uri = result.data?.data
        if (result.resultCode != Activity.RESULT_OK || uri == null) {
            invoke.resolve(JSObject().put("granted", false))
            return
        }
        bg(invoke) {
            OmniStorage.takeTree(activity, uri)
            val granted = OmniStorage.ensureFolders(activity)
            val ret = JSObject()
            ret.put("granted", granted)
            ret.put("root", OmniStorage.displayPath(activity))
            ret.put("needsBios", granted && OmniStorage.isEmpty(activity, "share/systemroms"))
            invoke.resolve(ret)
        }
    }

    /** ROM / disk / tape files in share/software: {items:[{name,path,kind,size}]}. */
    @Command
    fun listMedia(invoke: Invoke) {
        bg(invoke) {
            val items = JSArray()
            for (m in OmniStorage.listSoftware(activity)) {
                val o = JSObject()
                o.put("name", m.name)
                o.put("path", m.rel)
                o.put("kind", m.kind)
                o.put("size", m.size)
                items.put(o)
            }
            invoke.resolve(JSObject().put("items", items))
        }
    }

    /** Pick system ROM files (zip too) and copy them into share/systemroms. */
    @Command
    fun importBiosFiles(invoke: Invoke) {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        }
        startActivityForResult(invoke, intent, "biosFilesPicked")
    }

    @ActivityCallback
    fun biosFilesPicked(invoke: Invoke, result: ActivityResult) {
        val data = result.data
        if (result.resultCode != Activity.RESULT_OK || data == null) {
            invoke.resolve(JSObject().put("count", 0).put("cancelled", true))
            return
        }
        val uris = ArrayList<Uri>()
        data.clipData?.let { clip -> for (i in 0 until clip.itemCount) uris.add(clip.getItemAt(i).uri) }
        if (uris.isEmpty()) data.data?.let { uris.add(it) }
        bg(invoke) {
            val n = OmniStorage.importFiles(activity, uris, "share/systemroms")
            invoke.resolve(JSObject().put("count", n))
        }
    }

    /** Pick a folder that holds system ROMs and copy its files in. */
    @Command
    fun importBiosFolder(invoke: Invoke) {
        startActivityForResult(invoke, Intent(Intent.ACTION_OPEN_DOCUMENT_TREE), "biosFolderPicked")
    }

    @ActivityCallback
    fun biosFolderPicked(invoke: Invoke, result: ActivityResult) {
        val uri = result.data?.data
        if (result.resultCode != Activity.RESULT_OK || uri == null) {
            invoke.resolve(JSObject().put("count", 0).put("cancelled", true))
            return
        }
        bg(invoke) {
            val n = OmniStorage.importTree(activity, uri, "share/systemroms")
            invoke.resolve(JSObject().put("count", n))
        }
    }
}
