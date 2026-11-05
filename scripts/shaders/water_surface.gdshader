shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_burley, specular_schlick_ggx;

// 水面（v0.2.89）。
//
// 动的是 GPU 上的顶点与法线，CPU 侧仍然没有 `_process`：把面片细分成小格，用 4 组
// 不同方向/频率的正弦波叠出起伏，并用**同一个波高函数**的差分算法线。没有接任何贴图，
// 所以不会出现平铺接缝；`TIME` 是唯一的动画来源。
//
// 坐标约定：PlaneMesh 的局部 XZ 是水面，局部 +Y 朝上。`NORMAL` 在 vertex 里是模型空间，
// 到 fragment 后变成视图空间，所以这里用 `v_model_normal` 传过去再乘 `VIEW_MATRIX`。

uniform vec4 shallow_color : source_color = vec4(0.10, 0.42, 0.58, 1.0);
uniform vec4 deep_color : source_color = vec4(0.018, 0.105, 0.170, 1.0);
uniform vec3 sky_color : source_color = vec3(0.62, 0.78, 0.92);
uniform float alpha : hint_range(0.0, 1.0) = 0.55;
// 波幅 0.025m：水面 0.22 + 0.025 = 0.245，仍低于 0.25m 的池沿顶面，水不会从沿上溢出来。
uniform float wave_amplitude : hint_range(0.0, 0.1) = 0.025;
uniform float wave_speed : hint_range(0.0, 4.0) = 0.85;
uniform float ripple_strength : hint_range(0.0, 1.0) = 0.65;
uniform float roughness : hint_range(0.0, 1.0) = 0.04;
uniform float specular : hint_range(0.0, 1.0) = 0.8;
uniform float fresnel_power : hint_range(1.0, 12.0) = 4.5;
// 场景里太阳（rotation -0.8, 0.4, 0）指向太阳的方向，已归一化。
// 额外算一道很窄的太阳高光并加进 EMISSION：低粗糙度的水面最容易被看见的就是这道会跟着
// 波纹移动的光。只用场景灯光时，透明水面在移动端/低角度下常常看不到高光。
uniform vec3 sun_direction = vec3(0.27131, 0.717356, 0.641709);
uniform float sun_glint : hint_range(0.0, 3.0) = 1.25;

varying float v_crest;
varying vec3 v_model_normal;

// 4 组方向波：低频大浪 + 两组中频 + 一组细碎涟漪（幅度 0.05）。
// 返回值单位是米，最大值 = wave_amplitude。
float wave_height(vec2 p, float t) {
	float h = sin(dot(p, vec2(1.0, 0.38)) * 1.15 + t * 1.10) * 0.55;
	h += sin(dot(p, vec2(-0.55, 1.0)) * 1.65 + t * 1.55) * 0.28;
	h += sin(dot(p, vec2(0.85, -0.70)) * 2.70 + t * 2.10) * 0.12;
	h += sin(dot(p, vec2(-0.30, 0.95)) * 5.60 + t * 3.40) * 0.05;
	return h * wave_amplitude;
}

void vertex() {
	vec2 p = VERTEX.xz;
	float t = TIME * wave_speed;
	float h = wave_height(p, t);

	// 有限差分算法线：用同一个函数在 x/z 方向各走 5cm。比手写 4 组导数更不容易和
	// 波高函数脱节（改波的时候法线会自动跟着改）。
	float eps = 0.05;
	float hx = wave_height(p + vec2(eps, 0.0), t);
	float hz = wave_height(p + vec2(0.0, eps), t);
	v_model_normal = normalize(vec3((h - hx) / eps, 1.0, (h - hz) / eps));

	// 细碎涟漪只加在法线上，不额外抬高几何：近看有碎光，远看不会让水面变得太吵。
	float ripple_x = cos(dot(p, vec2(8.3, 5.1)) + t * 3.1) * 0.035;
	float ripple_z = cos(dot(p, vec2(-6.4, 9.2)) - t * 2.6) * 0.035;
	v_model_normal = normalize(v_model_normal + vec3(ripple_x, 0.0, ripple_z) * ripple_strength);

	VERTEX.y += h;
	NORMAL = v_model_normal;
	v_crest = h / max(wave_amplitude, 0.0001);
}

void fragment() {
	vec3 n = normalize((VIEW_MATRIX * vec4(v_model_normal, 0.0)).xyz);
	// 从水下往上看是背面：法线翻过来，高光/菲涅尔才不会从"水面朝上"算。
	if (!FRONT_FACING) {
		n = -n;
	}
	NORMAL = n;

	float facing = clamp(dot(n, VIEW), 0.0, 1.0);
	float fresnel = pow(1.0 - facing, fresnel_power);
	// 波峰偏亮、波谷偏深，水平方向仍以 shallow_color 为主。
	float crest = clamp(v_crest * 0.5 + 0.5, 0.0, 1.0);
	vec3 base = mix(deep_color.rgb, shallow_color.rgb, crest * 0.55 + 0.25);
	// 掠射角反天空色：这是"水面"最直接的线索之一。
	base = mix(base, sky_color, fresnel * 0.42);
	if (!FRONT_FACING) {
		// 水下那面亮一点、偏青，抬头能看见一层发亮的水。
		base = mix(base, vec3(0.55, 0.82, 0.90), 0.55);
	}

	// 太阳高光：与场景太阳同方向，用切线空间法线算，加进自发光。波峰扫过时这道光会动。
	vec3 sun_view = normalize((VIEW_MATRIX * vec4(sun_direction, 0.0)).xyz);
	vec3 half_dir = normalize(sun_view + VIEW);
	float glint = pow(max(dot(n, half_dir), 0.0), 140.0) * sun_glint;

	ALBEDO = base;
	ALPHA = FRONT_FACING ? alpha : clamp(alpha + 0.22, 0.0, 0.92);
	ROUGHNESS = roughness;
	SPECULAR = specular;
	METALLIC = 0.0;
	EMISSION = vec3(1.0, 0.97, 0.90) * glint;
	if (!FRONT_FACING) {
		// 从下面看时给一点整体的青蓝自发光，避免水下抬头是一块死黑。
		EMISSION += vec3(0.10, 0.25, 0.30);
	}
}
