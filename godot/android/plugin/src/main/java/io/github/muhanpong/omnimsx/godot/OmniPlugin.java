package io.github.muhanpong.omnimsx.godot;

import android.app.Activity;
import android.content.Intent;
import android.net.Uri;
import android.provider.DocumentsContract;
import android.util.Log;

import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.GodotPlugin;
import org.godotengine.godot.plugin.SignalInfo;
import org.godotengine.godot.plugin.UsedByGodot;

import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Engine.get_singleton("OmniMSX") in GDScript. The user's folder
 * Documents/OmniMSX is reached by the Storage Access Framework (one grant,
 * kept); openMSX needs file paths, so the game runs on a private mirror with
 * the same layout that is synced down before a game and up after it (the
 * same scheme as the Tauri app, OmniStorage is shared with it).
 *
 * Files that arrive by "open with" or share are copied into the app's
 * inbox folder; received() returns their paths once, and the signal
 * "files_received" tells a running app that there are new ones.
 */
public class OmniPlugin extends GodotPlugin {
    private static final String TAG = "OmniMSX";
    private static final int PICK_FOLDER = 0x4f4d;
    private static final int PICK_FILES = 0x4f4e;
    private final List<String> inbox = new ArrayList<>();
    /** Copies received files off the UI thread (a big zip or a slow cloud
      * provider would freeze the app), one batch after another. */
    private final ExecutorService copier = Executors.newSingleThreadExecutor();
    private long batch = 0;

    public OmniPlugin(Godot godot) {
        super(godot);
    }

    @Override
    public String getPluginName() {
        return "OmniMSX";
    }

    @Override
    public Set<SignalInfo> getPluginSignals() {
        Set<SignalInfo> signals = new HashSet<>();
        signals.add(new SignalInfo("folder_result", Boolean.class));
        signals.add(new SignalInfo("files_received", Integer.class));
        return signals;
    }

    /** Signals reach GDScript on Godot's thread (the activity callbacks run
      * on the UI thread, where the scene tree must not be touched). */
    private void emitOnGodotThread(String name, Object value) {
        runOnRenderThread(() -> emitSignal(name, value));
    }

    // ---- the user folder -------------------------------------------------

    @UsedByGodot
    public boolean hasFolder() {
        Activity a = getActivity();
        return a != null && OmniStorage.hasAccess(a);
    }

    @UsedByGodot
    public String folderPath() {
        Activity a = getActivity();
        return a != null ? OmniStorage.displayPath(a) : "";
    }

    /** Whether requestFolder() makes the folder itself. */
    @UsedByGodot
    public boolean canMakeFolder() {
        return OmniStorage.canMakeFolder();
    }

