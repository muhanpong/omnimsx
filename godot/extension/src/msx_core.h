// OmniMSX Godot host spike: a minimal libretro frontend as a Godot node.
// It loads the openMSX libretro core (software video output), hands frames
// to an ImageTexture, audio to an AudioStreamGenerator and keys to the core.
#pragma once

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
	void stop();
	void run_frame();                       // one emulated frame
	void run_frames(int count);             // several, only the last ones drawn
	Ref<ImageTexture> get_texture() const { return texture; }
	void set_audio_playback(const Ref<AudioStreamGeneratorPlayback>& p) { playback = p; }
	double get_fps() const;
	double get_sample_rate() const;
	Dictionary get_audio_stats() const;
	void key_event(int godot_keycode, bool pressed);
	void set_pad(int button, bool pressed);  // RETRO_DEVICE_ID_JOYPAD_*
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
	Vector2i get_frame_size() const { return Vector2i(frame_w, frame_h); }

	// callbacks (called from the static trampolines)
	bool on_environment(unsigned cmd, void* data);
	void on_video(const void* data, unsigned w, unsigned h, size_t pitch);
	size_t on_audio(const int16_t* data, size_t frames);
	int16_t on_input(unsigned port, unsigned device, unsigned index, unsigned id);

protected:
	static void _bind_methods();

private:
	void* handle = nullptr;
	bool loaded = false;
	CharString system_dir_c, save_dir_c, content_c;
	int frame_w = 0, frame_h = 0;
	PackedByteArray pixels;
	Ref<Image> image;
	Ref<ImageTexture> texture;
	Ref<AudioStreamGeneratorPlayback> playback;
	PackedVector2Array audio_buf;
	// sound reaching the frontend: frames from the core, frames that went
	// into Godot's buffer, frames dropped (buffer full), loudest sample
	int64_t audio_in = 0, audio_pushed = 0, audio_dropped = 0;
	int audio_peak = 0;
	uint32_t pad_state = 0;
	bool video_wanted = true;
	void* keyboard_cb = nullptr;  // retro_keyboard_event_t
	double fps = 60.0, sample_rate = 44100.0;
	Dictionary options;
	CharString option_value;  // keeps the value the core was handed alive
	String crash_file;
};

} // namespace godot
