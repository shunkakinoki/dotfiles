local hotkey = require("hs.hotkey")

local hyper = { "alt", "ctrl", "cmd", "shift" }

hs.window.animationDuration = 0

hotkey.bind(hyper, "\\", function()
	hs.reload()
end)

hs.alert.show("Config loaded")
