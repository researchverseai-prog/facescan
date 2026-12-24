#!/usr/bin/env python3
"""Installs a release APK on the connected emulator, starts a scan and checks that it keeps running.

Usage: smoke_test.py path/to/app.apk
The emulator's camera shows no face, so the app must keep asking for one. If the camera or face
tracking fails, or no frames arrive for 10 s, the app leaves the scan screen and this test fails.
"""
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

APP = "com.researchverseai.facescan"


def adb(*args):
    return subprocess.run(["adb", *args], capture_output=True, text=True, errors="replace").stdout


def screen():
    adb("shell", "uiautomator", "dump", "/sdcard/ui.xml")
    xml = adb("exec-out", "cat", "/sdcard/ui.xml")
    try:
        return list(ET.fromstring(xml).iter("node"))
    except ET.ParseError:
        return []


def label(node):
    return node.get("text", "") + " " + node.get("content-desc", "")


def fail(message):
    texts = " | ".join(filter(None, (label(n).strip() for n in screen())))
    errors = [l for l in adb("logcat", "-d").splitlines() if re.search(r"FATAL|AndroidRuntime: |MediaPipe|tasks_|E flutter", l)]
    detail = f"{message}. Screen: {texts}. Log: " + " // ".join(errors[-25:])
    print(f"::error::{detail[:3500]}")
    sys.exit(1)


def wait_for(match, what, seconds=60):
    end = time.time() + seconds
    while time.time() < end:
        for node in screen():
            if match(node):
                return node
        time.sleep(1)
    fail(f"Did not see {what}")


def tap(node):
    x1, y1, x2, y2 = map(int, re.findall(r"\d+", node.get("bounds")))
    adb("shell", "input", "tap", str((x1 + x2) // 2), str((y1 + y2) // 2))


def main():
    print(subprocess.run(["adb", "install", "-r", "-g", sys.argv[1]], capture_output=True, text=True).stdout)
    adb("logcat", "-c")
    adb("shell", "am", "start", "-W", "-n", f"{APP}/.MainActivity")
    tap(wait_for(lambda n: n.get("checkable") == "true", "the consent box"))
    tap(wait_for(lambda n: "Start scan" in label(n) and n.get("enabled") == "true", "an enabled Start button"))
    wait_for(lambda n: "Place your face" in label(n), "the scan screen")
    pid = adb("shell", "pidof", APP).strip()

    time.sleep(45)
    wait_for(lambda n: "Place your face" in label(n), "the scan still running after 45 s", 10)
    if not pid or adb("shell", "pidof", APP).strip() != pid:
        fail("The app restarted")
    if f"Process: {APP}" in adb("logcat", "-d"):
        fail("The app crashed")

    tap(wait_for(lambda n: "Cancel" in label(n), "the Cancel button"))
    wait_for(lambda n: "Start scan" in label(n), "the home screen after cancelling")
    print("Smoke test passed")


main()
