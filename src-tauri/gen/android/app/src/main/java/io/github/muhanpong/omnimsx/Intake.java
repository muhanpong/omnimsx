package io.github.muhanpong.omnimsx;

import android.content.ContentResolver;
import android.content.Context;
import android.database.Cursor;
import android.net.Uri;
import android.provider.OpenableColumns;
import android.util.Log;

import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.zip.ZipEntry;
import java.util.zip.ZipInputStream;

/**
 * Takes files in from outside the app (another app's "open with"/"share",
 * or the game menu's file picker): a known system ROM (sha1) goes to
 * share/systemroms, a save state/replay to its folder, an MSX file into the
 * library (mode keep, or a zip of several files) or, to play it from where
 * it is, only a link to the original (see Received). Same rules wherever
 * the file came from. Call add() per file (not on the UI thread), then
 * finish(); the results are in rels/kinds (paths relative to home).
 */
final class Intake {
    private static final String TAG = "OmniMSX";
    private static final long MAX = 64L << 20;

    final Context c;
    final File home;
    final String mode;
    final java.util.List<String> rels = new java.util.ArrayList<>();
    final java.util.List<String> kinds = new java.util.ArrayList<>();
    final java.util.List<String> refsMade = new java.util.ArrayList<>();
    /** Name of the first file taken in (the zip's own name for a zip). */
    String firstName;

    Intake(Context c) {
        this.c = c;
        home = new File(c.getFilesDir(), "home");
        for (String d : OmniStorage.DIRS) new File(home, d).mkdirs();
        sysroms = loadSysroms();
        mode = Received.mode(c);
        // 0.19 kept played-once copies in home/received/; links replaced them.
        File old = new File(home, "received");
        if (old.exists()) { try (java.util.stream.Stream<java.nio.file.Path> w = java.nio.file.Files.walk(old.toPath())) {
            w.sorted(java.util.Comparator.reverseOrder()).forEach(x -> x.toFile().delete()); } catch (Exception ignored) { } }
    }

    /** Takes in one file; false if it could not be read. */
    boolean add(Uri src) {
        ContentResolver r = c.getContentResolver();
        String name = displayName(r, src);
        if (name == null) name = src.getLastPathSegment();
        if (name == null) return false;
        name = name.substring(name.lastIndexOf('/') + 1);
        if (firstName == null) firstName = name;
        File tmp = new File(c.getCacheDir(), "incoming-" + System.nanoTime());
        String sha;
        try (InputStream is = r.openInputStream(src)) {
            if (is == null) return false;
            sha = copy(is, tmp);
        } catch (Exception e) {
            Log.w(TAG, "take in " + name, e);
            tmp.delete();
            return false;
        }
        srcUri = src; srcName = name; srcSha = sha; srcSize = tmp.length();
        if (name.toLowerCase().endsWith(".zip")) {
            // openMSX only reads a zip's first file, and a zip may be a BIOS
            // pack: unpack every MSX file, BIOS files go to share/systemroms.
            java.util.List<String> entries = zipEntries(tmp);
            // One file in it: openMSX reads it from the zip, so it can stay
            // outside as a link. Several: they go to the library.
            canRef = entries.size() == 1;
            String dir = entries.size() > 1 ? name.substring(0, name.length() - 4).replaceAll("[/\\\\]", "_") + "/" : "";
            try (ZipInputStream z = new ZipInputStream(new java.io.FileInputStream(tmp))) {
                for (ZipEntry e; (e = z.getNextEntry()) != null; ) {
                    if (e.isDirectory()) continue;
                    String en = e.getName().substring(e.getName().lastIndexOf('/') + 1);
                    if (en.isEmpty() || en.startsWith(".")) continue;
                    File part = new File(c.getCacheDir(), "entry-" + System.nanoTime());
                    String esha = copy(z, part);
                    place(home, part, en, esha, dir, rels, kinds);
                }
            } catch (Exception e) { Log.w(TAG, "unzip " + name, e); }
            tmp.delete();
        } else {
            canRef = true;
            place(home, tmp, name, sha, "", rels, kinds);
        }
        return true;
    }

