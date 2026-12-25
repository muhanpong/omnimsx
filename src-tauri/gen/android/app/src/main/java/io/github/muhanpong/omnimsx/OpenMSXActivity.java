package io.github.muhanpong.omnimsx;

import android.annotation.SuppressLint;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.os.Bundle;
import android.system.ErrnoException;
import android.view.Gravity;
import android.view.View;
import android.view.WindowInsets;
import android.view.ViewGroup;
import android.webkit.JavascriptInterface;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.RelativeLayout;
import android.widget.TextView;
import android.window.OnBackInvokedDispatcher;
import android.system.Os;
import android.util.Log;

import org.libsdl.app.SDLActivity;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.ArrayList;
import org.json.JSONArray;
import org.json.JSONObject;
import java.util.zip.ZipEntry;
import java.util.zip.ZipInputStream;

/**
 * The native game screen: openMSX drawing with OpenGL ES 3.0 through SDL3.
 * The launcher (later the Tauri webview) starts it with intent extras:
 *   "machine"  machine config name (default C-BIOS_MSX2+)
 *   "cart"     cartridge ROM to insert (optional)
 *   "disk"     disk image to insert (optional)
 *              both relative to the user folder (share/software/x.rom)
 *              or absolute paths
 *   "commands" Tcl commands run at start-up (-command), e.g. settings
 *   "resume"   true: load the game's auto save (<game>_auto) once openMSX
 *              is up; if there is none, the game starts from scratch
 *
 * A disk image runs from a work copy, persistent/disks/<game>/<file>, so
 * the user's original in share/software stays as it was.
 * When the screen goes to the background, the game is saved as <game>_auto
 * (unless the in-game menu turned auto save off).
 *
 * openMSX runs on filesDir/home (OPENMSX_HOME), a private mirror of the
 * user folder Documents/OmniMSX (see OmniStorage). The launcher copies the
 * folder down before it starts this screen; when the run ends, what openMSX
 * wrote (SRAM, savestates, screenshots, replays, disk images) is copied back.
 *
 * On top of the SDL surface sits a small menu button and, when opened, the
 * in-game menu: a WebView showing assets/ingame/, which drives openMSX
 * through its control socket (OpenMSXControl). Back opens/closes the menu.
 */
public class OpenMSXActivity extends SDLActivity {
    private static final String TAG = "openMSX";
    // Bump when share.zip changes, so the extracted copy is replaced.
    private static final String SHARE_VERSION = "1";

