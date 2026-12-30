package io.github.muhanpong.omnimsx.godot;

import android.media.Image;
import android.media.MediaCodec;
import android.media.MediaCodecInfo;
import android.media.MediaCodecList;
import android.media.MediaFormat;
import android.media.MediaMuxer;
import android.util.Log;

import java.io.File;
import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.List;

/**
 * 녹화: the phone's own H.264 and AAC encoders into an MP4. The frames and
 * the sound wait in the extension (recorder.h, recorder_android.cpp); one
 * thread here fetches them and feeds both encoders.
 */
final class OmniRecorder {
    private static final String TAG = "OmniMSX";
    private static final int TIMEOUT = 0, VIDEO = 1, AUDIO = 2, END = 3;   // Recorder::Item::Kind
    /** Not a failure: ended before anything was recorded (recording.gd). */
    private static final String NOTHING = "no pictures";
    /** An encoder that takes nothing for this long is stuck. */
    private static final long STUCK_MS = 4000;

    private static native int nativeTake(int timeoutMs, long[] info);
    private static native boolean nativePicture(int width, int height, ByteBuffer y, int yRow, int yPixel,
                                                ByteBuffer u, ByteBuffer v, int uvRow, int uvPixel);
    private static native int nativeSound(ByteBuffer buffer);
    private static native void nativeDone(String error);

    /** One encoder and its track in the file. */
    private final class Track {
        final MediaCodec codec;
        final MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
        /** Encoded before the file could be begun (it needs both formats). */
        final List<Object[]> early = new ArrayList<>();
        MediaFormat format;
        int index = -1;
        long last = -1;
        boolean ended;

        Track(MediaCodec codec) { this.codec = codec; }

        /** An input buffer; what both encoders have ready is written meanwhile. */
        int input() throws Exception {
            long until = System.nanoTime() + STUCK_MS * 1000000L;
            while (System.nanoTime() < until) {
                int i = codec.dequeueInputBuffer(5000);
                if (i >= 0) return i;
                video.drain(0);
                audio.drain(0);
            }
            throw new Exception("the encoder is stuck");
        }

