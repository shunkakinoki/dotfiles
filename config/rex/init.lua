-- Keybindings ported from config/ghostty/config.

rex.action{
  name     = "send_keys",
  title    = "Send Keys",
  category = "Ghostty",
  args     = { keys = "array" },
  run      = function(ctx, args)
    for _, k in ipairs(args.keys) do
      rex.client.queue("pane.send_key", { key = k })
    end
  end,
}

local function send(...)
  return { keys = { ... } }
end

-- Clipboard
rex.bind("ctrl+shift+c", "pane.copy")
rex.bind("ctrl+shift+v", "pane.paste")
rex.bind("ctrl+v", "pane.paste")

-- Input
rex.bind("alt+backspace", "send_keys", send("alt+backspace"))
rex.bind("shift+enter", "send_keys", send("ctrl+j"))
rex.bind("ctrl+enter", "send_keys", send("ctrl+enter"))

-- Tabs
rex.bind("cmd+alt+left", "client.tab.previous")
rex.bind("cmd+alt+right", "client.tab.next")
rex.bind("cmd+shift+left", "client.tab.move.backward")
rex.bind("cmd+shift+up", "client.tab.move.backward")
rex.bind("cmd+shift+right", "client.tab.move.forward")
rex.bind("cmd+shift+down", "client.tab.move.forward")

-- Splits
rex.bind("ctrl+alt+h", "pane.focus.left")
rex.bind("ctrl+alt+j", "pane.focus.down")
rex.bind("ctrl+alt+k", "pane.focus.up")
rex.bind("ctrl+alt+l", "pane.focus.right")
rex.bind("ctrl+shift+\\", "pane.split.right")
rex.bind("ctrl+shift+=", "pane.split.right")
rex.bind("ctrl+shift+-", "pane.split.down")
rex.bind("ctrl+shift+z", "pane.zoom")
rex.bind("ctrl+shift+e", "pane.balance")
rex.bind("ctrl+shift+w", "pane.close")

-- opensessions (tmux prefix ctrl+b)
rex.bind("cmd+e", "send_keys", send("ctrl+b", "ctrl+t"))
rex.bind("cmd+shift+o", "send_keys", send("ctrl+b", "ctrl+s"))
rex.bind("cmd+o>s", "send_keys", send("ctrl+b", "ctrl+s"))
rex.bind("cmd+o>t", "send_keys", send("ctrl+b", "ctrl+t"))
for i = 1, 9 do
  rex.bind("cmd+o>" .. i, "send_keys", send("ctrl+b", "alt+" .. i))
end
