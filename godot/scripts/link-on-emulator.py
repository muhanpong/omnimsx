#!/usr/bin/env python3
"""First start on an Android emulator (English): the app makes
Documents/OmniMSX and opens the system's folder picker inside it, so that two
presses are left, "Use this folder" and "Allow". Once with no folder there,
once after a reinstall with the folder and a file of the user in it. The
results are also GitHub annotations."""
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

APP = "io.github.muhanpong.omnimsx.godot"
FOLDER = "/sdcard/Documents/OmniMSX"
failed = False


def adb(*args):
    return subprocess.run(["adb", *args], capture_output=True, text=True, errors="replace").stdout


def check(what, ok, more=""):
    global failed
    failed |= not ok
    print(f"::{'notice' if ok else 'error'} title=link::{'ok' if ok else 'FAIL'}: {what} {more}".replace("\n", " "), flush=True)


def nodes():
    adb("shell", "uiautomator", "dump", "/sdcard/ui.xml")
    try:
        return list(ET.fromstring(adb("exec-out", "cat", "/sdcard/ui.xml")).iter("node"))
    except ET.ParseError:
        return []


def press(text, seconds=60):
    """Presses the button; the texts on the screen it was on, or None."""
    end = time.time() + seconds
    seen = []
    while time.time() < end:
        seen = nodes()
        for n in seen:
            if n.get("text", "").lower() == text.lower() and n.get("enabled") == "true":
                x1, y1, x2, y2 = map(int, re.findall(r"\d+", n.get("bounds")))
                texts = [m.get("text") for m in seen if m.get("text")]
                adb("shell", "input", "tap", str((x1 + x2) // 2), str((y1 + y2) // 2))
                return texts
        time.sleep(1)
    check(f"button {text}", False, str([n.get("text") for n in seen if n.get("text")]))
    return None


def link(name):
    adb("logcat", "-c")
    adb("shell", "am", "start", "-n", f"{APP}/com.godot.game.GodotApp", "--es", "omnimsx_tour", "link")
    texts = press("Use this folder")
    if texts is None:
        return
    check(f"{name}: picker opens inside the folder", "OmniMSX" in " ".join(texts), str(texts))
    if press("Allow") is None:
        return
    log = ""
    for _ in range(60):
        log = adb("logcat", "-d")
        if "link done" in log:
            break
        time.sleep(1)
    done = re.search(r"link done: .*", log)
    check(f"{name}: linked", "folder true at Documents/OmniMSX" in log, done.group(0) if done else "no answer")
    dirs = adb("shell", "ls", FOLDER, FOLDER + "/share")
    check(f"{name}: layout", "systemroms" in dirs and "savestates" in dirs, dirs)
    copies = [d for d in adb("shell", "ls", "/sdcard/Documents").split("\n") if d.startswith("OmniMSX")]
    check(f"{name}: one folder", copies == ["OmniMSX"], str(copies))
    adb("shell", "am", "force-stop", APP)


adb("shell", "am", "force-stop", APP)
adb("shell", "pm", "clear", APP)
adb("shell", "rm", "-rf", FOLDER)
link("no folder")
adb("shell", "pm", "clear", APP)   # as after a reinstall
adb("shell", "sh", "-c", f"'echo mine > {FOLDER}/share/software/mine.txt'")
link("folder there")
check("the user's file is still there", "mine" in adb("shell", "cat", f"{FOLDER}/share/software/mine.txt"))
sys.exit(failed)