    /** Keeps a copy in Documents/OmniMSX too, and brings the mirror up to date. */
    void finish() {
        if (rels.isEmpty() || !OmniStorage.hasAccess(c)) return;
        for (String d : new String[] { "share/software", "share/systemroms", "savestates", "replays" }) OmniStorage.syncUp(c, new File(home, d), d);
        for (String d : OmniStorage.DOWN) OmniStorage.syncDown(c, d, new File(home, d));
    }

    private final java.util.Set<String> sysroms;
    // The received file itself, for a link instead of a copy (see Received).
    private Uri srcUri;
    private String srcName, srcSha;
    private long srcSize;
    private boolean canRef;

    /** sha1 of every system ROM openMSX knows (assets/sysrom-sha1.txt, scripts/mk_sysrom_sha1.py). */
    private java.util.Set<String> loadSysroms() {
        java.util.Set<String> set = new java.util.HashSet<>();
        try (java.io.BufferedReader b = new java.io.BufferedReader(new java.io.InputStreamReader(c.getAssets().open("sysrom-sha1.txt")))) {
            for (String l; (l = b.readLine()) != null; ) if (!l.isEmpty()) set.add(l.trim());
        } catch (Exception e) { Log.w(TAG, "sysrom list", e); }
        return set;
    }

    /** Copies into 'to' (size-capped) and returns the sha1. */
    private static String copy(InputStream is, File to) throws java.io.IOException {
        java.security.MessageDigest md;
        try { md = java.security.MessageDigest.getInstance("SHA-1"); } catch (Exception e) { throw new java.io.IOException(e); }
        try (OutputStream os = new FileOutputStream(to)) {
            byte[] b = new byte[64 * 1024];
            long total = 0;
            for (int n; (n = is.read(b)) > 0; ) {
                total += n;
                if (total > MAX) throw new java.io.IOException("too big");
                md.update(b, 0, n);
                os.write(b, 0, n);
            }
        } catch (java.io.IOException e) { to.delete(); throw e; }
        StringBuilder sb = new StringBuilder();
        for (byte x : md.digest()) sb.append(String.format("%02x", x));
        return sb.toString();
    }

    /**
     * Puts one received file where it belongs: a known system ROM (by sha1)
     * into share/systemroms, a save state/replay into its folder, an MSX file
     * into its library folder (mode keep, or a zip of several files) under
     * 'set' (a zip's own folder, or ""), else only a link to the original
     * (mode once / ask), unless the library already has the same file
     * (sha1), then that one is used. Anything else is dropped.
     */
    private void place(File home, File f, String name, String sha, String set, java.util.List<String> rels, java.util.List<String> kinds) {
        String kind = kindOf(name);
        String relDir;
        if (sysroms.contains(sha)) { kind = "BIOS"; relDir = "share/systemroms/"; }
        else if (kind == null) { f.delete(); return; }
        else if ("OMS".equals(kind)) relDir = "savestates/";
        else if ("OMR".equals(kind)) relDir = "replays/";
        else {
            String dup = findSame(new File(home, "share/software"), f.length(), sha, home);
            if (dup != null) { f.delete(); rels.add(dup); kinds.add(kind); return; }
            if (!"keep".equals(mode) && canRef) {
                // Played from where it is: keep only a link, no copy.
                f.delete();
                String ref = Received.addRef(c, srcUri, srcName, kind, srcSize, srcSha);
                refsMade.add(ref);
                rels.add(ref);
                kinds.add(kind);
                return;
            }
            relDir = Received.libraryDir(kind) + set;
        }
        File to = new File(home, relDir + name);
        to.getParentFile().mkdirs();
        if (to.exists() && !"OMS".equals(kind) && !"OMR".equals(kind)) {
            // same name, different content: keep both
            String stem = name.contains(".") ? name.substring(0, name.lastIndexOf('.')) : name;
            String ext = name.contains(".") ? name.substring(name.lastIndexOf('.')) : "";
            for (int i = 2; to.exists(); i++) to = new File(home, relDir + stem + "-" + i + ext);
        }
        if (to.exists()) to.delete();
        if (!f.renameTo(to)) { f.delete(); return; }
        String home0 = home.getAbsolutePath() + "/";
        rels.add(to.getAbsolutePath().substring(home0.length()));
        kinds.add(kind);
    }

