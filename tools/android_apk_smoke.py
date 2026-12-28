"""Install and exercise release-mode APKs on a disposable Android emulator.

No ELMS backend or real vehicle data is used: this intentionally checks
offline startup, place search, UI responsiveness and hospital directory.
"""
from __future__ import annotations

import argparse
from pathlib import Path
import re
import subprocess
import time
import xml.etree.ElementTree as ET


def adb(*args, binary=False, timeout=35):
    result = subprocess.run(["adb", *args], check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=timeout)
    return result.stdout if binary else result.stdout.decode(errors="replace")


def snapshot():
    adb("shell", "uiautomator", "dump", "/sdcard/elms-smoke.xml", timeout=25)
    data = adb("exec-out", "cat", "/sdcard/elms-smoke.xml")
    return ET.fromstring(data)


def dismiss_system_permission(tree):
    """Resolve only Android runtime permission prompts on the disposable AVD.

    Notification denial exercises the offline path, while foreground location
    permission allows the app to start normally without granting background
    location or any additional permissions.
    """
    nodes = list(tree.iter("node"))
    permission_nodes = [
        n for n in nodes
        if n.get("package", "") in (
            "com.android.permissioncontroller",
            "com.google.android.permissioncontroller",
            "com.android.packageinstaller",
        )
    ]
    if not permission_nodes:
        # A cold Android emulator can display a Pixel Launcher ANR above
        # the app's first-run permission prompt. Dismiss ONLY this known
        # host-system dialog; never dismiss an ELMS ANR or crash.
        launcher_anr = any("pixel launcher isn't responding" in n.get("text", "").casefold() for n in nodes)
        if launcher_anr:
            close = next((n for n in nodes if n.get("text", "").casefold() == "close app"
                          and n.get("package", "") == "android"), None)
            if close is not None:
                print("Disposable emulator Pixel Launcher ANR; closing launcher only")
                tap(close)
                time.sleep(2)
                return True
        return False
    text = " ".join(n.get("text", "") for n in permission_nodes).casefold()
    if "notification" in text:
        ids = ("permission_deny_button",)
    elif "location" in text:
        ids = ("permission_allow_foreground_only_button", "permission_deny_button")
    else:
        return False
    for suffix in ids:
        for n in permission_nodes:
            if n.get("resource-id", "").endswith("/" + suffix):
                print(f"System permission prompt: selecting {n.get('text')!r}")
                tap(n)
                time.sleep(1)
                return True
    return False


def wait_node(needle, timeout=40, *, exclude_edit=False):
    deadline = time.monotonic() + timeout
    last = None
    while time.monotonic() < deadline:
        try:
            last = snapshot()
            if dismiss_system_permission(last):
                continue
            for node in last.iter("node"):
                label = (node.get("text", "") + " " + node.get("content-desc", "")).strip().casefold()
                if needle.casefold() in label and (not exclude_edit or node.get("class") != "android.widget.EditText"):
                    return node
        except (subprocess.SubprocessError, ET.ParseError):
            pass
        time.sleep(1)
    labels = [] if last is None else [(n.get("text"), n.get("content-desc")) for n in last.iter("node") if n.get("text") or n.get("content-desc")]
    raise AssertionError(f"UI did not show {needle!r}. Observed {labels[:30]}")


def tap(node):
    bounds = [int(x) for x in re.findall(r"\d+", node.get("bounds", ""))]
    assert len(bounds) == 4 and bounds[2] > bounds[0] and bounds[3] > bounds[1], bounds
    adb("shell", "input", "tap", str((bounds[0] + bounds[2]) // 2), str((bounds[1] + bounds[3]) // 2))


def enter_search(needle, query="Madurai", expected="Mapped hospital"):
    tree = snapshot()
    editable = [n for n in tree.iter("node") if n.get("class") == "android.widget.EditText"]
    if not editable:
        # A Flutter semantic text field can be wrapped in a view.
        tap(wait_node("Town, village or hospital" if needle == "driver" else "Type town, village or hospital"))
    else:
        tap(editable[0])
    adb("shell", "input", "keyevent", "123", *(["67"] * 64))
    adb("shell", "input", "text", query.replace(" ", "%s"))
    time.sleep(1)
    # Close the keyboard only when it is shown, ensuring search results fit
    # a compact device. Do not press Back on an already-hidden keyboard.
    if "mInputShown=true" in adb("shell", "dumpsys", "input_method"):
        adb("shell", "input", "keyevent", "4")
    # Require an actual result, not merely the editable search query.
    wait_node(expected, timeout=60, exclude_edit=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--artifacts", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    adb("shell", "input", "keyevent", "82")
    # Stop the idle launcher before foreground launch. It is unrelated to ELMS
    # but may become unresponsive while a fresh AVD initializes in CI.
    adb("shell", "am", "force-stop", "com.google.android.apps.nexuslauncher")
    time.sleep(3)
    for role, title, search_label in [
        ("driver", "ELMS DRIVE", "Search places when parked"),
        ("emergency", "ELMS", "Search places"),
    ]:
        package = f"com.elms.{role}_app"
        apk = args.artifacts / f"{role}_app-universal-debug-signed-test-apk" / "app-release.apk"
        assert apk.exists(), apk
        print(adb("install", str(apk), timeout=90))
        adb("logcat", "-c")
        print(adb("shell", "am", "start", "-W", "-n", package + "/.MainActivity"))
        wait_node(title, timeout=75)
        pid = adb("shell", "pidof", package).strip().split()[0]
        (args.output / f"{role}-startup.png").write_bytes(adb("exec-out", "screencap", "-p", binary=True))
        tap(wait_node(search_label, timeout=60))
        if role == "driver":
            tap(wait_node("I am safely parked"))
        wait_node("Search places" if role == "driver" else "Places & hospitals")
        enter_search(role)
        (args.output / f"{role}-search.png").write_bytes(adb("exec-out", "screencap", "-p", binary=True))
        enter_search(role, "Madurai Airport Fire Station", "Mapped fire station")
        (args.output / f"{role}-fire-station.png").write_bytes(adb("exec-out", "screencap", "-p", binary=True))
        enter_search(role, "Anna Nagar Police Station", "Mapped police station")
        (args.output / f"{role}-police-station.png").write_bytes(adb("exec-out", "screencap", "-p", binary=True))
        # A named hospital result proves the bundled map directory loaded,
        # not merely that the field accepted typed text.
        assert adb("shell", "pidof", package).strip().split()[0] == pid
        logs = adb("logcat", "-d", "--pid", pid)
        (args.output / f"{role}-log.txt").write_text(logs)
        assert "FATAL EXCEPTION" not in logs
        assert "Unhandled Exception" not in logs
        print(f"{role}: actual APK installed, launched and offline map search returned hospital, fire and police station results")
        adb("shell", "am", "force-stop", package)

if __name__ == "__main__":
    main()
