-- Fire Max 11 tablet controls (no hardware keyboard).
-- The on-screen keyboard (squeekboard) runs for the whole session; the bar's keyboard icon
-- toggles it (sunstone-osk). Hyprland ignores keybinds coming from the input method's virtual
-- keyboard, so window actions are bar buttons (sunstone-tablet), not on-screen keys.
-- GTK_THEME: squeekboard's own theme (~/.local/share/themes/Sunstone-OSK, a transparent window);
-- the see-through key colours are in ~/.config/gtk-3.0/gtk.css.
o.launch_on_start("env GTK_THEME=Sunstone-OSK:dark squeekboard")
