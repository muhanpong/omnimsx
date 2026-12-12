package org.openmsx.mobile;

import android.app.Activity;
import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.util.Log;
import android.view.HapticFeedbackConstants;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.widget.RelativeLayout;

import org.libsdl.app.SDLActivity;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * On-screen controls for the game screen: a joypad (direction + A/B, with a
 * strip of quick keys) and a full MSX keyboard. Native views, fixed to the
 * screen edges, never floating:
 *   portrait  - the game picture (4:3) at the top, the controls below it;
 *   landscape - the joypad in the side margins, the keyboard along the bottom.
 *
 * Joypad: direction and A/B are host key events (cursor keys, Space, M) sent
 * through SDL; msxjoystick1 gets keyboard bindings for them at start-up, so
 * they work for joystick games and keyboard games alike.
 * Keyboard: keys press the MSX key matrix directly (keymatrixdown/up over the
 * control socket), so GRAPH, CODE, STOP, SELECT are exact on every machine.
 */
final class GameControls {
    private static final String TAG = "OmniControls";
    static final String PAD = "pad", KEYS = "keys", HIDDEN = "hidden";

    private final Activity act;
    private final ViewGroup root;
    private final OpenMSXControl control;
    private final ExecutorService io = Executors.newSingleThreadExecutor();
    private final Panel bottom, left, right;
    private String mode;
    private HoldMenu hold;
    private int lastW, lastH;

    GameControls(Activity act, ViewGroup root, OpenMSXControl control) {
        this.act = act;
        this.root = root;
        this.control = control;
        bottom = new Panel(act);
        left = new Panel(act);
        right = new Panel(act);
        root.addView(bottom);
        root.addView(left);
        root.addView(right);
        mode = readMode(act);
        io.execute(this::bindJoystickKeys);
    }

    // ---------- mode (pad / keys / hidden), kept in filesDir/ui/controls ----------
    static String readMode(Context c) {
        try {
            File f = new File(c.getFilesDir(), "ui/controls");
            if (f.exists()) {
                String m = new String(Files.readAllBytes(f.toPath()), StandardCharsets.UTF_8).trim();
                if (PAD.equals(m) || KEYS.equals(m) || HIDDEN.equals(m)) return m;
            }
        } catch (Exception ignored) { }
        return PAD;
    }
    void setHoldMenu(HoldMenu h) { hold = h; }

    // ---------- press-and-hold alternates ----------
    /** A short tap of several matrix keys: all down, a beat, all up (reverse). */
    private void combo(int[][] keys) {
        io.execute(() -> {
            for (int[] k : keys) control.command("keymatrixdown " + k[0] + " " + (1 << k[1]));
            try { Thread.sleep(90); } catch (InterruptedException ignored) { }
            for (int i = keys.length - 1; i >= 0; i--) control.command("keymatrixup " + keys[i][0] + " " + (1 << keys[i][1]));
        });
    }
    /** Related keys offered when a key is held; null = plain key (no hold). */
    private List<HoldMenu.Item> altsFor(Btn b) {
        List<HoldMenu.Item> l = new ArrayList<>();
        if (b.type == Btn.MATRIX && b.label.matches("F[1-5]")) {
            int n = b.label.charAt(1) - '0';
            l.add(new HoldMenu.Item("F" + (n + 5) + "  (SHIFT+F" + n + ")", () -> combo(new int[][] { {6, 0}, {b.row, b.bit} })));
            l.add(new HoldMenu.Item(b.label, () -> combo(new int[][] { {b.row, b.bit} })));
        } else if (b.type == Btn.MATRIX && "STOP".equals(b.label)) {
            l.add(new HoldMenu.Item("CTRL+STOP  (중단)", () -> combo(new int[][] { {6, 1}, {7, 4} })));
            l.add(new HoldMenu.Item("STOP", () -> combo(new int[][] { {7, 4} })));
        } else if (b.type == Btn.MATRIX && "RET".equals(b.label)) {
            l.add(new HoldMenu.Item("SPACE", () -> combo(new int[][] { {8, 0} })));
            l.add(new HoldMenu.Item("ESC", () -> combo(new int[][] { {7, 2} })));
            l.add(new HoldMenu.Item("RET", () -> combo(new int[][] { {7, 7} })));
        } else if (b.type == Btn.ACTION && b.label.startsWith("\u2328")) {
            l.add(new HoldMenu.Item("\u2328 키보드", () -> setMode(KEYS)));
            l.add(new HoldMenu.Item("조작 숨기기", () -> setMode(HIDDEN)));
        } else if (b.type == Btn.ACTION && b.label.startsWith("\u25BC")) {
            l.add(new HoldMenu.Item("\uD83C\uDFAE 조이패드로", () -> setMode(PAD)));
            l.add(new HoldMenu.Item("조작 모두 숨기기", () -> setMode(HIDDEN)));
        } else if (b.type == Btn.ACTION && b.label.startsWith("\uD83C\uDFAE")) {
            l.add(new HoldMenu.Item("\uD83C\uDFAE 조이패드", () -> setMode(PAD)));
            l.add(new HoldMenu.Item("조작 숨기기", () -> setMode(HIDDEN)));
        } else return null;
        return l;
    }

