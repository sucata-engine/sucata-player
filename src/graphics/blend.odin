package graphics

import "../common"
import sg "shared:sokol/gfx"

Blend_State :: enum u8 {
	Alpha,
	Premultiplied,
	Add,
	Add_Premultiplied,
	Multiply,
	Screen,
	Replace,
}

Blend_Pipelines :: [Blend_State]sg.Pipeline

Resolved_Blend :: struct {
	state:              Blend_State,
	premultiply_shader: bool,
	premultiply_color:  bool,
}

resolve_blend :: proc(mode: common.Blend_Mode, target_source: bool) -> Resolved_Blend {
	premultiplied := target_source || mode == .Premultiplied
	result := Resolved_Blend {
		premultiply_color = premultiplied,
	}
	switch mode {
	case .Alpha, .Premultiplied:
		result.state = premultiplied ? .Premultiplied : .Alpha
	case .Add:
		result.state = premultiplied ? .Add_Premultiplied : .Add
	case .Multiply:
		result.state = .Multiply
		result.premultiply_shader = !premultiplied
	case .Screen:
		result.state = .Screen
		result.premultiply_shader = !premultiplied
	case .Replace:
		result.state = .Replace
		result.premultiply_shader = !premultiplied
	}
	return result
}

blend_desc :: proc(state: Blend_State) -> sg.Blend_State {
	desc := sg.Blend_State {
		enabled          = true,
		op_rgb           = .ADD,
		op_alpha         = .ADD,
		src_factor_alpha = .ZERO,
		dst_factor_alpha = .ONE,
	}
	switch state {
	case .Alpha:
		desc.src_factor_rgb = .SRC_ALPHA
		desc.dst_factor_rgb = .ONE_MINUS_SRC_ALPHA
		desc.src_factor_alpha = .ONE
		desc.dst_factor_alpha = .ONE_MINUS_SRC_ALPHA
	case .Premultiplied:
		desc.src_factor_rgb = .ONE
		desc.dst_factor_rgb = .ONE_MINUS_SRC_ALPHA
		desc.src_factor_alpha = .ONE
		desc.dst_factor_alpha = .ONE_MINUS_SRC_ALPHA
	case .Add:
		desc.src_factor_rgb = .SRC_ALPHA
		desc.dst_factor_rgb = .ONE
	case .Add_Premultiplied:
		desc.src_factor_rgb = .ONE
		desc.dst_factor_rgb = .ONE
	case .Multiply:
		desc.src_factor_rgb = .DST_COLOR
		desc.dst_factor_rgb = .ONE_MINUS_SRC_ALPHA
	case .Screen:
		desc.src_factor_rgb = .ONE
		desc.dst_factor_rgb = .ONE_MINUS_SRC_COLOR
	case .Replace:
		return {}
	}
	return desc
}

destroy_pipelines :: proc(pipelines: ^Blend_Pipelines) {
	for pipeline in pipelines {
		if pipeline.id != 0 {
			sg.destroy_pipeline(pipeline)
		}
	}
	pipelines^ = {}
}
