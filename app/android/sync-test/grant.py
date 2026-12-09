"""Accept the disposable emulator's directory picker and verify a process restart."""
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

package = "io.github.walkerkiller.coursive.syncfixture"
activity = package + "/io.github.walkerkiller.coursive.GrantFixture"


def adb(*args):
    return subprocess.check_output(["adb", *args], text=True).strip()


def wait_for(result):
    deadline = time.monotonic() + 65
    while time.monotonic() < deadline:
        log = adb("logcat", "-d", "-s", "SyncGrantFixture:I")
        if "FAIL" in log:
            raise RuntimeError(log)
        if result in log:
            return
        if result == "PASS first":
            adb("shell", "uiautomator", "dump", "/data/local/tmp/grant-ui.xml")
            root = ET.fromstring(adb("exec-out", "cat", "/data/local/tmp/grant-ui.xml"))
            for node in root.iter("node"):
                if node.get("text", "").lower() in {"use this folder", "allow"} and node.get("enabled") == "true":
                    x, y, right, bottom = map(int, re.findall(r"\d+", node.get("bounds")))
                    adb("shell", "input", "tap", str((x + right) // 2), str((y + bottom) // 2))
                    break
        time.sleep(1)
    raise RuntimeError(f"Missing {result}\n{log}")


adb("install", "-r", sys.argv[1])
adb("shell", "mkdir", "-p", "/sdcard/Documents/CoursiveFixture")
adb("shell", "wm", "size", "1600x2560")
adb("shell", "wm", "density", "240")
adb("shell", "am", "start", "-n", activity)
wait_for("PASS first")
adb("shell", "am", "force-stop", package)
adb("shell", "am", "start", "-n", activity)
wait_for("PASS restored")
print("Persisted read/write grant, interrupted replacement, list and read after restart passed")
