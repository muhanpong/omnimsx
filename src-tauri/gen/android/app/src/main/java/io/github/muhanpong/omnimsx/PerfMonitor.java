package io.github.muhanpong.omnimsx;

import android.content.Context;
import android.os.Build;
import android.os.PowerManager;
import android.util.Log;

import org.json.JSONObject;

import java.io.File;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;

/**
 * Notices when this device cannot keep up with the emulated MSX, without
 * interrupting the game (adaptive UX: detect in game, suggest later).
 *
 * Every 2 s, while the game is on screen and the menu is closed, it asks
 * openMSX for emulated time (machine_info time), wall time (openmsx_info
 * realtime) and painted frames per second (openmsx_info fps). The game runs
 * at full speed when emulated time advances as fast as wall time.
 *
 * A 2 s window counts as slow when emulated speed is under 92 % (sound and
 * game slow down) or fewer than 30 frames per second are painted (frame
 * skipping makes the picture choppy). Windows are skipped while paused,
 * fast forwarding, at a speed other than 100 %, unthrottled, or while the
 * disk drive LED is on (loading). Three slow windows in a row mark the run
 * as slow: the menu button gets a dot and the record is saved to
 * files/perf/<game>.json, which the in-game menu (MSX.perfReport) and the
 * launcher (perf_report) read to suggest the 느린 기기용 settings.
 */
final class PerfMonitor {
    private static final String TAG = "omnimsx-perf";
    private static final String QUERY =
            "list [machine_info time] [openmsx_info realtime] [openmsx_info fps]"
            + " [set pause] [set fastforward] [set speed] [set throttle]"
            + " [expr {[catch {set led_FDD} ::omnimsx_led] ? false : $::omnimsx_led}]";
    static final double SLOW_RATIO = 0.92;
    static final double LOW_FPS = 30.0;
    static final int WINDOWS_TO_FLAG = 3;
    static final long DISMISS_DAYS = 7;

    interface Listener { void onSlowChanged(boolean slow); }

    private final Context context;
    private final OpenMSXControl control;
    private final String game;
    private final Listener listener;
    private ScheduledExecutorService timer;
    private volatile boolean active;

    // Last sample; NaN = no baseline yet.
    private double prevEmu = Double.NaN, prevReal = Double.NaN;
    private int slowRun;          // slow windows in a row
    private boolean flagged;      // this run was marked slow
    private double slowSec;       // seconds counted as slow in this run
    private double ratioSum, fpsSum;
    private int slowWindows;
    private long lastSave;
    private volatile boolean dismissed;

    PerfMonitor(Context context, OpenMSXControl control, String game, Listener listener) {
        this.context = context.getApplicationContext();
        this.control = control;
        this.game = safeName(game);
        this.listener = listener;
        this.dismissed = isDismissed(read(context, this.game));
    }

    /** Only [A-Za-z0-9가-힣_-], like gameBase(); keeps the file inside perf/. */
    static String safeName(String g) {
        String s = g == null ? "" : g.replaceAll("[^A-Za-z0-9가-힣_-]+", "_");
        if (s.length() > 40) s = s.substring(0, 40);
        return s.isEmpty() ? "msx" : s;
    }

    static File file(Context c, String game) {
        return new File(new File(c.getFilesDir(), "perf"), safeName(game) + ".json");
    }

    void start() {
        if (timer != null) return;
        timer = Executors.newSingleThreadScheduledExecutor(r -> new Thread(r, "omnimsx-perf"));
        timer.scheduleWithFixedDelay(this::tick, 4, 2, TimeUnit.SECONDS);
    }

    void stop() {
        active = false;
        if (timer != null) { timer.shutdownNow(); timer = null; }
        if (flagged) save();
    }

    /** True while the game is visible and the menu is closed. */
    void setActive(boolean on) {
        if (on == active) return;
        active = on;
        prevEmu = Double.NaN; // a pause in sampling is not slowness
        slowRun = 0;
    }

    private void tick() {
        if (!active) return;
        OpenMSXControl.Reply r = control.command(QUERY);
        if (!active || r == null || !r.ok) { prevEmu = Double.NaN; return; }
        String[] v = r.text.trim().split("\\s+");
        if (v.length < 8) return;
        try {
            double emu = Double.parseDouble(v[0]);
            double real = Double.parseDouble(v[1]);
            double fps = Double.parseDouble(v[2]);
            boolean skip = isOn(v[3]) || isOn(v[4]) || Double.parseDouble(v[5]) != 100
                    || !isOn(v[6]) || isOn(v[7]);
            double pe = prevEmu, pr = prevReal;
            prevEmu = emu; prevReal = real;
            if (skip || Double.isNaN(pe)) { slowRun = 0; return; }
            double dReal = real - pr, dEmu = emu - pe;
            // Machine switch / loadstate resets emulated time; long gaps are sleep.
            if (dReal < 1.0 || dReal > 10.0 || dEmu < 0) { slowRun = 0; return; }
            double ratio = dEmu / dReal;
            boolean slow = ratio < SLOW_RATIO || fps < LOW_FPS;
            if (!slow) { slowRun = 0; return; }
            slowRun++;
            slowSec += dReal;
            ratioSum += Math.min(ratio, 1.0);
            fpsSum += fps;
            slowWindows++;
            if (slowRun >= WINDOWS_TO_FLAG && !flagged) {
                flagged = true;
                save();
                if (!dismissed) listener.onSlowChanged(true);
            } else if (flagged && System.currentTimeMillis() - lastSave > 30_000) {
                save();
            }
        } catch (NumberFormatException e) {
            prevEmu = Double.NaN;
        }
    }

