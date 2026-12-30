// Records a game as it plays: every frame the core draws and every sound
// sample it makes, on the MSX's own clock. So the video has no menu, no
// buttons and no stutter in it, and a pause leaves no gap.
//
// The core's thread puts frames and sound into a queue; an encoder takes
// them out on a thread of its own and writes an MP4 (H.264, AAC):
//   recorder_ffmpeg.cpp    x264 and FFmpeg inside the extension (computers)
//   recorder_android.cpp   the phone's own encoder, through OmniRecorder.java
#pragma once

#include <condition_variable>
#include <cstddef>
#include <cstdint>
#include <deque>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

class Recorder {
public:
	struct Item {
		enum Kind { TIMEOUT, VIDEO, AUDIO, END } kind = TIMEOUT;
		int64_t pts_us = 0;            // VIDEO
		int w = 0, h = 0;
		std::vector<uint8_t> rgba;
		std::vector<int16_t> pcm;      // AUDIO, stereo
	};
	struct Result {
		bool ok = false;
		std::string error;
		double seconds = 0.0;
		int64_t frames = 0, dropped = 0;
	};
	// where to write a picture: 8 bit 4:2:0, any row and pixel strides
	struct Planes {
		uint8_t *y, *u, *v;
		int y_row, uv_row;
		int y_pixel = 1, uv_pixel = 1;
	};

	static constexpr int WIDTH = 1280, HEIGHT = 960;  // 4:3, twice the core's picture

	static Recorder& get();
	static bool available();               // this build has an encoder

	// --- the app's side
	bool begin(const std::string& path, double fps, int sample_rate);
	void fail(const std::string& why);     // the encoder would not start
	Result finish(int timeout_ms);         // closes the file; waits for it
	bool is_on();                          // being recorded, and going well
	double seconds();
	int64_t dropped();

	// --- the core's thread, while the game plays
	void picture(const std::vector<uint8_t>& rgba, int w, int h);
	void sound(const int16_t* data, size_t frames);
	void frame_done(double fps);

	// --- the encoder's thread
	Item take(int timeout_ms);
	void done(const std::string& error);   // the file is closed; "" = good
	int sample_rate() const { return rate; }
	double frame_rate() const { return fps_begin; }

	static void draw(const Item& item, const Planes& to, int width, int height);

private:
	void start_encoder(const std::string& path);
	// A second of pictures. An encoder further behind than that loses
	// pictures (the one before stays longer), never sound.
	static constexpr size_t WAITING = 60;

	std::mutex mutex;
	std::condition_variable more, ended;
	std::deque<Item> queue;
	size_t pictures = 0;
	bool on = false, closed = false, finished = true;
	std::string error;
	int64_t frames = 0, lost = 0;
	double clock = 0.0;                    // seconds recorded
	int64_t samples = 0;
	int rate = 44100;
	double fps_begin = 60.0;
	std::thread worker;
	// the frame being made, the core's thread only
	Item next;
	std::vector<int16_t> pcm;
};
