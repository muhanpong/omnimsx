package org.openmsx.mobile;

import android.app.Activity;
import android.content.ContentResolver;
import android.content.Intent;
import android.database.Cursor;
import android.net.Uri;
import android.os.Bundle;
import android.provider.OpenableColumns;
import android.util.Log;

import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.zip.ZipEntry;
import java.util.zip.ZipInputStream;

/**
 * "Open with" / "Share" target for ROM, disk and tape files: copies the
 * file into share/software (the user folder when it is connected, and the
 * private mirror openMSX runs on), then starts the game screen with it.
 * No screen of its own.
 */
public class OpenWithActivity extends Activity {
    private static final String TAG = "OmniMSX";
    private static final long MAX = 64L << 20;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        Intent in = getIntent();
        Uri uri = in.getData();
        if (uri == null && Intent.ACTION_SEND.equals(in.getAction())) {
            uri = in.getParcelableExtra(Intent.EXTRA_STREAM);
        }
        if (uri == null) { finish(); return; }
        final Uri src = uri;
        new Thread(() -> {
            Intent game = prepare(src);
            runOnUiThread(() -> {
                // Not an MSX file: open the launcher instead (no popups).
                startActivity(game != null ? game : new Intent(this, MainActivity.class)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
                finish();
            });
        }, "omnimsx-openwith").start();
    }

    private Intent prepare(Uri src) {
        ContentResolver r = getContentResolver();
        String name = displayName(r, src);
        if (name == null) name = src.getLastPathSegment();
        if (name == null) return null;
        name = name.substring(name.lastIndexOf('/') + 1);
        File home = new File(getFilesDir(), "home");
        for (String d : OmniStorage.DIRS) new File(home, d).mkdirs();
        String rel = "share/software/" + name;
        File local = new File(home, rel);
        try (InputStream is = r.openInputStream(src); OutputStream os = new FileOutputStream(local)) {
            if (is == null) return null;
            byte[] b = new byte[64 * 1024];
            long total = 0;
            for (int n; (n = is.read(b)) > 0; ) {
                total += n;
                if (total > MAX) throw new java.io.IOException("too big");
                os.write(b, 0, n);
            }
        } catch (Exception e) {
            Log.w(TAG, "open with " + name, e);
            local.delete();
            return null;
        }
        String kind = kindOf(name);
        java.util.List<String> rels = new java.util.ArrayList<>();
        java.util.List<String> kinds = new java.util.ArrayList<>();
        if (kind == null && name.toLowerCase().endsWith(".zip")) {
            java.util.List<String> entries = zipEntries(local);
            if (entries.size() == 1) kind = kindOf(entries.get(0));
            else if (entries.size() > 1) {
                // openMSX only reads a zip's first file: unpack them all into
                // share/software/<zip name>/ and let the player pick.
                String stem = name.substring(0, name.length() - 4).replaceAll("[/\\\\]", "_");
                File dir = new File(home, "share/software/" + stem);
                dir.mkdirs();
                try (ZipInputStream z = new ZipInputStream(new java.io.FileInputStream(local))) {
                    for (ZipEntry e; (e = z.getNextEntry()) != null; ) {
                        if (e.isDirectory()) continue;
                        String en = e.getName().substring(e.getName().lastIndexOf('/') + 1);
                        String k = kindOf(en);
                        if (k == null || en.startsWith(".")) continue;
                        File out = new File(dir, en);
                        try (OutputStream os = new FileOutputStream(out)) {
                            byte[] b = new byte[64 * 1024];
                            long total = 0;
                            for (int n; (n = z.read(b)) > 0; ) { total += n; if (total > MAX) throw new java.io.IOException("too big"); os.write(b, 0, n); }
                        }
                        rels.add("share/software/" + stem + "/" + en);
                        kinds.add(k);
                    }
                } catch (Exception e) { Log.w(TAG, "unzip " + name, e); }
                local.delete();
                if (rels.isEmpty()) return null;
            }
        }
        if (rels.isEmpty()) {
            if (kind == null) { local.delete(); return null; }
            // Save states and replays live in their own folders (openMSX looks
            // them up there by name).
            if ("OMS".equals(kind) || "OMR".equals(kind)) {
                String dir = "OMS".equals(kind) ? "savestates" : "replays";
                File to = new File(home, dir + "/" + name);
                to.getParentFile().mkdirs();
                if (!local.renameTo(to)) { local.delete(); return null; }
                local = to;
                rel = dir + "/" + name;
            }
            rels.add(rel);
            kinds.add(kind);
        }

        if (OmniStorage.hasAccess(this)) {
            // Keep a copy in Documents/OmniMSX too, and bring the mirror up to date.
            for (String d : new String[] { "share/software", "savestates", "replays" }) OmniStorage.syncUp(this, new File(home, d), d);
            for (String d : OmniStorage.DOWN) OmniStorage.syncDown(this, d, new File(home, d));
        }

        // A game is running: hand the file to it; the game's menu asks what to
        // do (insert the disk, switch game, load the state, type the text).
        if (gameRunning()) {
            org.json.JSONArray arr = new org.json.JSONArray();
            for (int i = 0; i < rels.size(); i++) {
                org.json.JSONObject o = new org.json.JSONObject();
                try {
                    String rr = rels.get(i);
                    o.put("rel", rr); o.put("kind", kinds.get(i));
                    o.put("name", rr.substring(rr.lastIndexOf('/') + 1));
                    o.put("path", new File(home, rr).getAbsolutePath());
                } catch (Exception ignored) { }
                arr.put(o);
            }
            return new Intent(this, OpenMSXActivity.class).putExtra("incoming", arr.toString())
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        }

        if (rels.size() > 1) {
            return new Intent(this, MainActivity.class)
                    .putExtra("openList", rels.toArray(new String[0])).putExtra("openKinds", kinds.toArray(new String[0]))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        }
        if ("ROM".equals(kind) || "DSK".equals(kind) || "TXT".equals(kind)) {
            // Start it from the library, the same way a tap there does: default
            // machine, the game's own settings, and a disk drive added when the
            // machine has none (a DSK on plain C-BIOS used to fail). A text file
            // with no game running only lands in the library with a note.
            return new Intent(this, MainActivity.class)
                    .putExtra("openRel", rel).putExtra("openKind", kind)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        }
        Intent game = new Intent(this, OpenMSXActivity.class);
        game.putExtra("machine", "C-BIOS_MSX2+");
        String stem = name.contains(".") ? name.substring(0, name.lastIndexOf('.')) : name;
        if ("OMS".equals(kind)) game.putExtra("loadstate", stem);       // swaps in the saved machine
        else if ("OMR".equals(kind)) game.putExtra("replay", stem);
        else game.putExtra("commands", new String[] { "cassetteplayer insert {" + local.getAbsolutePath() + "}" });
        game.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TASK);
        return game;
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

    /** Is a game screen running right now (the ":game" process)? */
    private boolean gameRunning() {
        android.app.ActivityManager am = (android.app.ActivityManager) getSystemService(ACTIVITY_SERVICE);
        java.util.List<android.app.ActivityManager.RunningAppProcessInfo> ps = am == null ? null : am.getRunningAppProcesses();
        if (ps != null) for (android.app.ActivityManager.RunningAppProcessInfo p : ps) {
            if (p.processName != null && p.processName.endsWith(":game")) return true;
        }
        return false;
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
