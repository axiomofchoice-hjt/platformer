shader_type canvas_item;
render_mode unshaded;

// 水下全屏覆盖层（v0.2.90；v0.2.91 收敛屏幕折射；v0.2.92 默认关闭）。
//
// 相机位于水面以下时，`UnderwaterEffect` 把这一层打开：可选地轻微扭曲屏幕（水的不均匀折射），
// 再压成青蓝色、加一点晃动的焦散亮斑和暗角。几何/雾/光仍由 3D 场景负责（见
// `underwater_effect.gd` 对 Environment 的雾设置），这层只做最后一道"在水里"的颜色与画面感。
//
// 用 `hint_screen_texture` 取已经画好的 3D 画面：这一层在 CanvasLayer 0，位于准星
// （HUD，layer 1）之下，所以准星和水下颜色是分开的。

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear;

uniform vec4 tint : source_color = vec4(0.060, 0.330, 0.420, 1.0);
uniform float tint_strength : hint_range(0.0, 1.0) = 0.32;
// 屏幕折射（UV 位移）。用户连续反馈「水里视角扭曲太大了」「还是晃」：
// v0.2.91 压到 0.0006 仍被感知，v0.2.92 默认关闭（0.0）。
// 水下观感只靠青蓝吸收 + 雾 + 焦散 + 暗角；想恢复一点水感可调到 0.0004~0.0006。
uniform float wobble : hint_range(0.0, 0.003) = 0.0;
uniform float vignette_strength : hint_range(0.0, 1.0) = 0.50;
uniform float caustic_strength : hint_range(0.0, 0.3) = 0.07;
uniform float time_scale : hint_range(0.0, 3.0) = 1.0;

void fragment() {
	vec2 uv = SCREEN_UV;
	float t = TIME * time_scale;
	// 两组不同频率的偏移叠在一起，避免整屏像一块规则晃动的布。
	vec2 offset = vec2(
		sin(uv.y * 21.0 + t * 1.7) + 0.5 * sin(uv.y * 37.0 - t * 2.1),
		cos(uv.x * 18.0 + t * 1.3) + 0.5 * cos(uv.x * 31.0 + t * 1.9)
	) * wobble;
	vec3 scene = texture(screen_texture, clamp(uv + offset, vec2(0.001), vec2(0.999))).rgb;

	// 水下吸收：整体压向青蓝，但不是一块纯色盖上去（保留明暗和水底细节）。
	// tint.rgb 本身很暗，乘 1.8 后仍保留原画面的明暗层次；额外加一点底色，避免暗部死黑。
	vec3 absorbed = scene * tint.rgb * 1.8 + tint.rgb * 0.10;
	vec3 color = mix(scene, absorbed, tint_strength);

	// 焦散：两组斜向正弦相乘，取亮的部分。强度压得很低，只在暗部看得出来。
	float c1 = sin((uv.x + uv.y) * 9.0 + t * 0.9);
	float c2 = sin((uv.x - uv.y) * 13.0 - t * 1.1);
	float caustic = smoothstep(0.55, 1.0, abs(c1 * c2));
	color += caustic * caustic_strength * vec3(0.25, 0.55, 0.55);

	float edge = length(uv - vec2(0.5));
	float vignette = 1.0 - smoothstep(0.25, 0.85, edge);
	color *= mix(1.0, 0.55, (1.0 - vignette) * vignette_strength);

	COLOR = vec4(color, 1.0);
}
