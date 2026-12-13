#!/usr/bin/env python3
"""Static verify for Main Orbit plan (A1/B1/doors/Plans center/SE metrics / Variant 4 labels)."""
from __future__ import annotations

import math
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FAIL = 0

# Owner-locked Variant 4 RU orbit titles (visible).
RU_ORBIT_LABELS = (
    "Защита",
    "Тарифы",
    "Отчёты",
    "Меню",
    "Семья",
    "AI чат",
    "AI Друзья",
)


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
    """Mirrors MainOrbitBlock.layoutMetrics Variant 4 (keep in sync)."""
    design_door_radius, design_hub, design_door = 178.0, 254.0, 76.0
    label_half_pad_fallback, min_gap = 34.0, 10.0
    chord_frac = 0.82
    safe = max(280.0, width)
    max_edge = safe * 0.5 - 4
    label_half_pad = label_half_pad_fallback
    needed = design_door_radius + design_door * 0.5 + label_half_pad
    scale = min(1.0, max_edge / needed)
    door_radius = round(design_door_radius * scale)
    hub = round(design_hub * scale)
    door = max(52, round(design_door * scale))

    def edge_budget(r: float, d: float, pad: float) -> float:
        return r + d * 0.5 + pad

    for _ in range(6):
        edge = edge_budget(door_radius, door, label_half_pad)
        if edge <= max_edge:
            break
        overflow = edge - max_edge
        door_radius = max(92, door_radius - math.ceil(overflow))
        if edge_budget(door_radius, door, label_half_pad) > max_edge:
            door = max(48, door - 2)
        hub = round(min(hub, door_radius * 1.35))
    for _ in range(4):
        need_gap = hub * 0.5 + door * 0.5 + min_gap
        if door_radius >= need_gap:
            break
        hub = max(108, round((door_radius - door * 0.5 - min_gap) * 2))
        if door_radius < hub * 0.5 + door * 0.5 + min_gap:
            door = max(46, door - 2)

    label_max = round(2 * door_radius * math.sin(math.pi / 7.0) * chord_frac)
    label_max = max(52, min(label_max, 132))
    label_half_pad = max(label_half_pad_fallback, round(label_max * 0.5 - door * 0.5))

    while edge_budget(door_radius, door, label_half_pad) > max_edge and label_half_pad > 28:
        label_half_pad -= 1
    while edge_budget(door_radius, door, label_half_pad) > max_edge and door_radius > 92:
        door_radius -= 1
    while edge_budget(door_radius, door, label_half_pad) > max_edge and door > 48:
        door -= 1
    while edge_budget(door_radius, door, label_half_pad) > max_edge and door_radius > 92:
        door_radius -= 1

    label_max = round(2 * door_radius * math.sin(math.pi / 7.0) * chord_frac)
    label_max = max(52, min(label_max, 132))
    hub = round(min(hub, max(108, (door_radius - door * 0.5 - min_gap) * 2)))
    edge = edge_budget(door_radius, door, label_half_pad)
    gap = door_radius - hub * 0.5 - door * 0.5
    return {
        "edge": edge,
        "max_edge": max_edge,
        "gap": gap,
        "door_radius": door_radius,
        "hub": hub,
        "door": door,
        "label_max": label_max,
        "fits_edge": edge <= max_edge + 0.5,
        "ok_gap": gap >= min_gap - 0.5,
    }


def estimate_caption_width(text: str, scale: float = 0.72) -> float:
    """Rough NY caption semibold width (pt) with minScale floor."""
    # ~7.4pt per Cyrillic/Latin glyph at caption; allowTightening ~0.95.
    return len(text) * 7.4 * 0.95 * scale


def parse_ru_orbit_titles(strings_path: Path) -> dict[str, str]:
    text = strings_path.read_text(encoding="utf-8")
    keys = (
        "main_orbit_door_safety",
        "main_orbit_door_tariffs",
        "main_orbit_door_analytics",
        "main_orbit_door_settings",
        "main_orbit_door_family_chat",
        "main_orbit_door_ai_chat",
        "main_orbit_door_ai_friends",
    )
    out: dict[str, str] = {}
    for key in keys:
        m = re.search(rf'^"{re.escape(key)}"\s*=\s*"([^"]*)";', text, re.M)
        if m:
            out[key] = m.group(1)
        else:
            bad(f"RU strings missing key `{key}`")
    return out


