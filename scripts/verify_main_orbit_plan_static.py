#!/usr/bin/env python3
"""Static verify for Main Orbit plan (A1/B1/doors/Plans center/SE metrics)."""
from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FAIL = 0


def ok(msg: str) -> None:
    print(f"OK  {msg}")


def bad(msg: str) -> None:
    global FAIL
    FAIL += 1
    print(f"FAIL {msg}")


def check_file_contains(path: Path, needles: list[str], label: str) -> None:
    text = path.read_text(encoding="utf-8")
    for n in needles:
        if n in text:
            ok(f"{label}: has `{n[:60]}`")
        else:
            bad(f"{label}: missing `{n[:80]}`")


def check_asset(name: str) -> None:
    d = ROOT / "Assets.xcassets" / f"{name}.imageset"
    if not d.is_dir():
        bad(f"asset missing: {name}")
        return
    for scale in ("1x", "2x", "3x"):
        png = d / f"{name}_{scale}.png"
        if png.is_file() and png.stat().st_size > 500:
            ok(f"asset {name} {scale} ({png.stat().st_size}b)")
        else:
            bad(f"asset {name} {scale} missing/small")


def layout_metrics(width: float) -> dict:
    """Mirrors MainOrbitBlock.layoutMetrics (keep in sync)."""
    import math

    design_door_radius, design_hub, design_door = 178.0, 254.0, 76.0
    label_half_pad, min_gap = 42.0, 10.0
    safe = max(280.0, width)
    max_edge = safe * 0.5 - 4
    needed = design_door_radius + design_door * 0.5 + label_half_pad
    scale = min(1.0, max_edge / needed)
    door_radius = round(design_door_radius * scale)
    hub = round(design_hub * scale)
    door = max(52, round(design_door * scale))
    for _ in range(6):
        edge = door_radius + door * 0.5 + label_half_pad
        if edge <= max_edge:
            break
        overflow = edge - max_edge
        door_radius = max(92, door_radius - math.ceil(overflow))
        if door_radius + door * 0.5 + label_half_pad > max_edge:
            door = max(48, door - 2)
        hub = round(min(hub, door_radius * 1.35))
    for _ in range(4):
        need_gap = hub * 0.5 + door * 0.5 + min_gap
        if door_radius >= need_gap:
            break
        hub = max(108, round((door_radius - door * 0.5 - min_gap) * 2))
        if door_radius < hub * 0.5 + door * 0.5 + min_gap:
            door = max(46, door - 2)
    while door_radius + door * 0.5 + label_half_pad > max_edge and door_radius > 92:
        door_radius -= 1
    while door_radius + door * 0.5 + label_half_pad > max_edge and door > 46:
        door -= 1
    while door_radius + door * 0.5 + label_half_pad > max_edge and door > 46:
        door -= 1
    while door_radius + door * 0.5 + label_half_pad > max_edge and door_radius > 88:
        door_radius -= 1
    hub = round(min(hub, max(108, (door_radius - door * 0.5 - min_gap) * 2)))
    edge = door_radius + door * 0.5 + label_half_pad
    gap = door_radius - hub * 0.5 - door * 0.5
    return {
        "edge": edge,
        "max_edge": max_edge,
        "gap": gap,
        "door_radius": door_radius,
        "hub": hub,
        "door": door,
        "fits_edge": edge <= max_edge + 0.5,
        "ok_gap": gap >= min_gap - 0.5,
    }


def main() -> int:
    orbit = ROOT / "Shared/Components/MainOrbitBlock.swift"
    doors = ROOT / "Screens/01_MainScreen.swift"
    glass = ROOT / "Shared/Components/OrbitGlassDoor.swift"

    check_file_contains(
        orbit,
        [
            "allowsHitTesting(false)",
            "orbitDragIsHorizontal",
            "minHubDoorGap",
            "labelHalfPad",
            "accessibilityHidden(true)",
            "disablesAnimations",
            "layoutReady",
            ".position(x: cx",
            "lastOrbitDragAngle",
            "Darwin.atan2",
        ],
        "MainOrbitBlock",
    )
    orbit_txt = orbit.read_text(encoding="utf-8")
    # Layout must not use GeometryReader as the door-offset root (Simulator fly-to-corner).
    if "GeometryReader { geo in\n            let live" in orbit_txt or "GeometryReader { geo in\n            let live =" in orbit_txt:
        bad("MainOrbitBlock: GeometryReader still roots live layout")
    else:
        ok("MainOrbitBlock: no GeometryReader live layout root")
    if "onHubTap" in orbit.read_text(encoding="utf-8"):
        bad("MainOrbitBlock still has onHubTap")
    else:
        ok("MainOrbitBlock: onHubTap removed")

    check_file_contains(
        doors,
        [
            "MainOrbit_Door_Plans",
            "MainOrbit_Door_FamilyChat_Alive",
            "MainOrbit_Door_AIChat_Alive",
            "MainOrbit_Door_AIFriends_People",
            "MainOrbit_Door_Settings_Alive",
        ],
        "01_MainScreen door art",
    )
    if "onHubTap:" in doors.read_text(encoding="utf-8"):
        bad("01_MainScreen still passes onHubTap")
    else:
        ok("01_MainScreen: no onHubTap")

    check_file_contains(
        glass,
        ["maxWidth: size + 44", "minimumScaleFactor(0.8)", "AladdinFamilyType.body"],
        "OrbitGlassDoor labels",
    )
    check_file_contains(
        doors,
        ['titleKey: "main_orbit_door_family_chat"', "AladdinFamilyType.title3", "padding(.horizontal, 28)"],
        "01_MainScreen NY header / family door",
    )

    for name in (
        "MainOrbit_Door_Plans",
        "MainOrbit_Door_FamilyChat_Alive",
        "MainOrbit_Door_AIChat_Alive",
        "MainOrbit_Door_AIFriends_People",
        "MainOrbit_Door_Settings_Alive",
    ):
        check_asset(name)

    try:
        from PIL import Image
        import numpy as np

        p = ROOT / "Assets.xcassets/MainOrbit_Door_Plans.imageset/MainOrbit_Door_Plans_3x.png"
        im = Image.open(p).convert("RGBA")
        a = np.array(im)
        w = a[:, :, 3].astype(float)
        w = w / max(w.sum(), 1)
        yy, xx = np.mgrid[0 : im.size[1], 0 : im.size[0]]
        dx = float((xx * w).sum() - im.size[0] / 2)
        if abs(dx) < 3:
            ok(f"Plans optical center dx={dx:.2f}px")
        else:
            bad(f"Plans optical center still off dx={dx:.2f}px")
    except Exception as exc:  # noqa: BLE001
        bad(f"Plans center check skipped: {exc}")

    for w in (320, 375, 390, 428):
        m = layout_metrics(float(w))
        if m["fits_edge"] and m["ok_gap"]:
            ok(f"layout w={w}: edge={m['edge']:.1f}/{m['max_edge']:.1f} gap={m['gap']:.1f}")
        else:
            bad(f"layout w={w}: edge={m['edge']:.1f}/{m['max_edge']:.1f} gap={m['gap']:.1f}")

    if FAIL:
        print(f"\nRESULT FAIL ({FAIL})")
        return 1
    print("\nRESULT PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
