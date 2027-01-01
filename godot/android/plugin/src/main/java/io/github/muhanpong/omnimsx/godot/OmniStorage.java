package io.github.muhanpong.omnimsx.godot;

import android.content.ContentResolver;
import android.content.Context;
import android.provider.MediaStore;
import android.os.Environment;
import android.os.Build;
import android.content.ContentValues;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.UriPermission;
import android.database.Cursor;
import android.net.Uri;
import android.provider.DocumentsContract;
import android.provider.DocumentsContract.Document;
import android.util.Log;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.io.RandomAccessFile;
import java.nio.channels.FileLock;
import java.util.concurrent.locks.ReentrantLock;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.zip.ZipEntry;
import java.util.zip.ZipInputStream;

/**
 * The user's folder, Documents/OmniMSX, laid out like openMSX's own user
 * folder (~/.openMSX):
 *
 *   share/systemroms/   system ROMs (BIOS); any file name, openMSX uses sha1
 *   share/software/     the user's ROMs, disks and tapes (library)
 *   persistent/         SRAM and other data openMSX keeps per machine
 *   savestates/  screenshots/  replays/
 *
 * Access is limited to this one folder: the user grants it once in the
 * system folder picker (Storage Access Framework), and the grant is kept.
 * openMSX needs plain file paths, so it runs on a private mirror with the
 * same layout (filesDir/home, its OPENMSX_HOME): the game screen copies the
 * folder down when it starts (only new or changed files) and writes back
 * what openMSX produced when it stops.
 */
public final class OmniStorage {
    private static final String TAG = "OmniMSX";
    private static final String PREFS = "omnimsx";
    private static final String KEY_TREE = "tree";
    private static final String EXTERNAL = "com.android.externalstorage.documents";

    /** Folders created in the user folder. */
    public static final String[] DIRS = {
        "share", "share/systemroms", "share/software",
        "persistent", "savestates", "screenshots", "replays", "menu",
    };
    /** Copied to the mirror when a game starts. */
    public static final String[] DOWN = { "share/systemroms", "share/software", "persistent", "savestates", "replays", "menu" };
    /** Written back when it stops (share/software: changed disk images). */
    public static final String[] UP = { "persistent", "savestates", "screenshots", "replays", "share/software" };

    /** Largest file a system ROM import takes (Carnivore2 firmware is 8 MB). */
    private static final long MAX_ROM = 16L << 20;

    private OmniStorage() {}

    // ---- the grant -------------------------------------------------------

    public static Uri tree(Context c) {
        String s = prefs(c).getString(KEY_TREE, null);
        return s != null ? Uri.parse(s) : null;
    }

    public static boolean hasAccess(Context c) {
        Uri t = tree(c);
        if (t == null) return false;
        boolean granted = false;
        for (UriPermission p : c.getContentResolver().getPersistedUriPermissions()) {
            if (p.getUri().equals(t) && p.isReadPermission() && p.isWritePermission()) granted = true;
        }
        return granted && rootExists(c.getContentResolver(), t);
    }

    /** The grant outlives the folder: deleted or renamed, it is gone all the same. */
    private static boolean rootExists(ContentResolver r, Uri t) {
        try (Cursor cur = r.query(DocumentsContract.buildDocumentUriUsingTree(t, DocumentsContract.getTreeDocumentId(t)),
                new String[] { Document.COLUMN_DOCUMENT_ID }, null, null, null)) {
            return cur != null && cur.moveToFirst();
        } catch (Exception e) {
            Log.w(TAG, "folder check", e);
            return false;
        }
    }

    /** Keeps the grant for the folder the user picked. */
    public static void takeTree(Context c, Uri treeUri) {
        c.getContentResolver().takePersistableUriPermission(treeUri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION);
        prefs(c).edit().putString(KEY_TREE, treeUri.toString()).commit();
    }

