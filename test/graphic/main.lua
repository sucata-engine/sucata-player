local graphic = sucata.graphic

local LOGO = graphic.load_texture("src://sucata.png")
local GLOW = graphic.color(0.8, 0.5, 0.2, 0.5)
local WAVE = graphic.load_shader("src://shaders/wave.glsl")
local VIGNETTE = graphic.load_shader("src://shaders/vignette.glsl")
local TARGET = graphic.create_target(200, 200, { 0.1, 0.1, 0.15, 1 })

local wave_args = { time = 0, tints = { { 1, 1, 1, 1 }, { 1, 0.7, 0.4, 1 } } }
local time = 0

return {
  init = function()
    graphic.set_background_color({ 0.12, 0.13, 0.15 })
    graphic.add_post_processing(VIGNETTE)
    graphic.set_post_processing_args(VIGNETTE, "strength", 0.9)
  end,

  tick = function(dt)
    time = time + dt
    wave_args.time = time * 3
  end,

  draw = function()
    graphic.set_target(TARGET)
    graphic.rect(LOGO, 50, 50, 100, 100, 1, time, 1, 1, 0.5, 0.5)
    graphic.set_target()

    graphic.rect(LOGO, 80, 120, 200, 200, 1)
    graphic.rect(LOGO, 380, 120, 200, 200, 1, 0, 1, 1, 0, 0, false, false, 0, 0, WAVE, wave_args)
    graphic.rect(TARGET, 680, 120, 200, 200, 1)

    graphic.set_blend_mode("add")
    graphic.rect(GLOW, 120, 160, 120, 120, 2)
    graphic.set_blend_mode()

    graphic.line({ x = 80, y = 380 }, { x = 880, y = 380 }, { 1, 1, 1 }, 2, 1)
    graphic.triangle({ x = 440, y = 480 }, { x = 520, y = 480 }, { x = 480, y = 410 }, { 0.4, 0.7, 0.6 })
    graphic.text("textura\nshader\nrender target", 80, 410, 24, 1)
  end,
}
