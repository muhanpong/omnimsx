package io.github.muhanpong.omnimsx;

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
 * "Open with" / "Share" target for ROM, disk and tape files: keeps the file
 * in the library by kind (share/software/roms, disks, tapes; the user folder
 * when it is connected, and the private mirror openMSX runs on) or, to play
 * it from where it is, only a link to the original (see Received), then starts the game screen
 * with it. The first time, the launcher or the game menu asks which.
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
            if (game != null) Received.grantInto(this, game, refsMade);
            runOnUiThread(() -> {
                // Not an MSX file: open the launcher instead (no popups).
                startActivity(game != null ? game : new Intent(this, MainActivity.class)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
                finish();
            });
        }, "omnimsx-openwith").start();
    }

    private Intent prepare(Uri src) {
        Intake in = new Intake(this);
        if (!in.add(src)) return null;
        refsMade.addAll(in.refsMade);
        java.util.List<String> rels = in.rels, kinds = in.kinds;
        File home = in.home;
        String mode = in.mode, name = in.firstName;
        if (rels.isEmpty()) return null;
        String rel = rels.get(0), kind = kinds.get(0);
        File local = new File(home, rel);
        int bios = java.util.Collections.frequency(kinds, "BIOS");

        in.finish();

        // Only BIOS files: nothing to start; the library says what it gained.
        if (bios == rels.size()) {
            return new Intent(this, MainActivity.class).putExtra("openRel", rel).putExtra("openKind", "BIOS").putExtra("biosCount", bios)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        }
        // BIOS files that came with games are already in place; leave them out.
        for (int i = rels.size() - 1; i >= 0; i--) if ("BIOS".equals(kinds.get(i))) { rels.remove(i); kinds.remove(i); }
        rel = rels.get(0); kind = kinds.get(0); local = new File(home, rel);

        // Played once and no saved choice yet: the launcher / game menu asks
        // whether to keep it in the library.
        boolean ask = "ask".equals(mode);
        // A game is running: hand the file to it; the game's menu asks what to
        // do (insert the disk, switch game, load the state, type the text).
        if (gameRunning()) {
            org.json.JSONArray arr = in.toJson();
            return new Intent(this, OpenMSXActivity.class).putExtra("incoming", arr.toString())
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        }

        if (rels.size() > 1) {
            return new Intent(this, MainActivity.class)
                    .putExtra("openList", rels.toArray(new String[0])).putExtra("openKinds", kinds.toArray(new String[0]))
                    .putExtra("askKeep", ask && Received.isRef(rel))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        }
        if ("ROM".equals(kind) || "DSK".equals(kind) || "CAS".equals(kind) || "TXT".equals(kind)) {
            // Start it from the library, the same way a tap there does: default
            // machine, the game's own settings, and a disk drive added when the
            // machine has none (a DSK on plain C-BIOS used to fail). A text file
            // with no game running only lands in the library with a note.
            return new Intent(this, MainActivity.class)
                    .putExtra("openRel", rel).putExtra("openKind", kind)
                    .putExtra("askKeep", ask && Received.isRef(rel))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        }
        Intent game = new Intent(this, OpenMSXActivity.class);
        game.putExtra("machine", "C-BIOS_MSX2+");
        String stem = name.contains(".") ? name.substring(0, name.lastIndexOf('.')) : name;
        if ("OMS".equals(kind)) game.putExtra("loadstate", stem);       // swaps in the saved machine
        else if ("OMR".equals(kind)) game.putExtra("replay", stem);
        game.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TASK);
        return game;
    }

    private final java.util.List<String> refsMade = new java.util.ArrayList<>();

    /** Is a game screen running right now (the ":game" process)? */
    private boolean gameRunning() {
        android.app.ActivityManager am = (android.app.ActivityManager) getSystemService(ACTIVITY_SERVICE);
        java.util.List<android.app.ActivityManager.RunningAppProcessInfo> ps = am == null ? null : am.getRunningAppProcesses();
        if (ps != null) for (android.app.ActivityManager.RunningAppProcessInfo p : ps) {
            if (p.processName != null && p.processName.endsWith(":game")) return true;
        }
        return false;
    }
}