    private static boolean isOn(String s) {
        return s.equals("true") || s.equals("on") || s.equals("1") || s.equals("yes");
    }

    // ---------- record ----------

    private synchronized void save() {
        JSONObject o = read(context, game);
        try {
            long now = System.currentTimeMillis() / 1000;
            // One run counts once, however often it is saved.
            if (o.optLong("runId", 0) != runId) {
                o.put("runId", runId);
                o.put("sessions", o.optInt("sessions", 0) + 1);
            }
            o.put("game", game);
            o.put("seen", now);
            o.put("slowSec", Math.round(slowSec));
            if (slowWindows > 0) {
                o.put("ratio", Math.round(100.0 * ratioSum / slowWindows) / 100.0);
                o.put("fps", Math.round(fpsSum / slowWindows));
            }
            write(context, game, o);
            lastSave = System.currentTimeMillis();
        } catch (Exception e) {
            Log.w(TAG, "could not save perf record", e);
        }
    }

    private final long runId = System.currentTimeMillis();

    void dismiss() {
        JSONObject o = read(context, game);
        try {
            o.put("game", game);
            o.put("dismissedAt", System.currentTimeMillis() / 1000);
            write(context, game, o);
        } catch (Exception e) {
            Log.w(TAG, "could not save dismissal", e);
        }
        dismissed = true;
        listener.onSlowChanged(false);
    }

    /** Whether this run is flagged and not dismissed: drives the menu dot. */
    boolean showHint() { return flagged && !dismissed; }

    /** JSON for the in-game menu; see report(). */
    String report() {
        JSONObject o = report(context, game);
        try { o.put("slowNow", flagged); } catch (Exception ignored) { }
        return o.toString();
    }

    /**
     * {game, slow, ratio, fps, slowSec, sessions, seen, dismissed, powerSave,
     * thermal}. slow = some run of this game was flagged in the last 30 days.
     * ratio (0..1) and fps are averages over slow windows of the last
     * flagged run; slowSec is that run's slow time. powerSave is Android's
     * battery saver, thermal is PowerManager thermal status (0 none .. 6
     * shutdown; -1 unknown).
     */
    static JSONObject report(Context c, String game) {
        JSONObject o = read(c, game);
        try {
            long now = System.currentTimeMillis() / 1000;
            long seen = o.optLong("seen", 0);
            o.put("game", safeName(game));
            o.put("slow", seen > 0 && now - seen < 30L * 86400);
            o.put("dismissed", isDismissed(o));
            o.remove("dismissedAt");
            o.remove("runId");
            if (!o.has("sessions")) o.put("sessions", 0);
            PowerManager pm = (PowerManager) c.getSystemService(Context.POWER_SERVICE);
            o.put("powerSave", pm != null && pm.isPowerSaveMode());
            o.put("thermal", pm != null && Build.VERSION.SDK_INT >= 29 ? pm.getCurrentThermalStatus() : -1);
        } catch (Exception ignored) { }
        return o;
    }

    static boolean isDismissed(JSONObject o) {
        long at = o.optLong("dismissedAt", 0);
        return at > 0 && System.currentTimeMillis() / 1000 - at < DISMISS_DAYS * 86400;
    }

    static JSONObject read(Context c, String game) {
        File f = file(c, game);
        try {
            if (f.exists()) return new JSONObject(new String(Files.readAllBytes(f.toPath()), StandardCharsets.UTF_8));
        } catch (Exception e) {
            Log.w(TAG, "bad perf record " + f, e);
        }
        return new JSONObject();
    }

    private static void write(Context c, String game, JSONObject o) throws Exception {
        File f = file(c, game);
        f.getParentFile().mkdirs();
        File tmp = new File(f.getPath() + ".tmp");
        try (FileOutputStream out = new FileOutputStream(tmp)) {
            out.write(o.toString().getBytes(StandardCharsets.UTF_8));
        }
        if (!tmp.renameTo(f)) throw new java.io.IOException("rename failed: " + f);
    }
}
