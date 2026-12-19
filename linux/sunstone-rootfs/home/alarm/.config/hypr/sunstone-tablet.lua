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
-- Floating windows (Omarchy's Update/Install terminal) move above the keyboard while it is up.
o.launch_on_start("sunstone-osk fit")
-- The keyboard over the lock screen, so it can be unlocked by touch: squeekboard's layer
-- ("osk") is drawn above the session lock and takes input there (above_lock = 2; 1 would only
-- draw it). From omarchy-mobile's phone.lua.
hl.layer_rule({ match = { namespace = "^osk$" }, above_lock = 2 })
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
-- Power key (sunstone-power-key): a short press locks and blanks the screen, or wakes it; held
-- 0.6 s it opens Omarchy's system menu. The press that wakes the tablet from suspend also
-- arrives here and only lights the screen. Hyprland must not light the screen on the press
-- itself, or the release would turn it straight off again.
hl.unbind("XF86PowerOff")
o.bind("XF86PowerOff", "Power key (hold: system menu)", "sunstone-power-key down", { locked = true })
o.bind("XF86PowerOff", "Power key (press: lock, screen on/off)", "sunstone-power-key up", { locked = true, release = true })
hl.config({ misc = { key_press_enables_dpms = false } })

-- No mouse on this tablet, so the pointer is only ever left sitting on screen. Hide it once it
-- stops moving (Hyprland hides it after `inactive_timeout` seconds of no motion); nothing moves
-- it here, so it stays gone. Touches keep it hidden as well - cursor:hide_on_touch already
-- defaults to true - so a tap never brings it back.
hl.config({ cursor = { inactive_timeout = 1 } })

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
	-- swipe down from the top edge: the quick-settings sheet (omarchy-arm shell/plugins/quick-settings)
	hg.bind({ pattern = { kind = "edge", origin = "up", direction = "down" }, action = hl.dsp.exec_cmd("omarchy-shell shell toggle omarchy.quick-settings '{}'") })
	hg.gesture({ pattern = { kind = "swipe", fingers = 3, direction = "horizontal" }, action = "workspace" })
	hg.bind({ pattern = { kind = "swipe", fingers = 3, direction = "down" }, action = hl.dsp.window.close() })
	hg.bind({ pattern = { kind = "swipe", fingers = 3, direction = "up" }, action = hl.dsp.window.fullscreen({ mode = "maximized" }) })
end
