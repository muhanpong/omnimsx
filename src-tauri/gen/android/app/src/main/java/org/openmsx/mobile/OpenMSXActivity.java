package org.openmsx.mobile;

import android.os.Bundle;
import android.system.ErrnoException;
import android.system.Os;
import android.util.Log;

import org.libsdl.app.SDLActivity;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.ArrayList;
import java.util.zip.ZipEntry;
import java.util.zip.ZipInputStream;

/**
 * The native game screen: openMSX drawing with OpenGL ES 3.0 through SDL3.
 * The launcher (later the Tauri webview) starts it with intent extras:
 *   "machine"  machine config name (default C-BIOS_MSX2+)
 *   "cart"     path of a cartridge ROM to insert (optional)
 *   "disk"     path of a disk image to insert (optional)
 */
public class OpenMSXActivity extends SDLActivity {
    private static final String TAG = "openMSX";
    // Bump when share.zip changes, so the extracted copy is replaced.
    private static final String SHARE_VERSION = "1";

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        File share = new File(getFilesDir(), "share");
        File home = new File(getFilesDir(), "home");
        try {
            extractShareIfNeeded(share);
            home.mkdirs();
            Os.setenv("OPENMSX_SYSTEM_DATA", share.getAbsolutePath(), true);
            Os.setenv("OPENMSX_HOME", home.getAbsolutePath(), true);
        } catch (IOException | ErrnoException e) {
            Log.e(TAG, "Could not prepare openMSX data", e);
        }
        super.onCreate(savedInstanceState);
    }

    @Override
    protected void onDestroy() {
        super.onDestroy();
        // This activity has a process of its own (":game"). openMSX and SDL
        // keep global state, so end the process with the run; the next
        // launch starts from a clean process.
        if (isFinishing()) android.os.Process.killProcess(android.os.Process.myPid());
    }

    @Override
    protected String[] getLibraries() {
        return new String[] { "c++_shared", "openmsx" };
    }

    @Override
    protected String[] getArguments() {
        ArrayList<String> args = new ArrayList<>();
        String machine = getIntent().getStringExtra("machine");
        args.add("-machine");
        args.add(machine != null ? machine : "C-BIOS_MSX2+");
        String cart = getIntent().getStringExtra("cart");
        if (cart != null) { args.add("-cart"); args.add(cart); }
        String disk = getIntent().getStringExtra("disk");
        if (disk != null) { args.add("-diska"); args.add(disk); }
        return args.toArray(new String[0]);
    }

    private void extractShareIfNeeded(File share) throws IOException {
        File marker = new File(share, ".version");
        if (marker.exists() && SHARE_VERSION.equals(readSmall(marker))) return;
        deleteTree(share);
        File root = share.getParentFile();
        byte[] buf = new byte[64 * 1024];
        try (ZipInputStream zip = new ZipInputStream(getAssets().open("share.zip"))) {
            for (ZipEntry e; (e = zip.getNextEntry()) != null; ) {
                File out = new File(root, e.getName());
                if (!out.getCanonicalPath().startsWith(root.getCanonicalPath() + File.separator)) {
                    throw new IOException("Bad entry in share.zip: " + e.getName());
                }
                if (e.isDirectory()) { out.mkdirs(); continue; }
                out.getParentFile().mkdirs();
                try (OutputStream os = new FileOutputStream(out)) {
                    for (int n; (n = zip.read(buf)) > 0; ) os.write(buf, 0, n);
                }
            }
        }
        try (OutputStream os = new FileOutputStream(marker)) {
            os.write(SHARE_VERSION.getBytes());
        }
    }

    private static String readSmall(File f) throws IOException {
        try (InputStream is = new java.io.FileInputStream(f)) {
            byte[] b = new byte[64];
            int n = is.read(b);
            return n > 0 ? new String(b, 0, n) : "";
        }
    }

    private static void deleteTree(File f) {
        File[] kids = f.listFiles();
        if (kids != null) for (File k : kids) deleteTree(k);
        f.delete();
    }
}