    private OpenMSXControl control;
    private WebView menuView;
    private TextView menuButton;
    private TextView rotateButton;
    private GameControls controls;
    private HoldMenu holdMenu;
    private View menuDot;
    private boolean menuOpen;
    private boolean resumed;
    private PerfMonitor perf;
    private volatile boolean autoSave = true;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        File share = new File(getFilesDir(), "share");
        control = new OpenMSXControl(share);
        File home = new File(getFilesDir(), "home");
        try {
            extractShareIfNeeded(share);
            for (String d : OmniStorage.DIRS) new File(home, d).mkdirs();
            Os.setenv("OPENMSX_SYSTEM_DATA", share.getAbsolutePath(), true);
            Os.setenv("OPENMSX_HOME", home.getAbsolutePath(), true);
            // The app has its own menu: leave out openMSX's ImGui menu bar (fork 87fc86c).
            Os.setenv("OPENMSX_HIDE_MENU_BAR", "1", true);
            // ... and its other windows and on-screen notes (ImGuiIni).
            ImGuiIni.apply(home);
        } catch (IOException | ErrnoException e) {
            Log.e(TAG, "Could not prepare openMSX data", e);
        }
        control.prepare();
        captureStderr();
        // The launcher process already uses WebView; each process needs its own data dir.
        if (Build.VERSION.SDK_INT >= 28) {
            try { WebView.setDataDirectorySuffix("game"); } catch (IllegalStateException ignored) { }
        }
        super.onCreate(savedInstanceState);
        if (mLayout != null) {
            controls = new GameControls(this, mLayout, control);
            addMenuViews();
            holdMenu = HoldMenu.install(mLayout);
            controls.setHoldMenu(holdMenu);
            holdMenu.attach(menuButton, this::menuHoldItems, this::toggleMenu);
            holdMenu.attach(rotateButton, this::rotateHoldItems, this::rotate);
            mLayout.addOnLayoutChangeListener((v, l, t, r, b, ol, ot, or, ob) -> {
                int w = r - l - v.getPaddingLeft() - v.getPaddingRight(), h = b - t - v.getPaddingTop() - v.getPaddingBottom();
                if (controls != null) v.post(() -> controls.layout(w, h, false));
            });
            // Keep the picture, buttons and menu clear of the notch (unless the
            // player lets the picture use it) and of any bars that are shown.
            mLayout.setOnApplyWindowInsetsListener((v, in) -> { padForInsets(v, in); return in; });
        }
        bars = SystemBars.read(this);
        SystemBars.apply(this, bars.hide);
        applyOrientation();
        recordSession();
        perf = new PerfMonitor(this, control, gameBase(), this::setMenuDot);
        perf.start();
        // Opened from another app: a save state (swaps in its machine) or a replay.
        String ls = getIntent().getStringExtra("loadstate"), rp = getIntent().getStringExtra("replay");
        if (ls != null || rp != null) {
            final String tcl = ls != null ? "loadstate " + tclWord(ls) : "reverse loadreplay " + tclWord(rp);
            new Thread(() -> {
                for (int i = 0; i < 20; i++) {
                    if (control.command(tcl).ok) return;
                    try { Thread.sleep(500); } catch (InterruptedException e) { return; }
                }
            }, "omnimsx-open-state").start();
        }
        if (getIntent().getBooleanExtra("resume", false)) {
            // The newest auto save, else the one before it (a save cut off by
            // the app being killed leaves the older one usable). Retries
            // until openMSX's control socket is up.
            final String tcl = "if {[catch {loadstate " + tclWord(gameBase() + "_auto") + "}]} {catch {loadstate " + tclWord(gameBase() + "_auto_prev") + "}}";
            new Thread(() -> {
                for (int i = 0; i < 20; i++) {
                    if (control.command(tcl).ok) return;
                    try { Thread.sleep(500); } catch (InterruptedException e) { return; }
                }
            },
                    "omnimsx-resume").start();
        }
        if (Build.VERSION.SDK_INT >= 33) {
            getOnBackInvokedDispatcher().registerOnBackInvokedCallback(
                    OnBackInvokedDispatcher.PRIORITY_DEFAULT, this::onBackKey);
        }
    }

    @Override
    public void onBackPressed() {
        onBackKey();
    }

    /**
     * Android back: with the menu open it acts like the menu's ← (the page
     * calls back window.onBack(), which pops its page stack and returns true,
     * or false at a tab root); at a tab root, or with the menu closed, it
     * toggles the menu. The ☰ button stays a plain toggle.
     */
    private void onBackKey() {
        // The on-screen keyboard is put away first, like a phone keyboard.
        if (!menuOpen && controls != null && GameControls.KEYS.equals(controls.mode())) { controls.closeKeyboard(); return; }
        if (!menuOpen || menuView == null) { toggleMenu(); return; }
        menuView.evaluateJavascript("window.onBack ? String(onBack()) : 'false'", r -> {
            if (!"\"true\"".equals(r)) setMenuOpen(false);
        });
    }

    // ---------- rotation: auto / landscape / portrait (filesDir/ui/orientation) ----------
    private String orientationMode() {
        try {
            File f = new File(getFilesDir(), "ui/orientation");
            if (f.exists()) {
                String m = new String(java.nio.file.Files.readAllBytes(f.toPath()), java.nio.charset.StandardCharsets.UTF_8).trim();
                if (m.equals("landscape") || m.equals("portrait")) return m;
            }
        } catch (Exception ignored) { }
        return "auto";
    }
    private void setOrientationMode(String m) {
        try {
            File f = new File(getFilesDir(), "ui/orientation");
            f.getParentFile().mkdirs();
            java.nio.file.Files.write(f.toPath(), m.getBytes(java.nio.charset.StandardCharsets.UTF_8));
        } catch (Exception ignored) { }
        applyOrientation();
    }
    private void applyOrientation() {
        String m = orientationMode();
        setRequestedOrientation(m.equals("landscape") ? android.content.pm.ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                : m.equals("portrait") ? android.content.pm.ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT
                : android.content.pm.ActivityInfo.SCREEN_ORIENTATION_FULL_USER);
    }
    /** SDL would lock the screen to the window's shape (landscape); follow the app setting instead. */
    @Override
    public void setOrientationBis(int w, int h, boolean resizable, String hint) {
        runOnUiThread(this::applyOrientation);
    }
    /** The 회전 button: switch to the other orientation and keep it. */
    private void rotate() {
        boolean portraitNow = getResources().getConfiguration().orientation == android.content.res.Configuration.ORIENTATION_PORTRAIT;
        setOrientationMode(portraitNow ? "landscape" : "portrait");
    }

    // ---------- press-and-hold shortcuts (HoldMenu) ----------
    /** ☰ held: the things players reach for most, without opening the menu. */
    private java.util.List<HoldMenu.Item> menuHoldItems() {
        java.util.List<HoldMenu.Item> l = new java.util.ArrayList<>();
        String g = gameBase();
        l.add(new HoldMenu.Item("\u2302 라이브러리", this::goHome));
        l.add(new HoldMenu.Item("빠른 저장", () -> background("savestate " + tclWord(g + "_quick"), "저장됨")));
        l.add(new HoldMenu.Item("빠른 불러오기", () -> background(
                "catch {savestate " + tclWord(g + "_undo") + "}; loadstate " + tclWord(g + "_quick"), "불러옴")));
        l.add(new HoldMenu.Item("\u21BA 5초 되감기", () -> background("reverse goback 5", "되감음")));
        if (controls != null) {
            String m = controls.mode();
            if (!GameControls.KEYS.equals(m)) l.add(new HoldMenu.Item("\u2328 키보드", () -> controls.setMode(GameControls.KEYS)));
            if (!GameControls.PAD.equals(m)) l.add(new HoldMenu.Item("\uD83C\uDFAE 조이패드", () -> controls.setMode(GameControls.PAD)));
            if (!GameControls.HIDDEN.equals(m)) l.add(new HoldMenu.Item("조작 숨기기", () -> controls.setMode(GameControls.HIDDEN)));
        }
        return l;
    }

    /** ⟳ held: pick the orientation directly (자동 = follow the sensor). */
    private java.util.List<HoldMenu.Item> rotateHoldItems() {
        java.util.List<HoldMenu.Item> l = new java.util.ArrayList<>();
        l.add(new HoldMenu.Item("가로 고정", () -> setOrientationMode("landscape")));
        l.add(new HoldMenu.Item("세로 고정", () -> setOrientationMode("portrait")));
        l.add(new HoldMenu.Item("자동 회전", () -> setOrientationMode("auto")));
        return l;
    }

    private static String tclWord(String s) { return "{" + s.replace("{", "").replace("}", "") + "}"; }

    /** Runs a command off the UI thread; the ☰ pill briefly says how it went. */
    private void background(String tcl, String done) {
        new Thread(() -> {
            OpenMSXControl.Reply r = control.command(tcl);
            runOnUiThread(() -> flashPill(r.ok ? done : "실패"));
        }, "omnimsx-hold").start();
    }
    private void flashPill(String msg) {
        if (menuButton == null) return;
        menuButton.setText(msg);
        menuButton.removeCallbacks(resetPill);
        menuButton.postDelayed(resetPill, 1500);
    }
    private final Runnable resetPill = () -> { if (menuButton != null) menuButton.setText("메뉴"); };

    /** Back to the launcher (the library); the game is auto-saved in onPause. */
    // ---------- diagnostics for 정보·도움말 (the launcher reads these) ----------
    /** openMSX writes its messages to stderr; keep this run's in filesDir/ui/openmsx-log.txt. */
    private static java.io.FileOutputStream stderrFile;
    private void captureStderr() {
        try {
            File f = new File(getFilesDir(), "ui/openmsx-log.txt");
            f.getParentFile().mkdirs();
            stderrFile = new java.io.FileOutputStream(f, false); // kept open: closing it would close fd 2's file
            Os.dup2(stderrFile.getFD(), 2);
        } catch (Exception e) { Log.w(TAG, "stderr", e); }
    }
    /** filesDir/ui/lastsession.txt: openMSX version, machine, extensions, once openMSX answers. */
    private void recordSession() {
        new Thread(() -> {
            for (int i = 0; i < 30; i++) {
                try { Thread.sleep(1000); } catch (InterruptedException e) { return; }
                OpenMSXControl.Reply v = control.command("openmsx_info version");
                if (!v.ok) continue;
                OpenMSXControl.Reply m = control.command("machine_info config_name");
                OpenMSXControl.Reply x = control.command("list_extensions");
                OpenMSXControl.Reply vs = control.command("set videosource");
                String t = "openMSX: " + v.text.trim() + "\nMachine: " + (m.ok ? m.text.trim() : "?")
                        + "\nExtensions: " + (x.ok && !x.text.trim().isEmpty() ? x.text.trim() : "-")
                        + "\nVideo source: " + (vs.ok ? vs.text.trim() : "?")
                        + "\nStarted: " + new java.text.SimpleDateFormat("yyyy-MM-dd HH:mm", java.util.Locale.US).format(new java.util.Date()) + "\n";
                try {
                    File f = new File(getFilesDir(), "ui/lastsession.txt");
                    f.getParentFile().mkdirs();
                    java.nio.file.Files.write(f.toPath(), t.getBytes(java.nio.charset.StandardCharsets.UTF_8));
                } catch (Exception ignored) { }
                return;
            }
        }, "omnimsx-session").start();
    }

    // ---------- auto save: two in turn, on leaving and every 2 minutes ----------
    /** <game>_auto becomes <game>_auto_prev, then a fresh <game>_auto is saved. */
    String autoSaveTcl() {
        return "catch {apply {{b} {set d [file normalize $::env(OPENMSX_USER_DATA)/../savestates];"
                + " foreach e {oms png} {if {[file exists $d/${b}_auto.$e]} {file rename -force $d/${b}_auto.$e $d/${b}_auto_prev.$e}};"
                + " savestate ${b}_auto}} " + tclWord(gameBase()) + "}";
    }
    private static final long AUTO_EVERY_MS = 120_000;
    private final android.os.Handler autoTimer = new android.os.Handler(android.os.Looper.getMainLooper());
    private final Runnable autoTick = new Runnable() {
        @Override public void run() {
            if (resumed && !menuOpen && autoSave && !leaving) pauseIo.execute(() -> control.command(autoSaveTcl()));
            autoTimer.postDelayed(this, AUTO_EVERY_MS);
        }
    };

    /** A file sent from another app while this game runs (OpenWithActivity). */
    @Override
    protected void onNewIntent(android.content.Intent i) {
        super.onNewIntent(i); // keep getIntent(): it names this run's game
        String incoming = i.getStringExtra("incoming");
        if (incoming == null || menuView == null) return;
        try { incoming = openRefs(new org.json.JSONArray(incoming)).toString(); } catch (Exception e) { Log.w(TAG, "incoming", e); }
        if (!menuOpen) setMenuOpen(true);
        final String js = "window.onIncoming && onIncoming(" + org.json.JSONObject.quote(incoming) + ")";
        pauseIo.execute(() -> runOnUiThread(() -> menuView.evaluateJavascript(js, null)));
    }

    /** Links to outside files: open them here, so openMSX gets a path. */
    private org.json.JSONArray openRefs(org.json.JSONArray a) {
        for (int n = 0; n < a.length(); n++) {
            org.json.JSONObject o = a.optJSONObject(n);
            if (o == null || !Received.isRef(o.optString("path"))) continue;
            String r = Received.openForGame(this, o.optString("path"));
            if (r != null) { try { o.put("path", r); } catch (Exception ignored) { } }
        }
        return a;
    }

    // ---------- 휴대폰에서 고르기: the game menu's file picker ----------
    private static final int PICK_FILES = 0x4f4d;
    /** The picker is up: leaving for it is not leaving the game (no auto save). */
    private boolean picking;
    /** The media slot the menu asked for (diska, carta, ...), or "" for any. */
    private String pickSlot = "";

    /** Opens the system file picker (system UI, like the share sheet). */
    void pickFiles(String slot, boolean multiple) {
        android.content.Intent i = new android.content.Intent(android.content.Intent.ACTION_OPEN_DOCUMENT)
                .addCategory(android.content.Intent.CATEGORY_OPENABLE).setType("*/*")
                .putExtra(android.content.Intent.EXTRA_ALLOW_MULTIPLE, multiple);
        pickSlot = slot == null ? "" : slot;
        try {
            picking = true;
            startActivityForResult(i, PICK_FILES);
        } catch (Exception e) {
            picking = false;
            Log.w(TAG, "pick files", e);
            menuView.evaluateJavascript("window.onPicked && onPicked('{\"error\":true}', '')", null);
        }
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, android.content.Intent data) {
        if (requestCode != PICK_FILES) { super.onActivityResult(requestCode, resultCode, data); return; }
        picking = false;
        if (resultCode != RESULT_OK || data == null || menuView == null) return;
        final java.util.List<android.net.Uri> uris = new java.util.ArrayList<>();
        if (data.getClipData() != null) {
            for (int n = 0; n < data.getClipData().getItemCount(); n++) uris.add(data.getClipData().getItemAt(n).getUri());
        } else if (data.getData() != null) uris.add(data.getData());
        if (uris.isEmpty()) return;
        final String slot = pickSlot;
        menuView.evaluateJavascript("window.onPicking && onPicking(" + uris.size() + ")", null);
        // Same rules as a file another app sent (Intake): library or link,
        // BIOS to share/systemroms, zips unpacked.
        new Thread(() -> {
            Intake in = new Intake(this);
            int failed = 0;
            for (android.net.Uri u : uris) if (!in.add(u)) failed++;
            in.finish();
            org.json.JSONObject r = new org.json.JSONObject();
            try {
                r.put("files", openRefs(in.toJson()));
                r.put("bios", java.util.Collections.frequency(in.kinds, "BIOS"));
                r.put("failed", failed);
                r.put("count", uris.size());
            } catch (Exception ignored) { }
            final String js = "window.onPicked && onPicked(" + org.json.JSONObject.quote(r.toString()) + ", " + org.json.JSONObject.quote(slot) + ")";
            runOnUiThread(() -> { if (menuView != null) menuView.evaluateJavascript(js, null); });
        }, "omnimsx-pick").start();
    }

    /** Leave this game for another one: save, then the library starts it. */
    void switchTo(String rel, String kind) { switchTo(rel, kind, null); }
    /** ... on this machine: the library also keeps it as that game's machine. */
    void switchTo(String rel, String kind, String machine) {
        leaveTo(Received.grantInto(this, new android.content.Intent(this, MainActivity.class).putExtra("openRel", rel).putExtra("openKind", kind)
                .putExtra("openMachine", machine)
                .addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK | android.content.Intent.FLAG_ACTIVITY_CLEAR_TOP | android.content.Intent.FLAG_ACTIVITY_SINGLE_TOP),
                java.util.Collections.singletonList(rel)));
    }

    private boolean leaving;
    private void goHome() {
        leaveTo(new android.content.Intent(this, MainActivity.class)
                .addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK | android.content.Intent.FLAG_ACTIVITY_REORDER_TO_FRONT));
    }
    private void leaveTo(android.content.Intent next) {
        if (leaving) return;
        leaving = true;
        // onPause skips the auto save when finishing, so save here first,
        // then leave (a few seconds at most, even if openMSX doesn't answer).
        if (autoSave) flashPill("저장 중…");
        Thread t = new Thread(() -> {
            if (autoSave) {
                Thread s = new Thread(() -> control.command(autoSaveTcl()), "omnimsx-leave-save");
                s.start();
                try { s.join(4000); } catch (InterruptedException ignored) { }
            }
            runOnUiThread(() -> {
                startActivity(next);
                finish();
            });
        }, "omnimsx-leave");
        t.start();
    }

    /** Round 44dp edge button: design icon (res/drawable/ic_omni_*) + a word. */
    private TextView pill(String text, String desc, int icon) {
        TextView b = new TextView(this);
        b.setText(text);
        b.setTextColor(0xFFE8EAF0);
        b.setTextSize(14);
        b.setGravity(Gravity.CENTER);
        b.setPadding(dp(12), 0, dp(14), 0);
        android.graphics.drawable.Drawable d = getDrawable(icon);
        if (d != null) {
            d = d.mutate();
            d.setTint(0xFFE8EAF0);
            d.setBounds(0, 0, dp(20), dp(20));
            b.setCompoundDrawablesRelative(d, null, null, null);
            b.setCompoundDrawablePadding(dp(6));
        }
        GradientDrawable bg = new GradientDrawable();
        bg.setCornerRadius(dp(22));
        bg.setColor(0xA0101217);
        bg.setStroke(dp(1), 0x403A3F4D);
        b.setBackground(bg);
        b.setContentDescription(desc);
        return b;
    }

    private int dp(float v) {
        return Math.round(v * getResources().getDisplayMetrics().density);
    }

    @SuppressLint({"SetJavaScriptEnabled", "AddJavascriptInterface"})
    private void addMenuViews() {
        menuView = new WebView(this);
        menuView.setBackgroundColor(Color.TRANSPARENT);
        WebSettings ws = menuView.getSettings();
        ws.setJavaScriptEnabled(true);
        ws.setDomStorageEnabled(true);
        ws.setAllowFileAccess(false);
        menuView.setWebViewClient(new WebViewClient());
        menuView.addJavascriptInterface(new Bridge(), "MSX");
        menuView.loadUrl("file:///android_asset/ingame/index.html");
        menuView.setVisibility(View.GONE);
        mLayout.addView(menuView, new RelativeLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        // Edge buttons with words, so a first-time player finds them:
        // [회전] [메뉴] (with their icons) at the top right, over the picture's corner.
        menuButton = pill("메뉴", "메뉴", R.drawable.ic_omni_panel);
        menuButton.setId(View.generateViewId());
        menuButton.setOnClickListener(v -> toggleMenu()); // TalkBack; touches go through HoldMenu
        RelativeLayout.LayoutParams lp = new RelativeLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(44));
        lp.addRule(RelativeLayout.ALIGN_PARENT_TOP);
        lp.addRule(RelativeLayout.ALIGN_PARENT_RIGHT);
        lp.setMargins(0, dp(12), dp(12), 0);
        mLayout.addView(menuButton, lp);

        rotateButton = pill("회전", "화면 회전", R.drawable.ic_omni_rotate);
        rotateButton.setOnClickListener(v -> rotate());
        RelativeLayout.LayoutParams rl = new RelativeLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(44));
        rl.addRule(RelativeLayout.ALIGN_PARENT_TOP);
        rl.addRule(RelativeLayout.LEFT_OF, menuButton.getId());
        rl.setMargins(0, dp(12), dp(8), 0);
        mLayout.addView(rotateButton, rl);

        // Quiet "this device is slow" hint (PerfMonitor): a dot on the menu
        // button, nothing over the game. The menu explains it when opened.
        menuDot = new View(this);
        GradientDrawable dot = new GradientDrawable();
        dot.setShape(GradientDrawable.OVAL);
        dot.setColor(0xFFFF5A3C);
        dot.setStroke(dp(1.5f), 0xFF000000);
        menuDot.setBackground(dot);
        menuDot.setVisibility(View.GONE);
        RelativeLayout.LayoutParams dl = new RelativeLayout.LayoutParams(dp(12), dp(12));
        dl.addRule(RelativeLayout.ALIGN_PARENT_TOP);
        dl.addRule(RelativeLayout.ALIGN_PARENT_RIGHT);
        dl.setMargins(0, dp(12), dp(12), 0);
        mLayout.addView(menuDot, dl);
    }

    /** Called from PerfMonitor's thread. */
    private void setMenuDot(boolean on) {
        runOnUiThread(() -> {
            if (menuDot == null) return;
            menuDot.setVisibility(on && !menuOpen ? View.VISIBLE : View.GONE);
            menuButton.setContentDescription(on ? "메뉴 · 느려짐 감지" : "메뉴");
        });
    }

    private void toggleMenu() {
        setMenuOpen(!menuOpen);
    }

    private void setMenuOpen(boolean open) {
        if (menuView == null) return;
        menuOpen = open;
        menuView.setVisibility(open ? View.VISIBLE : View.GONE);
        menuButton.setVisibility(open ? View.GONE : View.VISIBLE);
        if (rotateButton != null) rotateButton.setVisibility(open ? View.GONE : View.VISIBLE);
        if (perf != null) {
            perf.setActive(!open && resumed);
            menuDot.setVisibility(!open && perf.showHint() ? View.VISIBLE : View.GONE);
        }
        if (open) {
            menuView.requestFocus();
            // Pause first (in order with the close below), then let the page
            // read the machine, so it shows the real state.
            pauseIo.execute(this::pauseForMenu);
            pauseIo.execute(() -> runOnUiThread(() -> {
                if (menuOpen) menuView.evaluateJavascript("window.onMenuOpen && onMenuOpen()", null);
            }));
        } else {
            menuView.evaluateJavascript("window.onMenuClose && onMenuClose()", null);
            pauseIo.execute(this::resumeAfterMenu);
            if (controls != null) controls.refreshPort();
            if (mSurface != null) mSurface.requestFocus();
        }
    }

    // ---------- pause while the menu is open ----------
    // Done here, not in the page, so every way of opening the menu (☰, back,
    // the slow-device hint, before the page has even loaded) pauses the game.
    // A game the player had already paused stays paused on close.
    private final java.util.concurrent.ExecutorService pauseIo = java.util.concurrent.Executors.newSingleThreadExecutor();
    private volatile boolean pausedByMenu;
    private static boolean on(OpenMSXControl.Reply r) {
        if (r == null || !r.ok || r.text == null) return false;
        String t = r.text.trim();
        return t.equals("true") || t.equals("on") || t.equals("1");
    }
    private boolean pauseOnMenu() {
        File f = new File(getFilesDir(), "ui/pauseonmenu");
        try { return !f.exists() || !"off".equals(new String(java.nio.file.Files.readAllBytes(f.toPath())).trim()); }
        catch (Exception e) { return true; }
    }
    private void pauseForMenu() {
        pausedByMenu = false;
        if (!pauseOnMenu()) return;
        // The control socket may still be connecting right after start: retry briefly.
        for (int i = 0; i < 4; i++) {
            OpenMSXControl.Reply cur = control.command("set pause");
            if (cur.ok) {
                if (on(cur)) return; // already paused by the player: leave it alone
                if (control.command("set pause on").ok && on(control.command("set pause"))) { pausedByMenu = true; return; }
            }
            try { Thread.sleep(250); } catch (InterruptedException e) { return; }
        }
        Log.w(TAG, "menu: could not pause");
    }
    private void resumeAfterMenu() {
        if (!pausedByMenu) return;
        pausedByMenu = false;
        control.command("set pause off");
    }

    /** What the in-game menu page (assets/ingame) can call, as window.MSX. */
    private final class Bridge {
        /** Runs a Tcl command; returns JSON {ok, result}. Blocks (JS bridge thread). */
        @JavascriptInterface
        public String cmd(String tcl) {
            OpenMSXControl.Reply r = control.command(tcl);
            JSONObject o = new JSONObject();
            try { o.put("ok", r.ok); o.put("result", r.text); } catch (Exception ignored) { }
            return o.toString();
        }

        /** Android share sheet for a file under the openMSX home (disk image, save, screenshot). */
        @JavascriptInterface
        public boolean share(String path, String mime) {
            try {
                File home = new File(getFilesDir(), "home");
                File f = path.startsWith("/") ? new File(path) : new File(home, path);
                if (!f.getCanonicalPath().startsWith(home.getCanonicalPath() + "/") || !f.isFile()) return false;
                android.net.Uri u = androidx.core.content.FileProvider.getUriForFile(OpenMSXActivity.this, getPackageName() + ".fileprovider", f);
                android.content.Intent send = new android.content.Intent(android.content.Intent.ACTION_SEND)
                        .setType(mime == null || mime.isEmpty() ? "application/octet-stream" : mime)
                        .putExtra(android.content.Intent.EXTRA_STREAM, u)
                        .addFlags(android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION);
                runOnUiThread(() -> startActivity(android.content.Intent.createChooser(send, f.getName())));
                return true;
            } catch (Exception e) { Log.w(TAG, "share", e); return false; }
        }

        /** 받은 파일: start it as a new game (after saving this one). */
        @JavascriptInterface
        public void switchTo(String rel, String kind) { runOnUiThread(() -> OpenMSXActivity.this.switchTo(rel, kind)); }
        /** Cartridge A changed in the media tab: start that ROM as its own game on this machine. */
        @JavascriptInterface
        public void switchToOn(String rel, String kind, String machine) { runOnUiThread(() -> OpenMSXActivity.this.switchTo(rel, kind, machine)); }
        /**
         * Received files played once (home/received/): mode "keep" moves them
         * into the library (share/software/roms, ...), "once" leaves them;
         * remember saves the mode for next time. rels/kinds are JSON arrays;
         * returns the JSON array of paths (relative to the user folder) to use.
         */
        @JavascriptInterface
        public String keepReceived(String rels, String kinds, String mode, boolean remember) {
            org.json.JSONArray out = new org.json.JSONArray();
            try {
                org.json.JSONArray r = new org.json.JSONArray(rels), k = new org.json.JSONArray(kinds);
                if (remember) Received.setMode(OpenMSXActivity.this, mode);
                File home = new File(getFilesDir(), "home");
                for (int i = 0; i < r.length(); i++) {
                    String rel = r.getString(i);
                    out.put("keep".equals(mode) ? Received.keep(OpenMSXActivity.this, home, rel, k.optString(i, kindOf(rel))) : rel);
                }
                if ("keep".equals(mode) && OmniStorage.hasAccess(OpenMSXActivity.this)) {
                    new Thread(() -> OmniStorage.syncUp(OpenMSXActivity.this, new File(home, "share/software"), "share/software"), "omnimsx-keep").start();
                }
            } catch (Exception e) { Log.w(TAG, "keep received", e); }
            return out.toString();
        }
        /** 휴대폰에서 고르기: system file picker; the result comes back as window.onPicked(json, slot). */
        @JavascriptInterface
        public void pickFiles(String slot, boolean multiple) { runOnUiThread(() -> OpenMSXActivity.this.pickFiles(slot, multiple)); }
        /** Absolute path of a path relative to the user folder (mirror). */
        @JavascriptInterface
        public String homePath(String rel) { return new File(new File(getFilesDir(), "home"), rel).getAbsolutePath(); }
        /** First 4 kB of a received text file, for the preview. */
        @JavascriptInterface
        public String readText(String path) {
            File f = new File(path);
            File home = new File(getFilesDir(), "home");
            try {
                boolean link = f.getAbsolutePath().startsWith(new File(getCacheDir(), "refs").getAbsolutePath() + "/");
                if (!link && !f.getCanonicalPath().startsWith(home.getCanonicalPath() + "/")) return "";
                byte[] b = new byte[4096];
                int n;
                try (java.io.FileInputStream in = new java.io.FileInputStream(f)) { n = Math.max(0, in.read(b)); }
                return new String(b, 0, n, java.nio.charset.StandardCharsets.ISO_8859_1);
            } catch (Exception e) { return ""; }
        }

        /** 메뉴를 열면 일시정지 (default on), kept in filesDir/ui/pauseonmenu. */
        @JavascriptInterface
        public void setPauseOnMenu(boolean on) {
            File f = new File(getFilesDir(), "ui/pauseonmenu");
            try { f.getParentFile().mkdirs(); java.nio.file.Files.write(f.toPath(), (on ? "on" : "off").getBytes()); } catch (Exception ignored) { }
            if (menuOpen) pauseIo.execute(on ? OpenMSXActivity.this::pauseForMenu : OpenMSXActivity.this::resumeAfterMenu);
        }
        @JavascriptInterface
        public boolean pausedByMenu() { return pausedByMenu; }

        /** The menu's auto save switch (default on); used by onPause. */
        @JavascriptInterface
        public void setAutoSave(boolean on) { autoSave = on; }

        /** Save name prefix of this run, as the menu computes it. */
        @JavascriptInterface
        public String gameBase() { return OpenMSXActivity.this.gameBase(); }

        /** Status/navigation bars: {"hide":..,"cutout":..,"launcher":..}. */
        @JavascriptInterface
        public String systemBars() { return bars.json(); }
        @JavascriptInterface
        public void setSystemBars(boolean hide, boolean cutout) { runOnUiThread(() -> OpenMSXActivity.this.setSystemBars(hide, cutout)); }

        /** Mapper chosen for this game's cartridge, "" = openMSX guesses. */
        @JavascriptInterface
        public String romType() { return readRomType(); }
        /** This game's remembered menu settings (JSON), see gameMemoryFile. */
        @JavascriptInterface
        public String gameMemory() { return readGameMemory().toString(); }
        @JavascriptInterface
        public void setGameMemory(String json) {
            File f = gameMemoryFile(OpenMSXActivity.this, gameBase());
            try {
                org.json.JSONObject o = new org.json.JSONObject(json);
                if (o.length() == 0) { f.delete(); return; }
                f.getParentFile().mkdirs();
                java.nio.file.Files.write(f.toPath(), o.toString().getBytes(java.nio.charset.StandardCharsets.UTF_8));
            } catch (Exception e) { Log.w(TAG, "game memory", e); }
        }
        @JavascriptInterface
        public void setRomType(String t) {
            File f = romTypeFile();
            try {
                if (t == null || t.isEmpty()) { f.delete(); return; }
                if (!t.matches("[A-Za-z0-9_+-]{1,40}")) return;
                f.getParentFile().mkdirs();
                java.nio.file.Files.write(f.toPath(), t.getBytes(java.nio.charset.StandardCharsets.UTF_8));
            } catch (Exception e) { Log.w(TAG, "romtype", e); }
        }

        /** PerfMonitor record for this game, JSON (see PerfMonitor.report). */
        @JavascriptInterface
        public String perfReport() { return perf != null ? perf.report() : "{}"; }

        /** "다음에": hide the slow-device hint for this game for 7 days. */
        @JavascriptInterface
        public void perfDismiss() { if (perf != null) perf.dismiss(); }

        @JavascriptInterface
        public void close() { runOnUiThread(() -> setMenuOpen(false)); }

        @JavascriptInterface
        public void quit() { runOnUiThread(OpenMSXActivity.this::goHome); }

        /** Back to the library (launcher). */
        @JavascriptInterface
        public void home() { runOnUiThread(OpenMSXActivity.this::goHome); }

        /** Rotation: "auto" | "landscape" | "portrait". */
        @JavascriptInterface
        public String orientation() { return orientationMode(); }
        @JavascriptInterface
        public void setOrientation(String m) {
            if (m.equals("auto") || m.equals("landscape") || m.equals("portrait")) runOnUiThread(() -> setOrientationMode(m));
        }

        /** On-screen controls: "pad" | "keys" | "hidden". */
        @JavascriptInterface
        public String controls() { return controls != null ? controls.mode() : GameControls.HIDDEN; }
        /** sha1 of the system ROMs the launcher indexed (its "omnimsx-sha1" cache), as a JSON array. */
        @JavascriptInterface
        public String systemRomSha1s() {
            org.json.JSONArray a = new org.json.JSONArray();
            java.util.HashSet<String> seen = new java.util.HashSet<>();
            String home = new File(getFilesDir(), "home/share/systemroms").getAbsolutePath();
            for (java.util.Map.Entry<String, ?> en : getSharedPreferences("omnimsx-sha1", MODE_PRIVATE).getAll().entrySet()) {
                // keys are "path|size|mtime"; only files still there count
                String path = en.getKey().split("\\|")[0];
                if (!path.startsWith(home) || !new File(path).exists() || !(en.getValue() instanceof String)) continue;
                for (String one : ((String) en.getValue()).split(" ")) if (!one.isEmpty() && seen.add(one)) a.put(one);
            }
            return a.toString();
        }
        /** Direction control: "dpad 45" / "stick 45" (style, diagonal width in degrees). */
        @JavascriptInterface
        public String padStyle() { return controls != null ? controls.padStyle() : "dpad 45"; }
        @JavascriptInterface
        public void setPadStyle(String style, int diag) { runOnUiThread(() -> { if (controls != null) controls.setPadStyle(style, diag); }); }
        /** The input tab plugged or unplugged something: the pad follows port 1 (JoyMega layout). */
        @JavascriptInterface
        public void portsChanged() { if (controls != null) controls.refreshPort(); }
        @JavascriptInterface
        public void setControls(String m) { runOnUiThread(() -> { if (controls != null) controls.setMode(m); }); }

        /** Launch info: machine, cart, disk as passed by the launcher. */
        @JavascriptInterface
        public String launchInfo() {
            JSONObject o = new JSONObject();
            try {
                o.put("machine", getIntent().getStringExtra("machine"));
                o.put("cart", getIntent().getStringExtra("cart"));
                o.put("disk", getIntent().getStringExtra("disk"));
            } catch (Exception ignored) { }
            return o.toString();
        }

        /** share/software in the mirror, for swapping media: JSON [{name,path,kind}]. */
        @JavascriptInterface
        public String listMedia() {
            ArrayList<File> files = new ArrayList<>();
            collectMedia(new File(OpenMSXActivity.this.home(), "share/software"), 0, files);
            files.sort((x, y) -> x.getName().compareToIgnoreCase(y.getName()));
            JSONArray a = new JSONArray();
            for (File f : files) {
                JSONObject o = new JSONObject();
                try { o.put("name", f.getName()); o.put("path", f.getAbsolutePath()); o.put("kind", kindOf(f.getName())); } catch (Exception ignored) { }
                a.put(o);
            }
            return a.toString();
        }
    }

    private File home() { return new File(getFilesDir(), "home"); }

    private static void collectMedia(File dir, int depth, ArrayList<File> out) {
        File[] kids = dir.listFiles();
        if (kids == null) return;
        for (File k : kids) {
            if (k.getName().startsWith(".")) continue;
            if (k.isDirectory()) { if (depth < 3) collectMedia(k, depth + 1, out); }
            else if (kindOf(k.getName()) != null) out.add(k);
        }
    }

    /** A launcher path: relative ones are inside the user folder mirror. */
    private String resolve(String p) {
        if (p == null || p.isEmpty()) return null;
        // A file left outside the library: openMSX reads the original via a link.
        if (Received.isRef(p)) {
            String r = Received.openForGame(this, p);
            if (r == null) Log.w(TAG, "outside file not reachable: " + p);
            return r;
        }
        return p.startsWith("/") ? p : new File(home(), p).getAbsolutePath();
    }

    /** persistent/disks/<game>/<file>, copied from 'disk' the first time. */
    private String workCopy(String disk) {
        if (disk == null) return null;
        File src = new File(disk);
        File dst = new File(home(), "persistent/disks/" + gameBase() + "/" + src.getName());
        if (dst.exists()) return dst.getAbsolutePath();
        try {
            dst.getParentFile().mkdirs();
            try (InputStream in = new java.io.FileInputStream(src);
                 OutputStream out = new FileOutputStream(dst)) {
                byte[] b = new byte[64 * 1024];
                for (int n; (n = in.read(b)) > 0; ) out.write(b, 0, n);
            }
            return dst.getAbsolutePath();
        } catch (IOException e) {
            Log.w(TAG, "disk work copy", e);
            dst.delete();
            return disk;
        }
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

    /**
     * <game>: base name of the cart/disk file without extension, characters
     * other than [A-Za-z0-9가-힣_-] replaced by _, at most 40 characters.
     * Same rule as gameBase() in assets/ingame/ingame.js.
     */
    private File romTypeFile() { return new File(getFilesDir(), "ui/romtype/" + gameBase()); }

    // ---------- settings changed in the game menu, remembered per game ----------
    // filesDir/ui/game/<game>.json: {"settings": {name: value}, "exts": [..]},
    // written by the menu when it closes (ingame.js rememberChanges), applied
    // on the next start after the library's commands, so it wins over them.
    static File gameMemoryFile(android.content.Context c, String base) { return new File(c.getFilesDir(), "ui/game/" + base + ".json"); }
    private org.json.JSONObject readGameMemory() {
        try {
            File f = gameMemoryFile(this, gameBase());
            if (!f.exists()) return new org.json.JSONObject();
            return new org.json.JSONObject(new String(java.nio.file.Files.readAllBytes(f.toPath()), java.nio.charset.StandardCharsets.UTF_8));
        } catch (Exception e) { return new org.json.JSONObject(); }
    }
    private String readRomType() {
        try {
            File f = romTypeFile();
            if (!f.exists()) return "";
            String t = new String(java.nio.file.Files.readAllBytes(f.toPath()), java.nio.charset.StandardCharsets.UTF_8).trim();
            return t.matches("[A-Za-z0-9_+-]{1,40}") ? t : "";
        } catch (Exception e) { return ""; }
    }

    String gameBase() {
        String f = getIntent().getStringExtra("cart");
        if (f == null || f.isEmpty()) f = getIntent().getStringExtra("disk");
        if (f == null || f.isEmpty()) f = getIntent().getStringExtra("tape");
        if (f == null || f.isEmpty()) f = getIntent().getStringExtra("machine");
        return baseOf(f);
    }
    /** Save name prefix for a game file (or machine): also used by the launcher. */
    static String baseOf(String f) {
        if (f == null || f.isEmpty()) f = "msx";
        f = f.substring(f.lastIndexOf('/') + 1).replaceAll("\\.[^.]*$", "")
                .replaceAll("[^A-Za-z0-9\uAC00-\uD7A3_-]+", "_");
        if (f.length() > 40) f = f.substring(0, 40);
        return f.isEmpty() ? "msx" : f;
    }

    // ---------- status / navigation bars ----------
    private SystemBars bars = new SystemBars();

    @SuppressWarnings("deprecation")
    private void padForInsets(View v, WindowInsets in) {
        int l = 0, t = 0, r = 0, b = 0;
        if (Build.VERSION.SDK_INT >= 30) {
            android.graphics.Insets sb = in.getInsets(WindowInsets.Type.systemBars());
            android.graphics.Insets cut = bars.cutout ? android.graphics.Insets.NONE : in.getInsets(WindowInsets.Type.displayCutout());
            l = Math.max(sb.left, cut.left); t = Math.max(sb.top, cut.top); r = Math.max(sb.right, cut.right); b = Math.max(sb.bottom, cut.bottom);
        } else if (Build.VERSION.SDK_INT >= 28) {
            l = in.getSystemWindowInsetLeft(); t = in.getSystemWindowInsetTop(); r = in.getSystemWindowInsetRight(); b = in.getSystemWindowInsetBottom();
            android.view.DisplayCutout dc = in.getDisplayCutout();
            if (dc != null && !bars.cutout) {
                l = Math.max(l, dc.getSafeInsetLeft()); t = Math.max(t, dc.getSafeInsetTop());
                r = Math.max(r, dc.getSafeInsetRight()); b = Math.max(b, dc.getSafeInsetBottom());
            }
        }
        if (v.getPaddingLeft() != l || v.getPaddingTop() != t || v.getPaddingRight() != r || v.getPaddingBottom() != b) v.setPadding(l, t, r, b);
    }

    /** From the 화면 tab: store and apply at once. */
    void setSystemBars(boolean hide, boolean cutout) {
        bars = SystemBars.read(this);
        bars.hide = hide; bars.cutout = cutout;
        bars.write(this);
        SystemBars.apply(this, hide);
        if (mLayout != null) mLayout.requestApplyInsets();
    }

    /** SDL shows the bars whenever its window is not "fullscreen"; ours wins. */
    @Override
    protected boolean sendCommand(int command, Object data) {
        if (command == COMMAND_CHANGE_WINDOW_STYLE) {
            runOnUiThread(() -> SystemBars.apply(this, bars.hide));
            return true;
        }
        return super.sendCommand(command, data);
    }

    @Override
    public void onWindowFocusChanged(boolean hasFocus) {
        super.onWindowFocusChanged(hasFocus);
        if (hasFocus) SystemBars.apply(this, bars.hide);
    }

    @Override
    protected void onResume() {
        super.onResume();
        resumed = true;
        autoTimer.removeCallbacks(autoTick);
        autoTimer.postDelayed(autoTick, AUTO_EVERY_MS);
        if (perf != null) perf.setActive(!menuOpen);
    }

    @Override
    protected void onPause() {
        // Stop sampling first: the socket stops answering once SDL pauses.
        resumed = false;
        autoTimer.removeCallbacks(autoTick);
        if (perf != null) perf.setActive(false);
        // Save before SDL pauses openMSX's main loop (it then stops serving
        // the control socket). Wait a little, never long.
        if (autoSave && !isFinishing() && !picking) {
            Thread t = new Thread(() -> control.command(autoSaveTcl()),
                    "omnimsx-autosave");
            t.start();
            try { t.join(1500); } catch (InterruptedException ignored) { }
        }
        super.onPause();
    }

    @Override
    protected void onStop() {
        super.onStop();
        // Going to the background may end the process without onDestroy:
        // copy back saves and screenshots made so far.
        if (!isFinishing() && OmniStorage.hasAccess(this)) {
            new Thread(() -> {
                for (String rel : new String[] {"persistent", "savestates", "screenshots", "replays"}) {
                    OmniStorage.syncUp(this, new File(home(), rel), rel);
                }
            }, "omnimsx-sync").start();
        }
    }

    @Override
    protected void onDestroy() {
        if (perf != null) perf.stop();
        super.onDestroy();
        // openMSX has exited now (SDL joined its thread): copy back what it wrote.
        if (OmniStorage.hasAccess(this)) {
            for (String rel : OmniStorage.UP) OmniStorage.syncUp(this, new File(home(), rel), rel);
        }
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
        // Extensions before the media: a disk drive extension must exist
        // before -diska. Names are checked against share/extensions so a
        // stale profile can't stop openMSX from starting.
        String[] exts = getIntent().getStringArrayExtra("exts");
        org.json.JSONObject mem = readGameMemory();
        org.json.JSONArray memExts = mem.optJSONArray("exts");
        if (memExts != null) { // the extensions last used in the game menu
            exts = new String[memExts.length()];
            for (int n = 0; n < exts.length; n++) exts[n] = memExts.optString(n);
        }
        if (exts != null) for (String e : exts) {
            if (e == null || !e.matches("[A-Za-z0-9_+.-]+")) continue;
            if (!new File(getFilesDir(), "share/extensions/" + e + ".xml").exists()) continue;
            args.add("-ext"); args.add(e);
        }
        String cart = resolve(getIntent().getStringExtra("cart"));
        if (cart != null) {
            // Mapper picked in the menu for this game (MSX.setRomType).
            // openMSX wants -romtype right after the ROM it applies to.
            args.add("-cart"); args.add(cart);
            String rt = readRomType();
            if (!rt.isEmpty()) { args.add("-romtype"); args.add(rt); }
        }
        String disk = workCopy(resolve(getIntent().getStringExtra("disk")));
        if (disk != null) { args.add("-diska"); args.add(disk); }
        String tape = resolve(getIntent().getStringExtra("tape"));
        if (tape != null) {
            // Loads by itself (openMSX types RUN"CAS:"/BLOAD/CLOAD for it).
            args.add("-command"); args.add("catch {set autoruncassettes on}");
            args.add("-cassetteplayer"); args.add(tape);
        }
        String[] commands = getIntent().getStringArrayExtra("commands");
        if (commands != null) for (String c : commands) { args.add("-command"); args.add(c); }
        org.json.JSONObject memSet = mem.optJSONObject("settings");
        if (memSet != null) for (java.util.Iterator<String> it = memSet.keys(); it.hasNext(); ) {
            String k = it.next();
            String v = memSet.optString(k).replace("{", "").replace("}", "").replace("\\", "");
            if (!k.matches("[A-Za-z0-9_]{1,60}")) continue;
            args.add("-command"); args.add("catch {set " + k + " {" + v + "}}");
        }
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
