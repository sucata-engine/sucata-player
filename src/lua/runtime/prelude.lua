local ffi = require("ffi")

table.unpack = table.unpack or unpack
table.pack = table.pack or function(...)
  return { n = select("#", ...), ... }
end
math.tointeger = math.tointeger or function(x)
  if type(x) == "number" and x == math.floor(x) and x >= -2 ^ 53 and x <= 2 ^ 53 then
    return x
  end
  return nil
end
math.type = math.type or function(x)
  if type(x) ~= "number" then
    return nil
  end
  if x == math.floor(x) and x >= -2 ^ 53 and x <= 2 ^ 53 then
    return "integer"
  end
  return "float"
end
math.maxinteger = math.maxinteger or 2 ^ 53
math.mininteger = math.mininteger or -2 ^ 53

ffi.cdef [[
typedef struct {
  double delta;
  double raw_delta;
  double time_scale;
  double fps;
} sucata_time;

typedef struct {
  double width;
  double height;
} sucata_screen;

typedef struct {
  double tick_ms;
  double draw_ms;
  double frame_ms;
  double texture_bytes;
  int32_t draw_calls;
  int32_t textures;
  double audio_ms;
  double present_ms;
  double late_ms;
} sucata_stats;

typedef struct {
  bool keys_down[512];
  bool keys_pressed[512];
  bool keys_released[512];
  uint32_t mods;
  float mouse_pos[2];
  float mouse_delta[2];
  float scroll[2];
  bool btn_down[3];
  bool btn_pressed[3];
  bool btn_released[3];
  uint32_t last_char;
} sucata_input;

typedef struct {
  uint32_t tex;
  int32_t z;
  float x, y, w, h;
  float rotation;
  float scale_x, scale_y;
  float origin_x, origin_y;
  int32_t fixed;
  int32_t tiled;
  uint32_t shader;
  float tile_w, tile_h;
} sucata_quad;

typedef struct {
  uint32_t font;
  int32_t z;
  float x, y;
  float size;
  float rotation;
  float scale_x, scale_y;
  float origin_x, origin_y;
  float color[4];
  float opacity;
  int32_t fixed;
  int32_t align;
  float max_width;
  uint32_t shader;
} sucata_text;

typedef struct {
  int32_t connected;
  bool held[32];
  bool pressed[32];
  bool released[32];
  float axes[8];
} sucata_gamepad;

typedef struct {
  float x, y;
} sucata_mouse;

typedef struct {
  uint32_t tex;
  int32_t z;
  int32_t fixed;
  uint32_t shader;
  float color[4];
  float points[8];
} sucata_shape;

typedef struct {
  float position[2];
  float zoom;
  float rotation;
} sucata_camera;

typedef struct {
  sucata_time *time;
  sucata_input *input;
  sucata_screen *screen;
  void (*rect)(uint32_t, float, float, float, float, int32_t);
  void (*rect_ex)(sucata_quad *);
  void (*text)(const char *, size_t, float, float, float, int32_t);
  void (*text_ex)(const char *, size_t, sucata_text *);
  sucata_mouse *mouse;
  sucata_camera *camera;
  sucata_gamepad *gamepads;
  int32_t (*is_hover)(const char *, size_t, float, float, float, float, int32_t, int32_t);
  sucata_stats *stats;
  void (*shape)(sucata_shape *);
} sucata_api;
]]

local sizes = sucata._sizes
assert(ffi.sizeof("sucata_time") == sizes.time, "sucata: sucata_time layout mismatch")
assert(ffi.sizeof("sucata_screen") == sizes.screen, "sucata: sucata_screen layout mismatch")
assert(ffi.sizeof("sucata_input") == sizes.input, "sucata: sucata_input layout mismatch")
assert(ffi.sizeof("sucata_api") == sizes.api, "sucata: sucata_api layout mismatch")
assert(ffi.sizeof("sucata_quad") == sizes.quad, "sucata: sucata_quad layout mismatch")
assert(ffi.sizeof("sucata_text") == sizes.text, "sucata: sucata_text layout mismatch")
assert(ffi.sizeof("sucata_gamepad") == sizes.gamepad, "sucata: sucata_gamepad layout mismatch")
assert(ffi.sizeof("sucata_mouse") == sizes.mouse, "sucata: sucata_mouse layout mismatch")
assert(ffi.sizeof("sucata_camera") == sizes.camera, "sucata: sucata_camera layout mismatch")
assert(ffi.sizeof("sucata_stats") == sizes.stats, "sucata: sucata_stats layout mismatch")
assert(ffi.sizeof("sucata_shape") == sizes.shape, "sucata: sucata_shape layout mismatch")

