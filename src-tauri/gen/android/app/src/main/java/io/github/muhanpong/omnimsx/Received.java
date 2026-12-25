package io.github.muhanpong.omnimsx;

import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import android.util.Log;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.File;

/**
 * Files opened from other apps ("open with" / share): kept in the library or
 * played from where they are.
 *
 * - Library: copied to share/software/roms, disks, tapes, texts by kind (a
 *   zip with several files into a folder of its own under its kind).
 * - Outside ("이번만"): nothing is copied. Only a link is kept in
 *   filesDir/ui/refs.json: the content URI (persisted when the sending app
 *   allows it), name, kind, size and sha1. The library lists it as an outside
 *   file; when it is played, the game process opens the URI and openMSX reads
 *   it through cache/refs/<id>/<name> -> /proc/self/fd/N (a symlink, so the
 *   file name and extension stay). If the original is gone or the permission
 *   lapsed, the library shows it as missing with "다시 고르기".
 *   A disk still gets its usual work copy (persistent/disks/<game>/), since
 *   the game writes to it.
 *
 * The choice is filesDir/ui/openwith: "ask" (default), "keep" or "once".
 * A file the library already has (same sha1) is always used from there.
 */
final class Received {
    private Received() { }

    private static final String TAG = "OmniMSX";
    /** Launch path of an outside file: ref:<id>/<name>. */
    static final String REF = "ref:";
    private static final Object LOCK = new Object();

    // ---------- the choice ----------
    static String mode(Context c) {
        File f = new File(c.getFilesDir(), "ui/openwith");
        try {
            if (f.exists()) {
                String m = new String(java.nio.file.Files.readAllBytes(f.toPath()), java.nio.charset.StandardCharsets.UTF_8).trim();
                if (m.equals("keep") || m.equals("once")) return m;
            }
        } catch (Exception ignored) { }
        return "ask";
    }

    static void setMode(Context c, String m) {
        if (!m.equals("ask") && !m.equals("keep") && !m.equals("once")) return;
        File f = new File(c.getFilesDir(), "ui/openwith");
        f.getParentFile().mkdirs();
        try { java.nio.file.Files.write(f.toPath(), m.getBytes(java.nio.charset.StandardCharsets.UTF_8)); }
        catch (Exception ignored) { }
    }

    /** Library folder for a kind: share/software/roms/ etc. */
    static String libraryDir(String kind) {
        switch (kind == null ? "" : kind) {
            case "ROM": return "share/software/roms/";
            case "DSK": return "share/software/disks/";
            case "CAS": return "share/software/tapes/";
            case "TXT": return "share/software/texts/";
            default: return "share/software/";
        }
    }

    static boolean isRef(String path) { return path != null && path.startsWith(REF); }
    static String refId(String path) {
        String s = path.substring(REF.length());
        int i = s.indexOf('/');
        return i < 0 ? s : s.substring(0, i);
    }

    // ---------- links (filesDir/ui/refs.json) ----------
    private static File refsFile(Context c) { return new File(c.getFilesDir(), "ui/refs.json"); }

    private static JSONArray readRefs(Context c) {
        try {
            File f = refsFile(c);
            if (!f.exists()) return new JSONArray();
            return new JSONArray(new String(java.nio.file.Files.readAllBytes(f.toPath()), java.nio.charset.StandardCharsets.UTF_8));
        } catch (Exception e) { return new JSONArray(); }
    }
    private static void writeRefs(Context c, JSONArray a) {
        File f = refsFile(c);
        f.getParentFile().mkdirs();
        try {
            File tmp = new File(f.getPath() + ".tmp");
            java.nio.file.Files.write(tmp.toPath(), a.toString().getBytes(java.nio.charset.StandardCharsets.UTF_8));
            if (!tmp.renameTo(f)) java.nio.file.Files.write(f.toPath(), a.toString().getBytes(java.nio.charset.StandardCharsets.UTF_8));
        } catch (Exception e) { Log.w(TAG, "refs", e); }
    }

