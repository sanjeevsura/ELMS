"""Drive the installed Android APKs against an isolated real MongoDB/FastAPI demo.

All GPS coordinates and missions here are synthetic; never use this script
against a deployed or real emergency service. Firebase is disabled. This
tests app-to-server interaction and visual alerts, not real GPS/audio hardware.
"""
from __future__ import annotations

import argparse
import json
import time
import subprocess
import xml.etree.ElementTree as ET
import urllib.request
from urllib.error import HTTPError
from pathlib import Path

from android_apk_smoke import adb, snapshot, tap, wait_node, dismiss_system_permission

BASE = "http://127.0.0.1:8000"


def api(path, payload=None):
    req = urllib.request.Request(BASE + path, data=None if payload is None else json.dumps(payload).encode(),
                                 headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=8) as response:
        return json.load(response)


def wait_exact(label, timeout=25, *, merged_title=False):
    end = time.monotonic() + timeout
    observed = []
    while time.monotonic() < end:
        try:
            root = snapshot()
        except (subprocess.SubprocessError, ET.ParseError):
            time.sleep(.5)
            continue
        if dismiss_system_permission(root):
            continue
        observed = [(n.get("text", ""), n.get("content-desc", "")) for n in root.iter("node")]
        for node in root.iter("node"):
            values = (node.get("text", ""), node.get("content-desc", ""))
            if merged_title:
                values = tuple(value.splitlines()[0] if value else "" for value in values)
            if label.casefold() in (value.casefold() for value in values):
                return node
        time.sleep(.5)
    raise AssertionError(f"Missing exact UI label {label!r}, observed {observed[:50]}")


def open_app(role):
    pkg = f"com.elms.{role}_app"
    # This role suite only runs on a disposable emulator, after the separate
    # offline permission/denial smoke. Give the test user notification
    # permission explicitly so the OS prompt cannot obscure visual advisories.
    assert any(adb("shell", "getprop", prop).strip() == "1" for prop in ("ro.kernel.qemu", "ro.boot.qemu")), "Not a disposable emulator"
    if role == "driver":
        adb("shell", "pm", "grant", pkg, "android.permission.POST_NOTIFICATIONS")
        print("Disposable driver emulator: notification permission granted", flush=True)
    # Do not block on ActivityManager's -W handshake: a cold AVD may
    # take longer than Android's reporting window. The actual title and
    # process are independently verified by UIAutomator below.
    adb("shell", "am", "start", "-n", pkg + "/.MainActivity", timeout=30)
    return pkg


def screen(output, name):
    (output / (name + ".png")).write_bytes(adb("exec-out", "screencap", "-p", binary=True))


def poll(predicate, timeout=20):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        try:
            if predicate():
                return
        except HTTPError as error:
            if error.code != 404:
                raise
        time.sleep(.5)
    raise AssertionError("Backend condition not confirmed")


def refresh_driver():
    return api("/api/vehicles/V102/location", {
        "latitude": 12.9716, "longitude": 77.5958, "heading": 90, "speed_kmh": 30,
        "location_sharing": True})


def start(unit, category):
    refresh_driver()
    data = api("/api/emergency/start", {
        "emergency_id": unit, "emergency_type": category,
        "latitude": 12.9716, "longitude": 77.5946, "heading": 90, "speed_kmh": 54})
    assert data["status"] == "ACTIVE"


def stop(unit):
    api("/api/emergency/stop", {"emergency_id": unit})


def driver_scenarios(output):
    open_app("driver")
    wait_node("ELMS DRIVE")
    tap(wait_exact("CONNECT"))
    poll(lambda: any(v.get("vehicle_id") == "V102" for v in api("/api/vehicles/nearby?latitude=12.9716&longitude=77.5958")["vehicles"]), timeout=45)
    wait_node("CONNECTED", timeout=30)
    for unit, category, label in [
        ("AMBTEST", "AMBULANCE", "AMBULANCE NEARBY"),
        ("FIRETEST", "FIRE", "FIRE ENGINE NEARBY"),
        ("POLTEST", "POLICE", "POLICE VEHICLE NEARBY"),
    ]:
        try:
            start(unit, category)
            alert = api("/api/alerts/V102")
            assert alert["active_alert"]["emergency_type"] == category
            wait_node(label, timeout=12)
            screen(output, "driver-" + category.lower() + "-advisory")
            print(f"Driver APK received actual backend {category} advisory", flush=True)
        finally:
            stop(unit)
        wait_node("MISSION ENDED", timeout=15)
    try:
        start("MULTIFIRE", "FIRE")
        start("MULTIPOL", "POLICE")
        wait_node("MULTIPLE EMERGENCY VEHICLES", timeout=12)
        screen(output, "driver-multiple-advisories")
        print("Driver APK displayed conservative multiple-emergency advisory", flush=True)
    finally:
        stop("MULTIPOL")
        stop("MULTIFIRE")


