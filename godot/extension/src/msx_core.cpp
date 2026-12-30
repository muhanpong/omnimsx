#include "msx_core.h"
#include "emu_thread.h"
#include "libretro.h"
#include "recorder.h"

#include <string>
#include <cstdio>
#ifdef _WIN32
// LoadLibrary in place of dlopen (the core is a .dll next to the .exe)
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <io.h>
#include <fcntl.h>
#define RTLD_NOW 0
#define RTLD_LOCAL 0
static void* dlopen(const char* path, int) {
	int n = MultiByteToWideChar(CP_UTF8, 0, path, -1, nullptr, 0);
	std::wstring wide(n, L'\0');
	MultiByteToWideChar(CP_UTF8, 0, path, -1, wide.data(), n);
	return LoadLibraryW(wide.c_str());
}
static void* dlsym(void* handle, const char* name) {
	return reinterpret_cast<void*>(GetProcAddress(static_cast<HMODULE>(handle), name));
}
static int dlclose(void* handle) { return FreeLibrary(static_cast<HMODULE>(handle)) ? 0 : 1; }
static const char* dlerror() {
	static char buffer[32];
	snprintf(buffer, sizeof(buffer), "error %lu", GetLastError());
	return buffer;
}
#else
#include <dlfcn.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <time.h>
#include <unistd.h>
#include <unwind.h>
#endif
#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdarg>
#include <cstdint>
#include <deque>
#include <cstdio>
#include <cstring>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/utility_functions.hpp>
#include <godot_cpp/classes/global_constants.hpp>

using namespace godot;

