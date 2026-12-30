#!/usr/bin/env python3
"""Looks into the videos of OMNIMSX_TOUR=record (needs ffmpeg, ffprobe).
   check-recording.py <videos folder> [seconds the flash and the beep may be apart]
The longest one: H.264 and AAC, both as long as each other, and each time the
border turns white a beep begins at the same moment."""
import array, json, pathlib, subprocess, sys

folder = pathlib.Path(sys.argv[1])
apart = float(sys.argv[2]) if len(sys.argv) > 2 else 0.05
failed = False

def check(what, ok, detail=""):
    global failed
    failed |= not ok
    print(f"video {'ok' if ok else 'FAIL'}: {what} {detail}")

def run(*cmd):
    return subprocess.run(cmd, check=True, capture_output=True).stdout

def look(path):
    p = json.loads(run("ffprobe", "-v", "error", "-show_streams", "-show_format", "-of", "json", str(path)))
    return {s["codec_type"]: s for s in p["streams"]}, float(p["format"]["duration"])

videos = sorted(folder.glob("*.mp4"))
check("videos are there", len(videos) >= 1, [v.name for v in videos])
for v in videos:
    streams, length = look(v)
    check(v.name, set(streams) == {"video", "audio"} and streams["video"]["codec_name"] == "h264" and streams["audio"]["codec_name"] == "aac",
          f"{length:.2f} s, {v.stat().st_size / 1e6:.2f} MB")
video = max(videos, key=lambda v: look(v)[1])
streams, length = look(video)
v, a = streams["video"], streams["audio"]
check("size", (v["width"], v["height"]) in ((1280, 960), (640, 480)), (v["width"], v["height"], v["profile"], v["avg_frame_rate"]))
check("sound as long as the picture", abs(float(v["duration"]) - float(a["duration"])) < 0.15, (v["duration"], a["duration"]))
err = subprocess.run(["ffmpeg", "-v", "error", "-i", str(video), "-f", "null", "-"], capture_output=True, text=True).stderr
check("decodes without a complaint", err == "", err[:300])

# the border's top left corner, frame by frame with its time
raw = run("ffmpeg", "-v", "error", "-i", str(video), "-vf", "crop=8:8:16:16,scale=1:1,format=gray", "-fps_mode", "passthrough", "-f", "rawvideo", "-")
times = [float(l.split(",")[0]) for l in run("ffprobe", "-v", "error", "-select_streams", "v", "-show_entries", "frame=pts_time", "-of", "csv=p=0", str(video)).decode().split()]
check("a time for every frame", len(raw) == len(times), (len(raw), len(times)))
steps = [b - a for a, b in zip(times, times[1:])]
check("frames at the MSX's pace", 0.014 < sorted(steps)[len(steps) // 2] < 0.022 and max(steps) < 0.5, f"median {sorted(steps)[len(steps)//2]:.4f}, longest {max(steps):.4f}")
flashes = [times[i] for i in range(1, len(raw)) if raw[i] > 180 and raw[i - 1] <= 180]
rate = 48000
pcm = array.array("h", run("ffmpeg", "-v", "error", "-i", str(video), "-ac", "1", "-ar", str(rate), "-f", "s16le", "-"))
start = float(a.get("start_time", 0))
beeps, quiet = [], 10**9
for i, s in enumerate(pcm):
    if abs(s) > 1500:
        if quiet > rate // 10:
            beeps.append(start + i / rate)
        quiet = 0
    else:
        quiet += 1
check("flashes and beeps", len(flashes) == 4 and len(beeps) == 4, ([round(t, 3) for t in flashes], [round(t, 3) for t in beeps]))
if len(flashes) == len(beeps):
    off = [b - f for f, b in zip(flashes, beeps)]
    check("at the same moment", all(abs(o) <= apart for o in off), [f"{o * 1000:.0f} ms" for o in off])
sys.exit(failed)