    /** A library file with the same size and sha1, as a path relative to home. */
    private static String findSame(File dir, long size, String sha, File home) {
        File[] fs = dir.listFiles();
        if (fs == null) return null;
        for (File x : fs) {
            if (x.isDirectory()) { String r = findSame(x, size, sha, home); if (r != null) return r; continue; }
            if (x.length() != size) continue;
            try (InputStream in = new java.io.FileInputStream(x)) {
                if (sha.equals(copySha(in))) return x.getAbsolutePath().substring(home.getAbsolutePath().length() + 1);
            } catch (Exception ignored) { }
        }
        return null;
    }
    private static String copySha(InputStream is) throws Exception {
        java.security.MessageDigest md = java.security.MessageDigest.getInstance("SHA-1");
        byte[] b = new byte[64 * 1024];
        for (int n; (n = is.read(b)) > 0; ) md.update(b, 0, n);
        StringBuilder sb = new StringBuilder();
        for (byte x : md.digest()) sb.append(String.format("%02x", x));
        return sb.toString();
    }

    /** ROM/DSK/CAS as openMSX takes them, plus save states, replays and BASIC text. */
    static String kindOf(String name) {
        String k = OpenMSXActivity.kindOf(name);
        if (k != null) return k;
        String n = name.toLowerCase();
        if (n.endsWith(".oms")) return "OMS";
        if (n.endsWith(".omr")) return "OMR";
        if (n.endsWith(".txt") || n.endsWith(".bas") || n.endsWith(".asc")) return "TXT";
        return null;
    }

    /**
     * The files taken in (BIOS files left out), as the game menu's
     * onIncoming list: [{rel, kind, name, path, ask}]. path is a link
     * (ref:...) for an outside file; the game screen opens it.
     */
    org.json.JSONArray toJson() {
        boolean ask = "ask".equals(mode);
        org.json.JSONArray arr = new org.json.JSONArray();
        for (int i = 0; i < rels.size(); i++) {
            if ("BIOS".equals(kinds.get(i))) continue;
            org.json.JSONObject o = new org.json.JSONObject();
            try {
                String rr = rels.get(i);
                o.put("rel", rr); o.put("kind", kinds.get(i));
                o.put("name", rr.substring(rr.lastIndexOf('/') + 1));
                o.put("path", Received.isRef(rr) ? rr : new File(home, rr).getAbsolutePath());
                if (ask && Received.isRef(rr)) o.put("ask", true);
            } catch (Exception ignored) { }
            arr.put(o);
        }
        return arr;
    }

    /** MSX files inside a zip (by name). */
    private static java.util.List<String> zipEntries(File f) {
        java.util.List<String> l = new java.util.ArrayList<>();
        try (ZipInputStream z = new ZipInputStream(new java.io.FileInputStream(f))) {
            for (ZipEntry e; (e = z.getNextEntry()) != null; ) {
                String en = e.getName().substring(e.getName().lastIndexOf('/') + 1);
                if (!e.isDirectory() && !en.startsWith(".") && OpenMSXActivity.kindOf(en) != null) l.add(en);
            }
        } catch (Exception ignored) { }
        return l;
    }

    private static String displayName(ContentResolver r, Uri u) {
        if ("file".equals(u.getScheme())) return u.getLastPathSegment();
        try (Cursor c = r.query(u, new String[] { OpenableColumns.DISPLAY_NAME }, null, null, null)) {
            if (c != null && c.moveToFirst()) return c.getString(0);
        } catch (Exception ignored) { }
        return null;
    }
}
