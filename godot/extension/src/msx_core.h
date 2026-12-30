// OmniMSX Godot host spike: a minimal libretro frontend as a Godot node.
// It loads the openMSX libretro core (software video output), hands frames
// to an ImageTexture, audio to an AudioStreamGenerator and keys to the core.
//
// The core runs on a thread of its own (emu_thread.h). Everything public is
// called from Godot's main thread; what needs the core's answer waits for
// it, keys, the pad and advance() do not.
#pragma once

#include <atomic>
#include <map>
#include <cstdint>
#include <mutex>
#include <string>
#include <vector>

#include <godot_cpp/classes/node.hpp>
#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/image_texture.hpp>
#include <godot_cpp/classes/audio_stream_generator_playback.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>

namespace godot {

class MsxCore : public Node {
	GDCLASS(MsxCore, Node)

public:
	MsxCore();
	~MsxCore();

	// core_path: openmsx_libretro.so; content: ROM/disk path or "" (C-BIOS)
	bool start(const String& core_path, const String& content,
	           const String& system_dir, const String& save_dir);
	// the same without waiting (a first start unpacks files for seconds):
	// ask is_starting(), then is_running()
	void start_async(const String& core_path, const String& content,
	                 const String& system_dir, const String& save_dir);
	bool is_starting() const { return starting; }
	bool is_running() const { return loaded; }
	void stop();
	// playing: called once per screen frame with the time since the last one
	void advance(double seconds);
	void halt();                            // paused: no frames of its own
	bool update_texture();                  // the newest picture, if there is a new one
	// by hand, waited for; these halt() first
	void run_frame();                       // one emulated frame
	void run_frames(int count);             // several, only the last ones drawn
	// A command and then up to `frames` frames, only the last ones drawn, no
	// further than budget_us: without waiting. One at a time; take_job()
	// returns {} until it is done, then {ok, result, frames, ms}.
	void start_job(const String& tcl, int frames, int64_t budget_us);
	Dictionary take_job();
	Dictionary wait_job();
	// how long frames took while playing: {count, sum_us, worst_us, slow}
	Dictionary get_perf() const;
	void reset_perf();
	int64_t get_frame_count() const { return frames_played; }
	Ref<ImageTexture> get_texture() const { return texture; }
	void set_audio_playback(const Ref<AudioStreamGeneratorPlayback>& p);
	// 녹화: the frames and the sound of play, into an MP4 (recorder.h). Not
	// what run_frame(s) and start_job make. On Android the app starts
	// OmniRecorder right after start_recording().
	bool can_record() const;
	bool start_recording(const String& path);
	void fail_recording(const String& why);
	Dictionary stop_recording(int timeout_ms);  // waits: {ok, error, seconds, frames, dropped}
	Dictionary get_recording() const;           // {on, seconds, dropped}
	double get_fps() const;
	double get_sample_rate() const;
	Dictionary get_audio_stats() const;
	void key_event(int godot_keycode, bool pressed);
	void set_pad(int button, bool pressed);  // RETRO_DEVICE_ID_JOYPAD_*
	// Autofire, counted in MSX frames: half_frames pressed, as many let go,
	// starting pressed; 0 = stop. code: a pad button, or a Godot key.
	void set_turbo(int code, bool is_key, int half_frames);
	// what is in an MSX joystick port (retro_set_controller_port_device)
	void set_port_device(int port, int device);
	// the MSX mouse, when that is in port 1: motion in MSX dots since the
	// last call, and its two buttons (0 left, 1 right)
	void move_mouse(double dx, double dy);
	void set_mouse_button(int button, bool pressed);
	PackedStringArray get_log() const;
	void set_crash_file(const String& path);
	void note(const String& text);  // log + crash record, before start()       // the core's last log lines
	PackedByteArray save_state();
	bool load_state(const PackedByteArray& data);
	void reset();
	// Tcl command inside openMSX (retro_omnimsx_command): {ok, result}
	Dictionary command(const String& tcl);
	// libretro core options (openmsx_machine, openmsx_ext1..10, ...), read
	// by the core at start; set them before start()
	void set_option(const String& key, const String& value);
	void clear_options();
	Vector2i get_frame_size() const { return Vector2i(shown_w, shown_h); }

	// callbacks (called from the static trampolines, on the core's thread)
	bool on_environment(unsigned cmd, void* data);
	void on_video(const void* data, unsigned w, unsigned h, size_t pitch);
	size_t on_audio(const int16_t* data, size_t frames);
	int16_t on_input(unsigned port, unsigned device, unsigned index, unsigned id);

protected:
	static void _bind_methods();

private:
	bool recording = false;  // this frame goes to the recorder; the core's thread only
	// on the core's thread
	bool do_start(const String& core_path, const String& content);
	void do_stop();
	void do_frame();
	void do_frames(int count);
	void do_play_frame();
	bool do_command(const std::string& tcl, std::string& result);

	void* handle = nullptr;
	bool used = false;  // start() was called: there is something to stop
	std::atomic<bool> loaded{false}, starting{false};
	CharString system_dir_c, save_dir_c, content_c;
	Dictionary options;       // not touched by the app while starting
	CharString option_value;  // keeps the value the core was handed alive
	String crash_file;
	std::atomic<double> fps{60.0}, sample_rate{44100.0};

	// the picture: the core's thread fills `work` and swaps it with `ready`,
	// the main thread swaps that with `front` and hands it to Godot
	struct Frame { std::vector<uint8_t> pixels; int w = 0, h = 0; };
	Frame work, ready, front;
	bool ready_new = false;
	std::mutex frame_mutex;
	int shown_w = 0, shown_h = 0;
	Ref<Image> image;
	Ref<ImageTexture> texture;
	bool video_wanted = true;

	std::mutex audio_mutex;  // playback
	Ref<AudioStreamGeneratorPlayback> playback;
	PackedVector2Array audio_buf;
	// sound reaching the frontend: frames from the core, frames that went
	// into Godot's buffer, frames dropped (buffer full), loudest sample
	std::atomic<int64_t> audio_in{0}, audio_pushed{0}, audio_dropped{0};
	std::atomic<int> audio_peak{0};

	std::atomic<uint32_t> pad_state{0};
	std::atomic<uint32_t> mouse_buttons{0};
	std::mutex mouse_mutex;
	double mouse_dx = 0.0, mouse_dy = 0.0;  // not fetched by the core yet
	// on the core's thread: pad buttons, and keys from TURBO_KEY + RETROK_*
	static constexpr int TURBO_KEY = 0x1000;
	struct Turbo { int half = 0; int count = 0; bool down = false; };
	std::map<int, Turbo> turbos;
	uint32_t turbo_pads = 0;
	void turbo_press(int id, bool down);
	void turbo_frame();
	void* keyboard_cb = nullptr;  // retro_keyboard_event_t

	std::atomic<int64_t> frames_played{0}, perf_count{0}, perf_sum{0}, perf_worst{0}, perf_slow{0};
	std::atomic<int64_t> usual_us{0};  // a frame's time, lately

	struct Job { bool ok = false; std::string result; int frames = 0; double ms = 0.0; };
	Job job;
	bool job_given = false;
	std::atomic<bool> job_done{false};
};

} // namespace godot
