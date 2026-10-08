#!/usr/bin/env python3
"""jev_picture_triage.py — one bounded Jev/System One request over the sunstone
"lit-black picture" evidence, to rank what to probe next.

Judgment only: the model sees the state text below, nothing else. It cannot read
dmesg or the device; the evidence lines are copied verbatim from the device.

    ~/AI/typesafe-setup/.venv/bin/python docs/lab/jev_picture_triage.py
"""
from __future__ import annotations

import json
import os
import sys
import time

STATE = {
    "device": {
        "tablet": "Amazon Fire Max 11, MediaTek MT8188 (sunstone), PMIC MT6359",
        "kernel": "mainline Linux 7.2.3 (arm64), out-of-tree panel module panel_pwr_nt36523b",
        "panel": "Novatek NT36523B, 1200x2000 video-mode MIPI DSI, 4 lanes",
        "backlight": "LP8556 over I2C, PROVEN ON (regs replay, brightness 0xff, disp_pwm0 100% duty)",
        "drm": "card0 + card0-DSI-1 (bridge connector 36) / CRTC 61 active / plane 37 with fb 62",
        "console": "serial only (ttyGS0/ACM); no network on the device",
    },
    "observed_this_boot": [
        "[25.126774] panel_pwr_nt36523b 1c008000.disp_dsi0.0: prepare: drm, seq=kd_hsd",
        "[25.652332] mediatek-drm mediatek-drm.3.auto: [drm] Wait DSI IRQ(0x00000008) Timeout",
        "[25.652338] mediatek-drm mediatek-drm.3.auto: [drm] *ERROR* failed to switch cmd mode",
        "[25.652342] panel_pwr_nt36523b 1c008000.disp_dsi0.0:   init: write 0 (cmd 0xff, 2 bytes) failed: -62",
        "[31.484522] panel_pwr_nt36523b 1c008000.disp_dsi0.0:   init kd_hsd: 349 writes (1047 bytes), 0 failed",
        "[31.494559] WARNING: kernel/workqueue.c:2557 at __queue_delayed_work+0x128/0x140 (delayed work re-queued while pending; harmless)",
        "[31.497] panel_pwr_nt36523b 1c008000.disp_dsi0.0: enable (display already on from the init tail)",
        "[31.697993] mediatek-drm mediatek-drm.3.auto: [drm] fb0: mediatekdrmfb frame buffer device",
        "boot: framebuffer console (fbcon) is NOT bound to fb0 (vtcon0 is the dummy device); no client draws",
        "state now: a userspace helper holds DRM master with the CRTC on fb 62 (the kernel fbdev buffer, never written)",
    ],
    "already_ruled_out_by_measurement": [
        "panel bridge pre_enable DOES run at commit time (drm_panel_prepare -> panel_prepare is called; the earlier "
        "'bridge path never runs' hypothesis is dead)",
        "backlight is not the fault (proven on twice)",
        "no DSI video-path IRQ timeouts while the CRTC is active (DSI FIFO keeps up)",
        "the two known panel init blobs (kd_hsd 349 writes, tg_inx 339 writes) both give the same lit-black result",
        "plane formats AR24 and XR24 both tried; vdo_mode 0 and 1 both tried",
    ],
    "code_facts": [
        "mtk_dsi_host_transfer(): if DSI_MODE_CTRL still reads a video mode value it stops the engine and waits for "
        "VM_DONE (500 ms) to switch to cmd mode; on timeout the write fails -ETIME, then the saved video mode is restored",
        "the failing write is write 0 of the panel init (cmd 0xff, the page select); the other 348 writes then report success",
        "the 348 later writes average ~16.6 ms each, which equals one frame time of the 1200x2000 mode",
        "panel_prepare runs in the bridge pre_enable phase; the panel sets prepare_prev_first = true",
    ],
    "question_under_judgment": (
        "The glass is lit (backlight proven) but shows no image ('lit-black'). Which explanation for the missing "
        "picture is best supported, and what single probe should run next?"
    ),
}

