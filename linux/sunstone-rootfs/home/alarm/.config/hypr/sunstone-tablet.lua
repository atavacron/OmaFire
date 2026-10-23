-- Fire Max 11 tablet controls (no hardware keyboard).
-- The on-screen keyboard (squeekboard) runs for the whole session; the bar's keyboard icon
-- toggles it (sunstone-osk). Hyprland ignores keybinds coming from the input method's virtual
-- keyboard, so window actions are bar buttons (sunstone-tablet), not on-screen keys.
-- "sunstone-osk start" applies the saved look (see-through level, dark/light; Setup > Keyboard)
-- and runs squeekboard with its own theme.
o.launch_on_start("sunstone-osk start")
-- Qt apps (the Omarchy shell's text fields too) reach squeekboard through Wayland text-input,
-- not fcitx (off here). Also in ~/.config/environment.d/90-sunstone-osk.conf for apps the user
-- systemd starts; this covers what Hyprland starts itself, the shell included.
hl.env("QT_IM_MODULE", "wayland")
-- Hides the keyboard when focus leaves every window (closed window, empty workspace).
o.launch_on_start("sunstone-osk watch")
-- Auto-rotate the panel and touch with the accelerometer (mc3416 → iio-sensor-proxy);
-- `sunstone-autorotate lock|unlock|toggle` holds the current rotation.
o.launch_on_start("sunstone-autorotate")
-- Backlight follows the ambient light sensor; `sunstone-autobrightness lock|unlock|toggle` holds it.
o.launch_on_start("sunstone-autobrightness")
-- Case cover (hall sensor, SW_LID): display off while closed, on when opened. Hyprland matches
-- switch binds by input device name: ours is "gpio-keys" (the DT node), not the "Lid Switch" of
-- ACPI laptops, so Omarchy's own lid binds never fire here. logind suspends on the lid
-- (15-sunstone-lid.conf); blanking here only makes the panel go dark before that.
o.bind("switch:on:gpio-keys", nil, "omarchy-brightness-display --no-osd off", { locked = true })
o.bind("switch:off:gpio-keys", nil, "omarchy-brightness-display --no-osd on", { locked = true })
-- Power key: the press that wakes the tablet from suspend also arrives here; sunstone-power-key
-- drops it and opens Omarchy's system menu for any other press.
hl.unbind("XF86PowerOff")
o.bind("XF86PowerOff", "Power menu", "sunstone-power-key", { locked = true })

-- Touch gestures: hyprgrass (packaging/hyprgrass-sunstone, built for this exact Hyprland).
-- Hyprland's own touch edge swipe (gestures.workspace_swipe_touch) finds the edge from the
-- outer gap and border, and this layout has neither, so it never fires here.
--   swipe in from the right / left edge   next / previous workspace
--   swipe up from the bottom edge         the apps menu
--   3 fingers left / right                 change workspace, following the fingers
--   3 fingers down                         close the window
--   3 fingers up                           maximize / restore (as the bar button)
-- Hyprland loads plugins after reading the config and then reads it again, so the binds are
-- made on that second pass, once hyprgrass is loaded.
hl.plugin.load("/usr/lib/libhyprgrass.so")
local function hyprgrass_loaded()
	for _, plugin in ipairs(hl.get_loaded_plugins()) do
		if plugin.name == "hyprgrass" then return true end
	end
	return false
end
if hyprgrass_loaded() then
	hl.config({ plugin = { hyprgrass = { sensitivity = 4.0, edge_margin = 15 } } })
	local hg = hl.plugin.hyprgrass
	hg.bind({ pattern = { kind = "edge", origin = "right", direction = "left" }, action = hl.dsp.focus({ workspace = "e+1" }) })
	hg.bind({ pattern = { kind = "edge", origin = "left", direction = "right" }, action = hl.dsp.focus({ workspace = "e-1" }) })
	hg.bind({ pattern = { kind = "edge", origin = "down", direction = "up" }, action = hl.dsp.exec_cmd("omarchy-menu toggle apps") })
	hg.gesture({ pattern = { kind = "swipe", fingers = 3, direction = "horizontal" }, action = "workspace" })
	hg.bind({ pattern = { kind = "swipe", fingers = 3, direction = "down" }, action = hl.dsp.window.close() })
	hg.bind({ pattern = { kind = "swipe", fingers = 3, direction = "up" }, action = hl.dsp.window.fullscreen({ mode = "maximized" }) })
end
