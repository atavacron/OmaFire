#!/usr/bin/env python3
"""jev_path_forward.py — one bounded Jev/System One request over the sunstone
Sep-18 state, to rank the best path forward.

Judgment only: the model sees the state below, nothing else. Every evidence
line is copied from the device / checkpoints.

    ~/AI/typesafe-setup/.venv/bin/python docs/lab/jev_path_forward.py
"""
from __future__ import annotations

import os
import sys
import time

STATE = {
    "device": "Amazon Fire Max 11 (sunstone, MT8188), mainline Linux 7.2.3-dirty, ACM 0525:a4a7",
    "display_proven": [
        "labwc 0.20.2 + foot paints on DSI glass via WLR_RENDERER=pixman, WLR_NO_HARDWARE_CURSORS=1 (card2-DSI-1 this boot); user confirmed windowed terminal on glass",
        "Hyprland/Aquamarine cannot paint: no matching devices on mediatek card0 (kms_swrast and vgem+swrast both failed); Hyprland has no pixman path",
        "CMA 64M on p20 cmdline fixed labwc dumb ENOMEM (was 32M default); scanout dma_addr=0xfd900000; rollback image linux/boot-A-hybrid.img kept",
        "six vertical columns (5 black + 1 white) persist on EVERY transport tried: vdo_mode 0/1/2/3/6 identical, PLL 179333 identical to vendor 538x2 table; hardware cursor overlay (512x512 plane-3) disabled without effect",
        "panel reload re-enumerates DRM card (card0 -> card1/card2); must kill labwc+seatd before rmmod",
    ],
    "touch_proven": [
        "CTP enumerates (hid-over-i2c 0603:6E0C Touchscreen + Stylus, /dev/input/event0-2) via gpio-shared-proxy + panel CTP reset pulse + i2c-hid stack",
        "register framing PROVEN: registers are {reg_hi, reg_lo} big-endian; write {00 01} then read returns HID report descriptor bytes",
        "register 0x0060 reads 0f f0 0f f0 64 12, unchanged by bus reset; byte1 is 0xf0 not vendor-expected 0x65 app-fw marker",
        "feature report 0x02 readable ({02,0a}); 0x03 and 0x0A refuse GET (-EINVAL at every length)",
        "DECISIVE NEGATIVES: mode sweep {0x50,00/01/02/03} into feature 0x02 with four ~45s tap windows: mt-eint flat, 0 input events; command-register writes {00 05 00 69},{00 05 69 00},{00 05 50 01}: no IRQ reaction",
        "controller CAN assert IRQ (hardware reset moved mt-eint 10981->11035 one-off burst); it simply does not sense",
        "conclusion in checkpoint: NOT mode-gated by anything sendable; remaining = firmware state (bootloader vs app) or unemulated vendor init",
    ],
    "gpu_proven": [
        "sunstone_mali_fix reaches pm-domain core0: -110; Fire G57 is 2-core, mainline mt8188 data wants 3 PDs",
        "Mesa panfrost_dri.so present; GLES path needs panfrost SPM, not packages",
        "pixman path works around GPU entirely (labwc/cage); Hyprland needs real GLES",
    ],
    "persist_and_hygiene": [
        "boot-durable no-rmmod units STAGED in linux/rootfs but NOT installed; old sunstone-kiosk unit DISABLED on p26 (wedged boot 2026-09-18, oopsed DRM, killed ttyGS0)",
        "boot keeps drm=0; drm=1 is manual-load only; never drm=1 from a boot unit",
        "wlan0 needs CFG80211 rebuild + p20 flash (not yet attempted on this path)",
        "guardrails: never reboot/poweroff from shell; never flash p3/p4/p5; never skip-MFG4; never ECM/UDC steal (g_serial owns UDC, steal USB-darked); never unbind touch 0-0001",
    ],
    "question_under_judgment": (
        "Given this Sep-18 state, which workstream should lead next, which hypotheses "
        "about the six columns and the touch wall are best supported, and is it safe to "
        "persist boot units yet?"
    ),
}

