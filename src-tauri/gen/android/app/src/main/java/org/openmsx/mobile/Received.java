package org.openmsx.mobile;

import android.content.Context;

import java.io.File;

/**
 * Files opened from other apps ("open with" / share): kept in the library or
 * played once.
 *
 * - Library: share/software/roms, disks, tapes, texts by kind (a zip with
 *   several files goes into a folder of its own under its kind), so the
 *   library looks the same whether a file came from "파일 열기", another app
 *   or the user's own copying.
 * - Once: home/received/ in the private mirror only. It is not synced to
 *   Documents/OmniMSX and not listed in the library; files older than a few
 *   days are removed on the next intake.
 *
 * The choice is filesDir/ui/openwith: "ask" (default, the launcher or the
 * game menu asks the first time), "keep" or "once". Both processes read it.
 * A file the library already has (same sha1) is always used from there.
 */
final class Received {
    private Received() { }

    static final String ONCE_DIR = "received/";
    private static final long KEEP_ONCE_MS = 3L * 24 * 3600 * 1000;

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

    static boolean isOnce(String rel) { return rel != null && rel.startsWith(ONCE_DIR); }

    /**
     * Moves a played-once file (home/received/...) into the library and
     * returns its new path relative to home. Files of a set (received/<set>/x)
     * move to <kind folder>/<set>/x. Same name, other content: "-2" etc.
     * The caller syncs share/software up afterwards.
     */
    static String keep(File home, String rel, String kind) {
        if (!isOnce(rel)) return rel;
        File src = new File(home, rel);
        if (!src.exists()) return rel;
        String sub = rel.substring(ONCE_DIR.length()); // "x.rom" or "<set>/x.dsk"
        String dir = libraryDir(kind) + (sub.contains("/") ? sub.substring(0, sub.lastIndexOf('/') + 1) : "");
        String name = src.getName();
        File to = new File(home, dir + name);
        to.getParentFile().mkdirs();
        String stem = name.contains(".") ? name.substring(0, name.lastIndexOf('.')) : name;
        String ext = name.contains(".") ? name.substring(name.lastIndexOf('.')) : "";
        for (int i = 2; to.exists(); i++) to = new File(home, dir + stem + "-" + i + ext);
        if (!src.renameTo(to)) return rel;
        File parent = src.getParentFile();
        String[] left = parent == null ? null : parent.list();
        if (left != null && left.length == 0 && !parent.getName().equals("received")) parent.delete();
        return to.getAbsolutePath().substring(home.getAbsolutePath().length() + 1);
    }

    /** Removes played-once files older than a few days (not the ones just received). */
    static void cleanOnce(File home) {
        File dir = new File(home, ONCE_DIR);
        long cutoff = System.currentTimeMillis() - KEEP_ONCE_MS;
        clean(dir, cutoff, false);
    }
    private static void clean(File d, long cutoff, boolean removeSelf) {
        File[] fs = d.listFiles();
        if (fs == null) return;
        for (File f : fs) {
            if (f.isDirectory()) clean(f, cutoff, true);
            else if (f.lastModified() < cutoff) f.delete();
        }
        String[] left = d.list();
        if (removeSelf && left != null && left.length == 0) d.delete();
    }
}
