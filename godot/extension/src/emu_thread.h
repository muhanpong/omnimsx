// The thread the openMSX core lives on. openMSX (its reactor, Tcl, SDL)
// must always be called from the same thread, and the core stays loaded for
// the life of the process, so there is one such thread and it never ends.
//
// Two kinds of work, never at the same time:
// - jobs, in the order they were given: run() waits for its job, post()
//   does not. A job goes before the next frame.
// - frames, while the game plays: the app hands over the time of each screen
//   frame (advance), so that the MSX keeps step with the display. If the app
//   is held up, the thread goes on by its own clock for a while, so that the
//   sound does not stop.
#pragma once

#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <deque>
#include <functional>
#include <mutex>
#include <pthread.h>

class EmuThread {
public:
	using Clock = std::chrono::steady_clock;

	static EmuThread& get();

	void run(std::function<void()> job);
	void post(std::function<void()> job);

	// frame: runs one MSX frame, on the thread
	void play(std::function<void()> frame);
	void halt();       // no more frames; the one being run still finishes
	// One screen frame of `seconds` went by. Waits for the MSX frames that
	// fall due, but no longer than `patience`: where the device is quick
	// they are on the screen at once, where it is slow nobody waits.
	void advance(double seconds, double fps, std::chrono::microseconds patience);

private:
	EmuThread();
	static void* entry(void* self);
	void loop();

	std::mutex mutex;
	std::condition_variable wake;   // to the thread
	std::condition_variable done;   // from the thread
	std::deque<std::function<void()>> jobs;
	uint64_t given = 0, finished = 0;
	std::function<void()> frame;    // empty: halted
	bool in_frame = false;
	double owed = 0.0;              // MSX frames due, with the part of one
	double fps = 60.0;
	bool alone = false;             // ran frames by its own clock
	Clock::time_point heard;        // last advance()
	Clock::time_point next_alone;
	pthread_t thread{};
};