    String mode() { return mode; }
    /** Put the keyboard away: back to what was there before it (pad or nothing). */
    void closeKeyboard() { setMode(KEYS.equals(beforeKeys) ? PAD : beforeKeys); }
    private String beforeKeys = PAD;
    void setMode(String m) {
        if (!PAD.equals(m) && !KEYS.equals(m) && !HIDDEN.equals(m)) return;
        if (KEYS.equals(m) && !KEYS.equals(mode)) beforeKeys = mode;
        mode = m;
        try {
            File f = new File(act.getFilesDir(), "ui/controls");
            f.getParentFile().mkdirs();
            Files.write(f.toPath(), m.getBytes(StandardCharsets.UTF_8));
        } catch (Exception ignored) { }
        releaseAll();
        layout(lastW, lastH, true);
    }

    // ---------- layout ----------
    private int dp(float v) { return Math.round(v * act.getResources().getDisplayMetrics().density); }

    /** Called on every layout of the root; places the game surface and the panels. */
    void layout(int w, int h, boolean force) {
        if (w <= 0 || h <= 0) return;
        if (!force && w == lastW && h == lastH) return;
        lastW = w; lastH = h;
        boolean portrait = h > w;
        View surface = root.getChildAt(0); // SDLActivity adds its surface first
        RelativeLayout.LayoutParams sp;
        int controlsH = 0;
        if (portrait && !HIDDEN.equals(mode)) {
            int pic = Math.min(h - dp(200), Math.round(w * 3f / 4f) + dp(8));
            sp = new RelativeLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, pic);
            sp.addRule(RelativeLayout.ALIGN_PARENT_TOP);
            controlsH = h - pic;
        } else {
            sp = new RelativeLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT);
        }
        if (surface != null && surface != bottom) surface.setLayoutParams(sp);

        left.clear(); right.clear(); bottom.clear();
        left.setVisibility(View.GONE); right.setVisibility(View.GONE); bottom.setVisibility(View.GONE);
        if (HIDDEN.equals(mode)) return;
        if (portrait) {
            place(bottom, 0, h - controlsH, w, controlsH, true);
            if (KEYS.equals(mode)) keyboard(bottom, w, controlsH, true); else pad(bottom, w, controlsH);
        } else if (KEYS.equals(mode)) {
            int kh = Math.round(h * 0.5f);
            place(bottom, 0, h - kh, w, kh, false);
            keyboard(bottom, w, kh, false);
        } else {
            int margin = (w - Math.round(h * 4f / 3f)) / 2;
            int side = Math.max(margin, dp(150));
            boolean opaque = margin >= dp(150);
            place(left, 0, 0, side, h, opaque);
            place(right, w - side, 0, side, h, opaque);
            padLeft(left, side, h);
            padRight(right, side, h);
        }
    }

    private void place(Panel p, int x, int y, int w, int h, boolean opaque) {
        RelativeLayout.LayoutParams lp = new RelativeLayout.LayoutParams(w, h);
        lp.leftMargin = x; lp.topMargin = y;
        lp.addRule(RelativeLayout.ALIGN_PARENT_LEFT);
        lp.addRule(RelativeLayout.ALIGN_PARENT_TOP);
        p.setLayoutParams(lp);
        p.opaque = opaque;
        p.setVisibility(View.VISIBLE);
        p.invalidate();
    }

    // Joypad, portrait: quick-key strip on top, direction pad left, A/B right.
    private void pad(Panel p, int w, int h) {
        float g = dp(6);
        float strip = Math.min(dp(46), h * 0.16f);
        String[][] quick = { {"F1", "6", "5"}, {"F2", "6", "6"}, {"F3", "6", "7"}, {"F4", "7", "0"}, {"F5", "7", "1"},
                {"STOP", "7", "4"}, {"ESC", "7", "2"}, {"RET", "7", "7"} };
        float cw = (w - g) / (quick.length + 1.5f);
        float x = g;
        for (String[] q : quick) {
            p.add(Btn.matrix(new RectF(x, g, x + cw - g, strip), q[0], Integer.parseInt(q[1]), Integer.parseInt(q[2])));
            x += cw;
        }
        p.add(Btn.action(new RectF(x, g, w - g, strip), "⌨ 키보드", () -> setMode(KEYS)));
        float top = strip + g * 2, area = h - top - g;
        float d = Math.min(area * 0.92f, w * 0.46f);
        float cy = top + area / 2f;
        p.add(Btn.dpad(new RectF(w * 0.27f - d / 2, cy - d / 2, w * 0.27f + d / 2, cy + d / 2)));
        float b = Math.min(d * 0.46f, w * 0.2f);
        float ax = w * 0.85f, ay = cy - b * 0.35f, bx = ax - b * 1.2f, by = cy + b * 0.45f;
        p.add(Btn.sdl(new RectF(ax - b / 2, ay - b / 2, ax + b / 2, ay + b / 2), "A", KeyEvent.KEYCODE_SPACE, true));
        p.add(Btn.sdl(new RectF(bx - b / 2, by - b / 2, bx + b / 2, by + b / 2), "B", KeyEvent.KEYCODE_M, true));
        p.invalidate();
    }

    // Joypad, landscape left margin: keyboard toggle + ESC on top, pad low.
    private void padLeft(Panel p, int w, int h) {
        float g = dp(6), k = dp(40);
        p.add(Btn.action(new RectF(g, g + dp(56), w / 2f - g / 2, g + dp(56) + k), "⌨", () -> setMode(KEYS)));
        p.add(Btn.matrix(new RectF(w / 2f + g / 2, g + dp(56), w - g, g + dp(56) + k), "ESC", 7, 2));
        float d = Math.min(w - g * 2, h * 0.5f);
        float cx = w / 2f, cy = h - d / 2 - dp(24);
        p.add(Btn.dpad(new RectF(cx - d / 2, cy - d / 2, cx + d / 2, cy + d / 2)));
        p.invalidate();
    }

    // Joypad, landscape right margin: F1-F5 / STOP / RET grid, A/B low.
    private void padRight(Panel p, int w, int h) {
        float g = dp(6), k = dp(38), top = dp(64);
        String[][] quick = { {"F1", "6", "5"}, {"F2", "6", "6"}, {"F3", "6", "7"}, {"F4", "7", "0"}, {"F5", "7", "1"}, {"RET", "7", "7"} };
        float cw = (w - g) / 3f;
        for (int i = 0; i < quick.length; i++) {
            float x = g + (i % 3) * cw, y = top + (i / 3) * (k + g);
            p.add(Btn.matrix(new RectF(x, y, x + cw - g, y + k), quick[i][0], Integer.parseInt(quick[i][1]), Integer.parseInt(quick[i][2])));
        }
        float y3 = top + 2 * (k + g);
        p.add(Btn.matrix(new RectF(g, y3, g + cw * 1.5f - g, y3 + k), "STOP", 7, 4));
        p.add(Btn.matrix(new RectF(g + cw * 1.5f, y3, w - g, y3 + k), "SELECT", 7, 6));
        float b = Math.min(w * 0.4f, h * 0.22f);
        float ax = w - b / 2 - dp(14), ay = h - b * 1.45f, bx = ax - b * 1.15f, by = ay + b * 0.7f;
        p.add(Btn.sdl(new RectF(ax - b / 2, ay - b / 2, ax + b / 2, ay + b / 2), "A", KeyEvent.KEYCODE_SPACE, true));
        p.add(Btn.sdl(new RectF(bx - b / 2, by - b / 2, bx + b / 2, by + b / 2), "B", KeyEvent.KEYCODE_M, true));
        p.invalidate();
    }

    // MSX keyboard (international layout); label, row, bit, width.
    private static final Object[][][] KB = {
        { {"F1",6,5,1f}, {"F2",6,6,1f}, {"F3",6,7,1f}, {"F4",7,0,1f}, {"F5",7,1,1f}, {"STOP",7,4,1.2f}, {"SEL",7,6,1.1f}, {"HOME",8,1,1.2f}, {"INS",8,2,1f}, {"DEL",8,3,1f} },
        { {"ESC",7,2,1f}, {"1",0,1,1f}, {"2",0,2,1f}, {"3",0,3,1f}, {"4",0,4,1f}, {"5",0,5,1f}, {"6",0,6,1f}, {"7",0,7,1f}, {"8",1,0,1f}, {"9",1,1,1f}, {"0",0,0,1f}, {"-",1,2,1f}, {"=",1,3,1f}, {"\\",1,4,1f}, {"BS",7,5,1.3f} },
        { {"TAB",7,3,1.4f}, {"Q",4,6,1f}, {"W",5,4,1f}, {"E",3,2,1f}, {"R",4,7,1f}, {"T",5,1,1f}, {"Y",5,6,1f}, {"U",5,2,1f}, {"I",3,6,1f}, {"O",4,4,1f}, {"P",4,5,1f}, {"[",1,5,1f}, {"]",1,6,1f}, {"RET",7,7,1.6f} },
        { {"CTRL",6,1,1.6f}, {"A",2,6,1f}, {"S",5,0,1f}, {"D",3,1,1f}, {"F",3,3,1f}, {"G",3,4,1f}, {"H",3,5,1f}, {"J",3,7,1f}, {"K",4,0,1f}, {"L",4,1,1f}, {";",1,7,1f}, {"'",2,0,1f}, {"`",2,1,1f}, {"↑",8,5,1.2f} },
        { {"SHIFT",6,0,2f}, {"Z",5,7,1f}, {"X",5,5,1f}, {"C",3,0,1f}, {"V",5,3,1f}, {"B",2,7,1f}, {"N",4,3,1f}, {"M",4,2,1f}, {",",2,2,1f}, {".",2,3,1f}, {"/",2,4,1f}, {"←",8,4,1.1f}, {"↓",8,6,1.1f}, {"→",8,7,1.1f} },
        { {"🎮 패드",-1,0,1.8f}, {"CAPS",6,3,1.3f}, {"GRAPH",6,2,1.4f}, {"SPACE",8,0,5f}, {"CODE",6,4,1.4f} },
    };

    private void keyboard(Panel p, int w, int h, boolean portrait) {
        float g = dp(4);
        float rows = KB.length;
        // A full-width bar on top says how to put the keyboard away (Android back does too).
        float hh = dp(34);
        float rh = Math.min((h - g - hh) / rows, dp(portrait ? 62 : 52));
        float y = h - rows * rh;
        p.add(Btn.action(new RectF(g, y - hh + g, w - g, y), "\u25BC 키보드 닫기", this::closeKeyboard));
        for (Object[][] row : KB) {
            float units = 0;
            for (Object[] k : row) units += (Float) k[3];
            float uw = (w - g) / units, x = g;
            for (Object[] k : row) {
                float kw = uw * (Float) k[3];
                RectF r = new RectF(x, y + g, x + kw - g, y + rh);
                String label = (String) k[0];
                int rowN = (Integer) k[1], bit = (Integer) k[2];
                if (rowN == -1) p.add(Btn.action(r, label, () -> setMode(PAD)));
                else {
                    Btn b = Btn.matrix(r, label, rowN, bit);
                    b.sticky = rowN == 6 && (bit == 0 || bit == 1 || bit == 2 || bit == 4);
                    p.add(b);
                }
                x += kw;
            }
            y += rh;
        }
        p.invalidate();
    }

    // ---------- sending ----------
    private void matrix(int row, int bit, boolean down) {
        final String c = (down ? "keymatrixdown " : "keymatrixup ") + row + " " + (1 << bit);
        io.execute(() -> control.command(c));
    }
    private static void sdlKey(int keycode, boolean down) {
        try { if (down) SDLActivity.onNativeKeyDown(keycode); else SDLActivity.onNativeKeyUp(keycode); }
        catch (Throwable t) { Log.w(TAG, "key", t); }
    }
    private void releaseAll() {
        for (Panel p : new Panel[] { bottom, left, right }) p.releaseAll();
    }

    /**
     * msxjoystick1: add keyboard bindings (cursor keys, Space = A, M = B) so
     * the on-screen pad drives the MSX joystick too. Physical pads keep their
     * own bindings. Retries until openMSX answers on the control socket.
     */
    private void bindJoystickKeys() {
        String tcl = "apply {{} {set c [set msxjoystick1_config]; if {[string match *keyb* $c]} return;"
                + " foreach {k v} {UP Up DOWN Down LEFT Left RIGHT Right A Space B M} {dict lappend c $k \"keyb $v\"};"
                + " set msxjoystick1_config $c}}";
        for (int i = 0; i < 20; i++) {
            try { Thread.sleep(1500); } catch (InterruptedException e) { return; }
            OpenMSXControl.Reply r = control.command(tcl);
            if (r.ok) return;
            if (r.text != null && !r.text.contains("연결 실패")) { Log.w(TAG, "joystick keys: " + r.text); return; }
        }
    }

    // ---------- views ----------
    static final class Btn {
        static final int MATRIX = 0, SDL = 1, DPAD = 2, ACTION = 3;
        final RectF r; final String label; final int type;
        int row, bit, keycode; boolean round; Runnable action;
        boolean sticky, latched;
        int pointer = -1;
        boolean pending, holding; Runnable holdTimer; // press-and-hold state
        int dirs; // DPAD: bit0 up, bit1 down, bit2 left, bit3 right
        Btn(RectF r, String label, int type) { this.r = r; this.label = label; this.type = type; }
        static Btn matrix(RectF r, String l, int row, int bit) { Btn b = new Btn(r, l, MATRIX); b.row = row; b.bit = bit; return b; }
        static Btn sdl(RectF r, String l, int keycode, boolean round) { Btn b = new Btn(r, l, SDL); b.keycode = keycode; b.round = round; return b; }
        static Btn dpad(RectF r) { Btn b = new Btn(r, "", DPAD); b.round = true; return b; }
        static Btn action(RectF r, String l, Runnable a) { Btn b = new Btn(r, l, ACTION); b.action = a; return b; }
        boolean hit(float x, float y) {
            if (!round) return r.contains(x, y);
            float cx = r.centerX(), cy = r.centerY(), rad = r.width() / 2 * 1.15f;
            return (x - cx) * (x - cx) + (y - cy) * (y - cy) <= rad * rad;
        }
    }

    final class Panel extends View {
        final ArrayList<Btn> btns = new ArrayList<>();
        boolean opaque = true;
        private final Paint fill = new Paint(Paint.ANTI_ALIAS_FLAG), text = new Paint(Paint.ANTI_ALIAS_FLAG);

        Panel(Context c) {
            super(c);
            text.setColor(0xFFE8EAF0);
            text.setTextAlign(Paint.Align.CENTER);
            text.setTypeface(Typeface.DEFAULT_BOLD);
            setHapticFeedbackEnabled(true);
        }
        void clear() { releaseAll(); btns.clear(); }
        void add(Btn b) { btns.add(b); }

        void releaseAll() {
            for (Btn b : btns) {
                if (b.pending) { removeCallbacks(b.holdTimer); if (b.holding && hold != null) hold.cancel(); }
                else if (b.pointer >= 0 || b.latched) press(b, false);
                b.pointer = -1; b.latched = false; b.pending = false; b.holding = false;
            }
            invalidate();
        }

        private void press(Btn b, boolean down) {
            switch (b.type) {
                case Btn.MATRIX: matrix(b.row, b.bit, down); break;
                case Btn.SDL: sdlKey(b.keycode, down); break;
                case Btn.DPAD: if (!down) setDirs(b, 0); break;
                case Btn.ACTION: if (down) post(b.action); break;
            }
        }
        private void setDirs(Btn b, int dirs) {
            int[] codes = { KeyEvent.KEYCODE_DPAD_UP, KeyEvent.KEYCODE_DPAD_DOWN, KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_DPAD_RIGHT };
            for (int i = 0; i < 4; i++) {
                boolean was = (b.dirs & (1 << i)) != 0, now = (dirs & (1 << i)) != 0;
                if (was != now) sdlKey(codes[i], now);
            }
            if (dirs != b.dirs && dirs != 0) performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK);
            b.dirs = dirs;
        }
        private int dirsAt(Btn b, float x, float y) {
            float dx = x - b.r.centerX(), dy = y - b.r.centerY();
            float rad = b.r.width() / 2;
            if (dx * dx + dy * dy < rad * rad * 0.04f) return 0;
            double a = Math.toDegrees(Math.atan2(dy, dx)); // 0 = right, 90 = down
            int sector = (int) Math.floor(((a + 360 + 22.5) % 360) / 45); // 0 right, 1 down-right, ...
            int[] map = { 8, 8 | 2, 2, 2 | 4, 4, 4 | 1, 1, 1 | 8 };
            return map[sector];
        }

        /** After a deferred tap (sent on lift), let sticky modifiers go once it is through. */
        private void releaseLatchedLater() { io.execute(() -> post(this::releaseLatched)); }

        /** Sticky modifiers (SHIFT, CTRL, GRAPH, CODE) are let go after the next key. */
        private void releaseLatched() {
            for (Btn b : btns) if (b.latched) { b.latched = false; press(b, false); }
        }

        @Override
        public boolean onTouchEvent(MotionEvent e) {
            int a = e.getActionMasked();
            int idx = e.getActionIndex();
            switch (a) {
                case MotionEvent.ACTION_DOWN:
                case MotionEvent.ACTION_POINTER_DOWN: {
                    float x = e.getX(idx), y = e.getY(idx);
                    int id = e.getPointerId(idx);
                    for (Btn b : btns) {
                        if (b.pointer >= 0 || !b.hit(x, y)) continue;
                        if (b.sticky && b.latched) { b.latched = false; press(b, false); invalidate(); return true; }
                        b.pointer = id;
                        if (hold != null && altsFor(b) != null) {
                            // Hold-capable key: the key is sent on lift (tap) or
                            // replaced by a choice from the related keys (hold).
                            b.pending = true; b.holding = false;
                            b.holdTimer = () -> {
                                if (!b.pending || b.pointer < 0) return;
                                b.holding = true;
                                int[] loc = new int[2];
                                getLocationOnScreen(loc);
                                android.graphics.Rect r = new android.graphics.Rect();
                                b.r.roundOut(r);
                                r.offset(loc[0], loc[1]);
                                hold.show(r, altsFor(b));
                            };
                            postDelayed(b.holdTimer, HoldMenu.HOLD_MS);
                            performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP);
                            invalidate();
                            return true;
                        }
                        if (b.type == Btn.DPAD) setDirs(b, dirsAt(b, x, y));
                        else { press(b, true); performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP); }
                        invalidate();
                        return true;
                    }
                    return true;
                }
                case MotionEvent.ACTION_MOVE:
                    for (Btn b : btns) {
                        if (b.holding && b.pointer >= 0) {
                            int pi = e.findPointerIndex(b.pointer);
                            if (pi >= 0) {
                                int[] loc = new int[2];
                                getLocationOnScreen(loc);
                                hold.track(loc[0] + e.getX(pi), loc[1] + e.getY(pi));
                            }
                            continue;
                        }
                        if (b.type != Btn.DPAD || b.pointer < 0) continue;
                        int pi = e.findPointerIndex(b.pointer);
                        if (pi >= 0) { setDirs(b, dirsAt(b, e.getX(pi), e.getY(pi))); invalidate(); }
                    }
                    return true;
                case MotionEvent.ACTION_UP:
                case MotionEvent.ACTION_POINTER_UP:
                case MotionEvent.ACTION_CANCEL: {
                    int id = e.getPointerId(idx);
                    for (Btn b : btns) {
                        if (b.pointer != id && a != MotionEvent.ACTION_CANCEL) continue;
                        if (b.pointer < 0) continue;
                        b.pointer = -1;
                        if (b.pending) {
                            b.pending = false;
                            removeCallbacks(b.holdTimer);
                            if (b.holding) { b.holding = false; if (a == MotionEvent.ACTION_CANCEL) hold.cancel(); else hold.release(); }
                            else if (a != MotionEvent.ACTION_CANCEL) {
                                if (b.type == Btn.MATRIX) { combo(new int[][] { {b.row, b.bit} }); releaseLatchedLater(); }
                                else post(b.action);
                            }
                            continue;
                        }
                        if (b.sticky && a != MotionEvent.ACTION_CANCEL) { b.latched = true; continue; }
                        press(b, false);
                        if (b.type == Btn.MATRIX && !b.sticky) releaseLatched();
                    }
                    invalidate();
                    return true;
                }
            }
            return true;
        }

        @Override
        protected void onDraw(Canvas c) {
            if (opaque) c.drawColor(0xFF101217);
            float rad = getResources().getDisplayMetrics().density * 8;
            for (Btn b : btns) {
                boolean on = b.pointer >= 0 || b.latched || (b.type == Btn.DPAD && b.dirs != 0);
                fill.setColor(on && b.type != Btn.DPAD ? 0xFFF2A93B : (opaque ? 0xFF262A34 : 0x88262A34));
                if (b.round) c.drawOval(b.r, fill); else c.drawRoundRect(b.r, rad, rad, fill);
                if (b.type == Btn.DPAD) { drawPad(c, b); continue; }
                text.setColor(on ? 0xFF101217 : 0xFFE8EAF0);
                float size = Math.min(b.r.height() * 0.42f, b.r.width() / Math.max(2.2f, b.label.length() * 0.62f));
                text.setTextSize(size);
                c.drawText(b.label, b.r.centerX(), b.r.centerY() - (text.descent() + text.ascent()) / 2, text);
            }
        }
        private void drawPad(Canvas c, Btn b) {
            float cx = b.r.centerX(), cy = b.r.centerY(), r = b.r.width() / 2;
            String[] arrows = { "▲", "▼", "◀", "▶" };
            float[][] pos = { {0, -0.62f}, {0, 0.62f}, {-0.62f, 0}, {0.62f, 0} };
            text.setTextSize(r * 0.34f);
            for (int i = 0; i < 4; i++) {
                boolean on = (b.dirs & (1 << i)) != 0;
                text.setColor(on ? 0xFFF2A93B : 0xFFB8BCC8);
                float x = cx + pos[i][0] * r, y = cy + pos[i][1] * r;
                c.drawText(arrows[i], x, y - (text.descent() + text.ascent()) / 2, text);
            }
        }
    }
}