    /** Makes Documents/OmniMSX where it is missing and opens the system
      * folder picker in it; the answer comes as the signal
      * folder_result(granted). */
    @UsedByGodot
    public void requestFolder() {
        Activity a = getActivity();
        if (a == null) return;
        if (!OmniStorage.hasAccess(a)) Log.i(TAG, "folder made or there: " + OmniStorage.makeFolder(a));
        a.runOnUiThread(() -> {
            Intent i = new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE);
            i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                    | Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION | Intent.FLAG_GRANT_PREFIX_URI_PERMISSION);
            i.putExtra(DocumentsContract.EXTRA_INITIAL_URI, OmniStorage.initialUri());
            try {
                a.startActivityForResult(i, PICK_FOLDER);
            } catch (Exception e) {
                Log.w(TAG, "folder picker", e);
                emitOnGodotThread("folder_result", false);
            }
        });
    }

    /** Opens the system file picker (several files); the chosen files go
      * the same way as files opened with the app (signal files_received). */
    @UsedByGodot
    public void pickFiles() {
        Activity a = getActivity();
        if (a == null) return;
        a.runOnUiThread(() -> {
            Intent i = new Intent(Intent.ACTION_OPEN_DOCUMENT);
            i.addCategory(Intent.CATEGORY_OPENABLE);
            i.setType("*/*");
            i.putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true);
            try {
                a.startActivityForResult(i, PICK_FILES);
            } catch (Exception e) {
                Log.w(TAG, "file picker", e);
            }
        });
    }

    /** The system share sheet with a text (diagnostics). */
    @UsedByGodot
    public void shareText(String subject, String text) {
        Activity a = getActivity();
        if (a == null) return;
        a.runOnUiThread(() -> {
            Intent i = new Intent(Intent.ACTION_SEND);
            i.setType("text/plain");
            i.putExtra(Intent.EXTRA_SUBJECT, subject);
            i.putExtra(Intent.EXTRA_TEXT, text);
            try {
                a.startActivity(Intent.createChooser(i, subject));
            } catch (Exception e) {
                Log.w(TAG, "share", e);
            }
        });
    }

    @Override
    public void onMainActivityResult(int requestCode, int resultCode, Intent data) {
        if (requestCode == PICK_FILES) {
            Activity a = getActivity();
            if (a == null || resultCode != Activity.RESULT_OK || data == null) return;
            List<Uri> uris = new ArrayList<>();
            if (data.getClipData() != null) {
                for (int k = 0; k < data.getClipData().getItemCount(); k++) uris.add(data.getClipData().getItemAt(k).getUri());
            } else if (data.getData() != null) {
                uris.add(data.getData());
            }
            copyInLater(a, uris);
            return;
        }
        if (requestCode != PICK_FOLDER) return;
        boolean ok = false;
        Activity a = getActivity();
        if (a != null && resultCode == Activity.RESULT_OK && data != null && data.getData() != null) {
            try {
                OmniStorage.takeTree(a, data.getData());
                ok = OmniStorage.ensureFolders(a);
            } catch (Exception e) {
                Log.w(TAG, "folder grant", e);
            }
        }
        emitOnGodotThread("folder_result", ok);
    }

    /** Copies the folder's new or changed files into the mirror 'local'
      * (call from a thread: it reads the whole folder). */
    @UsedByGodot
    public boolean syncDown(String local) {
        Activity a = getActivity();
        if (a == null || !OmniStorage.hasAccess(a)) return false;
        try {
            OmniStorage.ensureFolders(a);
            for (String rel : OmniStorage.DOWN) {
                OmniStorage.syncDown(a, rel, new File(local, rel));
            }
            return true;
        } catch (Exception e) {   // the grant taken away meanwhile, and such
            Log.w(TAG, "syncDown", e);
            return false;
        }
    }

    /** Writes what openMSX produced in the mirror back to the folder. */
    @UsedByGodot
    public boolean syncUp(String local) {
        Activity a = getActivity();
        if (a == null || !OmniStorage.hasAccess(a)) return false;
        try {
            for (String rel : OmniStorage.UP) {
                OmniStorage.syncUp(a, new File(local, rel), rel);
            }
            return true;
        } catch (Exception e) {   // the grant taken away meanwhile, and such
            Log.w(TAG, "syncUp", e);
            return false;
        }
    }

    /** Copies one file of the mirror ('local'/'rel') up at once (a file the
      * app placed there itself, such as a received game). */
    @UsedByGodot
    public boolean syncUpFolder(String local, String rel) {
        Activity a = getActivity();
        if (a == null || !OmniStorage.hasAccess(a)) return false;
        try {
            OmniStorage.syncUp(a, new File(local, rel), rel);
            return true;
        } catch (Exception e) {   // the grant taken away meanwhile, and such
            Log.w(TAG, "syncUpFolder", e);
            return false;
        }
    }

    /** Deletes a file of the folder ('rel' below Documents/OmniMSX), so the
      * next sync does not bring back what the user deleted in the app. */
    @UsedByGodot
    public boolean deleteInFolder(String rel) {
        Activity a = getActivity();
        if (a == null || rel.contains("..")) return false;
        return OmniStorage.delete(a, rel);
    }

    // ---- recordings ------------------------------------------------------

    /** The phone's encoder begins to write 'path'; "" or why it cannot.
      * library: the GDExtension's name, for its Java functions. */
    @UsedByGodot
    public String startRecording(String library, String path, double fps, int rate) {
        return OmniRecorder.start(library, path, fps, rate);
    }

    /** Moves finished recordings from 'local' (a mirror folder) into the
      * user's folder (call from a thread: they are big). */
    @UsedByGodot
    public boolean moveVideos(String local) {
        Activity a = getActivity();
        return a != null && OmniStorage.moveVideos(a, new File(local));
    }

    /** The folder's videos: "seconds since 1970|bytes|name" each. */
    @UsedByGodot
    public String[] videos() {
        Activity a = getActivity();
        if (a == null) return new String[0];
        List<String> out = new ArrayList<>();
        for (OmniStorage.Entry e : OmniStorage.videos(a)) out.add(e.mtime / 1000 + "|" + e.size + "|" + e.name);
        return out.toArray(new String[0]);
    }

    /** Shows a video of the folder in a player, or sends it to another app. */
    @UsedByGodot
    public boolean openVideo(String name, boolean share) {
        Activity a = getActivity();
        if (a == null) return false;
        Uri u = OmniStorage.videoUri(a, name);
        if (u == null) return false;
        a.runOnUiThread(() -> {
            Intent i = new Intent(share ? Intent.ACTION_SEND : Intent.ACTION_VIEW);
            if (share) {
                i.setType("video/mp4");
                i.putExtra(Intent.EXTRA_STREAM, u);
            } else {
                i.setDataAndType(u, "video/mp4");
            }
            i.setClipData(android.content.ClipData.newRawUri(name, u));
            i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            try {
                a.startActivity(Intent.createChooser(i, name));
            } catch (Exception e) {
                Log.w(TAG, "video", e);
            }
        });
        return true;
    }

    /** A string extra of the intent that started the app, or "" (tests:
      * adb shell am start ... --es omnimsx_tour 1). */
    @UsedByGodot
    public String startExtra(String key) {
        Activity a = getActivity();
        if (a == null || a.getIntent() == null) return "";
        String v = a.getIntent().getStringExtra(key);
        return v != null ? v : "";
    }

    // ---- received files --------------------------------------------------

    @Override
    public android.view.View onMainCreate(Activity activity) {
        take(activity, activity.getIntent());
        return null;
    }

    /** A file opened while the app runs: GodotActivity keeps the new
      * intent as its intent (setIntent), and the activity resumes. */
    @Override
    public void onMainResume() {
        Activity a = getActivity();
        if (a != null) take(a, a.getIntent());
    }

    /** The paths of files received since the last call (copies in the
      * app's inbox folder, named as they were sent). */
    @UsedByGodot
    public String[] received() {
        synchronized (inbox) {
            String[] out = inbox.toArray(new String[0]);
            inbox.clear();
            return out;
        }
    }

    private void take(Activity a, Intent intent) {
        if (a == null || intent == null) return;
        List<Uri> uris = new ArrayList<>();
        String action = intent.getAction();
        if (Intent.ACTION_VIEW.equals(action) && intent.getData() != null) {
            uris.add(intent.getData());
        } else if (Intent.ACTION_SEND.equals(action)) {
            Uri u = intent.getParcelableExtra(Intent.EXTRA_STREAM);
            if (u != null) uris.add(u);
        } else if (Intent.ACTION_SEND_MULTIPLE.equals(action)) {
            ArrayList<Uri> list = intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM);
            if (list != null) uris.addAll(list);
        }
        if (uris.isEmpty()) return;
        intent.setAction(Intent.ACTION_MAIN);   // once only, also after rotation
        copyInLater(a, uris);
    }

    private void copyInLater(Activity a, List<Uri> uris) {
        final long id = ++batch;
        copier.execute(() -> {
            if (copyIn(a, uris, id) > 0) emitOnGodotThread("files_received", inbox.size());
        });
    }

    /** Copies the files into the inbox folder; received() hands them out. */
    private int copyIn(Activity a, List<Uri> uris, long id) {
        File inboxDir = new File(a.getCacheDir(), "inbox");
        // folders whose files were all taken already
        File[] old = inboxDir.listFiles();
        if (old != null) for (File d : old) if (d.isDirectory()) d.delete();   // only empty ones go
        int n = 0;
        int k = 0;
        for (Uri u : uris) {
            String name = OmniStorage.nameOfUri(a.getContentResolver(), u);
            if (name == null || name.isEmpty()) name = "received";
            name = name.replace('/', '_').replace('\\', '_');
            if (name.equals(".") || name.equals("..")) name = "received";
            // each file its own folder: two files of the same name both arrive
            File dir = new File(inboxDir, System.currentTimeMillis() + "-" + id + "-" + (k++));
            dir.mkdirs();
            File f = new File(dir, name);
            try (InputStream in = a.getContentResolver().openInputStream(u);
                 OutputStream out = new FileOutputStream(f)) {
                if (in == null) continue;
                byte[] buf = new byte[1 << 16];
                for (int r; (r = in.read(buf)) > 0; ) out.write(buf, 0, r);
                synchronized (inbox) { inbox.add(f.getAbsolutePath()); }
                n++;
            } catch (Exception e) {
                Log.w(TAG, "receive " + u, e);
            }
        }
        return n;
    }
}
