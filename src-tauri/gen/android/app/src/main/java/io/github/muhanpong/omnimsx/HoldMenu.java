package io.github.muhanpong.omnimsx;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Rect;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.os.Handler;
import android.os.Looper;
import android.view.HapticFeedbackConstants;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;

import java.util.ArrayList;
import java.util.List;
import java.util.function.Supplier;

/**
 * Press-drag-release: hold a button for a moment and its related actions
 * appear as a short row of buttons right next to it (never under the
 * finger). Slide onto one (a tick of haptics) and lift to run it; lift
 * anywhere else to cancel. A plain tap keeps the button's normal action.
 *
 * One full-screen, touch-transparent overlay per activity; it is only
 * visible while a hold is in progress.
 */
final class HoldMenu extends View {
    static final long HOLD_MS = 350;

    static final class Item {
        final String label; final Runnable run;
        final RectF r = new RectF();
        Item(String label, Runnable run) { this.label = label; this.run = run; }
    }

    private final Paint fill = new Paint(Paint.ANTI_ALIAS_FLAG), stroke = new Paint(Paint.ANTI_ALIAS_FLAG),
            text = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Handler handler = new Handler(Looper.getMainLooper());
    private List<Item> items = new ArrayList<>();
    private final RectF anchor = new RectF();
    private int hot = -1;

    HoldMenu(Context c) {
        super(c);
        text.setTextAlign(Paint.Align.CENTER);
        text.setTypeface(Typeface.DEFAULT_BOLD);
        text.setTextSize(dp(15));
        stroke.setStyle(Paint.Style.STROKE);
        stroke.setStrokeWidth(dp(1.5f));
        setVisibility(GONE);
        setClickable(false);
        setFocusable(false);
    }

    private float dp(float v) { return v * getResources().getDisplayMetrics().density; }

    boolean showing() { return getVisibility() == VISIBLE; }

    /** Shows the items next to 'a' (screen coordinates of the held button). */
    void show(Rect a, List<Item> list) {
        if (list == null || list.isEmpty()) return;
        int[] me = new int[2];
        getLocationOnScreen(me);
        anchor.set(a.left - me[0], a.top - me[1], a.right - me[0], a.bottom - me[1]);
        items = list;
        hot = -1;
        float w = getWidth(), h = getHeight(), g = dp(8), ih = dp(50);
        // A column beside the button on the roomier side; it starts level with
        // the button and grows toward the screen's middle, so the finger never
        // covers the first choice.
        float maxW = 0;
        for (Item it : items) maxW = Math.max(maxW, text.measureText(it.label) + dp(36));
        maxW = Math.min(Math.max(maxW, dp(120)), w * 0.6f);
        boolean right = anchor.centerX() < w / 2;
        float x0 = right ? anchor.right + g : anchor.left - g - maxW;
        if (x0 < g) x0 = g;
        if (x0 + maxW > w - g) x0 = w - g - maxW;
        float total = items.size() * (ih + g) - g;
        boolean down = anchor.centerY() < h / 2;
        float y0 = down ? anchor.top : anchor.bottom - total;
        y0 = Math.max(g, Math.min(y0, h - g - total));
        // Beside a full-width row (no room left or right) go above/below instead.
        if (anchor.width() > w * 0.6f) { x0 = Math.max(g, Math.min(anchor.centerX() - maxW / 2, w - g - maxW)); y0 = down ? anchor.bottom + g : anchor.top - g - total; }
        for (int i = 0; i < items.size(); i++) {
            float y = y0 + i * (ih + g);
            items.get(i).r.set(x0, y, x0 + maxW, y + ih);
        }
        setVisibility(VISIBLE);
        bringToFront();
        performHapticFeedback(HapticFeedbackConstants.LONG_PRESS);
        invalidate();
    }

    /** Finger position in screen coordinates. */
    void track(float rawX, float rawY) {
        if (!showing()) return;
        int[] me = new int[2];
        getLocationOnScreen(me);
        float x = rawX - me[0], y = rawY - me[1];
        int h = -1;
        for (int i = 0; i < items.size(); i++) {
            RectF r = items.get(i).r;
            if (x >= r.left - dp(10) && x <= r.right + dp(10) && y >= r.top - dp(4) && y <= r.bottom + dp(4)) { h = i; break; }
        }
        if (h != hot) {
            hot = h;
            if (h >= 0) performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK);
            invalidate();
        }
    }

    /** Lift: runs the item under the finger, or cancels. */
    void release() {
        if (!showing()) return;
        Item it = hot >= 0 ? items.get(hot) : null;
        cancel();
        // Run it after the touch event: release() is called from inside a
        // panel's touch loop, and items that change the controls (keyboard,
        // pick mode, 원래대로) rebuild that panel's button list.
        if (it != null) { performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY); post(it.run); }
    }

    void cancel() {
        handler.removeCallbacksAndMessages(null);
        hot = -1;
        setVisibility(GONE);
    }

    @Override
    protected void onDraw(Canvas c) {
        float rad = dp(14);
        // the held button stays highlighted where it is
        stroke.setColor(0xFFF2A93B);
        c.drawRoundRect(anchor, rad, rad, stroke);
        for (int i = 0; i < items.size(); i++) {
            Item it = items.get(i);
            boolean on = i == hot;
            fill.setColor(on ? 0xFFF2A93B : 0xF01B1E26);
            c.drawRoundRect(it.r, rad, rad, fill);
            stroke.setColor(on ? 0xFFF2A93B : 0x88F2A93B);
            c.drawRoundRect(it.r, rad, rad, stroke);
            text.setColor(on ? 0xFF101217 : 0xFFE8EAF0);
            c.drawText(it.label, it.r.centerX(), it.r.centerY() - (text.descent() + text.ascent()) / 2, text);
        }
    }

    @Override
    public boolean onTouchEvent(MotionEvent e) { return false; } // never takes touches itself

    /**
     * Makes a plain view hold-capable: tap = 'tap', hold = items next to it.
     */
    void attach(View v, Supplier<List<Item>> items, Runnable tap) {
        final float slop = dp(10);
        final float[] start = new float[2];
        final boolean[] held = new boolean[1];
        v.setOnTouchListener((view, e) -> {
            switch (e.getActionMasked()) {
                case MotionEvent.ACTION_DOWN:
                    start[0] = e.getRawX(); start[1] = e.getRawY(); held[0] = false;
                    view.setPressed(true);
                    handler.postDelayed(() -> {
                        held[0] = true;
                        Rect r = new Rect();
                        view.getGlobalVisibleRect(r);
                        show(r, items.get());
                    }, HOLD_MS);
                    return true;
                case MotionEvent.ACTION_MOVE:
                    if (held[0]) track(e.getRawX(), e.getRawY());
                    else if (Math.abs(e.getRawX() - start[0]) > slop || Math.abs(e.getRawY() - start[1]) > slop) handler.removeCallbacksAndMessages(null);
                    return true;
                case MotionEvent.ACTION_UP:
                    view.setPressed(false);
                    handler.removeCallbacksAndMessages(null);
                    if (held[0]) release();
                    else if (Math.abs(e.getRawX() - start[0]) <= slop && Math.abs(e.getRawY() - start[1]) <= slop) tap.run();
                    return true;
                case MotionEvent.ACTION_CANCEL:
                    view.setPressed(false);
                    cancel();
                    return true;
            }
            return false;
        });
    }

    static HoldMenu install(ViewGroup root) {
        HoldMenu m = new HoldMenu(root.getContext());
        root.addView(m, new ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        return m;
    }
}
