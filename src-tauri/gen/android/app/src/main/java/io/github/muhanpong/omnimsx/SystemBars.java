package io.github.muhanpong.omnimsx;

import android.app.Activity;
import android.content.Context;
import android.os.Build;
import android.view.View;
import android.view.Window;
import android.view.WindowInsets;
import android.view.WindowInsetsController;
import android.view.WindowManager;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;

/**
 * Android status bar + navigation bar: hidden while playing (a swipe from
 * the edge shows them for a moment), and whether the picture may use the
 * notch area. Kept in filesDir/ui/sysbars so the launcher and the game
 * process (separate processes) read the same choice.
 *
 *   hide=1      game screen hides the bars (default)
 *   cutout=0    game screen keeps clear of the notch/cutout (default)
 *   launcher=0  library screen hides the bars too
 */
final class SystemBars {
    boolean hide = true, cutout = false, launcher = false;

    static File file(Context c) { return new File(c.getFilesDir(), "ui/sysbars"); }

    static SystemBars read(Context c) {
        SystemBars s = new SystemBars();
        try {
            File f = file(c);
            if (f.exists()) for (String line : new String(Files.readAllBytes(f.toPath()), StandardCharsets.UTF_8).split("\n")) {
                String[] kv = line.trim().split("=", 2);
                if (kv.length != 2) continue;
                boolean on = "1".equals(kv[1].trim());
                switch (kv[0].trim()) {
                    case "hide": s.hide = on; break;
                    case "cutout": s.cutout = on; break;
                    case "launcher": s.launcher = on; break;
                }
            }
        } catch (Exception ignored) { }
        return s;
    }

    void write(Context c) {
        try {
            File f = file(c);
            f.getParentFile().mkdirs();
            String t = "hide=" + (hide ? 1 : 0) + "\ncutout=" + (cutout ? 1 : 0) + "\nlauncher=" + (launcher ? 1 : 0) + "\n";
            Files.write(f.toPath(), t.getBytes(StandardCharsets.UTF_8));
        } catch (Exception ignored) { }
    }

    String json() { return "{\"hide\":" + hide + ",\"cutout\":" + cutout + ",\"launcher\":" + launcher + "}"; }

    /** Shows or hides both bars; hidden bars come back for a moment on an edge swipe. */
    @SuppressWarnings("deprecation")
    static void apply(Activity a, boolean hideBars) {
        Window w = a.getWindow();
        if (w == null) return;
        if (Build.VERSION.SDK_INT >= 28) {
            // Always lay out into the cutout; OpenMSXActivity pads its own
            // views away from it unless "cutout" is on.
            WindowManager.LayoutParams lp = w.getAttributes();
            lp.layoutInDisplayCutoutMode = Build.VERSION.SDK_INT >= 30
                    ? WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
                    : WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;
            w.setAttributes(lp);
        }
        if (Build.VERSION.SDK_INT >= 30) {
            w.setDecorFitsSystemWindows(false);
            WindowInsetsController c = w.getInsetsController();
            if (c == null) return;
            if (hideBars) {
                c.setSystemBarsBehavior(WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);
                c.hide(WindowInsets.Type.statusBars() | WindowInsets.Type.navigationBars());
            } else {
                c.show(WindowInsets.Type.statusBars() | WindowInsets.Type.navigationBars());
            }
        } else {
            int flags = View.SYSTEM_UI_FLAG_LAYOUT_STABLE | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION;
            if (hideBars) flags |= View.SYSTEM_UI_FLAG_FULLSCREEN | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY;
            w.getDecorView().setSystemUiVisibility(flags);
        }
    }
}
