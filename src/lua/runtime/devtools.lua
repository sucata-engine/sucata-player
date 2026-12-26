local runtime = sucata._runtime
local api = runtime.api
local S = api.stats
local screen = api.screen
local ui = sucata.ui
local graphic = sucata.graphic
local time = sucata.time
local input = sucata.input

local devtools = { name = "sucata.devtools", order = -2000 }

local HISTORY = 120
local GRAPH_HEIGHT = 48
local MAX_ENTITIES = 200

local opened = false
local paused = false
local stepping = false
local saved_scale = 1
local history = {}
local head = 0

local bar_good = graphic.color(0.35, 0.85, 0.45, 0.85)
local bar_slow = graphic.color(0.95, 0.8, 0.25, 0.85)
local bar_bad = graphic.color(0.95, 0.35, 0.3, 0.85)
local bar_bg = graphic.color(0, 0, 0, 0.55)

function devtools.open()
  opened = true
end

function devtools.close()
  opened = false
end

function devtools.toggle()
  opened = not opened
end

function devtools.is_open()
  return opened
end

function devtools.pause()
  if not paused then
    saved_scale = time.get_time_scale()
    paused = true
  end
end

function devtools.resume()
  if paused then
    paused = false
    stepping = false
    time.set_time_scale(saved_scale)
  end
end

function devtools.step()
  devtools.pause()
  stepping = true
end

function devtools.tick()
  if input.is_pressed("f1") then
    opened = not opened
  end

  head = head % HISTORY + 1
  history[head] = S.frame_ms

  if paused then
    time.set_time_scale(stepping and saved_scale or 0)
  end
end

function devtools.late()
  if stepping then
    stepping = false
    time.set_time_scale(0)
  end
end

local function draw_graph()
  local width = HISTORY * 2
  local x = 10
  local y = screen.height - GRAPH_HEIGHT - 10
  graphic.rect(bar_bg, x - 2, y - 2, width + 4, GRAPH_HEIGHT + 4, 100000, 0, 1, 1, 0, 0, true)
  for i = 1, HISTORY do
    local index = (head + i - 1) % HISTORY + 1
    local ms = history[index]
    if ms then
      local h = math.min(ms / 33.3, 1) * GRAPH_HEIGHT
      local color = ms <= 16.7 and bar_good or ms <= 33.3 and bar_slow or bar_bad
      graphic.rect(color, x + (i - 1) * 2, y + GRAPH_HEIGHT - h, 2, h, 100001, 0, 1, 1, 0, 0, true)
    end
  end
end

local function label(text)
  ui.draw_label({ text = text })
end

local function draw_stats()
  ui.layout_row({ widths = { -1 } })
  label(string.format("FPS %d   frame %.2f ms", time.get_fps(), S.frame_ms))
  label(string.format("tick %.2f ms   draw %.2f ms", S.tick_ms, S.draw_ms))
  label(string.format("draw calls %d", S.draw_calls))
  label(string.format("textures %d (%.1f MB)", S.textures, S.texture_bytes / (1024 * 1024)))
  label(string.format("lua %.0f KB", collectgarbage("count")))
  local transport = package.loaded["sucata.transport"]
  if type(transport) == "table" then
    local net = transport.stats()
    label(string.format("net %d requests   %d connections   %d servers", net.pending_requests, net.connections, net.servers))
    label(string.format("net in %.1f KB   out %.1f KB", net.bytes_in / 1024, net.bytes_out / 1024))
  end
end

local function draw_controls()
  ui.layout_row({ widths = { 80, 60, -1 } })
  if ui.draw_button({ text = paused and "Resume" or "Pause" }) then
    if paused then
      devtools.resume()
    else
      devtools.pause()
    end
  end
  if ui.draw_button({ text = "Step" }) then
    devtools.step()
  end
  local changed, value = ui.draw_slider({ id = "sucata.devtools.scale", value = 1, low = 0.1, high = 2, step = 0.1 })
  if changed then
    if paused then
      saved_scale = value
    else
      time.set_time_scale(value)
    end
  end
end

local function draw_log(title, items, format)
  if ui.draw_header({ text = string.format("%s (%d)", title, #items) }) then
    ui.layout_row({ widths = { -1 } })
    for i = #items, 1, -1 do
      label(format(items[i]))
    end
  end
end

local function draw_field(id, key, value, state)
  local kind = type(value)
  if kind == "number" then
    ui.layout_row({ widths = { 110, -1 } })
    label(string.format("%s = %g", key, value))
    local _, submitted, text = ui.draw_textbox({ id = "sucata.devtools." .. id .. "." .. key, text = tostring(value) })
    if submitted then
      local number = tonumber(text)
      if number then
        state[key] = number
      end
    end
  elseif kind == "boolean" then
    ui.layout_row({ widths = { -1 } })
    if ui.draw_button({ text = string.format("%s = %s", key, tostring(value)) }) then
      state[key] = not value
    end
  else
    ui.layout_row({ widths = { -1 } })
    label(string.format("%s = %s", key, tostring(value)))
  end
end

local function draw_entities()
  local scene = package.loaded["sucata.scene"]
  if type(scene) ~= "table" then
    return
  end
  if not ui.draw_header({ text = string.format("Entities (%d)", scene.count()) }) then
    return
  end
  local ids = scene.get_entities()
  for i = 1, math.min(#ids, MAX_ENTITIES) do
    local id = ids[i]
    local state = scene.find_by_id(id)
    if state and ui.begin_treenode({ text = "#" .. tostring(id) }) then
      local keys = {}
      for key in pairs(state) do
        keys[#keys + 1] = key
      end
      table.sort(keys, function(a, b)
        return tostring(a) < tostring(b)
      end)
      for _, key in ipairs(keys) do
        draw_field(id, tostring(key), state[key], state)
      end
      ui.end_treenode()
    end
  end
end

local function format_error(msg)
  return msg
end

local function format_reload(entry)
  return entry.status .. "  " .. entry.path
end

function devtools.draw()
  if not opened then
    return
  end

  draw_graph()

  if ui.draw_window({ title = "Sucata DevTools", x = 10, y = 10, width = 340, height = 460 }) then
    draw_stats()
    draw_controls()
    draw_log("Errors", runtime.errors, format_error)
    draw_log("Reloads", runtime.reloads, format_reload)
    draw_entities()
    ui.end_window()
  end
end

return devtools
