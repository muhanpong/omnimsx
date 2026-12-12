package org.openmsx.mobile;

import android.Manifest;
import android.content.Context;
import android.content.pm.PackageManager;
import android.os.Build;
import android.os.Environment;
import android.system.ErrnoException;
import android.system.Os;
import android.util.Log;

import java.io.File;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/**
 * The user's folder, Documents/OmniMSX in shared storage:
 *
 *   roms/  disks/  tapes/   software the library lists
 *   bios/                   system ROMs (any file name: openMSX finds them by sha1)
 *   saves/                  openMSX savestates
 *   screenshots/            openMSX screenshots
 *
 * openMSX's own home stays private (filesDir/home); the parts of it a user
 * cares about are symbolic links into this folder, so openMSX needs no
 * special paths. The native code needs plain file paths, so the app asks
 * for "all files access" (Android 11+) or the storage permission (older).
 */
public final class OmniStorage {
    private static final String TAG = "OmniMSX";
    public static final String[] FOLDERS = { "roms", "disks", "tapes", "bios", "saves", "screenshots" };
    public static final String[] MEDIA_FOLDERS = { "roms", "disks", "tapes" };

    private OmniStorage() {}

    public static File root() {
        return new File(Environment.getExternalStoragePublicDirectory(
                Environment.DIRECTORY_DOCUMENTS), "OmniMSX");
    }

    public static boolean hasAccess(Context c) {
        if (Build.VERSION.SDK_INT >= 30) return Environment.isExternalStorageManager();
        return c.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE)
                == PackageManager.PERMISSION_GRANTED;
    }

    /** Creates the folders; returns whether the root is usable. */
    public static boolean ensureFolders(Context c) {
        if (!hasAccess(c)) return false;
        File root = root();
        for (String f : FOLDERS) new File(root, f).mkdirs();
        return root.isDirectory() && root.canWrite();
    }

    /** Points the parts of openMSX's home at the user's folder. */
    public static void linkInto(File home) {
        File root = root();
        link(new File(home, "share/systemroms"), new File(root, "bios"));
        link(new File(home, "share/software"), root);
        link(new File(home, "savestates"), new File(root, "saves"));
        link(new File(home, "screenshots"), new File(root, "screenshots"));
    }

    private static void link(File at, File target) {
        try {
            at.getParentFile().mkdirs();
            String path = at.getAbsolutePath();
            try {
                if (target.getAbsolutePath().equals(Os.readlink(path))) return;
                at.delete(); // a link to somewhere else
            } catch (ErrnoException notALink) {
                if (at.isDirectory()) {
                    // A real folder from an older version: keep its files.
                    String[] kids = at.list();
                    if (kids != null && kids.length > 0) {
                        at.renameTo(new File(path + ".old"));
                    } else {
                        at.delete();
                    }
                }
            }
            Os.symlink(target.getAbsolutePath(), path);
        } catch (ErrnoException e) {
            Log.w(TAG, "Could not link " + at + " -> " + target, e);
        }
    }

    /** Software files in the root and in roms/, disks/ and tapes/. */
    public static List<File> mediaFiles() {
        File root = root();
        List<File> out = new ArrayList<>();
        addMedia(root, out);
        for (String f : MEDIA_FOLDERS) addMedia(new File(root, f), out);
        out.sort((x, y) -> x.getName().compareToIgnoreCase(y.getName()));
        return out;
    }

    private static void addMedia(File dir, List<File> out) {
        File[] files = dir.listFiles();
        if (files == null) return;
        for (File f : files) {
            if (f.isFile() && OpenMSXActivity.kindOf(f.getName()) != null) out.add(f);
        }
    }
}
