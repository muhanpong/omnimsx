package io.github.muhanpong.omnimsx;

import android.net.LocalSocket;
import android.net.LocalSocketAddress;
import android.util.Log;

import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;

/**
 * Client for openMSX's own control socket (CliServer), the same channel
 * openMSX Catapult uses. openMSX listens on
 *   $OPENMSX_SYSTEM_DATA/tmp/openmsx-<user>/socket.<pid>
 * and speaks a small XML protocol:
 *   -> <openmsx-control>  <command>TCL</command>
 *   <- <openmsx-output>   <reply result="ok|nok">TEXT</reply>
 * plus <log> and <update> elements, which are skipped here.
 *
 * The socket is served by a thread inside openMSX; commands are run on the
 * openMSX main thread, so calling this from any Java thread is safe. Calls
 * block until the reply arrives: never call it on the UI thread.
 */
final class OpenMSXControl {
    private static final String TAG = "openMSX-ctl";

    static final class Reply {
        final boolean ok;
        final String text;
        Reply(boolean ok, String text) { this.ok = ok; this.text = text; }
    }

    private final File tmpDir;
    private LocalSocket socket;
    private InputStream in;
    private OutputStream out;
    private final StringBuilder buf = new StringBuilder();

    OpenMSXControl(File shareDir) {
        this.tmpDir = new File(shareDir, "tmp");
    }

    /** openMSX makes only the last path part, so the tmp dir must exist. */
    void prepare() {
        tmpDir.mkdirs();
    }

    private File findSocket() {
        String name = "socket." + android.os.Process.myPid();
        File[] dirs = tmpDir.listFiles();
        if (dirs == null) return null;
        for (File d : dirs) {
            if (!d.getName().startsWith("openmsx-")) continue;
            File s = new File(d, name);
            if (s.exists()) return s;
        }
        return null;
    }

    private void connect() throws IOException {
        File path = null;
        // openMSX opens the socket a moment after the window appears.
        for (int i = 0; i < 50 && path == null; i++) {
            path = findSocket();
            if (path == null) {
                try { Thread.sleep(100); } catch (InterruptedException e) { throw new IOException(e); }
            }
        }
        if (path == null) throw new IOException("openMSX control socket not found in " + tmpDir);
        LocalSocket s = new LocalSocket();
        s.connect(new LocalSocketAddress(path.getAbsolutePath(), LocalSocketAddress.Namespace.FILESYSTEM));
        socket = s;
        in = s.getInputStream();
        out = s.getOutputStream();
        buf.setLength(0);
        out.write("<openmsx-control>\n".getBytes(StandardCharsets.UTF_8));
        out.flush();
    }

    private void close() {
        try { if (socket != null) socket.close(); } catch (IOException ignored) { }
        socket = null; in = null; out = null;
    }

    /** Runs one Tcl command in openMSX and returns its result. */
    synchronized Reply command(String tcl) {
        for (int attempt = 0; attempt < 2; attempt++) {
            try {
                if (socket == null) connect();
                out.write(("<command>" + escape(tcl) + "</command>\n").getBytes(StandardCharsets.UTF_8));
                out.flush();
                return readReply();
            } catch (IOException e) {
                Log.w(TAG, "command failed: " + tcl, e);
                close();
                if (attempt == 1) return new Reply(false, "openMSX 연결 실패: " + e.getMessage());
            }
        }
        return new Reply(false, "unreachable");
    }

    private Reply readReply() throws IOException {
        byte[] chunk = new byte[8192];
        while (true) {
            int start = buf.indexOf("<reply result=\"");
            if (start >= 0) {
                int end = buf.indexOf("</reply>", start);
                if (end >= 0) {
                    String head = buf.substring(start, buf.indexOf(">", start) + 1);
                    String body = buf.substring(start + head.length(), end);
                    buf.delete(0, end + "</reply>".length());
                    return new Reply(head.contains("\"ok\""), unescape(body));
                }
            }
            int n = in.read(chunk);
            if (n < 0) throw new IOException("openMSX closed the control socket");
            buf.append(new String(chunk, 0, n, StandardCharsets.UTF_8));
        }
    }

    static String escape(String s) {
        StringBuilder b = new StringBuilder(s.length() + 16);
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            switch (c) {
                case '<': b.append("&lt;"); break;
                case '>': b.append("&gt;"); break;
                case '&': b.append("&amp;"); break;
                case '"': b.append("&quot;"); break;
                case '\'': b.append("&apos;"); break;
                default: b.append(c);
            }
        }
        return b.toString();
    }

    static String unescape(String s) {
        if (s.indexOf('&') < 0) return s;
        StringBuilder b = new StringBuilder(s.length());
        for (int i = 0; i < s.length(); ) {
            char c = s.charAt(i);
            if (c != '&') { b.append(c); i++; continue; }
            int semi = s.indexOf(';', i);
            if (semi < 0) { b.append(c); i++; continue; }
            String ent = s.substring(i + 1, semi);
            switch (ent) {
                case "lt": b.append('<'); break;
                case "gt": b.append('>'); break;
                case "amp": b.append('&'); break;
                case "quot": b.append('"'); break;
                case "apos": b.append('\''); break;
                default:
                    try {
                        int cp = ent.startsWith("#x") ? Integer.parseInt(ent.substring(2), 16)
                               : ent.startsWith("#") ? Integer.parseInt(ent.substring(1)) : -1;
                        if (cp >= 0) b.appendCodePoint(cp); else b.append('&').append(ent).append(';');
                    } catch (NumberFormatException e) {
                        b.append('&').append(ent).append(';');
                    }
            }
            i = semi + 1;
        }
        return b.toString();
    }
}