namespace {

// --- crash record -----------------------------------------------------------
// Every core log line also goes to a file, and a crash (signal) adds the
// signal and the call stack (module + offset, for addr2line on the
// unstripped core) before the process dies. stop() marks a clean end; the
// app reads the file at its next start. No logcat on a tester's phone.
std::atomic<int> g_crash_fd{-1};

void crash_write(const char* text) {
	if (g_crash_fd >= 0 && text) {
		ssize_t r = write(g_crash_fd, text, strlen(text));
		(void)r;
	}
}

#ifndef _WIN32
struct sigaction g_old_actions[32];
const int CRASH_SIGNALS[] = {SIGSEGV, SIGABRT, SIGBUS, SIGFPE, SIGILL};

_Unwind_Reason_Code unwind_frame(struct _Unwind_Context* ctx, void* arg) {
	int* depth = static_cast<int*>(arg);
	uintptr_t pc = _Unwind_GetIP(ctx);
	if (!pc || ++*depth > 48) return _URC_END_OF_STACK;
	char line[512];
	Dl_info info{};
	if (dladdr(reinterpret_cast<void*>(pc), &info) && info.dli_fname) {
		const char* name = strrchr(info.dli_fname, '/');
		snprintf(line, sizeof(line), "  #%02d %s+0x%lx %s\n", *depth, name ? name + 1 : info.dli_fname,
		         (unsigned long)(pc - reinterpret_cast<uintptr_t>(info.dli_fbase)),
		         info.dli_sname ? info.dli_sname : "");
	} else {
		snprintf(line, sizeof(line), "  #%02d 0x%lx\n", *depth, (unsigned long)pc);
	}
	crash_write(line);
	return _URC_NO_REASON;
}

void crash_handler(int sig, siginfo_t* si, void* uc) {
	char line[160];
	snprintf(line, sizeof(line), "\n*** CRASH signal %d at %p\n", sig, si ? si->si_addr : nullptr);
	crash_write(line);
	int depth = 0;
	_Unwind_Backtrace(unwind_frame, &depth);
	crash_write("*** end\n");
	if (g_crash_fd >= 0) fsync(g_crash_fd);
	// hand over to the previous handler (Godot's, the system's)
	sigaction(sig, &g_old_actions[sig], nullptr);
	raise(sig);
	(void)uc;
}

void install_crash_handler() {
	static bool installed = false;
	if (installed) return;
	installed = true;
	struct sigaction sa{};
	sa.sa_sigaction = crash_handler;
	sa.sa_flags = SA_SIGINFO | SA_ONSTACK;
	sigemptyset(&sa.sa_mask);
	for (int sig : CRASH_SIGNALS) sigaction(sig, &sa, &g_old_actions[sig]);
}

// --- hang record -------------------------------------------------------------
// A core call that does not come back (a loop or a wait inside the core)
// stops the game, and the app too once it asks the core something, so no
// screen can say so. A watchdog thread
// notices a call that runs for HANG_SECONDS and signals the calling thread,
// whose handler writes the call stack to the crash record and returns: the
// call goes on. Killing the frozen app leaves the record without
// "*** clean stop", and the next start offers it.
constexpr int HANG_SIGNAL = SIGURG; // default action: ignore; nobody else uses it
// Each call gets a generation number; the watchdog signals only the call it
// timed (compare-and-swap), and the handler writes only while that call
// still runs.
std::atomic<uint64_t> g_busy_gen{0};      // current call, 0 = none
std::atomic<uint64_t> g_busy_signalled{0}; // call that was signalled
std::atomic<int64_t> g_busy_since{0};
std::atomic<int64_t> g_busy_limit{5};
std::atomic<const char*> g_busy_call{nullptr};
std::atomic<pthread_t> g_busy_thread{};
uint64_t g_next_gen = 0; // the core's thread only

int64_t now_seconds() {
	timespec ts{};
	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ts.tv_sec;
}

void hang_handler(int, siginfo_t*, void*) {
	uint64_t gen = g_busy_gen.load();
	if (gen == 0 || gen != g_busy_signalled.load()) return; // the call ended meanwhile
	char line[160];
	const char* call = g_busy_call.load();
	snprintf(line, sizeof(line), "\n*** HANG in %s (no return for %lds)\n",
	         call ? call : "?", (long)(now_seconds() - g_busy_since.load()));
	crash_write(line);
	int depth = 0;
	_Unwind_Backtrace(unwind_frame, &depth);
	crash_write("*** end\n");
	if (g_crash_fd >= 0) fsync(g_crash_fd);
}

void* watchdog(void*) {
	for (;;) {
		sleep(1);
		uint64_t gen = g_busy_gen.load();
		if (gen == 0 || g_crash_fd < 0) continue;
		pthread_t thread = g_busy_thread.load();
		int64_t since = g_busy_since.load();
		if (now_seconds() - since < g_busy_limit.load()) continue;
		uint64_t before = g_busy_signalled.load();
		if (before == gen) continue; // reported already
		// still the same call? then mark it signalled, exactly once
		if (g_busy_gen.load() == gen && g_busy_signalled.compare_exchange_strong(before, gen)) {
			pthread_kill(thread, HANG_SIGNAL);
		}
	}
	return nullptr;
}

void install_hang_watch() {
	static bool installed = false;
	if (installed) return;
	installed = true;
	struct sigaction sa{};
	sa.sa_sigaction = hang_handler;
	sa.sa_flags = SA_SIGINFO | SA_ONSTACK | SA_RESTART;
	sigemptyset(&sa.sa_mask);
	sigaction(HANG_SIGNAL, &sa, nullptr);
	pthread_t thread;
	if (pthread_create(&thread, nullptr, watchdog, nullptr) == 0) pthread_detach(thread);
}

struct Busy {
	// limit: seconds before the call counts as hanging (a first start
	// unpacks openMSX's share folder, which takes a while on a phone)
	explicit Busy(const char* call, int64_t limit = 5) {
		g_busy_thread = pthread_self();
		g_busy_call = call;
		g_busy_limit = limit;
		g_busy_since = now_seconds();
		g_busy_gen = ++g_next_gen;
	}
	~Busy() { g_busy_gen = 0; }
	Busy(const Busy&) = delete;
	Busy& operator=(const Busy&) = delete;
};
#else
void install_crash_handler() {}
void install_hang_watch() {}
struct Busy { explicit Busy(const char*, int64_t = 5) {} };
#endif

MsxCore* g_core = nullptr;

struct Api {
	void (*set_environment)(retro_environment_t);
	void (*set_video_refresh)(retro_video_refresh_t);
	void (*set_audio_sample)(retro_audio_sample_t);
	void (*set_audio_sample_batch)(retro_audio_sample_batch_t);
	void (*set_input_poll)(retro_input_poll_t);
	void (*set_controller_port_device)(unsigned, unsigned);
	void (*set_input_state)(retro_input_state_t);
	void (*init)();
	void (*deinit)();
	bool (*load_game)(const retro_game_info*);
	void (*unload_game)();
	void (*run)();
	void (*reset)();
	void (*get_system_av_info)(retro_system_av_info*);
	size_t (*serialize_size)();
	bool (*serialize)(void*, size_t);
	bool (*unserialize)(const void*, size_t);
	const char* (*omnimsx_command)(const char*, bool*);  // optional
} api;

bool env_tramp(unsigned cmd, void* data) { return g_core && g_core->on_environment(cmd, data); }
void video_tramp(const void* d, unsigned w, unsigned h, size_t p) { if (g_core) g_core->on_video(d, w, h, p); }
void audio_tramp(int16_t l, int16_t r) { int16_t s[2] = {l, r}; if (g_core) g_core->on_audio(s, 1); }
size_t audio_batch_tramp(const int16_t* d, size_t f) { return g_core ? g_core->on_audio(d, f) : f; }
void poll_tramp() {}
int16_t input_tramp(unsigned port, unsigned dev, unsigned idx, unsigned id) {
	return g_core ? g_core->on_input(port, dev, idx, id) : 0;
}
// The last lines the core logged, for the app's diagnostics page (no
// logcat on a tester's phone).
// (std types: a Godot type as a global would be built before Godot is
// ready, when the library is loaded)
std::deque<std::string> g_log;
std::mutex g_log_mutex;  // written by the core's threads, read by the app
void remember(const String& line) {
	std::lock_guard lock(g_log_mutex);
	g_log.push_back(line.utf8().get_data());
	crash_write(g_log.back().c_str());
	crash_write("\n");
	if (g_log.size() > 80) g_log.pop_front();
}
void report_error(const String& message) {
	remember("[E] " + message);
	UtilityFunctions::push_error(message);
}

void log_tramp(enum retro_log_level level, const char* fmt, ...) {
	char buf[2048];
	va_list ap;
	va_start(ap, fmt);
	vsnprintf(buf, sizeof(buf), fmt, ap);
	va_end(ap);
	size_t n = strlen(buf);
	if (n && buf[n - 1] == '\n') buf[n - 1] = 0;
	remember(String(level >= RETRO_LOG_ERROR ? "[E] " : level >= RETRO_LOG_WARN ? "[W] " : "") + String::utf8(buf));
	if (level >= RETRO_LOG_WARN) UtilityFunctions::push_warning(String::utf8(buf));
	else UtilityFunctions::print(String::utf8(buf));
}

// Godot keycode -> libretro key (RETROK_*, SDL1-style)
unsigned to_retrok(int k) {
	if (k >= KEY_A && k <= KEY_Z) return RETROK_a + (k - KEY_A);
	if (k >= KEY_0 && k <= KEY_9) return RETROK_0 + (k - KEY_0);
	if (k >= KEY_F1 && k <= KEY_F12) return RETROK_F1 + (k - KEY_F1);
	switch (k) {
	case KEY_SPACE: return RETROK_SPACE;
	case KEY_ENTER: case KEY_KP_ENTER: return RETROK_RETURN;
	case KEY_ESCAPE: return RETROK_ESCAPE;
	case KEY_BACKSPACE: return RETROK_BACKSPACE;
	case KEY_TAB: return RETROK_TAB;
	case KEY_UP: return RETROK_UP;
	case KEY_DOWN: return RETROK_DOWN;
	case KEY_LEFT: return RETROK_LEFT;
	case KEY_RIGHT: return RETROK_RIGHT;
	case KEY_SHIFT: return RETROK_LSHIFT;
	case KEY_CTRL: return RETROK_LCTRL;
	case KEY_ALT: return RETROK_LALT;
	case KEY_COMMA: return RETROK_COMMA;
	case KEY_PERIOD: return RETROK_PERIOD;
	case KEY_SLASH: return RETROK_SLASH;
	case KEY_MINUS: return RETROK_MINUS;
	case KEY_EQUAL: return RETROK_EQUALS;
	case KEY_SEMICOLON: return RETROK_SEMICOLON;
	case KEY_APOSTROPHE: return RETROK_QUOTE;
	case KEY_HOME: return RETROK_HOME;
	case KEY_INSERT: return RETROK_INSERT;
	case KEY_DELETE: return RETROK_DELETE;
	case KEY_BRACKETLEFT: return RETROK_LEFTBRACKET;
	case KEY_BRACKETRIGHT: return RETROK_RIGHTBRACKET;
	case KEY_BACKSLASH: return RETROK_BACKSLASH;
	case KEY_QUOTELEFT: return RETROK_BACKQUOTE;
	case KEY_CAPSLOCK: return RETROK_CAPSLOCK;
	case KEY_PAGEUP: return RETROK_PAGEUP;
	case KEY_PAGEDOWN: return RETROK_PAGEDOWN;
	default: return RETROK_UNKNOWN;
	}
}

} // namespace

