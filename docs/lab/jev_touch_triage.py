#!/usr/bin/env python3
"""jev_touch_triage.py - one bounded Jev/System One request over the sunstone touch wall.

Judgment only: the model sees the state below, nothing else. It cannot read dmesg or the
device; every evidence line is copied from the machine.

    ~/AI/typesafe-setup/.venv/bin/python docs/lab/jev_touch_triage.py
"""
from __future__ import annotations

import os
import sys
import time

STATE = {
    "goal": "Get the touchscreen (and the picture) working on an Amazon Fire Max 11 (MT8188 "
            "'sunstone') running mainline Linux 7.2.3 + a DRM panel driver written for it.",
    "wall": "Two weeks of attempts. The display chain looks green from every log yet the panel "
            "is backlit and dark, and the touch controller never answers on I2C.",
    "hardware": {
        "soc": "MediaTek MT8188, PMIC MT6359",
        "panel": "Novatek NT36523B, 1200x2000 video-mode MIPI DSI, 4 lanes, backlight via LP8556 "
                 "over I2C (backlight proven on)",
        "touch": "the panel's own CTP, exposed as an i2c_hid device (hid-over-i2c 0603:6E0C) on "
                 "i2c bus 0 at address 0x0001; siblings 0-0038 focal_hid-over-i2c and "
                 "0-0041 ilitek_hid-over-i2c are the other SKUs",
        "bias": "TPS65132 (lcm_bias) at i2c 0x3e, generating the panel's AVDD/AVEE rails",
    },
    "evidence_measured_today": [
        "all five control lines the panel driver requests fail with -517 (EPROBE_DEFER) and the "
        "driver then treats them as ABSENT: enable(-517), ctp-rst(-517), avdd(-517), avee(-517), "
        "leden(-517). Only the pp1800 regulator is acquired.",
        "-517 is still returned 16 minutes after boot and after a full module rmmod+insmod at "
        "t=967 s, so this is not a probe-ordering race that resolves itself.",
        "the panel driver logs 'skipped (pw_ctp=1)' for its reset stage, i.e. the CTP never gets "
        "its reset pulse (the sequence is 1 -> 10 ms -> 0 -> 2 ms -> 1 -> 12 ms).",
        "the TPS65132 bias chip DOES answer on I2C this boot: reg 0x02<-0x82 ok, reg 0x03<-0x5b ok.",
        "the panel's DCS init is accepted cleanly on a fresh load: 349 writes, 0 failed, 8 ms; the "
        "DRM card builds, the CRTC is active, the plane is bound to the framebuffer, no DSI "
        "underrun, fbcon is bound and drawing into the buffer the CRTC scans, fb0 blank=0.",
        "the framebuffer is NOT being shown: a 300-row white band written into the scanned buffer "
        "produced no change on the glass (backlit, dark).",
        "the pinctrl controller IS bound (10005000.pinctrl -> mt8188-pinctrl) but /sys/bus/gpio/"
        "devices/ exposes only ONE gpiochip.",
        "the kernel config has CONFIG_PINCTRL_MT8188=y, CONFIG_GPIO_SHARED=y and "
        "CONFIG_GPIO_SHARED_PROXY=m; the tree builds gpio-shared-proxy.ko and the Arch rootfs "
        "loads it at boot via /etc/modules-load.d/gpio-shared-proxy.conf. The bring-up rootfs now "
        "in use (PID1 /bin/grok-init) loads it NOT at all, and it is not in lsmod.",
        "the panel driver's own source comment says these lines 'come from gpiolib-shared's proxy "
        "chip, whose ->can_sleep is set'.",
        "historically: when the same module ran its full power sequence on the Arch rootfs (proxy "
        "driver loaded by modules-load.d, module loaded drm=0), the CTP enumerated as "
        "hid-over-i2c 0603:6E0C and touch worked.",
    ],
    "constraints": [
        "no network on the device; only a USB serial console (one bounded reader)",
        "never reboot from the device shell (it hangs shutdown); power-cycle only",
        "the panel and the CTP share the same supply rail and reset domain by design",
        "the 1.8 V rail VRF18 is unwritable from the AP (a PMIC-protected LDO); a runtime OF "
        "overlay currently retargets those consumers to VAUX18 as a stand-in",
        "the vendor kernel is 5.10 and its .ko files cannot load into 7.2.3",
    ],
    "question_under_judgment": (
        "Given this evidence, what is the most likely explanation of the touch wall, and what single "
        "probe or change should be tried next?"
    ),
}

QUESTIONS = {
    "missing_proxy_driver_is_cause": {
        "instructions": (
            "Is the missing gpio-shared-proxy driver (every control line returning EPROBE_DEFER, so "
            "the CTP never receives its reset pulse) a sufficient explanation for the touch "
            "controller never answering on I2C?"
        ),
        "criteria": {
            "true": "A CTP that is powered but never reset would plausibly NACK/ENXIO exactly as observed",
            "false": "The evidence suggests something else is the primary blocker",
        },
    },
    "same_cause_dark_panel": {
        "instructions": (
            "Do the same deferred lines (the panel 'enable' line plus the AVDD/AVEE rail switches, "
            "all reported absent) plausibly also explain why the panel is backlit but shows no image, "
            "given the DCS init is accepted and the CRTC is active?"
        ),
        "criteria": {
            "true": "A panel with no enable/analog rails would stay dark while accepting DSI traffic",
            "false": "The picture failure needs a different explanation than the touch failure",
        },
    },
    "reset_alone_is_enough": {
        "instructions": (
            "If the proxy driver is loaded and the control lines become real, is running the CTP "
            "reset pulse likely to be SUFFICIENT for the touch controller to enumerate, or is a "
            "further step (core power, a longer/second reset dance, IRQ wiring) likely still needed?"
        ),
        "criteria": {
            "true": "Expect touch to enumerate once the lines are real and the reset pulse runs",
            "false": "Expect a further blocking step beyond the reset pulse",
        },
    },
    "next_probe": {
        "instructions": (
            "Which single next action best discriminates between the surviving explanations?"
        ),
        "criteria": {
            "load_proxy": (
                "Transfer and insmod gpio-shared-proxy.ko on the device, then reload the panel "
                "module and watch whether the five lines are acquired, whether the reset pulse "
                "stage runs, and whether the CTP answers"
            ),
            "verify_lines_directly": (
                "First prove what the proxy would provide: enumerate the gpiochips/lines and check "
                "which controller the panel node's lines resolve to, before loading anything"
            ),
            "power_rail_first": (
                "Treat the missing rails as primary: drive AVDD/AVEE and the panel enable line by "
                "another route (e.g. the PMIC/regulator or a direct pinctrl write) and see if the "
                "picture appears before touching the CTP"
            ),
            "ctp_only": (
                "Focus on the touch controller alone (I2C-level probing, HID descriptor reads, "
                "reset timing) and leave the picture for later"
            ),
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
         for n, v in QUESTIONS.items() if n != "next_probe"}
    q["next_probe"] = Choice(instructions=QUESTIONS["next_probe"]["instructions"],
                             criteria=QUESTIONS["next_probe"]["criteria"])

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
    for n in ("missing_proxy_driver_is_cause", "same_cause_dark_panel", "reset_alone_is_enough"):
        print(f"{n:34s} noul={a[n].noul:.3f}")
    c = a["next_probe"]
    print(f"{'next_probe':34s} choice={c.choice!r} confidence={c.confidence:.3f} probs={c.probabilities}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
