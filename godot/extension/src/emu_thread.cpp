#include "emu_thread.h"

#include <algorithm>
#include <utility>
#ifdef __ANDROID__
#include <sys/resource.h>
#include <unistd.h>
#endif

using namespace std::chrono_literals;

namespace {
constexpr double MOST_OWED = 4.0;     // after a longer gap: go on from now
constexpr auto HELD_UP = 50ms;        // no word from the app for so long
constexpr auto ALONE_FOR = 1000ms;    // and it does not go on for ever
constexpr size_t STACK = 8 << 20;     // what a main thread has on a desktop
}

EmuThread& EmuThread::get() {
	// never destroyed: the thread still waits in it when the process ends
	static EmuThread* self = new EmuThread;
	return *self;
}

EmuThread::EmuThread() {
	pthread_attr_t attr;
	pthread_attr_init(&attr);
	pthread_attr_setstacksize(&attr, STACK);
	pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
	pthread_create(&thread, &attr, entry, this);
	pthread_attr_destroy(&attr);
}

void* EmuThread::entry(void* self) {
#ifdef __ANDROID__
	// as a thread that draws (Process.THREAD_PRIORITY_DISPLAY and a bit):
	// the sound comes from here
	setpriority(PRIO_PROCESS, gettid(), -8);
#endif
	static_cast<EmuThread*>(self)->loop();
	return nullptr;
}

void EmuThread::run(std::function<void()> job) {
	std::unique_lock lock(mutex);
	jobs.push_back(std::move(job));
	const uint64_t mine = ++given;
	wake.notify_one();
	done.wait(lock, [&] { return finished >= mine; });
	heard = Clock::now();   // the app was not held up, it waited for us
}

void EmuThread::post(std::function<void()> job) {
	std::lock_guard lock(mutex);
	jobs.push_back(std::move(job));
	++given;
	wake.notify_one();
}

void EmuThread::play(std::function<void()> f) {
	std::lock_guard lock(mutex);
	if (frame) return;
	frame = std::move(f);
	owed = 0.0;
	alone = false;
	heard = Clock::now();
	wake.notify_one();
}

void EmuThread::halt() {
	std::lock_guard lock(mutex);
	frame = nullptr;
	owed = 0.0;
}

void EmuThread::advance(double seconds, double fps_, std::chrono::microseconds patience) {
	std::unique_lock lock(mutex);
	if (!frame) return;
	fps = fps_;
	heard = Clock::now();
	if (alone) {
		// the frames of this gap were run already
		alone = false;
		owed = 0.0;
	} else {
		owed += seconds * fps;
		if (owed > MOST_OWED) owed = MOST_OWED;
	}
	if (owed < 1.0) return;
	wake.notify_one();
	done.wait_for(lock, patience, [&] { return owed < 1.0 && !in_frame; });
}

void EmuThread::loop() {
	std::unique_lock lock(mutex);
	for (;;) {
		if (!jobs.empty()) {
			auto job = std::move(jobs.front());
			jobs.pop_front();
			lock.unlock();
			job();
			job = nullptr;
			lock.lock();
			++finished;
			done.notify_all();
			continue;
		}
		if (!frame) {
			wake.wait(lock);
			continue;
		}
		const auto now = Clock::now();
		if (owed >= 1.0) {
			owed -= 1.0;
		} else if (now < heard + HELD_UP) {
			wake.wait_until(lock, heard + HELD_UP);
			continue;
		} else if (now >= heard + ALONE_FOR) {
			wake.wait(lock);
			continue;
		} else {
			if (!alone) {
				alone = true;
				next_alone = now;
			}
			if (now < next_alone) {
				wake.wait_until(lock, next_alone);
				continue;
			}
			const auto step = std::chrono::duration_cast<Clock::duration>(
				std::chrono::duration<double>(1.0 / fps));
			next_alone = std::max(next_alone + step, now);
		}
		auto f = frame;
		in_frame = true;
		lock.unlock();
		f();
		lock.lock();
		in_frame = false;
		done.notify_all();
	}
}