QUESTIONS = {
    "fb_is_simply_black": {
        "instructions": (
            "Is the lit-black glass fully explained by the framebuffer content being entirely black — i.e. the "
            "display chain may be working and the panel is faithfully showing an all-zero, never-drawn buffer "
            "(no fbcon, no drawing client) — rather than by a fault in the DSI link or the panel?"
        ),
        "criteria": {
            "true": "Consistent with the evidence: nothing has ever drawn into the displayed buffer",
            "false": "The evidence points to a real link/panel fault independent of buffer content",
        },
    },
    "init_never_reached_panel": {
        "instructions": (
            "Did the panel fail to receive a valid init because its DCS init was transmitted while the DSI host "
            "was not in a usable state (the 'Wait DSI IRQ / failed to switch cmd mode' timeout and the -62 on the "
            "first page-select write), so the panel was never taken out of sleep correctly?"
        ),
        "criteria": {
            "true": "The timeout on write 0 is a sufficient cause of an uninitialised panel",
            "false": "The timeout is a cosmetic first-write artefact and the panel was initialised by the remaining writes",
        },
    },
    "wrong_sku_blob": {
        "instructions": (
            "Is it likely that the init sequence being sent belongs to the wrong panel variant for the glass that is "
            "actually fitted (a SKU mismatch between the DT/blobs and the physical panel)?"
        ),
        "criteria": {
            "true": "Plausible enough to be worth a targeted check",
            "false": "The evidence makes a SKU mismatch unlikely to be the cause",
        },
    },
    "timing_or_phy_wrong": {
        "instructions": (
            "Is it likely the DSI video timing / PLL / PHY configuration for the 1200x2000 video mode is wrong, so "
            "the panel cannot lock to the stream even though the DSI FIFO never underruns?"
        ),
        "criteria": {
            "true": "Wrong timing/PHY fits the 'active CRTC + no IRQ timeout + blank glass' combination",
            "false": "Timing/PHY errors would have produced additional observable errors that are absent",
        },
    },
    "next_probe": {
        "instructions": (
            "Which single next probe best discriminates between the surviving explanations for the missing picture?"
        ),
        "criteria": {
            "content_probe": (
                "Write a known high-contrast pattern (e.g. white/colour bands) into the framebuffer that the CRTC "
                "is scanning and have a human look at the glass"
            ),
            "init_ordering": (
                "Change the panel/DSI init ordering or the cmd-mode switch so the DCS init is provably delivered to "
                "a live DSI link, then re-observe"
            ),
            "transport_axes": (
                "Sweep the untried transport axes (vdo_mode 2-6, lane count, DSI format, alternate PLL/clock) with "
                "the modeset held"
            ),
            "blob_swap": (
                "Switch to the other init blob (tg_inx) and compare the glass"
            ),
        },
    },
}


def load_dotenv(path: str = os.path.expanduser("~/AI/typesafe-setup/.env")) -> None:
    """Minimal .env loader: KEY=value lines, # comments, no shell expansion."""
    if not os.path.isfile(path):
        return
    with open(path, encoding="utf-8") as fh:
        for raw in fh:
            line = raw.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            key, _, value = line.partition("=")
            os.environ.setdefault(key.strip(), value.strip().strip("'\""))


def main() -> int:
    from typesafe_sdk import Choice, Noul, TypeSafeClient
    from typesafe_sdk import TypeSafeAPIError, TypeSafeError

    load_dotenv()
    if not os.environ.get("TYPESAFE_API_KEY", "").strip():
        print("TYPESAFE_API_KEY unset", file=sys.stderr)
        return 2

    q = {
        "fb_is_simply_black": Noul(
            instructions=QUESTIONS["fb_is_simply_black"]["instructions"],
            criteria=QUESTIONS["fb_is_simply_black"]["criteria"],
        ),
        "init_never_reached_panel": Noul(
            instructions=QUESTIONS["init_never_reached_panel"]["instructions"],
            criteria=QUESTIONS["init_never_reached_panel"]["criteria"],
        ),
        "wrong_sku_blob": Noul(
            instructions=QUESTIONS["wrong_sku_blob"]["instructions"],
            criteria=QUESTIONS["wrong_sku_blob"]["criteria"],
        ),
        "timing_or_phy_wrong": Noul(
            instructions=QUESTIONS["timing_or_phy_wrong"]["instructions"],
            criteria=QUESTIONS["timing_or_phy_wrong"]["criteria"],
        ),
        "next_probe": Choice(
            instructions=QUESTIONS["next_probe"]["instructions"],
            criteria=QUESTIONS["next_probe"]["criteria"],
        ),
    }

    try:
        client = TypeSafeClient()
        started = time.perf_counter()
        resp = client.system_one(state=STATE, questions=q)
        ms = (time.perf_counter() - started) * 1000
    except TypeSafeError as exc:
        print(f"client/API failure: {exc}", file=sys.stderr)
        return 1

    a = resp.answers
    print(f"model={resp.model} usage={resp.usage} latency={ms:.0f}ms")
    for name in ("fb_is_simply_black", "init_never_reached_panel", "wrong_sku_blob", "timing_or_phy_wrong"):
        print(f"{name:26s} noul={a[name].noul:.3f}")
    c = a["next_probe"]
    print(f"{'next_probe':26s} choice={c.choice!r} confidence={c.confidence:.3f} probs={c.probabilities}")
    print(json.dumps({"choice": c.choice, "probs": c.probabilities, "confidence": c.confidence}, default=str))
    return 0


if __name__ == "__main__":
    sys.exit(main())
