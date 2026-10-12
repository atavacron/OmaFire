-- Fire Max 11 tablet controls (no hardware keyboard).
-- The on-screen keyboard (squeekboard) runs for the whole session; the bar's keyboard icon
-- toggles it (sunstone-osk). Hyprland ignores keybinds coming from the input method's virtual
-- keyboard, so window actions are bar buttons (sunstone-tablet), not on-screen keys.
-- "sunstone-osk start" applies the saved look (see-through level, dark/light; Setup > Keyboard)
-- and runs squeekboard with its own theme.
o.launch_on_start("sunstone-osk start")
-- Hides the keyboard when focus leaves every window (closed window, empty workspace).
o.launch_on_start("sunstone-osk watch")
-- Case cover (hall sensor, SW_LID): display off while closed, on when opened. Omarchy's own
-- lid binds stay (its lock and clamshell steps need ACPI's lid state, absent here); logind
-- ignores the lid (15-sunstone-lid.conf) because suspend has no resume path yet.
o.bind("switch:on:Lid Switch", nil, "omarchy-brightness-display --no-osd off", { locked = true })
o.bind("switch:off:Lid Switch", nil, "omarchy-brightness-display --no-osd on", { locked = true })
