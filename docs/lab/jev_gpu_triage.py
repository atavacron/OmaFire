#!/usr/bin/env python3
"""jev_gpu_triage.py - one bounded Jev/System One request over the sunstone GPU wall.

Judgment only: the model sees the state below, nothing else. It cannot read dmesg or the device;
every evidence line is copied from the machine.

    ~/AI/typesafe-setup/.venv/bin/python docs/lab/jev_gpu_triage.py
"""
from __future__ import annotations

import os
import sys
import time

STATE = {
    "goal": "Get an Omarchy/Hyprland desktop running on an Amazon Fire Max 11 (MediaTek MT8188 "
            "'sunstone') on mainline Linux 7.2.3, where the panel already works (it renders DRM "
            "content: a held modetest client's test pattern is visible on the glass).",
    "wall": "The compositor cannot start because there is no GPU render device; Hyprland/Aquamarine "
            "cannot create a renderer at all.",
    "hardware": {
        "soc": "MediaTek MT8188, PMIC MT6359, GPU = ARM Mali (DT compatible 'mediatek,mali' + "
               "'arm,mali-valhall')",
        "display": "Novatek NT36523B 1200x2000 DSI panel, DRM card0 + card0-DSI-1 working, backlight "
                   "LP8556 working, CRTC active",
        "userspace": "Hyprland 0.56.1, Mesa 26.2.2, sddm 0.21.0 (sddm fails: Qt6 libs absent), "
                     "seatd installed",
    },
    "evidence_measured": [
        "Hyprland fails: 'CDRMRenderer(drm): Can't create renderer, no matching devices found'; "
        "'drm: Failed to initialize renderer state for /dev/dri/card0'; "
        "'[EGL] eglInitialize errored out with EGL_NOT_INITIALIZED: DRI2: failed to get compatible "
        "render device'; before that, 'GBM: Failed to allocate a GBM buffer: bo null'.",
        "/dev/dri contains ONLY card0. There is no /dev/dri/renderD128 render node.",
        "CONFIG_DRM_PANFROST=y is built into the running kernel and is unpatched. Its OF match table "
        "contains 'mediatek,mt8188-mali', 'mediatek,mt8183-mali', 'arm,mali-bifrost', "
        "'arm,mali-valhall-jm'. The BUILT kernel image contains the string 'mediatek,mt8188-mali'.",
        "The running DT node mali@13000000 has compatible = 'mediatek,mali', 'arm,mali-valhall'. "
        "Neither string appears anywhere in the built kernel image, so NO driver matches and the "
        "node has never been probed (dmesg has no panfrost/mali probe lines at all).",
        "That vendor DT node HAS: reg, interrupts (5: named GPU MMU JOB EVENT PWR), "
        "operating-points-v2, #cooling-cells, ged-supply.",
        "That vendor DT node LACKS: clocks, clock-names, power-domains, mali-supply, sram-supply. "
        "Mainline panfrost requires clocks named core/coregroup/stacks and a power domain.",
        "Kernel log: 'mtk-power-controller 10006000.syscon: power-controller: sync_state() pending "
        "due to gpufreq' - MediaTek's vendor GPU-DVFS (gpufreq) is referenced by the DT device links; "
        "mainline has no such driver, and the message names the GPU's power domain as pending.",
        "Mainline kernels DO carry a complete gpu@13000000 node for this same SoC in mt8188.dtsi "
        "(clocks core/coregroup/stacks, power-domains, 3 interrupts) - a reference property set.",
        "No software-render compositor is installed (no sway/labwc/cage/weston/vkms userspace); "
        "Hyprland/Aquamarine exposes no software/pixman backend. Mesa has kms_swrast_dri.so, "
        "swrast_dri.so, mediatek_dri.so, zink_dri.so, panfrost_dri.so present.",
        "Mesa reports supported EGL client extensions including EGL_MESA_platform_gbm, "
        "EGL_EXT_platform_device and EGL_EXT_device_enumeration.",
    ],
    "constraints": [
        "RUNTIME ONLY: no kernel rebuild, no reflash of any partition. Out-of-tree modules can be "
        "built on the host (host gcc 16.1.0, kernel 7.2.3-dirty, vermagic matches) and insmod'ed; "
        "runtime device-tree overlays are applied with of_overlay_fdt_apply() exactly as two "
        "existing modules in this project already do.",
        "No network on the device: no pacman installs are possible.",
        "The device is reached only through one bounded USB-serial console reader.",
        "Credible but unverified: panfrost on this class of MediaTek SoC may also need its own "
        "power-domain sequencing that the vendor performed inside the gpufreq driver.",
    ],
    "question_under_judgment": (
        "Given this evidence, what is the most likely reason there is no GL render device, and what "
        "single probe or change should be tried next?"
    ),
}