    /**
     * Remembers an outside file and returns its launch path (ref:<id>/<name>).
     * The same sha1 again reuses its entry (newest URI wins).
     */
    static String addRef(Context c, Uri uri, String name, String kind, long size, String sha) {
        boolean persisted = false;
        try {
            c.getContentResolver().takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION);
            persisted = true;
        } catch (Exception ignored) { } // the sending app gave a one-time grant only
        synchronized (LOCK) {
            JSONArray a = readRefs(c);
            String id = sha.substring(0, 12);
            JSONArray out = new JSONArray();
            for (int i = 0; i < a.length(); i++) {
                JSONObject o = a.optJSONObject(i);
                if (o != null && !id.equals(o.optString("id"))) out.put(o);
            }
            try {
                out.put(new JSONObject().put("id", id).put("uri", uri.toString()).put("name", name).put("kind", kind)
                        .put("size", size).put("sha1", sha).put("persisted", persisted).put("time", System.currentTimeMillis()));
            } catch (Exception ignored) { }
            writeRefs(c, out);
            return REF + id + "/" + name;
        }
    }

    static JSONObject ref(Context c, String id) {
        JSONArray a = readRefs(c);
        for (int i = 0; i < a.length(); i++) {
            JSONObject o = a.optJSONObject(i);
            if (o != null && id.equals(o.optString("id"))) return o;
        }
        return null;
    }

    static void forget(Context c, String id) {
        synchronized (LOCK) {
            JSONArray a = readRefs(c), out = new JSONArray();
            for (int i = 0; i < a.length(); i++) {
                JSONObject o = a.optJSONObject(i);
                if (o != null && !id.equals(o.optString("id"))) out.put(o);
            }
            writeRefs(c, out);
        }
    }

    /** Points an entry at a newly picked file (after "다시 고르기"). */
    static void repoint(Context c, String id, Uri uri) {
        try { c.getContentResolver().takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION); } catch (Exception ignored) { }
        synchronized (LOCK) {
            JSONArray a = readRefs(c);
            for (int i = 0; i < a.length(); i++) {
                JSONObject o = a.optJSONObject(i);
                if (o != null && id.equals(o.optString("id"))) { try { o.put("uri", uri.toString()).put("persisted", true); } catch (Exception ignored) { } }
            }
            writeRefs(c, a);
        }
    }

    /**
     * Passes our read access to the originals on to the next screen. A
     * sending app that gives only a one-time grant (no persistable one)
     * gives it to the screen that received the file; each screen hands it on
     * (ClipData + FLAG_GRANT_READ_URI_PERMISSION). After the app is closed
     * such a link shows as missing until the file is picked again.
     */
    static android.content.Intent grantInto(Context c, android.content.Intent i, java.util.Collection<String> paths) {
        android.content.ClipData clip = null;
        for (String p : paths) {
            if (!isRef(p)) continue;
            JSONObject o = ref(c, refId(p));
            if (o == null) continue;
            Uri u = Uri.parse(o.optString("uri"));
            if (clip == null) clip = android.content.ClipData.newRawUri("omnimsx", u);
            else clip.addItem(new android.content.ClipData.Item(u));
        }
        if (clip != null) { i.setClipData(clip); i.addFlags(android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION); }
        return i;
    }

    /** Can the original still be opened? */
    static boolean reachable(Context c, JSONObject o) {
        try (ParcelFileDescriptor p = c.getContentResolver().openFileDescriptor(Uri.parse(o.optString("uri")), "r")) {
            return p != null;
        } catch (Exception e) { return false; }
    }

    /** Library rows for the outside files: {name, path, kind, size, outside, missing}. */
    static JSONArray listRefs(Context c) {
        JSONArray a = readRefs(c), out = new JSONArray();
        for (int i = 0; i < a.length(); i++) {
            JSONObject o = a.optJSONObject(i);
            if (o == null) continue;
            try {
                out.put(new JSONObject().put("name", o.optString("name")).put("path", REF + o.optString("id") + "/" + o.optString("name"))
                        .put("kind", o.optString("kind")).put("size", o.optLong("size")).put("outside", true).put("missing", !reachable(c, o)));
            } catch (Exception ignored) { }
        }
        return out;
    }

    // ---------- opening an outside file in the game process ----------
    private static final java.util.List<ParcelFileDescriptor> open = new java.util.ArrayList<>();

    /**
     * A path openMSX can read for ref:<id>/<name>: cache/refs/<id>/<name>, a
     * symlink to /proc/self/fd/N of the open original (kept open while the
     * game runs). Null when the original can't be opened.
     */
    static String openForGame(Context c, String path) {
        String id = refId(path);
        JSONObject o = ref(c, id);
        if (o == null) return null;
        try {
            ParcelFileDescriptor p = c.getContentResolver().openFileDescriptor(Uri.parse(o.optString("uri")), "r");
            if (p == null) return null;
            synchronized (open) { open.add(p); }
            File dir = new File(c.getCacheDir(), "refs/" + id);
            dir.mkdirs();
            File link = new File(dir, o.optString("name"));
            link.delete();
            android.system.Os.symlink("/proc/self/fd/" + p.getFd(), link.getAbsolutePath());
            return link.getAbsolutePath();
        } catch (Exception e) {
            Log.w(TAG, "open outside file " + path, e);
            return null;
        }
    }

    /** Copies an outside file into the library ("보관"), returns the new path relative to home. */
    static String keep(Context c, File home, String path, String kind) {
        if (!isRef(path)) return path;
        String id = refId(path);
        JSONObject o = ref(c, id);
        if (o == null) return path;
        String name = o.optString("name");
        String dir = libraryDir(kind);
        File to = new File(home, dir + name);
        to.getParentFile().mkdirs();
        String stem = name.contains(".") ? name.substring(0, name.lastIndexOf('.')) : name;
        String ext = name.contains(".") ? name.substring(name.lastIndexOf('.')) : "";
        for (int i = 2; to.exists(); i++) to = new File(home, dir + stem + "-" + i + ext);
        ContentResolver r = c.getContentResolver();
        try (java.io.InputStream in = r.openInputStream(Uri.parse(o.optString("uri")));
             java.io.OutputStream os = new java.io.FileOutputStream(to)) {
            if (in == null) return path;
            byte[] b = new byte[64 * 1024];
            for (int n; (n = in.read(b)) > 0; ) os.write(b, 0, n);
        } catch (Exception e) { to.delete(); Log.w(TAG, "keep " + path, e); return path; }
        forget(c, id);
        return to.getAbsolutePath().substring(home.getAbsolutePath().length() + 1);
    }
}
