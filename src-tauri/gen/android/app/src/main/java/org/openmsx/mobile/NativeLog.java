package org.openmsx.mobile;

import android.system.ErrnoException;
import android.system.Os;
import android.util.Log;

import java.io.BufferedReader;
import java.io.FileDescriptor;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStreamReader;

/**
 * openMSX prints its messages (and why it stops) to stdout/stderr, which
 * Android throws away. This sends both to logcat, tag "openMSX-out", and
 * to a file for this run (shown in the app's diagnostics page).
 */
final class NativeLog {
    private static final String TAG = "openMSX-out";
    private static boolean started;

    private NativeLog() { }

    static synchronized void start(File logFile) {
        if (started) return;
        try {
            FileDescriptor[] p = Os.pipe();
            Os.dup2(p[1], 1);
            Os.dup2(p[1], 2);
            Os.close(p[1]);
            FileOutputStream file = null;
            try {
                logFile.getParentFile().mkdirs();
                file = new FileOutputStream(logFile, false);
            } catch (IOException e) {
                Log.w(TAG, "no log file", e);
            }
            final FileOutputStream out = file;
            Thread t = new Thread(() -> {
                try (BufferedReader r = new BufferedReader(new InputStreamReader(new FileInputStream(p[0])))) {
                    for (String l; (l = r.readLine()) != null; ) {
                        Log.i(TAG, l);
                        if (out != null) {
                            try { out.write((l + "\n").getBytes()); out.flush(); } catch (IOException ignored) { }
                        }
                    }
                } catch (IOException ignored) { }
            }, "openmsx-stdio");
            t.setDaemon(true);
            t.start();
            started = true;
        } catch (ErrnoException e) {
            Log.w(TAG, "stdout/stderr stay unrouted", e);
        }
    }
}
