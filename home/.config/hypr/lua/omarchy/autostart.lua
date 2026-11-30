-- VENDORED SNAPSHOT of omarchy default/hypr/autostart (omarchy a3aedb0c, converted from hyprlang).
-- The old hyprland.conf `source`d the live file; Lua cannot, so omarchy updates no longer
-- propagate here automatically. Re-diff against ~/.local/share/omarchy after `omarchy` updates.

-- Slow app launch fix -- set systemd vars

hl.on("hyprland.start", function()
    hl.exec_cmd("uwsm-app -- hypridle")
    hl.exec_cmd("uwsm-app -- mako")
    hl.exec_cmd("! omarchy-toggle-enabled waybar-off && uwsm-app -- waybar")
    hl.exec_cmd("uwsm-app -- fcitx5 --disable notificationitem")
    -- LOCAL CHANGE (not omarchy): each monitor gets its own render of the
    -- wallpaper (wallpaper-crop --restore); plain swaybg if that fails. uv lives
    -- in the proto shims, which Hyprland's PATH lacks.
    hl.exec_cmd("uwsm-app -- sh -c 'PATH=$HOME/.local/share/proto/shims:$PATH wallpaper-crop --restore "
        .. "|| exec swaybg -i ~/.config/omarchy/current/background -m fill'")
    hl.exec_cmd("uwsm-app -- swayosd-server")
    hl.exec_cmd("/usr/lib/polkit-gnome/polkit-gnome-authentication-agent-1")
    hl.exec_cmd("omarchy-first-run")
    hl.exec_cmd("omarchy-powerprofiles-init")
    hl.exec_cmd("uwsm-app -- omarchy-hyprland-monitor-watch")
    hl.exec_cmd("systemctl --user import-environment $(env | cut -d'=' -f 1)")
    hl.exec_cmd("dbus-update-activation-environment --systemd --all")
end)

