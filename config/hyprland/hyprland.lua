-- =============================================================================
-- Dracula Colors
-- =============================================================================
local colors = {
	background = "rgb(282a36)",
	currentline = "rgb(44475a)",
	foreground = "rgb(f8f8f2)",
	comment = "rgb(6272a4)",
	cyan = "rgb(8be9fd)",
	green = "rgb(50fa7b)",
	orange = "rgb(ffb86c)",
	pink = "rgb(ff79c6)",
	purple = "rgb(bd93f9)",
	red = "rgb(ff5555)",
	yellow = "rgb(f1fa8c)",
}

-- =============================================================================
-- Variables
-- =============================================================================
local mod = "SUPER"
local hyper = "CTRL + ALT + SHIFT + SUPER"
local home = os.getenv("HOME") or ""
local cursor_theme = "Adwaita"
local cursor_size = "24"

-- =============================================================================
-- Environment
-- =============================================================================
hl.env("XCURSOR_THEME", cursor_theme)
hl.env("XCURSOR_SIZE", cursor_size)
hl.env("HYPRCURSOR_SIZE", cursor_size)
hl.env("HYPRCURSOR_THEME", cursor_theme)
hl.env("GDK_SCALE", "1.5")
hl.env("QT_AUTO_SCREEN_SCALE_FACTOR", "1")
hl.env("QT_QPA_PLATFORM", "wayland")
hl.env("SDL_VIDEODRIVER", "wayland")
hl.env("MOZ_ENABLE_WAYLAND", "1")
hl.env("ELECTRON_OZONE_PLATFORM_HINT", "wayland")
hl.env("OZONE_PLATFORM", "wayland")
hl.env("GDK_BACKEND", "wayland")
hl.env("HYPRSHOT_DIR", home .. "/Desktop")
hl.env("NOCTALIA_PAM_SERVICE", "noctalia-shell")

-- =============================================================================
-- Startup & Reload
-- =============================================================================
hl.on("hyprland.start", function()
	hl.exec_cmd("dbus-update-activation-environment --systemd --all")
	hl.exec_cmd(
		"systemctl --user import-environment WAYLAND_DISPLAY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE XDG_RUNTIME_DIR HYPRLAND_INSTANCE_SIGNATURE XDG_SESSION_DESKTOP"
	)
	hl.exec_cmd(
		"sleep 1 && systemctl --user restart xdg-desktop-portal-hyprland && sleep 0.5 && systemctl --user restart xdg-desktop-portal-gtk && sleep 0.5 && systemctl --user restart xdg-desktop-portal"
	)

	-- Blue light filter
	hl.exec_cmd("hyprsunset")

	-- Clipboard persistence
	hl.exec_cmd("wl-clip-persist --clipboard regular")
end)

hl.on("config.reloaded", function()
	hl.exec_cmd("hyprctl setcursor " .. cursor_theme .. " " .. cursor_size)
end)

