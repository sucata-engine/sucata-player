local runtime = sucata._runtime
local pads = runtime.api.gamepads
local MAX = sucata._max_gamepads
local buttons = sucata._gamepad_buttons
local axes = sucata._gamepad_axes
local gamepad_name = sucata._gamepad_name
local rumble = sucata._gamepad_rumble
local can_rumble = sucata._gamepad_can_rumble
local lower = string.lower

local gamepad = {}

local function lookup(map, name, fn)
  local index = map[name]
  if index ~= nil then
    return index
  end
  if type(name) ~= "string" then
    error(fn .. ": name must be a string", 3)
  end
  index = map[lower(name)]
  if index == nil then
    index = false
  end
  map[name] = index
  return index
end

local function make_check(field, fn)
  return function(name, slot)
    local index = lookup(buttons, name, fn)
    if slot ~= nil then
      if slot < 0 or slot >= MAX then
        return false, -1
      end
      local pad = pads[slot]
      if pad.connected == 0 or not index then
        return false, -1
      end
      return pad[field][index], slot
    end
    if not index then
      return false, -1
    end
    for i = 0, MAX - 1 do
      local pad = pads[i]
      if pad.connected ~= 0 and pad[field][index] then
        return true, i
      end
    end
    return false, -1
  end
end

gamepad.is_held = make_check("held", "is_held")
gamepad.is_pressed = make_check("pressed", "is_pressed")
gamepad.is_released = make_check("released", "is_released")

function gamepad.get_axis(name, slot)
  local index = lookup(axes, name, "get_axis")
  if slot ~= nil then
    if slot < 0 or slot >= MAX or not index then
      return 0, slot
    end
    local pad = pads[slot]
    if pad.connected == 0 then
      return 0, slot
    end
    return pad.axes[index], slot
  end
  if not index then
    return 0, -1
  end
  for i = 0, MAX - 1 do
    local pad = pads[i]
    if pad.connected ~= 0 then
      local value = pad.axes[index]
      if value ~= 0 then
        return value, i
      end
    end
  end
  return 0, -1
end

function gamepad.get_count()
  local count = 0
  for i = 0, MAX - 1 do
    if pads[i].connected ~= 0 then
      count = count + 1
    end
  end
  return count
end

function gamepad.is_connected(slot)
  return slot >= 0 and slot < MAX and pads[slot].connected ~= 0
end

function gamepad.get_info(slot)
  return gamepad_name(slot)
end

local DEFAULT_DURATION = 0.25

local function strength(value, fn, what)
  if type(value) ~= "number" then
    error(fn .. ": " .. what .. " must be a number between 0 and 1", 3)
  end
  if value < 0 then
    return 0
  end
  if value > 1 then
    return 1
  end
  return value
end

local function duration_ms(duration, fn)
  if duration == nil then
    duration = DEFAULT_DURATION
  elseif type(duration) ~= "number" then
    error(fn .. ": duration must be a number of seconds", 3)
  end
  if duration < 0 then
    duration = 0
  end
  return math.floor(duration * 1000 + 0.5)
end

local function each_slot(slot, triggers, a, b, ms)
  if slot ~= nil then
    if type(slot) ~= "number" or slot < 0 or slot >= MAX or pads[slot].connected == 0 then
      return false
    end
    return rumble(slot, triggers, a, b, ms)
  end
  local any = false
  for i = 0, MAX - 1 do
    if pads[i].connected ~= 0 and rumble(i, triggers, a, b, ms) then
      any = true
    end
  end
  return any
end

function gamepad.vibrate(intensity, duration, slot)
  local low, high
  if type(intensity) == "table" then
    low = strength(intensity.low or intensity[1] or 0, "vibrate", "intensity.low")
    high = strength(intensity.high or intensity[2] or 0, "vibrate", "intensity.high")
  else
    low = strength(intensity, "vibrate", "intensity")
    high = low
  end
  return each_slot(slot, false, low, high, duration_ms(duration, "vibrate"))
end

function gamepad.vibrate_triggers(left, right, duration, slot)
  left = strength(left, "vibrate_triggers", "left")
  right = strength(right == nil and left or right, "vibrate_triggers", "right")
  return each_slot(slot, true, left, right, duration_ms(duration, "vibrate_triggers"))
end

function gamepad.stop_vibration(slot)
  local motors = each_slot(slot, false, 0, 0, 0)
  local triggers = each_slot(slot, true, 0, 0, 0)
  return motors or triggers
end

function gamepad.can_vibrate(slot, kind)
  local triggers = kind == "triggers"
  if kind ~= nil and kind ~= "motors" and not triggers then
    error("can_vibrate: kind must be \"motors\" or \"triggers\"", 2)
  end
  if slot ~= nil then
    if type(slot) ~= "number" or slot < 0 or slot >= MAX or pads[slot].connected == 0 then
      return false
    end
    return can_rumble(slot, triggers)
  end
  for i = 0, MAX - 1 do
    if pads[i].connected ~= 0 and can_rumble(i, triggers) then
      return true
    end
  end
  return false
end

return gamepad