def main() -> int:
    orbit = ROOT / "Shared/Components/MainOrbitBlock.swift"
    doors = ROOT / "Screens/01_MainScreen.swift"
    glass = ROOT / "Shared/Components/OrbitGlassDoor.swift"
    ru_strings = ROOT / "Resources/Localization/ru.lproj/Localizable.strings"

    check_file_contains(
        orbit,
        [
            "allowsHitTesting(false)",
            "orbitDragIsHorizontal",
            "minHubDoorGap",
            "labelHalfPadFallback",
            "labelChordFraction",
            "labelMaxWidth",
            "accessibilityHidden(true)",
            "layoutWidth",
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
    if "onHubTap" in orbit_txt:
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
            "accessibilityTitleKey",
            'titleKey: "main_orbit_door_family_chat"',
            'titleKey: "main_orbit_door_tariffs"',
            'titleKey: "main_orbit_door_analytics"',
            'titleKey: "main_orbit_door_settings"',
            'titleKey: "main_orbit_door_ai_chat"',
            'titleKey: "main_orbit_door_ai_friends"',
            "AladdinFamilyType.title3",
            "mainHeaderHorizontalPadding",
            "mainHomeContentHorizontalPadding",
            "layoutPriority(2)",
        ],
        "01_MainScreen door art / short keys",
    )
    doors_txt = doors.read_text(encoding="utf-8")
    if "mainHeaderHorizontalPadding" in doors_txt and "mainHeaderAvatarSize" in doors_txt:
        ok("01_MainScreen: SE-safe header inset + avatar size present")
    else:
        bad("01_MainScreen: missing SE-safe header horizontal inset")
    # Gutter floors visible on SE (32/36). Never regress to ≤390→16 or 20/24 floors that photographed as flush.
    if "max(Spacing.screenPadding + 8, 36)" in doors_txt:
        ok("01_MainScreen: header gutter ≥36")
    else:
        bad("01_MainScreen: header gutter missing max(screenPadding+8, 36)")
    if "max(Spacing.screenPadding, 32)" in doors_txt:
        ok("01_MainScreen: content gutter ≥32")
    else:
        bad("01_MainScreen: content gutter missing max(screenPadding, 32)")
    if "if w <= 390 { return Spacing.m }" in doors_txt:
        bad("01_MainScreen: regressive ≤390→16pt gutter still present")
    else:
        ok("01_MainScreen: no ≤390→16pt gutter regression")
    if "mainOrbitLayoutWidth" in doors_txt and "layoutWidth: mainOrbitLayoutWidth" in doors_txt:
        ok("01_MainScreen: orbit width passed from parent (not self-measured)")
    else:
        bad("01_MainScreen: missing mainOrbitLayoutWidth pass-in")
    # Orbit: parent layoutWidth, never 390 fallback, frame locked to widthForLayout.
    orbit_txt = (ROOT / "Shared/Components/MainOrbitBlock.swift").read_text(encoding="utf-8")
    if "measuredWidth > 1 ? measuredWidth : 390" in orbit_txt or "defaultValue: CGFloat = 390" in orbit_txt:
        bad("MainOrbitBlock: 390 fallback still present (eats Main gutters on SE)")
    elif "let layoutWidth: CGFloat" not in orbit_txt:
        bad("MainOrbitBlock: missing layoutWidth parameter")
    elif ".frame(width: widthForLayout" not in orbit_txt:
        bad("MainOrbitBlock: missing .frame(width: widthForLayout) — orbit shifts if only maxWidth infinity")
    else:
        ok("MainOrbitBlock: parent layoutWidth + locked frame (no 390 fallback)")
    if "orbitOpticalScale: CGFloat = 1.22" in orbit_txt:
        ok("MainOrbitBlock: orbitOpticalScale 1.22")
    else:
        bad("MainOrbitBlock: missing orbitOpticalScale 1.22")
    if "labelFontSize" in (ROOT / "Shared/Components/OrbitGlassDoor.swift").read_text(encoding="utf-8"):
        ok("OrbitGlassDoor: label font scales with door size")
    else:
        bad("OrbitGlassDoor: missing labelFontSize (fixed caption regress)")
    # SE 375: gutters 32/36 stay; optical metrics on 311×1.22; disks ≈ Start width; labels may enter gutter.
    se_w, content_g, header_g = 375.0, 32.0, 36.0
    layout_w = se_w - 2 * content_g
    optical = layout_metrics(layout_w * 1.22)
    half = layout_w * 0.5
    disk_span = 2 * (optical["door_radius"] + optical["door"] * 0.5)
    disk_outer = optical["door_radius"] + optical["door"] * 0.5
    label_overflow = max(0.0, optical["edge"] - half)
    start_card_w = layout_w  # Start / Family share content gutters
    if header_g >= 36 and content_g >= 32:
        ok("SE 375: header gutter 36 / content 32 unchanged")
    if disk_outer <= half + 0.5:
        ok(f"SE 375: orbit disks in padded box ({disk_outer:.1f} ≤ {half:.1f})")
    else:
        bad(f"SE 375: orbit disks overflow padded box ({disk_outer:.1f} > {half:.1f})")
    # Disks should nearly match Start/Family width (tolerance ±20pt).
    if abs(disk_span - start_card_w) <= 20:
        ok(f"SE 375: disk span ≈ Start width ({disk_span:.0f} vs {start_card_w:.0f})")
    else:
        bad(f"SE 375: disk span far from Start ({disk_span:.0f} vs {start_card_w:.0f})")
    if label_overflow <= content_g:
        ok(f"SE 375: orbit labels stay on-screen ({label_overflow:.1f}pt into {content_g:.0f}pt gutter)")
    else:
        bad(f"SE 375: orbit labels past screen edge (overflow {label_overflow:.1f} > gutter {content_g:.0f})")
    if "onHubTap:" in doors.read_text(encoding="utf-8"):
        bad("01_MainScreen still passes onHubTap")
    else:
        ok("01_MainScreen: no onHubTap")

    check_file_contains(
        glass,
        [
            "labelFontSize",
            "lineLimit(1)",
            "minimumScaleFactor(0.78)",
            "labelMaxWidth",
            "accessibilityTitle",
        ],
        "OrbitGlassDoor Variant 4 labels",
    )
    glass_txt = glass.read_text(encoding="utf-8")
    if ".font(AladdinFamilyType.body" in glass_txt:
        bad("OrbitGlassDoor still uses body for title")
    elif "AladdinFamilyType.caption" in glass_txt.split("overlay")[-1][:500]:
        bad("OrbitGlassDoor title still fixed caption (must scale with door)")
    elif "labelFontSize" in glass_txt and "design: .serif" in glass_txt:
        ok("OrbitGlassDoor: scaled serif title font")
    else:
        bad("OrbitGlassDoor: unexpected title font path")
    if "lineLimit(2)" in glass_txt:
        bad("OrbitGlassDoor has lineLimit(2) — wrap forbidden")
    else:
        ok("OrbitGlassDoor: no lineLimit(2)")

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
            ok(
                f"layout w={w}: edge={m['edge']:.1f}/{m['max_edge']:.1f} "
                f"gap={m['gap']:.1f} labelMax={m['label_max']}"
            )
        else:
            bad(
                f"layout w={w}: edge={m['edge']:.1f}/{m['max_edge']:.1f} "
                f"gap={m['gap']:.1f} labelMax={m['label_max']}"
            )

    # Variant 4: RU short titles fit chord budget @320 and @375 (with caption minScale 0.72).
    parsed = parse_ru_orbit_titles(ru_strings)
    expected = list(RU_ORBIT_LABELS)
    got = [
        parsed.get("main_orbit_door_safety"),
        parsed.get("main_orbit_door_tariffs"),
        parsed.get("main_orbit_door_analytics"),
        parsed.get("main_orbit_door_settings"),
        parsed.get("main_orbit_door_family_chat"),
        parsed.get("main_orbit_door_ai_chat"),
        parsed.get("main_orbit_door_ai_friends"),
    ]
    if got == expected:
        ok(f"RU orbit titles locked: {' · '.join(expected)}")
    else:
        bad(f"RU orbit titles mismatch got={got} expected={expected}")

    for w in (320, 375):
        m = layout_metrics(float(w))
        budget = float(m["label_max"])
        for label in RU_ORBIT_LABELS:
            est = estimate_caption_width(label, scale=0.72)
            if est <= budget + 0.5:
                ok(f"label fit w={w}: `{label}` est={est:.1f} ≤ {budget}")
            else:
                bad(f"label fit w={w}: `{label}` est={est:.1f} > {budget}")

    if FAIL:
        print(f"\nRESULT FAIL ({FAIL})")
        return 1
    print("\nRESULT PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
