-- Fire Max 11 tablet controls (no hardware keyboard).
-- The on-screen keyboard (squeekboard) runs for the whole session; the bar's keyboard icon
-- toggles it (sunstone-osk). Hyprland ignores keybinds coming from the input method's virtual
-- keyboard, so window actions are bar buttons (sunstone-tablet), not on-screen keys.
-- "sunstone-osk start" applies the saved look (see-through level, dark/light; Setup > Keyboard)
-- and runs squeekboard with its own theme.
o.launch_on_start("sunstone-osk start")
-- Hides the keyboard when focus leaves every window (closed window, empty workspace).
o.launch_on_start("sunstone-osk watch")
