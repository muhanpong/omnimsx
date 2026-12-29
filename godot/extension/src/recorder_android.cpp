// Android: OmniRecorder.java runs the phone's encoder on a thread of its own
// and fetches frames and sound from here. It loads this library a second time
// by System.loadLibrary, which is how Java finds these functions.
// Without FFmpeg elsewhere there is no encoder (iOS for now).
#include "recorder.h"

#ifdef __ANDROID__
#include <jni.h>

#include <algorithm>
#include <cstring>

namespace {
Recorder::Item g_item;       // the one being encoded, the encoder's thread only
size_t g_sent = 0;           // of its sound, in shorts
}

bool Recorder::available() { return true; }
void Recorder::start_encoder(const std::string&) {}   // the app starts OmniRecorder

extern "C" {

// Recorder::Item::Kind; info: {time in microseconds, sound bytes}
JNIEXPORT jint JNICALL Java_io_github_muhanpong_omnimsx_godot_OmniRecorder_nativeTake(
		JNIEnv* env, jclass, jint timeout_ms, jlongArray info) {
	g_item = Recorder::get().take(timeout_ms);
	g_sent = 0;
	const jlong values[2] = {g_item.pts_us, jlong(g_item.pcm.size() * 2)};
	env->SetLongArrayRegion(info, 0, 2, values);
	return g_item.kind;
}

JNIEXPORT jboolean JNICALL Java_io_github_muhanpong_omnimsx_godot_OmniRecorder_nativePicture(
		JNIEnv* env, jclass, jint width, jint height,
		jobject y, jint y_row, jint y_pixel, jobject u, jobject v, jint uv_row, jint uv_pixel) {
	Recorder::Planes to{};
	to.y = static_cast<uint8_t*>(env->GetDirectBufferAddress(y));
	to.u = static_cast<uint8_t*>(env->GetDirectBufferAddress(u));
	to.v = static_cast<uint8_t*>(env->GetDirectBufferAddress(v));
	to.y_row = y_row;
	to.uv_row = uv_row;
	to.y_pixel = y_pixel;
	to.uv_pixel = uv_pixel;
	if (!to.y || !to.u || !to.v) return JNI_FALSE;
	// no byte past the end, whatever the encoder says about its rows
	const auto fits = [&](jobject b, int64_t row, int64_t pixel, int64_t w, int64_t h) {
		return (h - 1) * row + (w - 1) * pixel < env->GetDirectBufferCapacity(b);
	};
	if (!fits(y, y_row, y_pixel, width, height) || !fits(u, uv_row, uv_pixel, width / 2, height / 2)
			|| !fits(v, uv_row, uv_pixel, width / 2, height / 2)) return JNI_FALSE;
	Recorder::draw(g_item, to, width, height);
	return JNI_TRUE;
}

// as much of the sound as fits; bytes written, 0 = all of it is out
JNIEXPORT jint JNICALL Java_io_github_muhanpong_omnimsx_godot_OmniRecorder_nativeSound(
		JNIEnv* env, jclass, jobject buffer) {
	auto* to = static_cast<uint8_t*>(env->GetDirectBufferAddress(buffer));
	if (!to) return 0;
	const size_t room = size_t(env->GetDirectBufferCapacity(buffer)) / 4 * 2;   // whole stereo samples
	const size_t n = std::min(room, g_item.pcm.size() - g_sent);
	memcpy(to, g_item.pcm.data() + g_sent, n * 2);
	g_sent += n;
	return jint(n * 2);
}

JNIEXPORT void JNICALL Java_io_github_muhanpong_omnimsx_godot_OmniRecorder_nativeDone(
		JNIEnv* env, jclass, jstring error) {
	const char* text = env->GetStringUTFChars(error, nullptr);
	Recorder::get().done(text ? text : "unknown");
	if (text) env->ReleaseStringUTFChars(error, text);
}

}
#elif !defined(OMNIMSX_FFMPEG)
bool Recorder::available() { return false; }
void Recorder::start_encoder(const std::string&) { done("this build has no encoder"); }
#endif