local resolve_path = sucata._resolve_path
local native_path = sucata._native_path
local raw_load = ffi.load
local LIB_EXT = ffi.os == "Windows" and ".dll" or ffi.os == "OSX" and ".dylib" or ".so"

ffi.load = function(name, global)
  if type(name) ~= "string" then
    error("ffi.load: name must be a string", 2)
  end
  if not name:find("://", 1, true) then
    return raw_load(name, global)
  end
  local native = name:match("^native://(.+)$")
  if native then
    local path = native_path(native)
    if not path then
      error("ffi.load: no native library \"" .. native .. "\" for this platform in manifest.lua (native." .. native .. ")", 2)
    end
    local ok, lib = pcall(raw_load, path, global)
    if not ok then
      error(lib, 2)
    end
    return lib
  end
  local path = resolve_path(name)
  local ok, lib = pcall(raw_load, path, global)
  if ok then
    return lib
  end
  if path:sub(-#LIB_EXT) ~= LIB_EXT then
    local ok_ext, lib_ext = pcall(raw_load, path .. LIB_EXT, global)
    if ok_ext then
      return lib_ext
    end
  end
  error(lib, 2)
end

local api = ffi.cast("sucata_api *", sucata._ffi)
local T = api.time
local c_rect = api.rect
local c_rect_ex = api.rect_ex
local c_text = api.text
local c_text_ex = api.text_ex
local c_shape = api.shape

local traceback = debug.traceback
local report_error = sucata._error

local MAX_ERRORS = 20
local errors = {}

local function push_error(msg)
  errors[#errors + 1] = msg
  if #errors > MAX_ERRORS then
    table.remove(errors, 1)
  end
end

local runtime = {
  api = api,
  traceback = traceback,
  errors = errors,
  push_error = push_error,
  report = function(where, err)
    local msg = where .. " " .. tostring(err)
    push_error(msg)
    report_error(msg)
  end,
}
sucata._runtime = runtime

local debug_info_warned = false
sucata.window.show_debug_info = function(show)
  if not debug_info_warned then
    debug_info_warned = true
    io.write("\27[33m[WARN] sucata.window.show_debug_info is deprecated: press F1 or call sucata.devtools.open() to see the DevTools\27[0m\n")
  end
  if not sucata.debug then
    return
  end
  if show then
    sucata.devtools.open()
  elseif rawget(sucata, "devtools") then
    sucata.devtools.close()
  end
end

local graphic = sucata.graphic
local make_sprite = graphic._sprite
local load_font = graphic.load_font
local rect_table = graphic._rect_table
local text_table = graphic._text_table
graphic._sprite = nil
graphic._rect_table = nil
graphic._text_table = nil

graphic.load_texture = function(path, r, g, b, a)
  if type(path) ~= "string" and type(path) ~= "number" then
    error("load_texture: path must be a string or a texture handle", 2)
  end
  return make_sprite(path, r, g, b, a)
end

graphic.color = function(r, g, b, a)
  return make_sprite("", r, g, b, a)
end

graphic.load_atlas = function(path, cell_w, cell_h, spacing, margin, r, g, b, a)
  if type(path) ~= "string" and type(path) ~= "number" then
    error("load_atlas: path must be a string or a texture handle", 2)
  end
  if type(cell_w) ~= "number" or cell_w <= 0 then
    error("load_atlas: cell width must be a positive number", 2)
  end
  cell_h = cell_h or cell_w
  spacing = spacing or 0
  margin = margin or 0
  return setmetatable({}, {
    __index = function(frames, index)
      if type(index) ~= "number" or index < 1 or index % 1 ~= 0 then
        return nil
      end
      local handle = make_sprite(path, r, g, b, a, cell_w, cell_h, spacing, margin, index - 1)
      rawset(frames, index, handle)
      return handle
    end,
  })
end

local textures = {}
local fonts = {}

local function texture_of(value)
  if value == nil then
    return 0
  end
  local handle = textures[value]
  if handle then
    return handle
  end
  if type(value) ~= "string" then
    error("texture must be a handle from load_texture, load_atlas or color, or a path", 3)
  end
  handle = make_sprite(value)
  textures[value] = handle
  return handle
end

local function font_of(value)
  if value == nil then
    return 0
  end
  if type(value) == "number" then
    return value
  end
  local handle = fonts[value]
  if handle then
    return handle
  end
  if type(value) ~= "string" then
    error("font must be a handle from load_font or a path", 3)
  end
  handle = load_font(value)
  fonts[value] = handle
  return handle
end

local quad = ffi.new("sucata_quad")
local rect_args = {}

graphic.rect = function(tex, x, y, w, h, z, rotation, scale_x, scale_y, origin_x, origin_y, fixed,
                        tiled, tile_w, tile_h, shader, shader_args)
  if type(tex) ~= "number" then
    tex = texture_of(tex)
  end
  if rotation == nil and scale_x == nil and origin_x == nil and fixed == nil and tiled == nil and shader == nil then
    c_rect(tex, x, y, w, h, z or 0)
    return
  end
  scale_x = scale_x or 1
  origin_x = origin_x or 0
  if shader_args ~= nil then
    local t = rect_args
    t.texture, t.x, t.y, t.width, t.height, t.z_index = tex, x, y, w, h, z or 0
    t.rotation, t.scale_x, t.scale_y = rotation or 0, scale_x, scale_y or scale_x
    t.origin_x, t.origin_y = origin_x, origin_y or origin_x
    t.fixed, t.tiled, t.shader = fixed == true, tiled == true, shader or 0
    t.tile_width, t.tile_height = tile_w or 0, tile_h or tile_w or 0
    t.shader_args = shader_args
    rect_table(t)
    t.shader_args = nil
    return
  end
  local q = quad
  q.tex = tex
  q.x, q.y, q.w, q.h = x, y, w, h
  q.z = z or 0
  q.rotation = rotation or 0
  q.scale_x, q.scale_y = scale_x, scale_y or scale_x
  q.origin_x, q.origin_y = origin_x, origin_y or origin_x
  q.fixed = fixed and 1 or 0
  q.tiled = tiled and 1 or 0
  q.tile_w, q.tile_h = tile_w or 0, tile_h or tile_w or 0
  q.shader = shader or 0
  c_rect_ex(q)
end

local shape = ffi.new("sucata_shape")
local sqrt = math.sqrt

local function shape_color(color, fn)
  local s = shape
  if color == nil or color == true then
    s.tex = 0
    s.color[0], s.color[1], s.color[2], s.color[3] = 1, 1, 1, 1
  elseif type(color) == "number" then
    s.tex = color
  elseif type(color) == "table" then
    s.tex = 0
    s.color[0] = color.r or color[1] or 1
    s.color[1] = color.g or color[2] or 1
    s.color[2] = color.b or color[3] or 1
    s.color[3] = color.a or color[4] or 1
  else
    error(fn .. ": color must be a handle from graphic.color or a table {r, g, b, a}", 3)
  end
end

local function vector(v, fn, name)
  if type(v) ~= "table" then
    error(fn .. ": " .. name .. " must be a Vector2 {x = ..., y = ...}", 3)
  end
  return v.x or v[1] or 0, v.y or v[2] or 0
end

local function emit_shape(z, fixed, ax, ay, bx, by, cx, cy, dx, dy)
  local s = shape
  local p = s.points
  p[0], p[1], p[2], p[3], p[4], p[5], p[6], p[7] = ax, ay, bx, by, cx, cy, dx, dy
  s.z = z or 0
  s.fixed = fixed and 1 or 0
  s.shader = 0
  c_shape(s)
end

local function emit_line(ax, ay, bx, by, thickness, z, fixed)
  local dx, dy = bx - ax, by - ay
  local length = sqrt(dx * dx + dy * dy)
  if length == 0 then
    return
  end
  local half = (thickness or 1) * 0.5 / length
  local nx, ny = -dy * half, dx * half
  emit_shape(z, fixed, ax + nx, ay + ny, ax - nx, ay - ny, bx - nx, by - ny, bx + nx, by + ny)
end

graphic.pixel = function(points, color, z, size, fixed)
  if type(points) ~= "table" then
    error("pixel: points must be a Vector2 or a list of Vector2", 2)
  end
  shape_color(color, "pixel")
  size = size or 1
  if points.x ~= nil or type(points[1]) == "number" then
    local x, y = vector(points, "pixel", "position")
    emit_shape(z, fixed, x, y, x, y + size, x + size, y + size, x + size, y)
    return
  end
  for i = 1, #points do
    local x, y = vector(points[i], "pixel", "position")
    emit_shape(z, fixed, x, y, x, y + size, x + size, y + size, x + size, y)
  end
end

graphic.line = function(from, to, color, thickness, z, fixed)
  local ax, ay = vector(from, "line", "from")
  local bx, by = vector(to, "line", "to")
  shape_color(color, "line")
  emit_line(ax, ay, bx, by, thickness, z, fixed)
end

graphic.triangle = function(a, b, c, fill, z, fixed, outline, thickness)
  local ax, ay = vector(a, "triangle", "a")
  local bx, by = vector(b, "triangle", "b")
  local cx, cy = vector(c, "triangle", "c")
  if fill ~= false then
    shape_color(fill, "triangle")
    emit_shape(z, fixed, ax, ay, bx, by, cx, cy, cx, cy)
  end
  if outline ~= nil and outline ~= false then
    shape_color(outline, "triangle")
    emit_line(ax, ay, bx, by, thickness, z, fixed)
    emit_line(bx, by, cx, cy, thickness, z, fixed)
    emit_line(cx, cy, ax, ay, thickness, z, fixed)
  end
end

local ALIGN = { left = 0, center = 1, right = 2 }
local text_struct = ffi.new("sucata_text")
local text_args = {}

graphic.text = function(str, x, y, size, z, r, g, b, a, fixed, font, align, max_width,
                        rotation, scale_x, scale_y, origin_x, origin_y, shader, shader_args)
  if type(str) ~= "string" then
    str = tostring(str)
  end
  size = size or 16
  if r == nil and fixed == nil and font == nil and align == nil and max_width == nil and rotation == nil
    and scale_x == nil and origin_x == nil and shader == nil then
    c_text(str, #str, x, y, size, z or 0)
    return
  end
  scale_x = scale_x or 1
  origin_x = origin_x or 0
  if shader_args ~= nil then
    local t = text_args
    t.text, t.x, t.y, t.size, t.z_index = str, x, y, size, z or 0
    t.color = { r or 1, g or 1, b or 1, a or 1 }
    t.fixed = fixed == true
    t.font = font ~= nil and font_of(font) or nil
    t.align, t.max_width = align or "left", max_width or 0
    t.rotation, t.scale_x, t.scale_y = rotation or 0, scale_x, scale_y or scale_x
    t.origin_x, t.origin_y = origin_x, origin_y or origin_x
    t.shader, t.shader_args = shader or 0, shader_args
    text_table(t)
    t.shader_args = nil
    return
  end
  local t = text_struct
  t.font = font_of(font)
  t.x, t.y, t.size, t.z = x, y, size, z or 0
  t.color[0], t.color[1], t.color[2], t.color[3] = r or 1, g or 1, b or 1, a or 1
  t.opacity = -1
  t.fixed = fixed and 1 or 0
  t.align = ALIGN[align] or 0
  t.max_width = max_width or 0
  t.rotation = rotation or 0
  t.scale_x, t.scale_y = scale_x, scale_y or scale_x
  t.origin_x, t.origin_y = origin_x, origin_y or origin_x
  t.shader = shader or 0
  c_text_ex(str, #str, t)
end

local PHASES = { "init", "tick", "draw", "late", "free" }
local LAZY = { scene = "sucata.scene", events = "sucata.events", time = "sucata.time", math = "sucata.math",
  input = "sucata.input", gamepad = "sucata.gamepad", devtools = "sucata.devtools",
  http = "sucata.http", net = "sucata.net" }
local SHORT = {}
for short, module in pairs(LAZY) do
  SHORT[module] = short
end

local units = {}
local registered = {}
local lists = {}
for _, phase in ipairs(PHASES) do
  lists[phase] = {}
end
local next_seq = 0

local function rebuild()
  table.sort(units, function(a, b)
    if a.order ~= b.order then
      return a.order < b.order
    end
    return a.seq < b.seq
  end)
  for _, phase in ipairs(PHASES) do
    local fns = {}
    for i = 1, #units do
      local fn = units[i].addon[phase]
      if type(fn) == "function" then
        fns[#fns + 1] = { fn = fn, name = units[i].name, unit = units[i].addon }
      end
    end
    lists[phase] = fns
  end
end

local booted = false
local init_started = false
local inited = {}

local function call_init(entry)
  if inited[entry.unit] then
    return false
  end
  inited[entry.unit] = true
  local ok, err = xpcall(entry.fn, traceback, T.delta)
  if not ok then
    runtime.report("[" .. entry.name .. "][init]", err)
  end
  return true
end

local function load_module(name)
  local module = require(name)
  local short = SHORT[name]
  if short then
    rawset(sucata, short, module)
  end
  return module
end

local function use(addon, name)
  if type(addon) == "string" then
    name = name or addon
    addon = load_module(addon)
  end
  if type(addon) ~= "table" then
    error("sucata.use expects an addon table or module name", 2)
  end
  local unit_table = rawget(addon, "_addon") or addon
  if registered[unit_table] then
    return addon
  end
  registered[unit_table] = true
  next_seq = next_seq + 1
  local unit_name = name or unit_table.name or "addon"
  units[#units + 1] = {
    addon = unit_table,
    order = unit_table.order or 0,
    seq = next_seq,
    name = unit_name,
  }
  if booted then
    rebuild()
  end
  if init_started and type(unit_table.init) == "function" then
    call_init({ fn = unit_table.init, name = unit_name, unit = unit_table })
  end
  return addon
end

sucata.use = use

setmetatable(sucata, {
  __index = function(t, key)
    local module = LAZY[key]
    if module then
      local loaded = load_module(module)
      use(loaded, module)
      return loaded
    end
  end,
})

local function init_runner()
  init_started = true
  local fns = lists.init
  for i = 1, #fns do
    call_init(fns[i])
  end
end

local function runner(phase)
  if phase == "init" then
    return init_runner
  end
  local where = "[" .. phase .. "]"
  return function()
    local fns = lists[phase]
    local dt = T.delta
    for i = 1, #fns do
      local entry = fns[i]
      local ok, err = xpcall(entry.fn, traceback, dt)
      if not ok then
        runtime.report("[" .. entry.name .. "]" .. where, err)
      end
    end
  end
end

local MAX_RELOADS = 10
local reloads = {}
local reload_callbacks = {}
runtime.reloads = reloads
runtime.rebuild = rebuild

function sucata.on_reload(callback)
  if type(callback) ~= "function" then
    error("on_reload: callback must be a function", 2)
  end
  reload_callbacks[#reload_callbacks + 1] = callback
  return callback
end

function sucata.off_reload(callback)
  for i = #reload_callbacks, 1, -1 do
    if reload_callbacks[i] == callback then
      table.remove(reload_callbacks, i)
    end
  end
end

local function module_name_of(path)
  local relative = path:match("^src://(.+)%.lua$")
  if not relative then
    local addon, rest = path:match("^addon://([^/]+)/(.+)%.lua$")
    if not addon then
      return nil
    end
    if rest == "init" or rest == addon then
      return addon
    end
    relative = addon .. "/" .. rest
  end
  relative = relative:gsub("/init$", "")
  return (relative:gsub("/", "."))
end

local function patch_table(old, new, seen)
  if seen[old] then
    return
  end
  seen[old] = true
  for key, value in pairs(new) do
    local current = rawget(old, key)
    if type(current) == "table" and type(value) == "table" and current ~= value then
      patch_table(current, value, seen)
    else
      rawset(old, key, value)
    end
  end
  for key, current in pairs(old) do
    if rawget(new, key) == nil and type(current) == "function" then
      rawset(old, key, nil)
    end
  end
end

local function drop_handlers(path)
  local events = package.loaded["sucata.events"]
  if type(events) == "table" and type(events._drop_source) == "function" then
    return events._drop_source("@" .. path)
  end
end

local function restore_handlers(removed)
  local events = package.loaded["sucata.events"]
  if removed and type(events) == "table" and type(events._restore) == "function" then
    events._restore(removed)
  end
end

local function reload_module(name, path)
  local old = package.loaded[name]
  package.loaded[name] = nil
  local removed = drop_handlers(path)
  local ok, result = xpcall(require, traceback, name)
  if not ok then
    package.loaded[name] = old
    restore_handlers(removed)
    return false, result
  end
  if type(old) == "table" and type(result) == "table" and old ~= result then
    patch_table(old, result, {})
    package.loaded[name] = old
  end
  return true
end

local function reload_main(path)
  local file = path
  if path:find("://", 1, true) and resolve_path then
    file = resolve_path(path)
  end
  local chunk, load_err = loadfile(file)
  if not chunk then
    return false, load_err
  end
  local removed = drop_handlers(path)
  local ok, result = xpcall(chunk, traceback)
  if not ok then
    restore_handlers(removed)
    return false, result
  end
  if type(result) ~= "table" then
    return true
  end
  local unit = rawget(result, "_addon") or result
  for i = 1, #units do
    if units[i].name == "root" then
      if units[i].addon ~= unit then
        patch_table(units[i].addon, unit, {})
      end
      return true
    end
  end
  use(result, "root")
  return true
end

local function record_reload(path, status)
  reloads[#reloads + 1] = { path = path, status = status }
  if #reloads > MAX_RELOADS then
    table.remove(reloads, 1)
  end
end

sucata._reload = function(path)
  local name = module_name_of(path)
  local status = "asset"
  local main = rawget(sucata, "_main")

  if main ~= nil and path == main then
    local ok, err = reload_main(path)
    if ok then
      status = "ok"
      rebuild()
      local scene = package.loaded["sucata.scene"]
      if type(scene) == "table" and type(scene._refresh) == "function" then
        scene._refresh()
      end
    else
      status = "error"
      runtime.report("[reload][" .. path .. "]", err)
    end
  elseif name == "manifest" or (name == nil and path:sub(-4) == ".lua") then
    status = "restart"
    report_error("[reload] " .. path .. " changed, restart the game to apply it")
  elseif name and package.loaded[name] ~= nil then
    local ok, err = reload_module(name, path)
    if ok then
      status = "ok"
      rebuild()
      local scene = package.loaded["sucata.scene"]
      if type(scene) == "table" and type(scene._refresh) == "function" then
        scene._refresh()
      end
    else
      status = "error"
      runtime.report("[reload][" .. path .. "]", err)
    end
  end

  record_reload(path, status)

  for i = 1, #reload_callbacks do
    local ok, err = xpcall(reload_callbacks[i], traceback, path)
    if not ok then
      runtime.report("[on_reload]", err)
    end
  end
end

sucata._boot = function(root)
  if type(root) == "table" then
    use(root, "root")
  end
  if sucata.debug then
    local ok, err = pcall(function()
      use(load_module("sucata.devtools"), "sucata.devtools")
    end)
    if not ok then
      runtime.report("[sucata.devtools]", err)
    end
  end
  booted = true
  rebuild()
  local phases = {}
  for _, phase in ipairs(PHASES) do
    phases[phase] = runner(phase)
  end
  return phases
end