QUESTIONS = {
    "compatible_mismatch_is_the_whole_cause": {
        "instructions": (
            "Is the vendor DT compatible ('mediatek,mali' / 'arm,mali-valhall', matching no built-in "
            "driver) by itself a sufficient explanation for the absence of any render node, given "
            "CONFIG_DRM_PANFROST=y and that the built kernel knows 'mediatek,mt8188-mali'?"
        ),
        "criteria": {
            "true": "A platform node whose compatible matches no driver is simply never probed, so no "
                    "render node exists - nothing else is needed to explain it",
            "false": "Something further (power, clocks, firmware) would still block a render node even "
                     "with a matching compatible",
        },
    },
    "clocks_and_pd_are_required": {
        "instructions": (
            "Will a runtime overlay that adds mainline's clocks (core/coregroup/stacks) and a "
            "power-domains property to the vendor mali node, plus the matching compatible, be "
            "ENOUGH for panfrost to bind - or will the absent properties we already know about "
            "still stop probe?"
        ),
        "criteria": {
            "true": "With compatible + clocks + power-domains present, panfrost should probe far "
                    "enough to create a render node",
            "false": "Panfrost will fail probe anyway (e.g. needs sram/mali supply regulators, a "
                     "different interrupt set, or firmware)",
        },
    },
    "gpufreq_blocks_gpu_power": {
        "instructions": (
            "The power controller reports 'sync_state() pending due to gpufreq' for the GPU domain. "
            "Is that pending dependency likely to prevent the GPU power domain from being enabled "
            "when panfrost probes, even after the overlay?"
        ),
        "criteria": {
            "true": "The vendor gpufreq link keeps the GPU domain off, so panfrost's power/clock "
                    "enable will fail or time out",
            "false": "sync_state pending is a benign ordering artefact and powering the domain from "
                     "panfrost will still work",
        },
    },
    "hyprland_needs_a_real_render_node": {
        "instructions": (
            "Does Hyprland 0.56 / Aquamarine have any viable path to run WITHOUT a DRM render node "
            "(e.g. a software EGL platform or GBM-on-card0 software rasterizer), given it enumerates "
            "EGL devices and reported 'no matching devices found'?"
        ),
        "criteria": {
            "true": "A software-only configuration exists that would let Hyprland start on card0 "
                    "alone",
            "false": "A real render node is required, so the GPU must come up first",
        },
    },
    "next_probe": {
        "instructions": (
            "Which single next action best discriminates between the surviving explanations?"
        ),
        "criteria": {
            "build_mali_overlay": (
                "Apply a runtime overlay that sets compatible=mediatek,mt8188-mali and adds "
                "mainline's clocks/clock-names/power-domains to the mali node, then re-probe and "
                "watch for panfrost binding and renderD128 appearing"
            ),
            "verify_dt_first": (
                "Before building anything, extract what panfrost's probe actually requires for this "
                "SoC from the kernel source and confirm the vendor node's gaps are exactly those "
                "properties (a static check against the built driver)"
            ),
            "strip_gpufreq_link": (
                "First neutralise the gpufreq device-link/power-domain dependency (delete the "
                "gpufreq node's links with an overlay) and see whether the GPU domain then powers on"
            ),
            "virtual_render_node": (
                "Create a render node another way (a virtual/software DRM render driver) and point "
                "EGL at it, leaving the Mali GPU alone"
            ),
            "software_egl_override": (
                "Keep the GPU untouched and instead force a software EGL/GBM configuration for "
                "Hyprland on card0"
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
    for n in ("compatible_mismatch_is_the_whole_cause", "clocks_and_pd_are_required",
              "gpufreq_blocks_gpu_power", "hyprland_needs_a_real_render_node"):
        print(f"{n:42s} noul={a[n].noul:.3f}")
    c = a["next_probe"]
    print(f"{'next_probe':42s} choice={c.choice!r} confidence={c.confidence:.3f} probs={c.probabilities}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
