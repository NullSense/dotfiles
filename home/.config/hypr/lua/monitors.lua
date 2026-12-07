-- Canonical NVIDIA/Aquamarine output baseline. DP-1 stays 10-bit so the manual
-- HDR toggle can atomically switch between the normal sRGB desktop and BT.2020
-- PQ. DP-2 remains conservative at 8-bit because that monitor's link is flaky.
--
-- Scale is chosen by physical density, not by resolution. scale = PPI / 96, so
-- one logical pixel is the same size on every screen:
--   DP-1  3840x2160 on 69x39 cm -> 141.2 PPI / 96 = 1.47 -> 1.5 (clean divisor:
--         3840/1.5 = 2560, 2160/1.5 = 1440).
--   DP-2  2560x1440 on 60x34 cm -> 108.2 PPI / 96 = 1.13 -> 1.0 (1.25 would
--         make text ~8% smaller than DP-1; 1.0 is the closer integer).
-- At 2.0 DP-1 sat at 70.6 effective DPI vs DP-2's 108.2: every logical pixel was
-- physically 1.53x larger on the 4K, which no font setting can compensate for
-- because scale/PPI has to match across monitors. 1.5/1.0 leaves 15% residual.
-- DP-1 therefore becomes 2560x1440 logical too, matching DP-2 exactly (and the
-- dropdown box comes out identical on both), so DP-2's position is DP-1's
-- scaled width: 3840 / 1.5 = 2560.
hl.monitor({
    output = "DP-1",
    mode = "3840x2160@240",
    position = "0x0",
    scale = 1.5,
    bitdepth = 10,
})

hl.monitor({
    output = "DP-2",
    mode = "2560x1440@120",
    position = "2560x0",
    scale = 1.0,
    bitdepth = 8,
})

-- --- Per-monitor workspaces (desc:-matched) ---------------------------------
hl.workspace_rule({
    workspace = "1",
    monitor = "DP-1",
    default = true,
})

hl.workspace_rule({
    workspace = "2",
    monitor = "DP-1",
})

hl.workspace_rule({
    workspace = "3",
    monitor = "DP-2",
})

hl.workspace_rule({
    workspace = "4",
    monitor = "DP-1",
})

hl.workspace_rule({
    workspace = "5",
    monitor = "DP-1",
})

hl.workspace_rule({
    workspace = "6",
    monitor = "DP-1",
})

hl.workspace_rule({
    workspace = "7",
    monitor = "DP-1",
})

hl.workspace_rule({
    workspace = "8",
    monitor = "DP-1",
})

hl.workspace_rule({
    workspace = "9",
    monitor = "DP-1",
})

hl.workspace_rule({
    workspace = "10",
    monitor = "DP-1",
})

hl.workspace_rule({
    workspace = "11",
    monitor = "DP-2",
})

hl.workspace_rule({
    workspace = "special:dropdown",
})

hl.workspace_rule({
    workspace = "special:spotify",
    on_created_empty = "[float; size 1500 950] spotify-launcher",
})

