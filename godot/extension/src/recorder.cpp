#include "recorder.h"

#include <algorithm>
#include <chrono>
#include <cstring>

Recorder& Recorder::get() {
	// never destroyed: an encoder may still run while the process ends
	static Recorder* one = new Recorder;
	return *one;
}

bool Recorder::begin(const std::string& path, double fps, int sample_rate) {
	{
		std::lock_guard lock(mutex);
		if (!finished) return false;   // the one before is still being written
	}
	if (worker.joinable()) worker.join();
	{
		std::lock_guard lock(mutex);
		queue.clear();
		pictures = 0;
		closed = finished = false;
		error.clear();
		frames = lost = samples = 0;
		clock = 0.0;
		fps_begin = fps;
		rate = sample_rate;
		on = true;
	}
	start_encoder(path);
	return true;
}

void Recorder::fail(const std::string& why) { done(why); }

Recorder::Result Recorder::finish(int timeout_ms) {
	std::unique_lock lock(mutex);
	on = false;
	closed = true;
	more.notify_all();
	const bool in_time = ended.wait_for(lock, std::chrono::milliseconds(timeout_ms), [this] { return finished; });
	Result r;
	r.error = in_time ? error : "the encoder did not end";
	r.ok = r.error.empty();
	r.seconds = clock;
	r.frames = frames;
	r.dropped = lost;
	return r;
}

bool Recorder::is_on() {
	std::lock_guard lock(mutex);
	return on;
}

double Recorder::seconds() {
	std::lock_guard lock(mutex);
	return clock;
}

int64_t Recorder::dropped() {
	std::lock_guard lock(mutex);
	return lost;
}

void Recorder::picture(const std::vector<uint8_t>& rgba, int w, int h) {
	next.rgba = rgba;
	next.w = w;
	next.h = h;
}

void Recorder::sound(const int16_t* data, size_t n) { pcm.insert(pcm.end(), data, data + 2 * n); }

void Recorder::frame_done(double fps) {
	std::lock_guard lock(mutex);
	if (on) {
		const int64_t pts = int64_t(clock * 1e6);
		clock += 1.0 / fps;
		if (!next.rgba.empty()) {
			++frames;
			if (pictures < WAITING) {
				next.kind = Item::VIDEO;
				next.pts_us = pts;
				queue.push_back(std::move(next));
				++pictures;
			} else {
				++lost;
			}
		}
		// The sound keeps to the pictures' clock. The core makes as much as a
		// frame is long, give or take; what is missing by more than that (a
		// core without sound) is silence.
		const int64_t due = int64_t(clock * rate);
		const int64_t slack = rate / 10;
		const int64_t have = samples + int64_t(pcm.size() / 2);
		if (have < due - slack) pcm.resize(pcm.size() + 2 * size_t(due - have), 0);
		else if (have > due + slack) pcm.resize(2 * size_t(std::max<int64_t>(0, due - samples)));
		if (!pcm.empty()) {
			samples += int64_t(pcm.size() / 2);
			Item a;
			a.kind = Item::AUDIO;
			a.pcm = std::move(pcm);
			queue.push_back(std::move(a));
		}
		more.notify_all();
	}
	next = Item();
	pcm.clear();
}

Recorder::Item Recorder::take(int timeout_ms) {
	std::unique_lock lock(mutex);
	more.wait_for(lock, std::chrono::milliseconds(timeout_ms), [this] { return closed || !queue.empty(); });
	Item item;
	if (!queue.empty()) {
		item = std::move(queue.front());
		queue.pop_front();
		if (item.kind == Item::VIDEO) --pictures;
	} else if (closed) {
		item.kind = Item::END;
	}
	return item;
}

void Recorder::done(const std::string& why) {
	std::lock_guard lock(mutex);
	on = false;
	finished = true;
	if (error.empty()) error = why;
	queue.clear();
	pictures = 0;
	ended.notify_all();
}

// The whole picture stretched to width x height with hard edges, BT.709,
// 16..235. At twice the size each colour sample is one dot of the core's
// picture, so 4:2:0 costs no colour.
void Recorder::draw(const Item& item, const Planes& to, int width, int height) {
	const int w = item.w, h = item.h;
	if (w <= 0 || h <= 0 || item.rgba.size() < size_t(w) * h * 4) return;
	thread_local std::vector<uint8_t> line_y, line_u, line_v;
	thread_local std::vector<int> at;
	line_y.resize(w); line_u.resize(w); line_v.resize(w);
	at.resize(width);
	for (int x = 0; x < width; ++x) at[x] = int(int64_t(x) * w / width);
	int before = -1;
	for (int y = 0; y < height; ++y) {
		const int sy = int(int64_t(y) * h / height);
		uint8_t* out = to.y + ptrdiff_t(y) * to.y_row;
		if (sy != before) {
			before = sy;
			const uint8_t* p = item.rgba.data() + size_t(sy) * w * 4;
			for (int x = 0; x < w; ++x, p += 4) {
				const int r = p[0], g = p[1], b = p[2];
				line_y[x] = uint8_t(((47 * r + 157 * g + 16 * b + 128) >> 8) + 16);
				line_u[x] = uint8_t(((-26 * r - 86 * g + 112 * b + 128) >> 8) + 128);
				line_v[x] = uint8_t(((112 * r - 102 * g - 10 * b + 128) >> 8) + 128);
			}
			if (to.y_pixel == 1) for (int x = 0; x < width; ++x) out[x] = line_y[at[x]];
			else for (int x = 0; x < width; ++x) out[x * to.y_pixel] = line_y[at[x]];
		} else if (to.y_pixel == 1) {
			memcpy(out, out - to.y_row, width);
		} else {
			for (int x = 0; x < width; ++x) out[x * to.y_pixel] = line_y[at[x]];
		}
		if (y % 2 == 0) {
			uint8_t* u = to.u + ptrdiff_t(y / 2) * to.uv_row;
			uint8_t* v = to.v + ptrdiff_t(y / 2) * to.uv_row;
			for (int x = 0; x < width / 2; ++x) {
				u[x * to.uv_pixel] = line_u[at[2 * x]];
				v[x * to.uv_pixel] = line_v[at[2 * x]];
			}
		}
	}
}