        void drain(long timeoutUs) throws Exception {
            while (!ended) {
                int i = codec.dequeueOutputBuffer(info, timeoutUs);
                if (i == MediaCodec.INFO_TRY_AGAIN_LATER) return;
                if (i == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    format = codec.getOutputFormat();
                    beginFile();
                    continue;
                }
                if (i < 0) continue;
                ByteBuffer data = codec.getOutputBuffer(i);
                boolean config = (info.flags & MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0;   // is in the format too
                if (data != null && info.size > 0 && !config) {
                    data.position(info.offset);
                    data.limit(info.offset + info.size);
                    if (begun) write(data, info);
                    else {
                        ByteBuffer copy = ByteBuffer.allocateDirect(info.size);
                        copy.put(data);
                        copy.flip();
                        MediaCodec.BufferInfo at = new MediaCodec.BufferInfo();
                        at.set(0, info.size, info.presentationTimeUs, info.flags);
                        early.add(new Object[] { copy, at });
                    }
                }
                if ((info.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) ended = true;
                codec.releaseOutputBuffer(i, false);
            }
        }

        void write(ByteBuffer data, MediaCodec.BufferInfo at) {
            if (this == audio) {
                // An AAC encoder gives its first sound a little late (priming)
                // and most still stamp the first packet 0: take that off, and
                // leave out the packets from before the beginning.
                if (primingUs < 0) primingUs = at.presentationTimeUs < 0 ? 0 : priming() * 1000000L / rate;
                at.presentationTimeUs -= primingUs;
                if (at.presentationTimeUs < -1000) return;
                at.presentationTimeUs = Math.max(0, at.presentationTimeUs);
            }
            // MediaMuxer refuses times that do not go up
            if (at.presentationTimeUs <= last) at.presentationTimeUs = last + 1;
            last = at.presentationTimeUs;
            muxer.writeSampleData(index, data, at);
        }

        /** Samples; Android's own encoder has 2048, a phone may name another. */
        private int priming() {
            int n = format.containsKey("encoder-delay") ? format.getInteger("encoder-delay") : 0;
            return n > 0 && n <= 4096 ? n : 2048;
        }

        void finish() throws Exception {
            long until = System.nanoTime() + STUCK_MS * 1000000L;
            while (!ended) {
                drain(5000);
                if (System.nanoTime() > until) throw new Exception("the encoder does not end");
            }
        }

        void release() {
            try { codec.stop(); } catch (Exception ignored) { }
            codec.release();
        }
    }

    private final int rate;
    private int width, height;
    private Track video, audio;
    private MediaMuxer muxer;
    private boolean begun;
    private boolean pictures;
    private long samples;
    private long primingUs = -1;

    private OmniRecorder(int rate) { this.rate = rate; }

    /**
     * Starts writing 'path'; "" or why not. The extension's queue is open
     * already (MsxCore.start_recording) and its end ends the file.
     */
    static String start(String library, String path, double fps, int rate) {
        OmniRecorder r = new OmniRecorder(rate);
        try {
            System.loadLibrary(library);   // in memory already; this makes its functions Java's
            r.open(path, fps);
        } catch (Throwable e) {
            Log.w(TAG, "recorder", e);
            r.close();
            new File(path).delete();
            return String.valueOf(e);
        }
        Thread t = new Thread(r::run, "OmniRecorder");
        t.start();
        return "";
    }

    private void open(String path, double fps) throws Exception {
        MediaCodec v = null;
        Exception why = null;
        // twice the MSX picture, or the picture as it is on a phone whose
        // encoder cannot do that; High profile where it is taken
        for (int[] size : new int[][] { { 1280, 960 }, { 640, 480 } }) {
            for (boolean high : new boolean[] { true, false }) {
                MediaFormat f = videoFormat(size[0], size[1], fps);
                String name = new MediaCodecList(MediaCodecList.REGULAR_CODECS).findEncoderForFormat(f);
                if (name == null) continue;
                f.setInteger(MediaFormat.KEY_FRAME_RATE, (int) Math.round(fps));
                if (high) {
                    f.setInteger(MediaFormat.KEY_PROFILE, MediaCodecInfo.CodecProfileLevel.AVCProfileHigh);
                    f.setInteger("level", MediaCodecInfo.CodecProfileLevel.AVCLevel4);
                }
                try {
                    v = MediaCodec.createByCodecName(name);
                    v.configure(f, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE);
                    v.start();
                    width = size[0];
                    height = size[1];
                    Log.i(TAG, "recorder: " + name + " " + width + "x" + height + (high ? " high" : ""));
                } catch (Exception e) {
                    why = e;
                    if (v != null) v.release();
                    v = null;
                }
                if (v != null) break;
            }
            if (v != null) break;
        }
        if (v == null) throw why != null ? why : new Exception("no H.264 encoder");
        video = new Track(v);

        MediaFormat a = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, rate, 2);
        a.setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC);
        a.setInteger(MediaFormat.KEY_BIT_RATE, 192000);
        a.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 16384);
        MediaCodec ac = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC);
        audio = new Track(ac);
        ac.configure(a, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE);
        ac.start();

        muxer = new MediaMuxer(path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4);
    }

    /** Without a frame rate: findEncoderForFormat may not have one (API 21). */
    private static MediaFormat videoFormat(int w, int h, double fps) {
        MediaFormat f = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, w, h);
        f.setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible);
        f.setInteger(MediaFormat.KEY_BIT_RATE, w >= 1280 ? 8000000 : 4000000);
        f.setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 2);
        // as Recorder::draw makes it
        f.setInteger(MediaFormat.KEY_COLOR_STANDARD, MediaFormat.COLOR_STANDARD_BT709);
        f.setInteger(MediaFormat.KEY_COLOR_RANGE, MediaFormat.COLOR_RANGE_LIMITED);
        f.setInteger(MediaFormat.KEY_COLOR_TRANSFER, MediaFormat.COLOR_TRANSFER_SDR_VIDEO);
        return f;
    }

    private void beginFile() {
        if (begun || video.format == null || audio.format == null) return;
        video.index = muxer.addTrack(video.format);
        audio.index = muxer.addTrack(audio.format);
        muxer.start();
        begun = true;
        for (Track t : new Track[] { video, audio }) {
            for (Object[] e : t.early) t.write((ByteBuffer) e[0], (MediaCodec.BufferInfo) e[1]);
            t.early.clear();
        }
    }

    private void run() {
        String error = "";
        try {
            long[] info = new long[2];
            for (int kind; (kind = nativeTake(20, info)) != END; ) {
                if (kind == VIDEO) picture(info[0]);
                else if (kind == AUDIO) sound(info[1]);
                video.drain(0);
                audio.drain(0);
            }
            if (!pictures) throw new Exception(NOTHING);
            video.codec.queueInputBuffer(video.input(), 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM);
            audio.codec.queueInputBuffer(audio.input(), 0, 0, samples * 1000000L / rate, MediaCodec.BUFFER_FLAG_END_OF_STREAM);
            audio.finish();
            video.finish();
            if (!begun) throw new Exception("the encoder gave no format");
            if (audio.last < 0) throw new Exception(NOTHING);   // a blink; an empty track cannot be written
            muxer.stop();   // writes the index; fails when the storage is full
        } catch (Throwable e) {
            // the app knows this one by its words
            if (NOTHING.equals(e.getMessage())) error = NOTHING;
            else {
                Log.w(TAG, "recording", e);
                error = String.valueOf(e);
            }
        }
        close();
        nativeDone(error);
    }

    private void picture(long pts) throws Exception {
        MediaCodec c = video.codec;
        int i = video.input();
        ByteBuffer whole = c.getInputBuffer(i);
        int capacity = whole != null ? whole.capacity() : 0;
        Image image = c.getInputImage(i);   // takes the place of 'whole'
        if (image == null) throw new Exception("the encoder has no picture to draw on");
        Image.Plane[] p = image.getPlanes();
        if (!nativePicture(width, height, p[0].getBuffer(), p[0].getRowStride(), p[0].getPixelStride(),
                p[1].getBuffer(), p[2].getBuffer(), p[1].getRowStride(), p[1].getPixelStride())) {
            throw new Exception("the encoder's picture is laid out in an unknown way");
        }
        int size = p[0].getRowStride() * height * 3 / 2;
        MediaFormat f = c.getInputFormat();
        if (f.containsKey("slice-height") && f.getInteger("slice-height") > height) {
            size = p[0].getRowStride() * f.getInteger("slice-height") * 3 / 2;
        }
        c.queueInputBuffer(i, 0, Math.min(size, capacity), pts, 0);
        pictures = true;
    }

    private void sound(long bytes) throws Exception {
        while (bytes > 0) {
            int i = audio.input();
            ByteBuffer b = audio.codec.getInputBuffer(i);
            if (b == null) throw new Exception("no sound buffer");
            b.clear();
            int n = nativeSound(b);
            audio.codec.queueInputBuffer(i, 0, n, samples * 1000000L / rate, 0);
            if (n <= 0) return;
            samples += n / 4;
            bytes -= n;
        }
    }

    private void close() {
        if (video != null) video.release();
        if (audio != null) audio.release();
        if (muxer != null) try { muxer.release(); } catch (Exception ignored) { }
        video = audio = null;
        muxer = null;
    }
}
