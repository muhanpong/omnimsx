package org.openmsx.mobile;

import android.annotation.SuppressLint;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.os.Bundle;
import android.system.ErrnoException;
import android.view.Gravity;
import android.view.View;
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
    private boolean menuOpen;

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
        } catch (IOException | ErrnoException e) {
            Log.e(TAG, "Could not prepare openMSX data", e);
        }
        control.prepare();
        // The launcher process already uses WebView; each process needs its own data dir.
        if (Build.VERSION.SDK_INT >= 28) {
            try { WebView.setDataDirectorySuffix("game"); } catch (IllegalStateException ignored) { }
        }
        super.onCreate(savedInstanceState);
        if (mLayout != null) addMenuViews();
        if (Build.VERSION.SDK_INT >= 33) {
            getOnBackInvokedDispatcher().registerOnBackInvokedCallback(
                    OnBackInvokedDispatcher.PRIORITY_DEFAULT, this::toggleMenu);
        }
    }

    @Override
    public void onBackPressed() {
        toggleMenu();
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

        menuButton = new TextView(this);
        menuButton.setText("\u2630");
        menuButton.setTextColor(0xFFFFB020);
        menuButton.setTextSize(20);
        menuButton.setGravity(Gravity.CENTER);
        GradientDrawable bg = new GradientDrawable();
        bg.setShape(GradientDrawable.OVAL);
        bg.setColor(0x80000000);
        bg.setStroke(dp(1), 0x60FFB020);
        menuButton.setBackground(bg);
        menuButton.setContentDescription("메뉴");
        menuButton.setOnClickListener(v -> toggleMenu());
        RelativeLayout.LayoutParams lp = new RelativeLayout.LayoutParams(dp(44), dp(44));
        lp.addRule(RelativeLayout.ALIGN_PARENT_TOP);
        lp.addRule(RelativeLayout.ALIGN_PARENT_RIGHT);
        lp.setMargins(0, dp(12), dp(12), 0);
        mLayout.addView(menuButton, lp);
    }

    private void toggleMenu() {
        setMenuOpen(!menuOpen);
    }

    private void setMenuOpen(boolean open) {
        if (menuView == null) return;
        menuOpen = open;
        menuView.setVisibility(open ? View.VISIBLE : View.GONE);
        menuButton.setVisibility(open ? View.GONE : View.VISIBLE);
        if (open) {
            menuView.requestFocus();
            menuView.evaluateJavascript("window.onMenuOpen && onMenuOpen()", null);
        } else {
            menuView.evaluateJavascript("window.onMenuClose && onMenuClose()", null);
            if (mSurface != null) mSurface.requestFocus();
        }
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

        @JavascriptInterface
        public void close() { runOnUiThread(() -> setMenuOpen(false)); }

        @JavascriptInterface
        public void quit() { runOnUiThread(OpenMSXActivity.this::finish); }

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
            collectMedia(new File(home(), "share/software"), 0, files);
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
        return p.startsWith("/") ? p : new File(home(), p).getAbsolutePath();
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
        String cart = resolve(getIntent().getStringExtra("cart"));
        if (cart != null) { args.add("-cart"); args.add(cart); }
        String disk = resolve(getIntent().getStringExtra("disk"));
        if (disk != null) { args.add("-diska"); args.add(disk); }
        String[] commands = getIntent().getStringArrayExtra("commands");
        if (commands != null) for (String c : commands) { args.add("-command"); args.add(c); }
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