QUESTIONS = {
    "columns_are_panel_init_or_dsc": {
        "instructions": (
            "Are the six vertical columns most likely a panel-init/DSC-compression "
            "mismatch (wrong init blob variant, DSC enable/params, or porch/timing in the "
            "mode struct) rather than a DSI video-flag/PLL/PHY error, given vdo_mode 0/1/2/3/6 "
            "and the PLL bump all render identically?"
        ),
        "criteria": {
            "true": "Init/DSC mismatch fits identical-columns-across-transports",
            "false": "Evidence still points to PHY/PLL/flags as the likelier cause",
        },
    },
    "touch_needs_fw_state_probe": {
        "instructions": (
            "Is the touch wall most likely a firmware-state problem (bootloader vs "
            "application firmware, decided by flash MID/DID/PID read and 0x0060 sampling "
            "across a real power cycle plus 0x0005/0x0006 register reads) rather than a "
            "command-channel or mode-gating problem, given the proven framing and the "
            "verified-negative mode sweep?"
        ),
        "criteria": {
            "true": "FW-state probe is the right next touch step; channel/mode work is done",
            "false": "Channel/mode work still has unexplored high-value moves",
        },
    },
    "persist_units_unsafe_yet": {
        "instructions": (
            "Is installing the staged boot-durable display units UNSAFE right now, given "
            "the 2026-09-18 kiosk wedge (oopsed DRM, killed ttyGS0) and the unresolved six "
            "columns — i.e. should persistence wait until columns are understood?"
        ),
        "criteria": {
            "true": "Persistence should wait; keep boot drm=0 and manual-load only",
            "false": "Persistence is safe enough to install now",
        },
    },
    "gpu_is_not_next": {
        "instructions": (
            "Should GPU/panfrost bring-up (2-core vs 3-PD mismatch, -110) explicitly NOT "
            "lead next, given pixman already delivers a working desktop and the display "
            "and touch walls are more blocking?"
        ),
        "criteria": {
            "true": "Defer GPU; pixman desktop unblocks validation without it",
            "false": "GPU should lead or co-lead next",
        },
    },
    "next_focus": {
        "instructions": "Which single workstream should lead next?",
        "criteria": {
            "display_columns": (
                "Chase the six columns: neighbouring-register reads are done for touch; "
                "for display, compare INX vs kd_hsd blobs field-by-field, try DSC on/off "
                "params, porch/mode-struct variants, one axis at a time with labwc held"
            ),
            "touch_fw_state": (
                "Chase touch firmware state: read 0x0005/0x0006 + flash MID/DID/PID, "
                "sample 0x0060 across a real chip power cycle, decide app-vs-bootloader, "
                "then emulate vendor fw-reset-state/touch-ready handshake or plan FW download"
            ),
            "persist_boot": (
                "Install and validate the staged boot-durable units (no-rmmod path) with "
                "drm=0 boot and a safe rollback, before further display/touch experiments"
            ),
            "gpu_panfrost": (
                "Fix panfrost bind (2-core vs 3-PD data, MFG4 sequencing) to unlock "
                "Hyprland GLES"
            ),
            "wifi": "Rebuild CFG80211 + flash p20 for wlan0",
        },
    },
}


def load_dotenv(path: str = os.path.expanduser("~/AI/typesafe-setup/.env")) -> None:
    if not os.path.isfile(path):
        return
    with open(path, encoding="utf-8") as fh:
        for raw in fh:
            line = raw.strip()
            if line and not line.startswith("#") and "=" in line:
                k, _, v = line.partition("=")
                os.environ.setdefault(k.strip(), v.strip().strip("'\""))


def main() -> int:
    from typesafe_sdk import Choice, Noul, TypeSafeClient
    from typesafe_sdk import TypeSafeError

    load_dotenv()
    if not os.environ.get("TYPESAFE_API_KEY", "").strip():
        print("TYPESAFE_API_KEY unset", file=sys.stderr)
        return 2

    q = {n: Noul(instructions=v["instructions"], criteria=v["criteria"])
         for n, v in QUESTIONS.items() if n != "next_focus"}
    q["next_focus"] = Choice(instructions=QUESTIONS["next_focus"]["instructions"],
                             criteria=QUESTIONS["next_focus"]["criteria"])

    try:
        client = TypeSafeClient()
        t0 = time.perf_counter()
        resp = client.system_one(state=STATE, questions=q)
        ms = (time.perf_counter() - t0) * 1000
    except TypeSafeError as exc:
        print(f"client/API failure: {exc}", file=sys.stderr)
        return 1

    a = resp.answers
    print(f"model={resp.model} usage={resp.usage} latency={ms:.0f}ms")
    for n in ("columns_are_panel_init_or_dsc", "touch_needs_fw_state_probe",
              "persist_units_unsafe_yet", "gpu_is_not_next"):
        print(f"{n:32s} noul={a[n].noul:.3f}")
    c = a["next_focus"]
    print(f"{'next_focus':32s} choice={c.choice!r} confidence={c.confidence:.3f} probs={c.probabilities}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