-- =============================================================================
-- Monitor (Framework 13" 2256x1504)
-- =============================================================================
hl.monitor({
	output = "eDP-1",
	mode = "2256x1504@60",
	position = "auto",
	scale = "1.0",
})

-- =============================================================================
-- Core Options (XWayland, Input, General, Dwindle, Decoration, Animations, Misc)
-- =============================================================================
hl.config({
	-- XWayland (sharp rendering at fractional scale)
	xwayland = {
		force_zero_scaling = true,
	},

	-- Input
	input = {
		kb_layout = "us",
		follow_mouse = 1,
		sensitivity = 0,

		touchpad = {
			natural_scroll = true,
			tap_to_click = true,
			drag_lock = true,
		},
	},

	-- General
	general = {
		gaps_in = 4,
		gaps_out = 8,
		border_size = 3,
		col = {
			active_border = { colors = { colors.purple, colors.pink }, angle = 45 },
			inactive_border = colors.currentline,
		},
		layout = "dwindle",
		allow_tearing = false,
		resize_on_border = true,
	},

	dwindle = {
		preserve_split = true,
	},

	-- Decoration
	decoration = {
		rounding = 8,

		blur = {
			enabled = true,
			size = 5,
			passes = 3,
			new_optimizations = true,
			xray = true,
		},

		shadow = {
			enabled = true,
			range = 15,
			render_power = 3,
			color = colors.background,
		},
	},

	-- Animations
	animations = {
		enabled = true,
	},

	-- Misc
	misc = {
		disable_hyprland_logo = true,
		disable_splash_rendering = true,
		force_default_wallpaper = 0,
		focus_on_activate = true,
		background_color = "rgb(000000)",
	},

	ecosystem = {
		no_update_news = true,
	},
})

hl.gesture({
	fingers = 4,
	direction = "horizontal",
	action = "workspace",
})

-- =============================================================================
-- Curves & Animations
-- =============================================================================
hl.curve("snap", { type = "bezier", points = { { 0.2, 1.0 }, { 0.3, 1.0 } } })
hl.curve("liner", { type = "bezier", points = { { 1, 1 }, { 1, 1 } } })

hl.animation({ leaf = "windows", enabled = true, speed = 2, bezier = "snap", style = "slide" })
hl.animation({ leaf = "windowsIn", enabled = true, speed = 2, bezier = "snap", style = "slide" })
hl.animation({ leaf = "windowsOut", enabled = true, speed = 2, bezier = "snap", style = "slide" })
hl.animation({ leaf = "windowsMove", enabled = true, speed = 2, bezier = "snap", style = "slide" })
hl.animation({ leaf = "border", enabled = true, speed = 1, bezier = "liner" })
hl.animation({ leaf = "borderangle", enabled = true, speed = 30, bezier = "liner", style = "loop" })
hl.animation({ leaf = "fade", enabled = true, speed = 3, bezier = "default" })
hl.animation({ leaf = "workspaces", enabled = true, speed = 3, bezier = "snap" })
hl.animation({ leaf = "specialWorkspace", enabled = true, speed = 3, bezier = "snap", style = "slidevert" })

-- =============================================================================
-- Window Rules
-- =============================================================================
hl.window_rule({
	name = "float-1password",
	match = { class = "^(1Password)$" },
	float = true,
})

hl.window_rule({
	name = "pip",
	match = { title = "^(Picture-in-Picture)$" },
	float = true,
	pin = true,
})

-- Screen-share indicator (auto-hide to special workspace)
hl.window_rule({
	name = "screen-share-indicator",
	match = { title = "^(.*)(is sharing (your screen|a window).*)$" },
	no_focus = true,
	workspace = "special:share silent",
})

-- Google Meet PIP
hl.window_rule({
	name = "google-meet-pip",
	match = { title = "^(Meet - .+)$" },
	float = true,
	pin = true,
	size = "320 540",
	move = "monitor_w-340 60",
})

-- Workspace assignments removed — forced workspace rules apply to ALL
-- windows of that class (including Cmd+N new windows), breaking expected
-- behavior. Use Super+G/S/D focus-or-launch bindings instead.

-- Settings management (float for audio/bluetooth GUIs)
hl.window_rule({
	name = "float-system-guis",
	match = { class = "^(org.pulseaudio.pavucontrol|.blueman-manager-wrapped|blueman-manager)$" },
	float = true,
})

-- Suppress maximize for all windows
hl.window_rule({
	name = "suppress-maximize-events",
	match = { class = ".*" },
	suppress_event = "maximize",
})

-- Slight opacity for visual depth
for _, app_class in ipairs({
	"com.mitchellh.ghostty",
	"discord",
	"google-chrome",
	"code",
	"Slack",
}) do
	hl.window_rule({
		name = "opacity-" .. app_class,
		match = { class = "^(" .. app_class .. ")$" },
		opacity = "0.90 0.80",
	})
end

-- Full opacity in fullscreen
hl.window_rule({
	name = "fullscreen-opaque",
	match = { fullscreen = true },
	opacity = "1.0 override 1.0 override",
})

-- Ghostty scratchpad
hl.window_rule({
	name = "ghostty-scratchpad",
	match = { class = "^(ghostty-scratchpad)$" },
	workspace = "special:scratchpad silent",
	float = true,
	size = "monitor_w*0.9 monitor_h*0.7",
	center = true,
})

-- =============================================================================
-- Layer Rules
-- =============================================================================
-- Clock widget transparency (match ghostty)
hl.layer_rule({
	name = "blur-eww-clock",
	match = { namespace = "^(eww-clock)$" },
	blur = true,
	ignore_alpha = 0.3,
})

-- Blur for noctalia-shell bar (frosted glass)
hl.layer_rule({
	name = "blur-noctalia",
	match = { namespace = "^(noctalia-.*)$" },
	blur = true,
	ignore_alpha = 0.3,
})

-- Blur for nwg-drawer
hl.layer_rule({
	name = "blur-nwg-drawer",
	match = { namespace = "^(gtk-layer-shell)$" },
	blur = true,
	ignore_alpha = 0.3,
})

-- =============================================================================
-- Keybinding Helpers
-- =============================================================================
local function focus_or_launch(class_name, cmd)
	return function()
		local windows = hl.get_windows({ class = class_name })
		if #windows > 0 then
			hl.dispatch(hl.dsp.focus({ window = windows[1] }))
		else
			hl.exec_cmd(cmd)
		end
	end
end

local function set_edp_scale(scale)
	hl.monitor({
		output = "eDP-1",
		mode = "preferred",
		position = "auto",
		scale = string.format("%.6f", scale),
	})
end

local function current_edp_scale()
	local mon = hl.get_monitor("eDP-1") or hl.get_monitors()[1]
	return (mon and mon.scale) or 1.0
end

local function toggle_display_scale()
	local s = current_edp_scale()
	set_edp_scale(s > 1.3 and 1.0 or 1.566667)
end

-- Valid scales for 2256x1504: 1.0, 1.333333, 1.566667, 2.0
local function zoom_in_display()
	local s = current_edp_scale()
	if s < 1.16 then
		s = 1.333333
	elseif s < 1.45 then
		s = 1.566667
	else
		s = 2.0
	end
	set_edp_scale(s)
end

local function zoom_out_display()
	local s = current_edp_scale()
	if s > 1.78 then
		s = 1.566667
	elseif s > 1.45 then
		s = 1.333333
	else
		s = 1.0
	end
	set_edp_scale(s)
end

-- =============================================================================
-- App Launch Hotkeys
-- =============================================================================
hl.bind(mod .. " + T", hl.dsp.exec_cmd("ghostty --gtk-single-instance=false"))
hl.bind(mod .. " + SHIFT + T", hl.dsp.exec_cmd("Telegram"))
hl.bind(mod .. " + G", focus_or_launch("google-chrome", "google-chrome-stable"))
hl.bind(mod .. " + S", hl.dsp.exec_cmd("slack"))
hl.bind(mod .. " + C", hl.dsp.exec_cmd("cursor"))
hl.bind(mod .. " + V", hl.dsp.exec_cmd("code"))
hl.bind(mod .. " + P", hl.dsp.exec_cmd("gtk-launch 1password"))
hl.bind(mod .. " + M", hl.dsp.exec_cmd("gtk-launch signal-desktop"))
hl.bind(mod .. " + D", focus_or_launch("discord", "discord"))
hl.bind(mod .. " + F", hl.dsp.exec_cmd("ghostty --gtk-single-instance=false -e yazi"))

-- =============================================================================
-- System GUIs (WiFi / Bluetooth / Audio)
-- =============================================================================
hl.bind(mod .. " + I", hl.dsp.exec_cmd("noctalia msg panel-toggle control-center network"))
hl.bind(mod .. " + B", hl.dsp.exec_cmd("blueman-manager"))
hl.bind(mod .. " + A", hl.dsp.exec_cmd("pavucontrol"))

-- =============================================================================
-- Handy speech-to-text
-- =============================================================================
hl.bind("ALT + SPACE", hl.dsp.exec_cmd("handy --toggle-transcription"))
hl.bind("ALT + SHIFT + SPACE", hl.dsp.exec_cmd("handy --toggle-post-process"))

-- =============================================================================
-- Launcher & Clipboard
-- =============================================================================
hl.bind(hyper .. " + SPACE", hl.dsp.exec_cmd("noctalia msg panel-toggle launcher"))
hl.bind(mod .. " + SPACE", function()
	local mon = hl.get_active_monitor()
	if mon and mon.name then
		hl.exec_cmd("nwg-drawer -o " .. mon.name)
	else
		hl.exec_cmd("nwg-drawer")
	end
end)
hl.bind(mod .. " + SHIFT + E", hl.dsp.exec_cmd("noctalia msg panel-toggle launcher /emo"))

-- =============================================================================
-- Window Management
-- =============================================================================
hl.bind(mod .. " + W", hl.dsp.window.move({ workspace = "special:minimized", follow = false }))
hl.bind(mod .. " + SHIFT + W", function()
	local ws = hl.get_workspace("special:minimized")
	if not ws then
		return
	end
	for _, win in ipairs(hl.get_windows({ workspace = ws })) do
		hl.dispatch(hl.dsp.window.move({ workspace = "e+0", follow = false, window = win }))
	end
end)
hl.bind(mod .. " + Q", hl.dsp.exec_cmd("~/.config/noctalia/scripts/quit-active-app.sh"))
hl.bind(mod .. " + SHIFT + F", hl.dsp.window.float({ action = "toggle" }))
hl.bind(hyper .. " + F", function()
	hl.dispatch(hl.dsp.window.move({ workspace = "empty" }))
	hl.dispatch(hl.dsp.window.fullscreen({ mode = "fullscreen" }))
end)
hl.bind("SUPER + CTRL + F", hl.dsp.window.fullscreen({ mode = "maximized" }))
hl.bind(mod .. " + SHIFT + Q", hl.dsp.exec_cmd("noctalia msg panel-toggle session"))
-- hyprshell handles Super+Tab / Super+Shift+Tab window switching

-- Focus (vim keys)
hl.bind(mod .. " + H", hl.dsp.focus({ direction = "left" }))
hl.bind(mod .. " + L", hl.dsp.focus({ direction = "right" }))
hl.bind(mod .. " + K", hl.dsp.focus({ direction = "up" }))
hl.bind(mod .. " + J", hl.dsp.focus({ direction = "down" }))

-- Focus (arrow keys)
hl.bind(mod .. " + left", hl.dsp.focus({ direction = "left" }))
hl.bind(mod .. " + right", hl.dsp.focus({ direction = "right" }))
hl.bind(mod .. " + up", hl.dsp.focus({ direction = "up" }))
hl.bind(mod .. " + down", hl.dsp.focus({ direction = "down" }))

-- Move windows (vim keys)
hl.bind(mod .. " + SHIFT + H", hl.dsp.window.move({ workspace = "r-1" }))
hl.bind(mod .. " + SHIFT + L", hl.dsp.window.move({ workspace = "r+1" }))
hl.bind(mod .. " + SHIFT + K", hl.dsp.window.move({ direction = "up" }))
hl.bind(mod .. " + SHIFT + J", hl.dsp.window.move({ direction = "down" }))

-- Move windows (arrow keys)
hl.bind(mod .. " + SHIFT + up", hl.dsp.window.move({ direction = "up" }))
hl.bind(mod .. " + SHIFT + down", hl.dsp.window.move({ direction = "down" }))

-- Move windows to empty workspace (arrow keys)
hl.bind(mod .. " + SHIFT + left", hl.dsp.window.move({ workspace = "empty" }))
hl.bind(mod .. " + SHIFT + right", hl.dsp.window.move({ workspace = "empty" }))

-- Swap windows (vim keys)
hl.bind(mod .. " + ALT + H", hl.dsp.window.swap({ direction = "left" }))
hl.bind(mod .. " + ALT + L", hl.dsp.window.swap({ direction = "right" }))
hl.bind(mod .. " + ALT + K", hl.dsp.window.swap({ direction = "up" }))
hl.bind(mod .. " + ALT + J", hl.dsp.window.swap({ direction = "down" }))

-- Swap windows (arrow keys)
hl.bind(mod .. " + ALT + SHIFT + left", hl.dsp.window.swap({ direction = "left" }))
hl.bind(mod .. " + ALT + SHIFT + right", hl.dsp.window.swap({ direction = "right" }))
hl.bind(mod .. " + ALT + SHIFT + up", hl.dsp.window.swap({ direction = "up" }))
hl.bind(mod .. " + ALT + SHIFT + down", hl.dsp.window.swap({ direction = "down" }))

-- Resize windows (arrow keys)
hl.bind(mod .. " + CTRL + left", hl.dsp.window.resize({ x = -20, y = 0, relative = true }), { repeating = true })
hl.bind(mod .. " + CTRL + right", hl.dsp.window.resize({ x = 20, y = 0, relative = true }), { repeating = true })
hl.bind(mod .. " + CTRL + up", hl.dsp.window.resize({ x = 0, y = -20, relative = true }), { repeating = true })
hl.bind(mod .. " + CTRL + down", hl.dsp.window.resize({ x = 0, y = 20, relative = true }), { repeating = true })

-- Resize windows (horizontal: ; and ')
hl.bind(mod .. " + semicolon", hl.dsp.window.resize({ x = -20, y = 0, relative = true }), { repeating = true })
hl.bind(mod .. " + apostrophe", hl.dsp.window.resize({ x = 20, y = 0, relative = true }), { repeating = true })

-- Resize windows (vertical: Ctrl + ; and ')
hl.bind(mod .. " + CTRL + semicolon", hl.dsp.window.resize({ x = 0, y = -20, relative = true }), { repeating = true })
hl.bind(mod .. " + CTRL + apostrophe", hl.dsp.window.resize({ x = 0, y = 20, relative = true }), { repeating = true })

-- =============================================================================
-- Workspaces
-- =============================================================================
for i = 1, 9 do
	hl.bind(mod .. " + " .. i, hl.dsp.focus({ workspace = i }))
	hl.bind(mod .. " + SHIFT + " .. i, hl.dsp.window.move({ workspace = i }))
end

-- Scroll through workspaces
hl.bind(mod .. " + mouse_down", hl.dsp.focus({ workspace = "e+1" }))
hl.bind(mod .. " + mouse_up", hl.dsp.focus({ workspace = "e-1" }))
hl.bind(mod .. " + n", hl.dsp.focus({ workspace = "empty" }))

-- Switch workspaces with Ctrl+Arrow (macOS-style)
hl.bind("CTRL + left", hl.dsp.focus({ workspace = "e-1" }))
hl.bind("CTRL + right", hl.dsp.focus({ workspace = "e+1" }))

-- Mouse window management
hl.bind(mod .. " + mouse:272", hl.dsp.window.drag(), { mouse = true })
hl.bind(mod .. " + mouse:273", hl.dsp.window.resize(), { mouse = true })

-- =============================================================================
-- Scratchpad & Recording
-- =============================================================================
hl.bind(mod .. " + CTRL + T", hl.dsp.exec_cmd("~/.config/hypr/scripts/toggle-terminal.sh"))
hl.bind(mod .. " + SHIFT + R", hl.dsp.exec_cmd("~/.config/hypr/scripts/record-screen.sh"))

-- Quick previous-window toggle (like macOS Cmd+`)
hl.bind(mod .. " + GRAVE", hl.dsp.focus({ last = true }))

-- =============================================================================
-- Screenshot (grim+slurp+swappy for annotated, hyprshot for quick)
-- =============================================================================
hl.bind(mod .. " + SHIFT + S", hl.dsp.exec_cmd('grim -g "$(slurp)" - | swappy -f -'))
hl.bind("PRINT", hl.dsp.exec_cmd("hyprshot -m region"))
hl.bind("SHIFT + PRINT", hl.dsp.exec_cmd("hyprshot -m window"))
hl.bind("CTRL + PRINT", hl.dsp.exec_cmd("hyprshot -m output"))

-- macOS-style screenshot & recording (Framework+Shift+3/5 via keyd -> Hyper+3/4/5)
hl.bind(hyper .. " + 3", hl.dsp.exec_cmd("hyprshot -m output"))
hl.bind(hyper .. " + 4", hl.dsp.exec_cmd("hyprshot -m region"))
hl.bind(hyper .. " + 5", hl.dsp.exec_cmd("~/.config/hypr/scripts/record-screen.sh"))

-- Color picker
hl.bind(mod .. " + PRINT", hl.dsp.exec_cmd("hyprpicker -a"))

-- Clipboard manager
hl.bind(mod .. " + SHIFT + V", hl.dsp.exec_cmd("noctalia msg panel-toggle clipboard"))

-- =============================================================================
-- Media / Hardware Keys (Framework 13 AI 300)
-- =============================================================================
-- F1: Mute speaker
hl.bind("XF86AudioMute", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"), { locked = true })
hl.bind("F1", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"), { locked = true })
-- F2: Volume down
hl.bind(
	"XF86AudioLowerVolume",
	hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-"),
	{ locked = true, repeating = true }
)
hl.bind("F2", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-"), { locked = true, repeating = true })
-- F3: Volume up
hl.bind(
	"XF86AudioRaiseVolume",
	hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%+"),
	{ locked = true, repeating = true }
)
hl.bind("F3", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%+"), { locked = true, repeating = true })
-- F4: Previous track
hl.bind("XF86AudioPrev", hl.dsp.exec_cmd("playerctl previous"), { locked = true })
hl.bind("F4", hl.dsp.exec_cmd("playerctl previous"), { locked = true })
-- F5: Next track
hl.bind("XF86AudioNext", hl.dsp.exec_cmd("playerctl next"), { locked = true })
hl.bind("F5", hl.dsp.exec_cmd("playerctl next"), { locked = true })
-- F6: Play/pause
hl.bind("XF86AudioPlay", hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
hl.bind("XF86AudioPause", hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
hl.bind("F6", hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
-- F7: Brightness down
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd("brightnessctl set 5%-"), { locked = true, repeating = true })
hl.bind("F7", hl.dsp.exec_cmd("brightnessctl set 5%-"), { locked = true, repeating = true })
-- F8: Brightness up
hl.bind("XF86MonBrightnessUp", hl.dsp.exec_cmd("brightnessctl set 5%+"), { locked = true, repeating = true })
hl.bind("F8", hl.dsp.exec_cmd("brightnessctl set 5%+"), { locked = true, repeating = true })
-- F9: Toggle display scale (1.0x <-> 1.567x)
hl.bind("XF86Display", toggle_display_scale, { locked = true })
hl.bind("F9", toggle_display_scale, { locked = true })
-- F10: Airplane mode
hl.bind("XF86RFKill", hl.dsp.exec_cmd("nmcli radio wifi toggle"), { locked = true })
hl.bind("F10", hl.dsp.exec_cmd("nmcli radio wifi toggle"), { locked = true })
-- F11: Print screen (full output via hyprshot)
hl.bind("F11", hl.dsp.exec_cmd("hyprshot -m output"))

-- =============================================================================
-- Display Zoom (Framework + / -, macOS-style)
-- =============================================================================
-- Keyd maps Framework+= / Framework+- to Hyper+= / Hyper+-
hl.bind(hyper .. " + equal", zoom_in_display, { repeating = true })
hl.bind(hyper .. " + minus", zoom_out_display, { repeating = true })

-- =============================================================================
-- Lock Screen
-- =============================================================================
local lock = "lock-screen"
hl.bind(hyper .. " + L", hl.dsp.exec_cmd(lock))
hl.bind("switch:on:Lid Switch", hl.dsp.exec_cmd(lock), { locked = true })
hl.bind("XF86PowerOff", hl.dsp.exec_cmd(lock), { locked = true })

-- =============================================================================
-- Notification Toggle
-- =============================================================================
hl.bind(mod .. " + SHIFT + D", hl.dsp.exec_cmd("noctalia msg panel-toggle control-center notifications"))