    /** An app may make folders in Documents without a permission from
      * Android 10 on; before that the user makes it in the picker. */
    public static boolean canMakeFolder() {
        return Build.VERSION.SDK_INT >= 29;
    }

    /** Makes Documents/OmniMSX (or finds it there), so that the picker opens
      * inside it. The app still needs the grant: without it, it sees only the
      * files it wrote itself since it was installed. */
    @SuppressWarnings("deprecation")   // the path is right for the main storage
    public static boolean makeFolder(Context c) {
        if (!canMakeFolder()) return false;
        File dir = new File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOCUMENTS), "OmniMSX");
        try {
            if (Build.VERSION.SDK_INT >= 30) return dir.isDirectory() || dir.mkdirs();
            // Android 10 has no direct paths: a file made there brings its
            // folder along, which stays when the file goes
            ContentValues v = new ContentValues();
            v.put(MediaStore.MediaColumns.DISPLAY_NAME, "omnimsx-folder.bin");
            v.put(MediaStore.MediaColumns.MIME_TYPE, "application/octet-stream");
            v.put(MediaStore.MediaColumns.RELATIVE_PATH, "Documents/OmniMSX");
            ContentResolver r = c.getContentResolver();
            Uri u = r.insert(MediaStore.Files.getContentUri("external"), v);
            if (u == null) return false;
            try (OutputStream out = r.openOutputStream(u)) {
                if (out != null) out.write(0);
            } finally {
                r.delete(u, null, null);
            }
            return true;
        } catch (Exception e) {   // the picker opens at Documents then
            Log.w(TAG, "making the folder", e);
            return false;
        }
    }

    /** Where the picker opens: Documents/OmniMSX if it exists, else Documents. */
    public static Uri initialUri() {
        return DocumentsContract.buildDocumentUri(EXTERNAL, "primary:Documents/OmniMSX");
    }

    /** "Documents/OmniMSX" for the usual case, else the raw document id. */
    public static String displayPath(Context c) {
        Uri t = tree(c);
        if (t == null) return "";
        String id = DocumentsContract.getTreeDocumentId(t);
        int colon = id.indexOf(':');
        return colon >= 0 ? id.substring(colon + 1) : id;
    }

    private static SharedPreferences prefs(Context c) {
        return c.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }

    // ---- documents -------------------------------------------------------

    public static final class Entry {
        public String id, name, mime;
        public long size, mtime;
        public boolean isDir() { return Document.MIME_TYPE_DIR.equals(mime); }
    }

    private static List<Entry> children(ContentResolver r, Uri tree, String parentId) {
        List<Entry> out = listing(r, tree, parentId);
        return out != null ? out : new ArrayList<>();
    }

    /** The folder's entries, or null if it could not be read. */
    private static List<Entry> listing(ContentResolver r, Uri tree, String parentId) {
        List<Entry> out = new ArrayList<>();
        Uri uri = DocumentsContract.buildChildDocumentsUriUsingTree(tree, parentId);
        String[] cols = { Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME,
                Document.COLUMN_MIME_TYPE, Document.COLUMN_SIZE, Document.COLUMN_LAST_MODIFIED };
        try (Cursor cur = r.query(uri, cols, null, null, null)) {
            while (cur != null && cur.moveToNext()) {
                Entry e = new Entry();
                e.id = cur.getString(0);
                e.name = cur.getString(1);
                e.mime = cur.getString(2);
                e.size = cur.isNull(3) ? 0 : cur.getLong(3);
                e.mtime = cur.isNull(4) ? 0 : cur.getLong(4);
                out.add(e);
            }
        } catch (Exception ex) {
            Log.w(TAG, "listing " + parentId, ex);
            return null;
        }
        return out;
    }

    private static Entry child(List<Entry> kids, String name) {
        for (Entry e : kids) if (e.name.equals(name)) return e;
        // shared storage ignores case: "Game.ROM" there is "game.rom" here
        for (Entry e : kids) if (e.name.equalsIgnoreCase(name)) return e;
        return null;
    }

    /** Document id of folder 'rel' below the root, or null; creates it if asked. */
    private static String dirId(ContentResolver r, Uri tree, String rel, boolean create) {
        String id = DocumentsContract.getTreeDocumentId(tree);
        if (rel.isEmpty()) return id;
        for (String seg : rel.split("/")) {
            Entry e = child(children(r, tree, id), seg);
            if (e != null && e.isDir()) { id = e.id; continue; }
            if (!create) return null;
            String made = makeDir(r, tree, id, seg);
            if (made == null) { Log.w(TAG, "creating " + rel + " failed"); return null; }
            id = made;
        }
        return id;
    }

    /** Creates the openMSX folder layout; returns whether the folder is usable. */
    private static boolean ensureFoldersLocked(Context c) {
        if (!hasAccess(c)) return false;
        ContentResolver r = c.getContentResolver();
        Uri t = tree(c);
        String root = DocumentsContract.getTreeDocumentId(t);
        List<String> keep = new ArrayList<>();
        cleanDuplicates(r, t, root, "", keep);
        int v = marker(r, t, root);
        if (v != LAYOUT) Log.w(TAG, "folder layout " + v + ", app layout " + LAYOUT);
        for (String d : DIRS) {
            String id = dirId(r, t, d, true);
            if (id == null) return false;
            if (d.equals("share")) cleanDuplicates(r, t, id, "share", keep);
            marker(r, t, id);
        }
        synchronized (leftover) { leftover.clear(); leftover.addAll(keep); }
        return true;
    }

    private static boolean isEmptyLocked(Context c, String rel) {
        if (!hasAccess(c)) return true;
        String id = dirId(c.getContentResolver(), tree(c), rel, false);
        if (id == null) return true;
        for (Entry e : children(c.getContentResolver(), tree(c), id)) {
            if (!e.name.startsWith(".")) return false;   // .nomedia, .trashed-* etc.
        }
        return true;
    }


    // ---- folder safety ---------------------------------------------------
    //
    // Several threads (launcher commands) and two processes (launcher and
    // game screen) work on the folder. Without a lock two of them can both
    // see "persistent" missing and both create it; the provider then names
    // the second one "persistent (1)". All public folder operations hold a
    // lock that covers threads (ReentrantLock) and processes (file lock).

    private static final ReentrantLock JVM_LOCK = new ReentrantLock();

    static final class Held implements AutoCloseable {
        private RandomAccessFile file;
        private FileLock lock;
        @Override public void close() {
            try { if (lock != null) lock.release(); } catch (IOException ignored) { }
            try { if (file != null) file.close(); } catch (IOException ignored) { }
            JVM_LOCK.unlock();
        }
    }

    static Held hold(Context c) {
        JVM_LOCK.lock();
        Held h = new Held();
        if (JVM_LOCK.getHoldCount() == 1) {
            try {
                h.file = new RandomAccessFile(new File(c.getFilesDir(), ".omnimsx-folder.lock"), "rw");
                h.lock = h.file.getChannel().lock();
            } catch (Exception e) {   // never leave JVM_LOCK held
                Log.w(TAG, "folder lock", e);
            }
        }
        return h;
    }

    /** Marker in each folder of the layout: "OmniMSX layout <n>". */
    private static final String MARKER = ".omnimsx";
    private static final int LAYOUT = 1;
    private static final Pattern DUPLICATE = Pattern.compile("^(.+) \\((\\d+)\\)$");

    /**
     * Creates folder 'name' in 'parentId' unless it is there already. If the
     * provider still gave the new folder another name ("name (1)": someone
     * created it in between), the new, empty folder is removed again and
     * the existing one used.
     */
    private static String makeDir(ContentResolver r, Uri tree, String parentId, String name) {
        Entry e = child(children(r, tree, parentId), name);
        if (e != null && e.isDir()) return e.id;
        try {
            Uri made = DocumentsContract.createDocument(r,
                    DocumentsContract.buildDocumentUriUsingTree(tree, parentId), Document.MIME_TYPE_DIR, name);
            if (made == null) return null;
            String got = displayName(r, made);
            if (got == null || got.equals(name)) return DocumentsContract.getDocumentId(made);
            DocumentsContract.deleteDocument(r, made);   // just made by us, empty
            e = child(children(r, tree, parentId), name);
            return e != null && e.isDir() ? e.id : null;
        } catch (Exception ex) {
            Log.w(TAG, "mkdir " + name, ex);
            return null;
        }
    }

    private static String displayName(ContentResolver r, Uri doc) {
        try (Cursor cur = r.query(doc, new String[] { Document.COLUMN_DISPLAY_NAME }, null, null, null)) {
            if (cur != null && cur.moveToFirst()) return cur.getString(0);
        } catch (Exception ignored) { }
        return null;
    }

    /** Writes the marker into folder 'id' if missing; returns its layout version. */
    private static int marker(ContentResolver r, Uri tree, String id) {
        Entry m = child(children(r, tree, id), MARKER);
        if (m != null) {
            try (InputStream in = r.openInputStream(DocumentsContract.buildDocumentUriUsingTree(tree, m.id))) {
                byte[] b = readLimited(in, 256);
                String txt = b != null ? new String(b).trim() : "";
                int sp = txt.lastIndexOf(' ');
                return sp >= 0 ? Integer.parseInt(txt.substring(sp + 1)) : 0;
            } catch (Exception ex) {
                return 0;
            }
        }
        try {
            Uri u = DocumentsContract.createDocument(r, DocumentsContract.buildDocumentUriUsingTree(tree, id),
                    "application/octet-stream", MARKER);
            if (u != null) try (OutputStream os = r.openOutputStream(u, "wt")) {
                os.write(("OmniMSX layout " + LAYOUT + "\n").getBytes());
            }
        } catch (Exception ex) {
            Log.w(TAG, "marker", ex);
        }
        return LAYOUT;
    }

    /** No files in the folder tree other than dot files (markers etc.). */
    private static boolean emptyTree(ContentResolver r, Uri tree, String id, int depth) {
        for (Entry e : children(r, tree, id)) {
            if (e.isDir()) { if (depth > 4 || !emptyTree(r, tree, e.id, depth + 1)) return false; }
            else if (!e.name.startsWith(".")) return false;
        }
        return true;
    }

    /** Duplicate folders left by earlier versions that still hold files. */
    private static final List<String> leftover = new ArrayList<>();

    /** "persistent (1)" etc. that could not be removed because they hold files. */
    public static List<String> leftoverDuplicates() {
        synchronized (leftover) { return new ArrayList<>(leftover); }
    }

    /**
     * Earlier versions could create "persistent (1)" style copies. Empty
     * ones (only dot files inside) are removed; ones with files are kept
     * and reported, so nothing the user made is deleted.
     */
    private static void cleanDuplicates(ContentResolver r, Uri tree, String parentId, String parentRel, List<String> keep) {
        List<Entry> kids = children(r, tree, parentId);
        for (Entry e : kids) {
            if (!e.isDir()) continue;
            Matcher m = DUPLICATE.matcher(e.name);
            if (!m.matches()) continue;
            Entry orig = child(kids, m.group(1));
            if (orig == null || !orig.isDir() || !isLayoutName(parentRel, m.group(1))) continue;
            String rel = parentRel.isEmpty() ? e.name : parentRel + "/" + e.name;
            if (emptyTree(r, tree, e.id, 0)) {
                try {
                    DocumentsContract.deleteDocument(r, DocumentsContract.buildDocumentUriUsingTree(tree, e.id));
                    Log.i(TAG, "removed empty duplicate " + rel);
                } catch (Exception ex) {
                    Log.w(TAG, "remove " + rel, ex);
                    keep.add(rel);
                }
            } else {
                keep.add(rel);
            }
        }
    }

    private static boolean isLayoutName(String parentRel, String name) {
        String rel = parentRel.isEmpty() ? name : parentRel + "/" + name;
        for (String d : DIRS) if (d.equals(rel)) return true;
        return false;
    }

    public static boolean ensureFolders(Context c) {
        try (Held h = hold(c)) { return ensureFoldersLocked(c); }
    }
    public static boolean isEmpty(Context c, String rel) {
        try (Held h = hold(c)) { return isEmptyLocked(c, rel); }
    }
    public static void syncDown(Context c, String rel, File local) {
        try (Held h = hold(c)) { syncDownLocked(c, rel, local); }
    }
    public static void syncUp(Context c, File local, String rel) {
        try (Held h = hold(c)) { syncUpLocked(c, local, rel); }
    }
    /** Deletes file 'rel' (path below the folder root) from the folder. */
    public static boolean delete(Context c, String rel) {
        try (Held h = hold(c)) {
            if (!hasAccess(c)) return false;
            ContentResolver r = c.getContentResolver();
            int slash = rel.lastIndexOf('/');
            String parent = slash >= 0 ? rel.substring(0, slash) : "";
            String name = rel.substring(slash + 1);
            String id = dirId(r, tree(c), parent, false);
            if (id == null) return false;
            Entry e = child(children(r, tree(c), id), name);
            if (e == null || e.isDir() || !e.name.equals(name)) return false;
            return DocumentsContract.deleteDocument(r, DocumentsContract.buildDocumentUriUsingTree(tree(c), e.id));
        } catch (Exception ex) {
            Log.w(TAG, "delete " + rel, ex);
            return false;
        }
    }
    public static List<Media> listSoftware(Context c) {
        try (Held h = hold(c)) { return listSoftwareLocked(c); }
    }
    public static int importFiles(Context c, List<Uri> sources, String rel) {
        try (Held h = hold(c)) { return importFilesLocked(c, sources, rel); }
    }
    public static int importTree(Context c, Uri srcTree, String rel) {
        try (Held h = hold(c)) { return importTreeLocked(c, srcTree, rel); }
    }

    // ---- mirror ----------------------------------------------------------

    /** Copies new or changed files of folder 'rel' (recursively) into 'local'. */
    private static void syncDownLocked(Context c, String rel, File local) {
        if (!hasAccess(c)) return;
        ContentResolver r = c.getContentResolver();
        String id = dirId(r, tree(c), rel, false);
        if (id != null) syncDown(r, tree(c), id, local);
    }

    private static void syncDown(ContentResolver r, Uri tree, String id, File local) {
        local.mkdirs();
        for (Entry e : children(r, tree, id)) {
            File f = new File(local, e.name);
            if (e.isDir()) { syncDown(r, tree, e.id, f); continue; }
            if (e.name.endsWith(".part")) continue;
            if (f.exists() && f.length() == e.size && f.lastModified() + 2000 >= e.mtime) continue;
            // a newer copy here (a save not yet written back, say after a
            // crash) is not replaced by the folder's older one; it goes up
            // with the next sync instead
            if (f.exists() && e.mtime > 0 && f.lastModified() > e.mtime + 2000) continue;
            // into a side file first: a cut-off copy (app killed, read
            // error) never takes the place of a good file
            File part = new File(local, e.name + ".part");
            try (InputStream in = r.openInputStream(DocumentsContract.buildDocumentUriUsingTree(tree, e.id));
                 OutputStream out = new FileOutputStream(part)) {
                if (in == null) throw new IOException("no stream");
                copy(in, out);
            } catch (Exception ex) {
                Log.w(TAG, "download " + e.name, ex);
                part.delete();
                continue;
            }
            if (e.mtime > 0) part.setLastModified(e.mtime);
            if (!part.renameTo(f)) { Log.w(TAG, "download " + e.name + ": rename failed"); part.delete(); }
        }
    }

    /** Writes files of 'local' that are new or changed back to folder 'rel'. */
    private static void syncUpLocked(Context c, File local, String rel) {
        if (!hasAccess(c) || !local.isDirectory()) return;
        ContentResolver r = c.getContentResolver();
        String id = dirId(r, tree(c), rel, true);
        if (id != null) syncUp(r, tree(c), local, id);
    }

    // A hard disk extension makes a 100 MB image that takes no space until the
    // MSX writes to it; copying it to the user folder would write all of it.
    private static boolean neverWritten(File f) {
        if (f.length() < 1024 * 1024) return false;
        try {
            return android.system.Os.stat(f.getPath()).st_blocks == 0;
        } catch (android.system.ErrnoException ex) {
            return false;
        }
    }

    private static void syncUp(ContentResolver r, Uri tree, File local, String id) {
        File[] files = local.listFiles();
        if (files == null) return;
        // unreadable folder: creating every file anew would only make
        // "name (1)" copies next to the ones that are there
        List<Entry> kids = listing(r, tree, id);
        if (kids == null) return;
        for (File f : files) {
            if (f.getName().endsWith(".part")) continue;
            Entry e = child(kids, f.getName());
            if (f.isDirectory()) {
                String sub = e != null && e.isDir() ? e.id : null;
                if (sub == null) sub = makeDir(r, tree, id, f.getName());
                if (sub != null) syncUp(r, tree, f, sub);
                continue;
            }
            if (e != null && e.size == f.length() && f.lastModified() <= e.mtime + 2000) continue;
            if (e == null && neverWritten(f)) continue;
            try {
                Uri dst = e != null ? DocumentsContract.buildDocumentUriUsingTree(tree, e.id)
                        : DocumentsContract.createDocument(r, DocumentsContract.buildDocumentUriUsingTree(tree, id),
                                "application/octet-stream", f.getName());
                if (dst == null) continue;
                try (InputStream in = new FileInputStream(f); OutputStream out = r.openOutputStream(dst, "wt")) {
                    copy(in, out);
                }
                f.setLastModified(System.currentTimeMillis());
            } catch (Exception ex) {
                Log.w(TAG, "upload " + f, ex);
            }
        }
    }

    // ---- recordings ------------------------------------------------------
    // Videos are big, and only the user and other apps look at them: they
    // are moved into the folder ("videos") and not kept in the mirror.

    public static final String VIDEOS = "videos";

    /** Moves the finished videos of 'local' into the folder; whether all went. */
    public static boolean moveVideos(Context c, File local) {
        File[] files = local.listFiles((d, name) -> name.endsWith(".mp4"));
        if (files == null || files.length == 0) return true;
        boolean all = true;
        try (Held h = hold(c)) {
            if (!hasAccess(c)) return false;
            ContentResolver r = c.getContentResolver();
            Uri t = tree(c);
            String dir = dirId(r, t, VIDEOS, true);
            if (dir == null) return false;
            for (File f : files) {
                Uri dst = null;
                boolean ok = false;
                try {
                    dst = DocumentsContract.createDocument(r, DocumentsContract.buildDocumentUriUsingTree(t, dir), "video/mp4", f.getName());
                    if (dst != null) {
                        try (InputStream in = new FileInputStream(f); OutputStream out = r.openOutputStream(dst, "wt")) {
                            copy(in, out);
                        }
                        ok = sizeOf(r, dst) == f.length();
                    }
                } catch (Exception ex) {
                    Log.w(TAG, "video " + f.getName(), ex);
                }
                if (ok) {
                    f.delete();
                    continue;
                }
                all = false;   // stays here, for another try
                if (dst != null) try { DocumentsContract.deleteDocument(r, dst); } catch (Exception ignored) { }
            }
        }
        return all;
    }

    private static long sizeOf(ContentResolver r, Uri doc) {
        try (Cursor cur = r.query(doc, new String[] { Document.COLUMN_SIZE }, null, null, null)) {
            return cur != null && cur.moveToFirst() && !cur.isNull(0) ? cur.getLong(0) : -1;
        } catch (Exception ex) {
            return -1;
        }
    }

    /** The folder's videos. */
    public static List<Entry> videos(Context c) {
        List<Entry> out = new ArrayList<>();
        if (!hasAccess(c)) return out;
        String id = dirId(c.getContentResolver(), tree(c), VIDEOS, false);
        if (id != null) for (Entry e : children(c.getContentResolver(), tree(c), id)) {
            if (!e.isDir() && e.name.endsWith(".mp4")) out.add(e);
        }
        return out;
    }

    public static Uri videoUri(Context c, String name) {
        for (Entry e : videos(c)) {
            if (e.name.equals(name)) return DocumentsContract.buildDocumentUriUsingTree(tree(c), e.id);
        }
        return null;
    }

    // ---- software list ---------------------------------------------------

    public static final class Media {
        public String name, rel, kind;
        public long size;
    }

    /** ROM / disk / tape files below share/software (3 levels deep). */
    private static List<Media> listSoftwareLocked(Context c) {
        List<Media> out = new ArrayList<>();
        if (!hasAccess(c)) return out;
        ContentResolver r = c.getContentResolver();
        String id = dirId(r, tree(c), "share/software", false);
        if (id != null) listSoftware(r, tree(c), id, "share/software", 0, out);
        out.sort((a, b) -> a.name.compareToIgnoreCase(b.name));
        return out;
    }

    private static void listSoftware(ContentResolver r, Uri tree, String id, String rel, int depth, List<Media> out) {
        for (Entry e : children(r, tree, id)) {
            if (e.isDir()) {
                if (depth < 3) listSoftware(r, tree, e.id, rel + "/" + e.name, depth + 1, out);
                continue;
            }
            String kind = kindOf(e.name);
            if (kind == null) continue;
            Media m = new Media();
            m.name = e.name; m.rel = rel + "/" + e.name; m.kind = kind; m.size = e.size;
            out.add(m);
        }
    }

    // ---- system ROM import -----------------------------------------------

    /**
     * Copies picked files into folder 'rel'; a zip is unpacked (its files,
     * not its folders). Returns the number of files written.
     * TODO: match against the sha1 index of the ROM import design and keep
     * only known system ROMs.
     */
    private static int importFilesLocked(Context c, List<Uri> sources, String rel) {
        if (!hasAccess(c)) return 0;
        ContentResolver r = c.getContentResolver();
        Uri t = tree(c);
        String dst = dirId(r, t, rel, true);
        if (dst == null) return 0;
        Map<String, String> have = names(r, t, dst);
        int n = 0;
        for (Uri src : sources) n += importOne(r, t, dst, have, src, nameOf(r, src));
        return n;
    }

    /** Same for every file of a picked folder (and its sub folders). */
    private static int importTreeLocked(Context c, Uri srcTree, String rel) {
        if (!hasAccess(c)) return 0;
        ContentResolver r = c.getContentResolver();
        Uri t = tree(c);
        String dst = dirId(r, t, rel, true);
        if (dst == null) return 0;
        return importTree(r, srcTree, DocumentsContract.getTreeDocumentId(srcTree), t, dst, names(r, t, dst), 0);
    }

    /** File name -> document id of folder 'dst', listed once per import. */
    private static Map<String, String> names(ContentResolver r, Uri t, String dst) {
        Map<String, String> m = new HashMap<>();
        for (Entry e : children(r, t, dst)) if (!e.isDir()) m.put(e.name, e.id);
        return m;
    }

    private static int importTree(ContentResolver r, Uri srcTree, String srcId, Uri t, String dst, Map<String, String> have, int depth) {
        int n = 0;
        for (Entry e : children(r, srcTree, srcId)) {
            if (e.isDir()) {
                if (depth < 4) n += importTree(r, srcTree, e.id, t, dst, have, depth + 1);
            } else if (!e.name.startsWith(".")) {
                n += importOne(r, t, dst, have, DocumentsContract.buildDocumentUriUsingTree(srcTree, e.id), e.name);
            }
        }
        return n;
    }

    private static int importOne(ContentResolver r, Uri t, String dst, Map<String, String> have, Uri src, String name) {
        if (name == null) name = "rom.bin";
        try (InputStream in = r.openInputStream(src)) {
            if (in == null) return 0;
            if (name.toLowerCase().endsWith(".zip")) {
                int n = 0;
                try (ZipInputStream zip = new ZipInputStream(in)) {
                    for (ZipEntry ze; (ze = zip.getNextEntry()) != null; ) {
                        if (ze.isDirectory()) continue;
                        String base = ze.getName().substring(ze.getName().lastIndexOf('/') + 1);
                        if (base.isEmpty() || base.startsWith(".")) continue;
                        if (writeNew(r, t, dst, have, base, zip)) n++;
                    }
                }
                return n;
            }
            return writeNew(r, t, dst, have, name, in) ? 1 : 0;
        } catch (Exception ex) {
            Log.w(TAG, "import " + name, ex);
            return 0;
        }
    }

    /** Writes 'in' as a new file (an existing name is replaced); skips big files. */
    private static boolean writeNew(ContentResolver r, Uri t, String dst, Map<String, String> have, String name, InputStream in) throws IOException {
        byte[] data = readLimited(in, MAX_ROM);
        if (data == null || data.length == 0) return false;
        String oldId = have.get(name);
        Uri out = oldId != null ? DocumentsContract.buildDocumentUriUsingTree(t, oldId)
                : DocumentsContract.createDocument(r, DocumentsContract.buildDocumentUriUsingTree(t, dst),
                        "application/octet-stream", name);
        if (out == null) return false;
        if (oldId == null) have.put(name, DocumentsContract.getDocumentId(out));
        try (OutputStream os = r.openOutputStream(out, "wt")) {
            os.write(data);
        }
        return true;
    }

    private static byte[] readLimited(InputStream in, long max) throws IOException {
        java.io.ByteArrayOutputStream bos = new java.io.ByteArrayOutputStream();
        byte[] buf = new byte[64 * 1024];
        for (int n; (n = in.read(buf)) > 0; ) {
            bos.write(buf, 0, n);
            if (bos.size() > max) return null;
        }
        return bos.toByteArray();
    }

    public static String nameOfUri(ContentResolver r, Uri u) {
        return nameOf(r, u);
    }

    private static String nameOf(ContentResolver r, Uri u) {
        try (Cursor cur = r.query(u, new String[] { Document.COLUMN_DISPLAY_NAME }, null, null, null)) {
            if (cur != null && cur.moveToFirst()) return cur.getString(0);
        } catch (Exception ignored) { }
        return u.getLastPathSegment();
    }

    private static void copy(InputStream in, OutputStream out) throws IOException {
        byte[] buf = new byte[64 * 1024];
        for (int n; (n = in.read(buf)) > 0; ) out.write(buf, 0, n);
    }

    static String kindOf(String name) {
        String n = name.toLowerCase();
        int dot = n.lastIndexOf('.');
        String ext = dot >= 0 ? n.substring(dot + 1) : "";
        switch (ext) {
            case "rom": case "ri": case "mx1": case "mx2": case "col": return "ROM";
            case "dsk": case "di1": case "di2": case "dmk": case "xsa": return "DSK";
            case "cas": case "wav": return "CAS";
            default: return null;
        }
    }
}