MsxCore::MsxCore() {}
MsxCore::~MsxCore() { stop(); }

#define LOAD(name) api.name = reinterpret_cast<decltype(api.name)>(dlsym(handle, "retro_" #name)); \
	if (!api.name) { report_error("missing retro_" #name); return false; }

bool MsxCore::start(const String& core_path, const String& content,
                    const String& system_dir, const String& save_dir) {
	start_async(core_path, content, system_dir, save_dir);
	EmuThread::get().run([] {});
	return loaded;
}

void MsxCore::start_async(const String& core_path, const String& content,
                          const String& system_dir, const String& save_dir) {
	if (starting || loaded) { report_error("this core is already started"); return; }
	used = true;
	starting = true;
	system_dir_c = system_dir.utf8();
	save_dir_c = save_dir.utf8();
	EmuThread::get().post([this, core_path, content] {
		do_start(core_path, content);
		starting = false;
	});
}

bool MsxCore::do_start(const String& core_path, const String& content) {
	if (g_core) { report_error("a core is already running"); return false; }
	handle = dlopen(core_path.utf8().get_data(), RTLD_NOW | RTLD_LOCAL);
	if (!handle) { report_error(String("dlopen ") + core_path + ": " + dlerror()); return false; }
	LOAD(set_environment) LOAD(set_video_refresh) LOAD(set_audio_sample)
	LOAD(set_audio_sample_batch) LOAD(set_input_poll) LOAD(set_input_state)
	LOAD(set_controller_port_device)
	LOAD(init) LOAD(deinit) LOAD(load_game) LOAD(unload_game) LOAD(run) LOAD(reset)
	LOAD(get_system_av_info) LOAD(serialize_size) LOAD(serialize) LOAD(unserialize)

	api.omnimsx_command = reinterpret_cast<decltype(api.omnimsx_command)>(dlsym(handle, "retro_omnimsx_command"));

	g_core = this;
	if (!crash_file.is_empty()) {
#ifdef _WIN32
		g_crash_fd = _open(crash_file.utf8().get_data(), _O_WRONLY | _O_CREAT | _O_TRUNC, 0644);
#else
		g_crash_fd = open(crash_file.utf8().get_data(), O_WRONLY | O_CREAT | O_TRUNC, 0644);
#endif
		install_crash_handler();
		install_hang_watch();
		crash_write(("core: " + core_path + "\n").utf8().get_data());
	}
	content_c = content.utf8();
	api.set_environment(env_tramp);
	api.set_video_refresh(video_tramp);
	api.set_audio_sample(audio_tramp);
	api.set_audio_sample_batch(audio_batch_tramp);
	api.set_input_poll(poll_tramp);
	api.set_input_state(input_tramp);
	{ Busy busy("retro_init"); api.init(); }

	retro_game_info info{};
	info.path = content.is_empty() ? nullptr : content_c.get_data();
	bool started;
	{
		Busy busy("retro_load_game", 30);
		started = api.load_game(content.is_empty() ? nullptr : &info);
	}
	if (!started) {
		report_error("retro_load_game failed");
		api.deinit();
		g_core = nullptr;
		return false;
	}
	retro_system_av_info av{};
	api.get_system_av_info(&av);
	fps = av.timing.fps;
	sample_rate = av.timing.sample_rate;
	loaded = true;
	return true;
}

void MsxCore::set_crash_file(const String& path) { crash_file = path; }

// A line in the crash record, such as "*** backgrounded": the app tells
// a process the system ended while in the background from a crash.
void MsxCore::note(const String& text) {
	if (g_crash_fd >= 0) {
		crash_write(text.utf8().get_data());
		crash_write("\n");
	}
}

void MsxCore::stop() {
	if (!used) return;
	EmuThread& emu = EmuThread::get();
	emu.halt();
	emu.run([this] { do_stop(); });
	used = false;
	job_given = false;
	set_audio_playback(Ref<AudioStreamGeneratorPlayback>());
}

void MsxCore::do_stop() {
	if (loaded) { Busy busy("retro_unload_game"); api.unload_game(); api.deinit(); loaded = false; }
	keyboard_cb = nullptr;
	pad_state = 0;
	mouse_buttons = 0;
	{
		std::lock_guard<std::mutex> lock(mouse_mutex);
		mouse_dx = mouse_dy = 0.0;
	}
	turbos.clear();
	turbo_pads = 0;
	// The core stays loaded for the life of the process: openMSX's Tcl
	// points the C library's environment at its own copy, and threads or
	// handlers may outlive the game; after an unload the next getenv()
	// (Tcl's on the next start, or anyone's) would read freed memory.
	// Loading it again later only takes another reference.
	handle = nullptr;
	if (g_core == this) g_core = nullptr;
	if (g_crash_fd >= 0) {
		crash_write("*** clean stop\n");
		close(g_crash_fd);
		g_crash_fd = -1;
	}
}

void MsxCore::do_frame() {
	if (!loaded) return;
	Busy busy("retro_run");
	turbo_frame();
	api.run();
}

// Fast forward: drawing the frames nobody gets to see is about half the work.
// The last two are drawn, not one, because the core decides at a frame's
// start and that can be at the end of the run before.
void MsxCore::do_frames(int count) {
	for (int i = 0; i < count; ++i) {
		video_wanted = i >= count - 2;
		do_frame();
	}
	video_wanted = true;
}

using SteadyClock = std::chrono::steady_clock;
static int64_t us_since(SteadyClock::time_point t0) {
	return std::chrono::duration_cast<std::chrono::microseconds>(SteadyClock::now() - t0).count();
}

void MsxCore::do_play_frame() {
	const auto t0 = SteadyClock::now();
	recording = Recorder::get().is_on();
	do_frame();
	if (recording) Recorder::get().frame_done(fps);
	recording = false;
	const int64_t us = us_since(t0);
	++frames_played;
	++perf_count;
	perf_sum += us;
	if (us > perf_worst) perf_worst = us;
	if (us > 1000000.0 / fps) ++perf_slow;
	usual_us = usual_us == 0 ? us : (usual_us * 7 + us) / 8;
}

void MsxCore::advance(double seconds) {
	if (!loaded) return;
	EmuThread& emu = EmuThread::get();
	emu.play([this] { do_play_frame(); });
	// Where a frame is quick, wait for it: it is on the screen now instead of
	// one screen frame later. Where it is not, touch and menus come first.
	const int64_t patience = usual_us < 5000 ? 6000 : 0;
	emu.advance(seconds, fps, std::chrono::microseconds(patience));
}

void MsxCore::halt() { if (used) EmuThread::get().halt(); }

void MsxCore::run_frame() {
	if (!loaded) return;
	halt();
	EmuThread::get().run([this] { do_frame(); });
	update_texture();
}

void MsxCore::run_frames(int count) {
	if (!loaded) return;
	halt();
	EmuThread::get().run([this, count] { do_frames(count); });
	update_texture();
}

void MsxCore::start_job(const String& tcl, int frames, int64_t budget_us) {
	if (!loaded || job_given) return;
	job_given = true;
	job_done = false;
	halt();
	EmuThread::get().post([this, cmd = std::string(tcl.utf8().get_data()), frames, budget_us] {
		constexpr int BATCH = 8;  // frames of which the last are drawn
		const auto t0 = SteadyClock::now();
		job = Job();
		job.ok = cmd.empty() || do_command(cmd, job.result);
		while (job.ok && job.frames < frames) {
			const int n = std::min(frames - job.frames, BATCH);
			do_frames(n);
			job.frames += n;
			if (us_since(t0) > budget_us) break;
		}
		job.ms = us_since(t0) / 1000.0;
		job_done = true;
	});
}

Dictionary MsxCore::take_job() {
	Dictionary d;
	if (!job_given || !job_done) return d;
	job_given = false;
	d["ok"] = job.ok;
	d["result"] = String::utf8(job.result.c_str());
	d["frames"] = job.frames;
	d["ms"] = job.ms;
	return d;
}

Dictionary MsxCore::wait_job() {
	if (job_given) EmuThread::get().run([] {});
	return take_job();
}

Dictionary MsxCore::get_perf() const {
	Dictionary d;
	d["count"] = perf_count.load();
	d["sum_us"] = perf_sum.load();
	d["worst_us"] = perf_worst.load();
	d["slow"] = perf_slow.load();
	return d;
}

void MsxCore::reset_perf() { perf_count = 0; perf_sum = 0; perf_worst = 0; perf_slow = 0; }

PackedStringArray MsxCore::get_log() const {
	PackedStringArray out;
	std::lock_guard lock(g_log_mutex);
	for (const auto& line : g_log) out.push_back(String::utf8(line.c_str()));
	return out;
}
void MsxCore::reset() {
	if (loaded) EmuThread::get().run([] { Busy busy("retro_reset"); api.reset(); });
}
void MsxCore::set_option(const String& key, const String& value) { options[key] = value; }
void MsxCore::clear_options() { options.clear(); }

bool MsxCore::do_command(const std::string& tcl, std::string& result) {
	if (!loaded) { result = "no core running"; return false; }
	if (!api.omnimsx_command) { result = "this core has no command channel"; return false; }
	Busy busy("retro_omnimsx_command");
	bool ok = false;
	const char* r = api.omnimsx_command(tcl.c_str(), &ok);
	result = r ? r : "";
	return ok;
}

Dictionary MsxCore::command(const String& tcl) {
	bool ok = false;
	std::string result = "no core running";
	if (loaded) {
		const std::string text = tcl.utf8().get_data();
		EmuThread::get().run([&] { ok = do_command(text, result); });
	}
	Dictionary out;
	out["ok"] = ok;
	out["result"] = String::utf8(result.c_str());
	return out;
}

bool MsxCore::can_record() const { return Recorder::available(); }

bool MsxCore::start_recording(const String& path) {
	return loaded && Recorder::available()
		&& Recorder::get().begin(path.utf8().get_data(), fps, (int)std::lround(sample_rate.load()));
}

void MsxCore::fail_recording(const String& why) { Recorder::get().fail(why.utf8().get_data()); }

Dictionary MsxCore::stop_recording(int timeout_ms) {
	const Recorder::Result r = Recorder::get().finish(timeout_ms);
	Dictionary d;
	d["ok"] = r.ok;
	d["error"] = String::utf8(r.error.c_str());
	d["seconds"] = r.seconds;
	d["frames"] = r.frames;
	d["dropped"] = r.dropped;
	return d;
}

Dictionary MsxCore::get_recording() const {
	Dictionary d;
	d["on"] = Recorder::get().is_on();
	d["seconds"] = Recorder::get().seconds();
	d["dropped"] = Recorder::get().dropped();
	return d;
}

double MsxCore::get_fps() const { return fps; }
double MsxCore::get_sample_rate() const { return sample_rate; }

Dictionary MsxCore::get_audio_stats() const {
	Dictionary d;
	d["sample_rate"] = sample_rate.load();
	d["frames_in"] = audio_in.load();
	d["frames_pushed"] = audio_pushed.load();
	d["frames_dropped"] = audio_dropped.load();
	d["peak"] = audio_peak.load();
	d["has_playback"] = playback.is_valid();
	return d;
}

PackedByteArray MsxCore::save_state() {
	PackedByteArray out;
	if (!loaded) return out;
	EmuThread::get().run([&] {
		out.resize(api.serialize_size());
		Busy busy("retro_serialize");
		if (!api.serialize(out.ptrw(), out.size())) out.resize(0);
	});
	return out;
}

bool MsxCore::load_state(const PackedByteArray& data) {
	if (!loaded || !data.size()) return false;
	bool ok = false;
	EmuThread::get().run([&] {
		Busy busy("retro_unserialize");
		ok = api.unserialize(data.ptr(), data.size());
	});
	return ok;
}

void MsxCore::key_event(int k, bool pressed) {
	if (!loaded) return;
	unsigned rk = to_retrok(k);
	if (rk == RETROK_UNKNOWN) return;
	uint32_t ch = (rk < 128) ? rk : 0;
	EmuThread::get().post([this, rk, ch, pressed] {
		if (keyboard_cb) reinterpret_cast<retro_keyboard_event_t>(keyboard_cb)(pressed, rk, ch, 0);
	});
}

void MsxCore::set_pad(int button, bool pressed) {
	if (button < 0 || button > 15) return;
	if (pressed) pad_state |= (1u << button); else pad_state &= ~(1u << button);
}

void MsxCore::move_mouse(double dx, double dy) {
	std::lock_guard<std::mutex> lock(mouse_mutex);
	mouse_dx += dx;
	mouse_dy += dy;
}

void MsxCore::set_mouse_button(int button, bool pressed) {
	if (button < 0 || button > 1) return;
	if (pressed) mouse_buttons |= (1u << button); else mouse_buttons &= ~(1u << button);
}

void MsxCore::set_turbo(int code, bool is_key, int half_frames) {
	if (!loaded) return;
	int id = code;
	if (is_key) {
		unsigned rk = to_retrok(code);
		if (rk == RETROK_UNKNOWN) return;
		id = TURBO_KEY + (int)rk;
	} else if (code < 0 || code > 15) {
		return;
	}
	EmuThread::get().post([this, id, half_frames] {
		auto it = turbos.find(id);
		if (half_frames > 0) {
			turbos[id].half = half_frames;
		} else if (it != turbos.end()) {
			if (it->second.down) turbo_press(id, false);
			turbos.erase(it);
		}
	});
}

void MsxCore::turbo_press(int id, bool down) {
	if (id < TURBO_KEY) {
		if (down) turbo_pads |= 1u << id; else turbo_pads &= ~(1u << id);
	} else if (keyboard_cb) {
		unsigned rk = unsigned(id - TURBO_KEY);
		reinterpret_cast<retro_keyboard_event_t>(keyboard_cb)(down, rk, rk < 128 ? rk : 0, 0);
	}
}

// before each MSX frame
void MsxCore::turbo_frame() {
	for (auto& [id, t] : turbos) {
		const bool down = (t.count++ / t.half) % 2 == 0;
		if (down != t.down) turbo_press(id, down);
		t.down = down;
	}
}

void MsxCore::set_port_device(int port, int device) {
	if (!loaded) return;
	EmuThread::get().post([port, device] {
		api.set_controller_port_device((unsigned)port, (unsigned)device);
	});
}

bool MsxCore::on_environment(unsigned cmd, void* data) {
	switch (cmd) {
	case RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY:
		*static_cast<const char**>(data) = system_dir_c.get_data(); return true;
	case RETRO_ENVIRONMENT_GET_SAVE_DIRECTORY:
		*static_cast<const char**>(data) = save_dir_c.get_data(); return true;
	case RETRO_ENVIRONMENT_SET_PIXEL_FORMAT:
		return *static_cast<retro_pixel_format*>(data) == RETRO_PIXEL_FORMAT_XRGB8888;
	case RETRO_ENVIRONMENT_GET_LOG_INTERFACE:
		static_cast<retro_log_callback*>(data)->log = log_tramp; return true;
	case RETRO_ENVIRONMENT_SET_KEYBOARD_CALLBACK:
		keyboard_cb = reinterpret_cast<void*>(static_cast<retro_keyboard_callback*>(data)->callback);
		return true;
	case RETRO_ENVIRONMENT_GET_VARIABLE: {       // unset: the core's default
		auto* var = static_cast<retro_variable*>(data);
		String key = String::utf8(var->key);
		if (!options.has(key)) { var->value = nullptr; return false; }
		option_value = String(options[key]).utf8();
		var->value = option_value.get_data();
		return true;
	}
	case RETRO_ENVIRONMENT_GET_VARIABLE_UPDATE:
		*static_cast<bool*>(data) = false; return true;
	case RETRO_ENVIRONMENT_GET_AUDIO_VIDEO_ENABLE:   // bit 0 video, bit 1 audio
		*static_cast<int*>(data) = video_wanted ? 3 : 2; return true;
	case RETRO_ENVIRONMENT_SET_SYSTEM_AV_INFO: {
		auto* av = static_cast<retro_system_av_info*>(data);
		fps = av->timing.fps; sample_rate = av->timing.sample_rate; return true;
	}
	case RETRO_ENVIRONMENT_SET_GEOMETRY:
	case RETRO_ENVIRONMENT_SET_INPUT_DESCRIPTORS:
	case RETRO_ENVIRONMENT_SET_CONTROLLER_INFO:
	case RETRO_ENVIRONMENT_SET_MESSAGE:
		return true;
	case RETRO_ENVIRONMENT_SET_HW_RENDER:       // software output only
		remember("[W] core asked for hardware rendering (refused)");
		return false;
	default:
		return false;
	}
}

void MsxCore::on_video(const void* data, unsigned w, unsigned h, size_t pitch) {
	if (!data) return;  // dupe frame
	work.w = (int)w;
	work.h = (int)h;
	work.pixels.resize(size_t(w) * h * 4);
	uint8_t* dst = work.pixels.data();
	for (unsigned y = 0; y < h; ++y) {
		const uint32_t* src = reinterpret_cast<const uint32_t*>(static_cast<const uint8_t*>(data) + y * pitch);
		for (unsigned x = 0; x < w; ++x) {
			uint32_t p = src[x];
			*dst++ = (p >> 16) & 0xff; *dst++ = (p >> 8) & 0xff; *dst++ = p & 0xff; *dst++ = 0xff;
		}
	}
	if (recording) Recorder::get().picture(work.pixels, work.w, work.h);
	std::lock_guard lock(frame_mutex);
	std::swap(work, ready);
	ready_new = true;
}

bool MsxCore::update_texture() {
	{
		std::lock_guard lock(frame_mutex);
		if (!ready_new) return false;
		std::swap(ready, front);
		ready_new = false;
	}
	const bool resized = image.is_null() || front.w != shown_w || front.h != shown_h;
	if (resized) {
		image = Image::create_empty(front.w, front.h, false, Image::FORMAT_RGBA8);
		shown_w = front.w;
		shown_h = front.h;
	}
	memcpy(image->ptrw(), front.pixels.data(), front.pixels.size());
	if (texture.is_null()) texture = ImageTexture::create_from_image(image);
	else if (resized) texture->set_image(image);
	else texture->update(image);
	return true;
}

void MsxCore::set_audio_playback(const Ref<AudioStreamGeneratorPlayback>& p) {
	std::lock_guard lock(audio_mutex);
	playback = p;
}

size_t MsxCore::on_audio(const int16_t* data, size_t frames) {
	audio_in += (int64_t)frames;
	if (recording) Recorder::get().sound(data, frames);
	for (size_t i = 0; i < 2 * frames; ++i) {
		int v = data[i] < 0 ? -(int)data[i] : data[i];
		if (v > audio_peak) audio_peak = v;
	}
	std::lock_guard lock(audio_mutex);
	if (playback.is_null()) { audio_dropped += (int64_t)frames; return frames; }
	int n = (int)frames;
	int room = playback->get_frames_available();
	if (n > room) n = room;  // drop what doesn't fit
	audio_dropped += (int64_t)frames - (n > 0 ? n : 0);
	if (n <= 0) return frames;
	audio_pushed += n;
	audio_buf.resize(n);
	Vector2* out = audio_buf.ptrw();
	for (int i = 0; i < n; ++i)
		out[i] = Vector2(data[2 * i] / 32768.0f, data[2 * i + 1] / 32768.0f);
	playback->push_buffer(audio_buf);
	return frames;
}

int16_t MsxCore::on_input(unsigned port, unsigned device, unsigned, unsigned id) {
	if (port != 0) return 0;
	if (device == RETRO_DEVICE_MOUSE) {
		switch (id) {
		case RETRO_DEVICE_ID_MOUSE_X:
		case RETRO_DEVICE_ID_MOUSE_Y: {
			// whole dots; the rest waits for the next frame
			std::lock_guard<std::mutex> lock(mouse_mutex);
			double& d = (id == RETRO_DEVICE_ID_MOUSE_X) ? mouse_dx : mouse_dy;
			const int whole = std::clamp(int(d), -32767, 32767);
			d -= whole;
			return (int16_t)whole;
		}
		case RETRO_DEVICE_ID_MOUSE_LEFT: return mouse_buttons & 1;
		case RETRO_DEVICE_ID_MOUSE_RIGHT: return (mouse_buttons >> 1) & 1;
		}
		return 0;
	}
	if (device != RETRO_DEVICE_JOYPAD) return 0;
	const uint32_t held = pad_state | turbo_pads;
	if (id == RETRO_DEVICE_ID_JOYPAD_MASK) return (int16_t)held;
	return (held >> id) & 1;
}

void MsxCore::_bind_methods() {
	ClassDB::bind_method(D_METHOD("start", "core_path", "content", "system_dir", "save_dir"), &MsxCore::start);
	ClassDB::bind_method(D_METHOD("start_async", "core_path", "content", "system_dir", "save_dir"), &MsxCore::start_async);
	ClassDB::bind_method(D_METHOD("is_starting"), &MsxCore::is_starting);
	ClassDB::bind_method(D_METHOD("is_running"), &MsxCore::is_running);
	ClassDB::bind_method(D_METHOD("stop"), &MsxCore::stop);
	ClassDB::bind_method(D_METHOD("advance", "seconds"), &MsxCore::advance);
	ClassDB::bind_method(D_METHOD("halt"), &MsxCore::halt);
	ClassDB::bind_method(D_METHOD("update_texture"), &MsxCore::update_texture);
	ClassDB::bind_method(D_METHOD("start_job", "tcl", "frames", "budget_us"), &MsxCore::start_job);
	ClassDB::bind_method(D_METHOD("take_job"), &MsxCore::take_job);
	ClassDB::bind_method(D_METHOD("wait_job"), &MsxCore::wait_job);
	ClassDB::bind_method(D_METHOD("get_perf"), &MsxCore::get_perf);
	ClassDB::bind_method(D_METHOD("reset_perf"), &MsxCore::reset_perf);
	ClassDB::bind_method(D_METHOD("get_frame_count"), &MsxCore::get_frame_count);
	ClassDB::bind_method(D_METHOD("run_frame"), &MsxCore::run_frame);
	ClassDB::bind_method(D_METHOD("run_frames", "count"), &MsxCore::run_frames);
	ClassDB::bind_method(D_METHOD("reset"), &MsxCore::reset);
	ClassDB::bind_method(D_METHOD("command", "tcl"), &MsxCore::command);
	ClassDB::bind_method(D_METHOD("set_option", "key", "value"), &MsxCore::set_option);
	ClassDB::bind_method(D_METHOD("clear_options"), &MsxCore::clear_options);
	ClassDB::bind_method(D_METHOD("get_texture"), &MsxCore::get_texture);
	ClassDB::bind_method(D_METHOD("set_audio_playback", "playback"), &MsxCore::set_audio_playback);
	ClassDB::bind_method(D_METHOD("can_record"), &MsxCore::can_record);
	ClassDB::bind_method(D_METHOD("start_recording", "path"), &MsxCore::start_recording);
	ClassDB::bind_method(D_METHOD("fail_recording", "why"), &MsxCore::fail_recording);
	ClassDB::bind_method(D_METHOD("stop_recording", "timeout_ms"), &MsxCore::stop_recording);
	ClassDB::bind_method(D_METHOD("get_recording"), &MsxCore::get_recording);
	ClassDB::bind_method(D_METHOD("get_fps"), &MsxCore::get_fps);
	ClassDB::bind_method(D_METHOD("get_sample_rate"), &MsxCore::get_sample_rate);
	ClassDB::bind_method(D_METHOD("get_audio_stats"), &MsxCore::get_audio_stats);
	ClassDB::bind_method(D_METHOD("key_event", "godot_keycode", "pressed"), &MsxCore::key_event);
	ClassDB::bind_method(D_METHOD("set_pad", "button", "pressed"), &MsxCore::set_pad);
	ClassDB::bind_method(D_METHOD("set_turbo", "code", "is_key", "half_frames"), &MsxCore::set_turbo);
	ClassDB::bind_method(D_METHOD("set_port_device", "port", "device"), &MsxCore::set_port_device);
	ClassDB::bind_method(D_METHOD("move_mouse", "dx", "dy"), &MsxCore::move_mouse);
	ClassDB::bind_method(D_METHOD("set_mouse_button", "button", "pressed"), &MsxCore::set_mouse_button);
	ClassDB::bind_method(D_METHOD("save_state"), &MsxCore::save_state);
	ClassDB::bind_method(D_METHOD("load_state", "data"), &MsxCore::load_state);
	ClassDB::bind_method(D_METHOD("get_frame_size"), &MsxCore::get_frame_size);
	ClassDB::bind_method(D_METHOD("get_log"), &MsxCore::get_log);
	ClassDB::bind_method(D_METHOD("set_crash_file", "path"), &MsxCore::set_crash_file);
	ClassDB::bind_method(D_METHOD("note", "text"), &MsxCore::note);
}
