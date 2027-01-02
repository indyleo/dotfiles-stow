-- ################################################################## --
--  _   _                  _                 _    _  __               --
-- | | | |_   _ _ __  _ __| | __ _ _ __   __| |  | |/ /___ _   _ ___  --
-- | |_| | | | | '_ \| '__| |/ _` | '_ \ / _` |  | ' // _ \ | | / __| --
-- |  _  | |_| | |_) | |  | | (_| | | | | (_| |  | . \  __/ |_| \__ \ --
-- |_| |_|\__, | .__/|_|  |_|\__,_|_| |_|\__,_|  |_|\_\___|\__, |___/ --
--        |___/|_|                                         |___/      --
-- ################################################################## --

local mainMod = "SUPER"

-- General Shell / Bar Stuff
hl.bind(mainMod .. " + Escape", hl.dsp.exec_cmd("qs ipc call shell closeAll"))
hl.bind(mainMod .. " + SHIFT + B", hl.dsp.exec_cmd("qs ipc call bar focus"))

-- --- Applications ---
hl.bind(mainMod .. " + Return", hl.dsp.exec_cmd(terminal))
hl.bind(mainMod .. " + F", hl.dsp.exec_cmd(fileManager))
hl.bind(mainMod .. " + B", hl.dsp.exec_cmd(browser))
hl.bind(mainMod .. " + M", hl.dsp.exec_cmd(musicPlayer))
hl.bind(mainMod .. " + SHIFT + D", hl.dsp.exec_cmd("vesktop"))
hl.bind(mainMod .. " + SHIFT + G", hl.dsp.exec_cmd("signal-desktop"))
hl.bind(mainMod .. " + SHIFT + N", hl.dsp.exec_cmd("feishin"))
hl.bind(mainMod .. " + SHIFT + T", hl.dsp.exec_cmd("steam"))

-- --- Launchers ---
hl.bind(mainMod .. " + D", hl.dsp.exec_cmd(menu))
hl.bind(mainMod .. " + R", hl.dsp.exec_cmd(command))
hl.bind(mainMod .. " + N", hl.dsp.exec_cmd("qs ipc call pick notes"))
hl.bind(mainMod .. " + SHIFT + C", hl.dsp.exec_cmd("qs ipc call clipboard toggle"))
hl.bind(mainMod .. " + SHIFT + E", hl.dsp.exec_cmd("qs ipc call pick emoji"))
hl.bind(mainMod .. " + CTRL + E", hl.dsp.exec_cmd("qs ipc call pick emoticonPicker"))
hl.bind(mainMod .. " + ALT + E", hl.dsp.exec_cmd("qs ipc call pick icon"))
hl.bind(mainMod .. " + SHIFT + P", hl.dsp.exec_cmd("qs ipc call powermenu toggle"))

-- --- Window Management ---
hl.bind(mainMod .. " + Q", hl.dsp.window.close())
hl.bind(mainMod .. " + SHIFT + Q", hl.dsp.exit())
hl.bind(mainMod .. " + SHIFT + R", hl.dsp.exec_cmd("hyprctl reload"))
hl.bind(mainMod .. " + SHIFT + Space", hl.dsp.window.float({ action = "toggle" }))
hl.bind(mainMod .. " + SHIFT + F", hl.dsp.window.fullscreen({ mode = "fullscreen", action = "toggle" }))

-- Pin window across workspaces
hl.bind(mainMod .. " + P", hl.dsp.window.pin())

-- Cycle through windows
hl.bind(mainMod .. " + Tab", hl.dsp.window.cycle_next())

-- Toggle split (dwindle layout)
hl.bind(mainMod .. " + SHIFT + J", hl.dsp.layout("togglesplit"))

-- Focus & Layout
hl.bind(mainMod .. " + H", hl.dsp.focus({ direction = "l" }))
hl.bind(mainMod .. " + L", hl.dsp.focus({ direction = "r" }))
hl.bind(mainMod .. " + K", hl.dsp.focus({ direction = "u" }))
hl.bind(mainMod .. " + J", hl.dsp.focus({ direction = "d" }))
hl.bind(mainMod .. " + SHIFT + equal", hl.dsp.layout("addmaster"))
hl.bind(mainMod .. " + SHIFT + minus", hl.dsp.layout("removemaster"))
hl.bind(mainMod .. " + SHIFT + S", hl.dsp.layout("swapwithmaster"))
hl.bind(mainMod .. " + ALT + S", hl.dsp.layout("focusmaster"))

-- Move windows with SUPER + CTRL + H/J/K/L
hl.bind(mainMod .. " + CTRL + H", hl.dsp.window.move({ direction = "l" }))
hl.bind(mainMod .. " + CTRL + L", hl.dsp.window.move({ direction = "r" }))
hl.bind(mainMod .. " + CTRL + K", hl.dsp.window.move({ direction = "u" }))
hl.bind(mainMod .. " + CTRL + J", hl.dsp.window.move({ direction = "d" }))

-- Resize windows with SUPER + ALT + H/J/K/L
hl.bind(mainMod .. " + ALT + H", hl.dsp.window.resize({ x = -30, y = 0, relative = true }), { repeating = true })
hl.bind(mainMod .. " + ALT + L", hl.dsp.window.resize({ x = 30, y = 0, relative = true }), { repeating = true })
hl.bind(mainMod .. " + ALT + K", hl.dsp.window.resize({ x = 0, y = -30, relative = true }), { repeating = true })
hl.bind(mainMod .. " + ALT + J", hl.dsp.window.resize({ x = 0, y = 30, relative = true }), { repeating = true })

-- --- System & Hardware ---
hl.bind("XF86MonBrightnessUp", hl.dsp.exec_cmd("qs ipc call osd briUp"), { repeating = true })
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd("qs ipc call osd briDown"), { repeating = true })
hl.bind(mainMod .. " + SHIFT + L", hl.dsp.exec_cmd("hyprlock"))

-- Volume
hl.bind(mainMod .. " + ALT + Up", hl.dsp.exec_cmd("qs ipc call osd volUp"), { repeating = true })
hl.bind(mainMod .. " + ALT + Down", hl.dsp.exec_cmd("qs ipc call osd volDown"), { repeating = true })
hl.bind(mainMod .. " + ALT + M", hl.dsp.exec_cmd("qs ipc call osd volToggle"), { repeating = true })
hl.bind("ALT + XF86AudioRaiseVolume", hl.dsp.exec_cmd("qs ipc call osd volUp"), { repeating = true })
hl.bind("ALT + XF86AudioLowerVolume", hl.dsp.exec_cmd("qs ipc call osd volDown"), { repeating = true })
hl.bind("ALT + XF86AudioMute", hl.dsp.exec_cmd("qs ipc call osd volToggle"), { repeating = true })

-- Microphone
hl.bind(mainMod .. " + SHIFT + Up", hl.dsp.exec_cmd("qs ipc call osd micUp"), { repeating = true })
hl.bind(mainMod .. " + SHIFT + Down", hl.dsp.exec_cmd("qs ipc call osd micDown"), { repeating = true })
hl.bind(mainMod .. " + SHIFT + M", hl.dsp.exec_cmd("qs ipc call osd micToggle"), { repeating = true })
hl.bind("SHIFT + XF86AudioRaiseVolume", hl.dsp.exec_cmd("qs ipc call osd micUp"), { repeating = true })
hl.bind("SHIFT + XF86AudioLowerVolume", hl.dsp.exec_cmd("qs ipc call osd micDown"), { repeating = true })
hl.bind("SHIFT + XF86AudioMicMute", hl.dsp.exec_cmd("qs ipc call osd micToggle"), { repeating = true })

-- --- Media Controls (Song) ---
hl.bind(mainMod .. " + Right", hl.dsp.exec_cmd("mediactl --source song next"), { locked = true })
hl.bind(mainMod .. " + Left", hl.dsp.exec_cmd("mediactl --source song previous"), { locked = true })
hl.bind(mainMod .. " + S", hl.dsp.exec_cmd("mediactl --source song play-pause"), { locked = true })
hl.bind(mainMod .. " + SHIFT + Right", hl.dsp.exec_cmd("mediactl --source song skip 10"), { repeating = true })
hl.bind(mainMod .. " + SHIFT + Left", hl.dsp.exec_cmd("mediactl --source song back 10"), { repeating = true })
hl.bind("XF86AudioNext", hl.dsp.exec_cmd("mediactl --source song next"), { locked = true })
hl.bind("XF86AudioPrev", hl.dsp.exec_cmd("mediactl --source song previous"), { locked = true })
hl.bind("XF86AudioPlay", hl.dsp.exec_cmd("mediactl --source song play-pause"), { locked = true })

-- --- Media Controls (Browser) ---
hl.bind(mainMod .. " + ALT + Right", hl.dsp.exec_cmd("mediactl --source browser next"), { locked = true })
hl.bind(mainMod .. " + ALT + Left", hl.dsp.exec_cmd("mediactl --source browser previous"), { locked = true })
hl.bind(mainMod .. " + ALT + S", hl.dsp.exec_cmd("mediactl --source browser play-pause"), { locked = true })
hl.bind(mainMod .. " + ALT + SHIFT + Right", hl.dsp.exec_cmd("mediactl --source browser skip 10"), { repeating = true })
hl.bind(mainMod .. " + ALT + SHIFT + Left", hl.dsp.exec_cmd("mediactl --source browser back 10"), { repeating = true })
hl.bind("ALT + XF86AudioNext", hl.dsp.exec_cmd("mediactl --source browser next"), { locked = true })
hl.bind("ALT + XF86AudioPrev", hl.dsp.exec_cmd("mediactl --source browser previous"), { locked = true })
hl.bind("ALT + XF86AudioPlay", hl.dsp.exec_cmd("mediactl --source browser play-pause"), { locked = true })

-- --- Screenshots & Recording ---
hl.bind("Print", hl.dsp.exec_cmd("qs ipc call screenshot region"))
hl.bind(mainMod .. " + Print", hl.dsp.exec_cmd("qs ipc call screenshot monitor"))
hl.bind(mainMod .. " + SHIFT + Print", hl.dsp.exec_cmd("qs ipc call screenshot full"))
hl.bind(mainMod .. " + CTRL + Print", hl.dsp.exec_cmd("qs ipc call screenshot window"))
hl.bind(mainMod .. " + ALT + R", hl.dsp.exec_cmd("qs ipc call recorder actionPicker"))

-- Periscope needs clicks to enter the Switch's IP: pull it over, press again to send it back.
hl.bind(mainMod .. " + CTRL + P", function()
	local w = hl.get_window(PERISCOPE)
	if not w then
		return
	end
	local target = (w.monitor and w.monitor.name == "OVERLAY") and "DP-1" or "OVERLAY"
	hl.dispatch(hl.dsp.window.move({ monitor = target, window = PERISCOPE }))
end)

-- --- Info / Scanning ---
hl.bind(mainMod .. " + ALT + C", hl.dsp.exec_cmd("qs ipc call screenshot color"))
hl.bind(mainMod .. " + CTRL + Q", hl.dsp.exec_cmd("qs ipc call screenshot qr"))
hl.bind(mainMod .. " + ALT + O", hl.dsp.exec_cmd("qs ipc call screenshot ocr"))

-- --- Wallpapers ---
hl.bind(mainMod .. " + SHIFT + W", hl.dsp.exec_cmd("qs ipc call wallpaper random"))
hl.bind(mainMod .. " + ALT + W", hl.dsp.exec_cmd("qs ipc call wallpaper picker"))

-- Input overlay
hl.bind(mainMod .. " + SHIFT + I", hl.dsp.exec_cmd("qs ipc call inputoverlay toggleHide"), { locked = true })
hl.bind(mainMod .. " + CTRL + I", hl.dsp.exec_cmd("qs ipc call numpad toggle"))

-- Privacy
hl.bind(mainMod .. " + SHIFT + X", hl.dsp.exec_cmd("qs ipc call privacy toggle"))

-- --- Workspaces (hyprsplit) ---
for i = 1, 6 do
	hl.bind(mainMod .. " + " .. i, hs.dsp.focus({ workspace = i }))
	hl.bind(mainMod .. " + SHIFT + " .. i, hs.dsp.window.move({ workspace = i, follow = false }))
	hl.bind(mainMod .. " + CTRL + " .. i, hs.dsp.window.move({ workspace = i, follow = true }))
end

-- Scroll through workspaces with SUPER + mouse wheel
hl.bind(mainMod .. " + mouse_down", hl.dsp.focus({ workspace = "e+1" }))
hl.bind(mainMod .. " + mouse_up", hl.dsp.focus({ workspace = "e-1" }))

-- Move active window to adjacent workspace and follow
hl.bind(mainMod .. " + CTRL + SHIFT + Right", hl.dsp.window.move({ workspace = "r+ 1", follow = true }))
hl.bind(mainMod .. " + CTRL + SHIFT + Left", hl.dsp.window.move({ workspace = "r- 1", follow = true }))

hl.bind(mainMod .. " + CTRL + D", hs.dsp.workspace.swap_monitors({ monitor1 = "current", monitor2 = "+1" }))
hl.bind(mainMod .. " + CTRL + G", hs.dsp.grab_rogue_windows())

-- --- VR desktop ---
hl.bind(mainMod .. " + V", hl.dsp.focus({ workspace = 19 }))
hl.bind(mainMod .. " + SHIFT + V", hl.dsp.window.move({ workspace = 19, follow = false }))
hl.bind(mainMod .. " + CTRL + V", hl.dsp.window.move({ workspace = 19, follow = true }))

-- --- Stream desktop ---
hl.bind(mainMod .. " + U", hl.dsp.focus({ workspace = 25 }))
hl.bind(mainMod .. " + SHIFT + U", hl.dsp.window.move({ workspace = 25, follow = false }))
hl.bind(mainMod .. " + CTRL + U", hl.dsp.window.move({ workspace = 25, follow = true }))

-- --- Scratchpads ---
hl.bind(mainMod .. " + T", hl.dsp.exec_cmd(scratchpad .. " termsc $SHELL"))
hl.bind(mainMod .. " + Y", hl.dsp.exec_cmd(scratchpad .. " yasc yazi"))
hl.bind(mainMod .. " + W", hl.dsp.exec_cmd(scratchpad .. " twtsc twt"))
hl.bind(mainMod .. " + Z", hl.dsp.exec_cmd(scratchpad .. " qalsc qalc"))
hl.bind(mainMod .. " + A", hl.dsp.exec_cmd(scratchpad .. " wiremixsc wiremix"))

-- --- Mouse Binds ---
hl.bind(mainMod .. " + mouse:272", hl.dsp.window.drag(), { mouse = true })
hl.bind(mainMod .. " + mouse:273", hl.dsp.window.resize(), { mouse = true })
