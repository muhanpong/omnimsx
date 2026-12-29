// The computers' encoder: x264 and FFmpeg's AAC and MP4, linked into the
// extension (scripts/build-ffmpeg.sh).
#ifdef OMNIMSX_FFMPEG
#include "recorder.h"

extern "C" {
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/channel_layout.h>
#include <libavutil/opt.h>
}

#include <algorithm>

namespace {

struct Failed { std::string why; };

void check(int r, const char* what) {
	if (r >= 0) return;
	char text[128] = "";
	av_strerror(r, text, sizeof(text));
	throw Failed{std::string(what) + ": " + text};
}

struct Mp4 {
	AVFormatContext* file = nullptr;
	AVCodecContext *video = nullptr, *audio = nullptr;
	AVStream *video_stream = nullptr, *audio_stream = nullptr;
	AVFrame *picture = nullptr, *sound = nullptr;
	AVPacket* packet = nullptr;
	int sound_at = 0;          // samples in 'sound'
	int64_t sound_pts = 0;
	int64_t last_pts = -1;

	Mp4(const std::string& path, double fps, int rate) {
		try { open(path, fps, rate); } catch (...) { free(); throw; }
	}
	~Mp4() { free(); }
	Mp4(const Mp4&) = delete;
	Mp4& operator=(const Mp4&) = delete;

	void open(const std::string& path, double fps, int rate) {
		check(avformat_alloc_output_context2(&file, nullptr, "mp4", path.c_str()), "mp4");
		packet = av_packet_alloc();

		const AVCodec* x264 = avcodec_find_encoder_by_name("libx264");
		if (!x264) throw Failed{"no x264"};
		video = avcodec_alloc_context3(x264);
		video->width = Recorder::WIDTH;
		video->height = Recorder::HEIGHT;
		video->pix_fmt = AV_PIX_FMT_YUV420P;
		video->time_base = {1, 90000};
		video->framerate = av_d2q(fps, 100000);
		video->gop_size = int(fps * 2 + 0.5);
		video->color_range = AVCOL_RANGE_MPEG;
		video->colorspace = AVCOL_SPC_BT709;
		video->color_primaries = AVCOL_PRI_BT709;
		video->color_trc = AVCOL_TRC_BT709;
		// half the processor at most: the game comes first
		video->thread_count = std::clamp(int(std::thread::hardware_concurrency()) / 2, 1, 6);
		av_opt_set(video->priv_data, "preset", "veryfast", 0);
		av_opt_set(video->priv_data, "crf", "18", 0);
		if (file->oformat->flags & AVFMT_GLOBALHEADER) video->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
		check(avcodec_open2(video, x264, nullptr), "x264");

		const AVCodec* aac = avcodec_find_encoder(AV_CODEC_ID_AAC);
		if (!aac) throw Failed{"no AAC"};
		audio = avcodec_alloc_context3(aac);
		audio->sample_rate = rate;
		audio->sample_fmt = AV_SAMPLE_FMT_FLTP;
		audio->bit_rate = 192000;
		audio->time_base = {1, rate};
		av_channel_layout_default(&audio->ch_layout, 2);
		if (file->oformat->flags & AVFMT_GLOBALHEADER) audio->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
		check(avcodec_open2(audio, aac, nullptr), "aac");

		video_stream = add(video);
		audio_stream = add(audio);

		picture = av_frame_alloc();
		picture->format = video->pix_fmt;
		picture->width = video->width;
		picture->height = video->height;
		check(av_frame_get_buffer(picture, 0), "picture");
		sound = av_frame_alloc();
		sound->format = audio->sample_fmt;
		sound->nb_samples = audio->frame_size;
		sound->sample_rate = rate;
		check(av_channel_layout_copy(&sound->ch_layout, &audio->ch_layout), "sound");
		check(av_frame_get_buffer(sound, 0), "sound");

		check(avio_open(&file->pb, path.c_str(), AVIO_FLAG_WRITE), "open");
		check(avformat_write_header(file, nullptr), "header");
	}

	AVStream* add(AVCodecContext* codec) {
		AVStream* s = avformat_new_stream(file, nullptr);
		if (!s) throw Failed{"stream"};
		s->time_base = codec->time_base;
		check(avcodec_parameters_from_context(s->codecpar, codec), "stream");
		if (codec == video) s->avg_frame_rate = codec->framerate;
		return s;
	}

	void encode(AVCodecContext* codec, AVStream* stream, AVFrame* frame) {
		check(avcodec_send_frame(codec, frame), "encode");
		for (;;) {
			const int r = avcodec_receive_packet(codec, packet);
			if (r == AVERROR(EAGAIN) || r == AVERROR_EOF) return;
			check(r, "encode");
			av_packet_rescale_ts(packet, codec->time_base, stream->time_base);
			packet->stream_index = stream->index;
			check(av_interleaved_write_frame(file, packet), "write");
		}
	}

	void add_picture(const Recorder::Item& item) {
		check(av_frame_make_writable(picture), "picture");
		Recorder::draw(item, {picture->data[0], picture->data[1], picture->data[2],
			picture->linesize[0], picture->linesize[1]}, video->width, video->height);
		picture->pts = std::max(last_pts + 1, item.pts_us * 9 / 100);
		last_pts = picture->pts;
		encode(video, video_stream, picture);
	}

	void send_sound() {
		sound->nb_samples = sound_at;
		sound->pts = sound_pts;
		sound_pts += sound_at;
		sound_at = 0;
		encode(audio, audio_stream, sound);
	}

	void add_sound(const std::vector<int16_t>& pcm) {
		for (size_t i = 0; i + 1 < pcm.size(); i += 2) {
			if (sound_at == 0) {
				sound->nb_samples = audio->frame_size;
				check(av_frame_make_writable(sound), "sound");
			}
			reinterpret_cast<float*>(sound->data[0])[sound_at] = pcm[i] / 32768.0f;
			reinterpret_cast<float*>(sound->data[1])[sound_at] = pcm[i + 1] / 32768.0f;
			if (++sound_at == audio->frame_size) send_sound();
		}
	}

	void close() {
		if (last_pts < 0) throw Failed{"no pictures"};
		if (sound_at > 0) send_sound();
		encode(video, video_stream, nullptr);
		encode(audio, audio_stream, nullptr);
		check(av_write_trailer(file), "trailer");
		avio_flush(file->pb);
		check(file->pb->error, "write");
		check(avio_closep(&file->pb), "close");
	}

	void free() {
		av_frame_free(&picture);
		av_frame_free(&sound);
		av_packet_free(&packet);
		avcodec_free_context(&video);
		avcodec_free_context(&audio);
		if (file) {
			if (file->pb) avio_closep(&file->pb);
			avformat_free_context(file);
			file = nullptr;
		}
	}
};

} // namespace

bool Recorder::available() { return true; }

void Recorder::start_encoder(const std::string& path) {
	worker = std::thread([this, path] {
		av_log_set_level(AV_LOG_ERROR);
		try {
			Mp4 mp4(path, fps_begin, rate);
			for (;;) {
				const Item item = take(1000);
				if (item.kind == Item::VIDEO) mp4.add_picture(item);
				else if (item.kind == Item::AUDIO) mp4.add_sound(item.pcm);
				else if (item.kind == Item::END) break;
			}
			mp4.close();
			done("");
		} catch (const Failed& f) {
			done(f.why);
		}
	});
}
#endif