def citizen_scenario(output):
    # The CI matrix gives this scenario a fresh disposable emulator
    # and database, never a real user device or a previous driver session.
    open_app("driver")
    wait_node("ELMS DRIVE")
    tap(wait_exact("Citizen"))
    wait_node("ELMS CITIZEN")
    tap(wait_exact("CONNECT"))
    poll(lambda: refresh_driver().get("vehicle", {}).get("participant_mode") == "CITIZEN", timeout=45)
    wait_node("CONNECTED", timeout=30)
    try:
        start("CITPOL", "POLICE")
        alert = api("/api/alerts/V102")
        assert alert["current_action"] == "GENERAL_WARNING"
        assert alert["active_alert"]["participant_mode"] == "CITIZEN"
        assert alert["active_alert"]["obstruction_score"] == 0
        wait_node("POLICE VEHICLE NEARBY", timeout=12)
        wait_node("keep clear of moving traffic", timeout=10)
        screen(output, "citizen-police-awareness")
        print("Citizen APK mode joined and received non-obstruction awareness warning", flush=True)
    finally:
        stop("CITPOL")
    wait_node("MISSION ENDED", timeout=25)
    # User role is persisted, but joining a network session is explicit.
    adb("shell", "am", "force-stop", "com.elms.driver_app")
    open_app("driver")
    wait_node("ELMS CITIZEN", timeout=90)
    screen(output, "citizen-relaunch")
    print("Citizen APK retained its selected role after relaunch", flush=True)


def emergency_scenarios(output):
    open_app("emergency")
    wait_node("ELMS", timeout=90)
    # Actual emergency app starts and stops each mission through the UI,
    # proving category selection and API wiring, not only endpoint tests.
    for label, expected in [("AMBULANCE", "AMBULANCE"), ("FIRE", "FIRE"), ("POLICE", "POLICE")]:
        tap(wait_exact("START EMERGENCY MISSION", timeout=30))
        tap(wait_exact(label, merged_title=True))
        screen(output, "emergency-" + expected.lower() + "-activation")
        tap(wait_exact("CONFIRM & ACTIVATE MISSION"))
        poll(lambda: api("/api/emergency/AMB001/corridor").get("status") == "ACTIVE")
        assert api("/api/emergency/AMB001/corridor")["emergency_type"] == expected
        wait_exact("STOP MISSION", timeout=45)
        screen(output, "emergency-" + expected.lower() + "-active")
        tap(wait_exact("STOP MISSION", timeout=25))
        wait_node("Stop Emergency Mission?")
        # Dialog is on top; UIAutomator exposes only its interactive nodes.
        tap(wait_exact("STOP MISSION"))
        poll(lambda: api("/api/emergency/AMB001/corridor").get("status") == "STOPPED")
        print(f"Emergency APK started and stopped {expected} through its mission screen", flush=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--scenario", required=True, choices=("driver", "citizen", "operator"))
    args = parser.parse_args()
    args.output.mkdir(exist_ok=True, parents=True)
    health = api("/health")
    # Development readiness intentionally omits the production auth flag.
    # Require the exact isolated database name as well as healthy indexes.
    assert health["database"]["connected"]
    assert health["database"]["database_name"] == "elms_emulator_roles"
    assert health["database"]["indexes_initialized"] and not health.get("authentication_required", False)
    adb("logcat", "-c")
    cases = {"driver": driver_scenarios, "citizen": citizen_scenario,
             "operator": emergency_scenarios}
    try:
        cases[args.scenario](args.output)
    finally:
        # Capture diagnostics even when a selector, lifecycle or backend
        # assertion fails; never conflate a failed test with a successful one.
        try:
            screen(args.output, args.scenario + "-final")
            (args.output / (args.scenario + "-ui.xml")).write_text(
                ET.tostring(snapshot(), encoding="unicode"))
        except (subprocess.SubprocessError, ET.ParseError):
            pass
        role = "emergency" if args.scenario == "operator" else "driver"
        pkg = f"com.elms.{role}_app"
        pid = adb("shell", "pidof", pkg).strip().split()
        if pid:
            log = adb("logcat", "-d", "--pid", pid[0])
            (args.output / f"{args.scenario}-role-scenarios-log.txt").write_text(log)
        else:
            log = adb("logcat", "-d", "-b", "crash")
            (args.output / f"{args.scenario}-crash-log.txt").write_text(log)
    assert pid, f"{role} stopped unexpectedly"
    assert "FATAL EXCEPTION" not in log and "Unhandled Exception" not in log
    print(f"Android {args.scenario} scenarios passed against disposable backend", flush=True)


if __name__ == "__main__":
    main()
