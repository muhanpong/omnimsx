package io.github.muhanpong.omnimsx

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
class PerfArgs {
    lateinit var game: String
}

@InvokeArg
class UrlArgs {
    var url: String? = null
}

@InvokeArg
class ThumbArgs {
    var name: String? = null
}

@InvokeArg
class SystemBarsArgs {
    var hide: Boolean? = null
    var cutout: Boolean? = null
    var launcher: Boolean? = null
}

@InvokeArg
class GameMemoryArgs {
    var name: String? = null
    var clear: Boolean? = null
}

@InvokeArg
class OutsideArgs {
    var path: String? = null
    var action: String? = null
}

@InvokeArg
class ReceivedArgs {
    var mode: String? = null
    var keep: Array<String>? = null
    var kinds: Array<String>? = null
}

@InvokeArg
class OrientationArgs {
    var mode: String? = null
}

@InvokeArg
class LaunchArgs {
    lateinit var machine: String
    var cart: String? = null
    var disk: String? = null
    var tape: String? = null
    var commands: Array<String>? = null
    var exts: Array<String>? = null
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
                args.tape?.let { putExtra("tape", it) }
                args.commands?.let { putExtra("commands", it) }
                args.exts?.let { putExtra("exts", it) }
                putExtra("resume", args.resume)
                // A file left outside: hand our read access on to the game.
                Received.grantInto(activity, this, listOfNotNull(args.cart, args.disk, args.tape))
                // A new emulator run each time: SDL keeps global state per process.
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
            }
            activity.runOnUiThread { activity.startActivity(intent) }
            invoke.resolve()
        }
    }

    /**
     * The slow-device record the game screen (PerfMonitor) kept for one game:
     * {game, slow, ratio, fps, slowSec, sessions, seen, dismissed, powerSave,
     * thermal}. game = the save name prefix (gameBase rule).
     */
    @Command
    fun perfReport(invoke: Invoke) {
        val args = invoke.parseArgs(PerfArgs::class.java)
        bg(invoke) {
            invoke.resolve(JSObject(PerfMonitor.report(activity, args.game).toString()))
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
            ret.put("duplicates", JSArray(OmniStorage.leftoverDuplicates()))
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
            ret.put("duplicates", JSArray(OmniStorage.leftoverDuplicates()))
            invoke.resolve(ret)
        }
    }

    /**
     * sha1 of every file in share/systemroms, for the machine picker's
     * "usable / needs BIOS" status: {sha1s:[...], count}. The folder is first
     * copied to the private mirror (new or changed files only); hashes are
     * cached by name, size and time.
     */
    @Command
    fun systemRoms(invoke: Invoke) {
        bg(invoke) {
            val local = File(activity.filesDir, "home/share/systemroms")
            OmniStorage.syncDown(activity, "share/systemroms", local)
            val prefs = activity.getSharedPreferences("omnimsx-sha1", android.content.Context.MODE_PRIVATE)
            val edit = prefs.edit()
            val out = JSArray()
            var count = 0
            fun walk(dir: File, depth: Int) {
                val kids = dir.listFiles() ?: return
                for (f in kids) {
                    if (f.name.startsWith(".")) continue
                    if (f.isDirectory) { if (depth < 3) walk(f, depth + 1); continue }
                    if (f.length() > (16L shl 20)) continue
                    val key = f.absolutePath + "|" + f.length() + "|" + f.lastModified()
                    var sha = prefs.getString(key, null)
                    if (sha == null) {
                        // A zip counts by the files inside (openMSX reads
                        // single-file zips), so several sha1 may be stored.
                        sha = if (f.name.lowercase().endsWith(".zip")) zipSha1s(f) else f.inputStream().use { sha1Of(it) }
                        edit.putString(key, sha)
                    }
                    for (one in sha.split(' ')) if (one.isNotEmpty()) out.put(one)
                    count++
                }
            }
            walk(local, 0)
            edit.apply()
            invoke.resolve(JSObject().put("sha1s", out).put("count", count))
        }
    }

    private fun sha1Of(input: java.io.InputStream): String {
        val md = java.security.MessageDigest.getInstance("SHA-1")
        val buf = ByteArray(65536)
        while (true) { val n = input.read(buf); if (n <= 0) break; md.update(buf, 0, n) }
        return md.digest().joinToString("") { "%02x".format(it) }
    }

    private fun zipSha1s(f: File): String = try {
        val list = ArrayList<String>()
        java.util.zip.ZipInputStream(f.inputStream()).use { z ->
            while (true) {
                val e = z.nextEntry ?: break
                if (!e.isDirectory) list.add(sha1Of(z))
            }
        }
        list.joinToString(" ")
    } catch (e: Exception) { "" }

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
            // Files left outside (links only), marked missing when unreachable.
            val refs = Received.listRefs(activity)
            for (i in 0 until refs.length()) items.put(refs.getJSONObject(i))
            invoke.resolve(JSObject().put("items", items))
        }
    }

    /**
     * "파일 열기": pick any file (Downloads, a drive, ...) and copy it into
     * share/software (a zip is unpacked). The launcher then finds the new
     * entry in the library and starts it.
     */
    @Command
    fun openFile(invoke: Invoke) {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
        }
        startActivityForResult(invoke, intent, "filePicked")
    }

    @ActivityCallback
    fun filePicked(invoke: Invoke, result: ActivityResult) {
        val uri = result.data?.data
        if (result.resultCode != Activity.RESULT_OK || uri == null) {
            invoke.resolve(JSObject().put("count", 0).put("cancelled", true))
            return
        }
        bg(invoke) {
            val n = OmniStorage.importFiles(activity, listOf(uri), "share/software")
            invoke.resolve(JSObject().put("count", n))
        }
    }

    /**
     * Game screen rotation: "auto" | "landscape" | "portrait". Stored in a
     * small file both processes read fresh (filesDir/ui/orientation).
     */
    @Command
    fun orientation(invoke: Invoke) {
        val args = invoke.parseArgs(OrientationArgs::class.java)
        val f = File(activity.filesDir, "ui/orientation")
        val mode = args.mode
        if (mode == "auto" || mode == "landscape" || mode == "portrait") {
            f.parentFile?.mkdirs(); f.writeText(mode)
        }
        val cur = if (f.exists()) f.readText().trim() else "auto"
        invoke.resolve(JSObject().put("mode", cur))
    }

    /**
     * Android status/navigation bars (filesDir/ui/sysbars, shared with the
     * game process): hide on the game screen, use the notch, hide here too.
     * Null fields are left as they are; returns the current values.
     */
    @Command
    fun systemBars(invoke: Invoke) {
        val args = invoke.parseArgs(SystemBarsArgs::class.java)
        val s = SystemBars.read(activity)
        args.hide?.let { s.hide = it }
        args.cutout?.let { s.cutout = it }
        args.launcher?.let { s.launcher = it }
        if (args.hide != null || args.cutout != null || args.launcher != null) s.write(activity)
        activity.runOnUiThread { SystemBars.apply(activity, s.launcher) }
        invoke.resolve(JSObject().put("hide", s.hide).put("cutout", s.cutout).put("launcher", s.launcher))
    }

    /**
     * For 정보·도움말: Android/device, GPU (a throwaway EGL ES3 context), the
     * last game's openMSX version/machine/extensions (lastsession.txt, written
     * by the game screen) and the end of its messages without paths/file names.
     */
    @Command
    fun diagnostics(invoke: Invoke) {
        val o = JSObject()
        o.put("android", android.os.Build.VERSION.RELEASE + " (API " + android.os.Build.VERSION.SDK_INT + ")")
        o.put("device", android.os.Build.MANUFACTURER + " " + android.os.Build.MODEL)
        o.put("abi", android.os.Build.SUPPORTED_ABIS.firstOrNull() ?: "?")
        o.put("gl", glInfo())
        val dir = File(activity.filesDir, "ui")
        val session = File(dir, "lastsession.txt")
        o.put("session", if (session.exists()) session.readText() else "")
        val log = File(dir, "openmsx-log.txt")
        if (log.exists()) {
            val lines = log.readLines().filter { it.isNotBlank() }.takeLast(12)
            o.put("log", lines.joinToString("\n") { scrub(it) })
        }
        invoke.resolve(o)
    }

    private fun scrub(s: String): String = s
        .replace(Regex("(/[^\\s\"':]+)+"), "<경로>")
        .replace(Regex("[^\\s\"'/]+\\.(rom|ri|mx1|mx2|dsk|di1|di2|dmk|xsa|cas|wav|zip|oms|omr|txt)", RegexOption.IGNORE_CASE), "<파일>")

    private fun glInfo(): String {
        try {
            val d = android.opengl.EGL14.eglGetDisplay(android.opengl.EGL14.EGL_DEFAULT_DISPLAY)
            val v = IntArray(2)
            if (!android.opengl.EGL14.eglInitialize(d, v, 0, v, 1)) return "?"
            val attrs = intArrayOf(android.opengl.EGL14.EGL_RENDERABLE_TYPE, 0x40 /* EGL_OPENGL_ES3_BIT */, android.opengl.EGL14.EGL_SURFACE_TYPE, android.opengl.EGL14.EGL_PBUFFER_BIT, android.opengl.EGL14.EGL_NONE)
            val cfgs = arrayOfNulls<android.opengl.EGLConfig>(1); val n = IntArray(1)
            android.opengl.EGL14.eglChooseConfig(d, attrs, 0, cfgs, 0, 1, n, 0)
            if (n[0] == 0) { android.opengl.EGL14.eglTerminate(d); return "no ES3 config" }
            val ctx = android.opengl.EGL14.eglCreateContext(d, cfgs[0], android.opengl.EGL14.EGL_NO_CONTEXT, intArrayOf(android.opengl.EGL14.EGL_CONTEXT_CLIENT_VERSION, 3, android.opengl.EGL14.EGL_NONE), 0)
            val surf = android.opengl.EGL14.eglCreatePbufferSurface(d, cfgs[0], intArrayOf(android.opengl.EGL14.EGL_WIDTH, 1, android.opengl.EGL14.EGL_HEIGHT, 1, android.opengl.EGL14.EGL_NONE), 0)
            android.opengl.EGL14.eglMakeCurrent(d, surf, surf, ctx)
            val r = (android.opengl.GLES20.glGetString(android.opengl.GLES20.GL_RENDERER) ?: "?") + " · " + (android.opengl.GLES20.glGetString(android.opengl.GLES20.GL_VERSION) ?: "?")
            android.opengl.EGL14.eglMakeCurrent(d, android.opengl.EGL14.EGL_NO_SURFACE, android.opengl.EGL14.EGL_NO_SURFACE, android.opengl.EGL14.EGL_NO_CONTEXT)
            android.opengl.EGL14.eglDestroySurface(d, surf); android.opengl.EGL14.eglDestroyContext(d, ctx); android.opengl.EGL14.eglTerminate(d)
            return r
        } catch (e: Throwable) { return "?" }
    }

    /** Opens one of the app's own links (openMSX.org, the OmniMSX repository) in the browser. */
    @Command
    fun openUrl(invoke: Invoke) {
        val url = invoke.parseArgs(UrlArgs::class.java).url ?: ""
        val ok = url == "https://openmsx.org/" || url.startsWith("https://github.com/muhanpong/omnimsx")
        if (ok) activity.runOnUiThread {
            activity.startActivity(Intent(Intent.ACTION_VIEW, android.net.Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
        invoke.resolve(JSObject().put("ok", ok))
    }

    /** The picture of a game's last auto save (<game>_auto.png), as a data URL. */
    @Command
    fun autoThumb(invoke: Invoke) {
        val args = invoke.parseArgs(ThumbArgs::class.java)
        val f = File(activity.filesDir, "home/savestates/" + OpenMSXActivity.baseOf(args.name ?: "") + "_auto.png")
        val o = JSObject()
        if (f.exists() && f.length() < 2_000_000) {
            o.put("url", "data:image/png;base64," + android.util.Base64.encodeToString(f.readBytes(), android.util.Base64.NO_WRAP))
            o.put("time", f.lastModified() / 1000)
        }
        invoke.resolve(o)
    }

    /** A file handed over by "open with"/share (MainActivity), once. */
    @Command
    fun pendingOpen(invoke: Invoke) {
        val p = MainActivity.pendingOpen
        MainActivity.pendingOpen = null
        val o = JSObject()
        if (p != null && p.isNotEmpty()) {
            o.put("path", p[0].first); o.put("kind", p[0].second)
            o.put("ask", MainActivity.pendingAsk)
            MainActivity.pendingMachine?.let { o.put("machine", it) }
            MainActivity.pendingMachine = null
            val arr = org.json.JSONArray()
            for ((r, k) in p) arr.put(org.json.JSONObject().put("path", r).put("kind", k))
            o.put("list", arr)
        }
        invoke.resolve(o)
    }

    /**
     * Received files: what to do with files from other apps (mode
     * "ask" | "keep" | "once"; null reads it), and keep = paths of played-once
     * files (home/received/...) to move into the library now. Returns
     * {mode, paths: [new path relative to the user folder, in order]}.
     */
    @Command
    fun receivedFiles(invoke: Invoke) {
        val args = invoke.parseArgs(ReceivedArgs::class.java)
        bg(invoke) {
            args.mode?.let { Received.setMode(activity, it) }
            val out = JSArray()
            val keep = args.keep
            if (keep != null && keep.isNotEmpty()) {
                val home = File(activity.filesDir, "home")
                for (i in keep.indices) out.put(Received.keep(activity, home, keep[i], args.kinds?.getOrNull(i) ?: OpenMSXActivity.kindOf(keep[i])))
                if (OmniStorage.hasAccess(activity)) OmniStorage.syncUp(activity, File(home, "share/software"), "share/software")
            }
            invoke.resolve(JSObject().put("mode", Received.mode(activity)).put("paths", out))
        }
    }

    /** An outside file whose original went away: pick it again (repoint) or drop it from the list (forget). */
    @Command
    fun outsideFile(invoke: Invoke) {
        val args = invoke.parseArgs(OutsideArgs::class.java)
        val path = args.path ?: run { invoke.reject("no path"); return }
        if (!Received.isRef(path)) { invoke.reject("not an outside file"); return }
        val id = Received.refId(path)
        if (args.action == "forget") { Received.forget(activity, id); invoke.resolve(JSObject().put("done", true)); return }
        pendingRepick = id
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply { addCategory(Intent.CATEGORY_OPENABLE); type = "*/*" }
        startActivityForResult(invoke, intent, "outsidePicked")
    }
    private var pendingRepick: String? = null

    @ActivityCallback
    fun outsidePicked(invoke: Invoke, result: ActivityResult) {
        val uri = result.data?.data
        val id = pendingRepick
        pendingRepick = null
        if (result.resultCode != Activity.RESULT_OK || uri == null || id == null) { invoke.resolve(JSObject().put("done", false)); return }
        bg(invoke) {
            Received.repoint(activity, id, uri)
            invoke.resolve(JSObject().put("done", true))
        }
    }

    /** Settings remembered from the game menu for one game: {count, settings, exts}; clear = forget them. */
    @Command
    fun gameMemory(invoke: Invoke) {
        val args = invoke.parseArgs(GameMemoryArgs::class.java)
        val f = OpenMSXActivity.gameMemoryFile(activity, OpenMSXActivity.baseOf(args.name ?: ""))
        if (args.clear == true) f.delete()
        val o = try { if (f.exists()) JSObject(f.readText()) else JSObject() } catch (e: Exception) { JSObject() }
        val n = (o.optJSONObject("settings")?.length() ?: 0) + (if (o.has("exts")) 1 else 0)
        invoke.resolve(JSObject().put("count", n).put("memory", o))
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
