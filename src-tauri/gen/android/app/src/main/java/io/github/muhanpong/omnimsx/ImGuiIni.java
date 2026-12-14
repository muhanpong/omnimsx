package io.github.muhanpong.omnimsx;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.List;

/**
 * openMSX's own ImGui windows stay off on the phone: the app has its own
 * menu and status. Before each start, a few keys in <home>/share/imgui.ini
 * (where openMSX keeps its window state) are set; everything else in the
 * file is left as openMSX wrote it. A fresh install gets a file with just
 * these keys, the rest stays at openMSX's defaults.
 *
 * - Quick Setup Editor window (open by default) -> closed
 * - reverse bar and OSD icons (LEDs) -> hidden; the menu has 되감기
 * - info messages on screen (e.g. "GL context: ...") -> off; errors and
 *   warnings still pop up
 * - the main menu bar is left out by OPENMSX_HIDE_MENU_BAR=1 (fork 87fc86c)
 */
final class ImGuiIni {
    private ImGuiIni() { }

    private static final String[][] KEYS = {
        { "[openmsx][machine]", "showQuickSetupEditor", "0" },
        { "[openmsx][reverse bar]", "show", "0" },
        { "[openmsx][OSD icons]", "show", "0" },
        { "[openmsx][messages]", "osdActions", "[0 0 0]" },
        { "[openmsx][manager]", "statusBarVisible", "0" },
    };

    static void apply(File home) {
        File f = new File(home, "share/imgui.ini");
        try {
            List<String> lines = f.exists() ? new ArrayList<>(Files.readAllLines(f.toPath(), StandardCharsets.UTF_8)) : new ArrayList<>();
            for (String[] k : KEYS) set(lines, k[0], k[1], k[2]);
            f.getParentFile().mkdirs();
            Files.write(f.toPath(), lines, StandardCharsets.UTF_8);
        } catch (Exception e) {
            android.util.Log.w("OmniMSX", "imgui.ini", e);
        }
    }

    private static void set(List<String> lines, String section, String key, String value) {
        int at = lines.indexOf(section);
        if (at < 0) {
            if (!lines.isEmpty() && !lines.get(lines.size() - 1).isEmpty()) lines.add("");
            lines.add(section);
            lines.add(key + "=" + value);
            return;
        }
        int i = at + 1;
        for (; i < lines.size() && !lines.get(i).startsWith("["); i++) {
            if (lines.get(i).startsWith(key + "=")) { lines.set(i, key + "=" + value); return; }
        }
        lines.add(at + 1, key + "=" + value);
    }
}
