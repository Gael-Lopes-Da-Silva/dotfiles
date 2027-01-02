#version 440

// Frame shader. Draws the screen border as a signed distance field (SDF),
// cuts rounded panels out of it for each open widget using smooth minimum,
// then composites a border stroke and drop shadow on top.
//
// The frame is the space between the screen edge and an inner rounded rect.
// Panels are rounded rects subtracted from the frame via smin(), so they
// blend smoothly into the border instead of leaving hard seams.

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

// Uniforms driven by Frame.qml. Panels are vec4(x, y, width, height) in pixels;
// a panel with width or height < 1 is treated as absent.
layout(std140, binding = 0) uniform buf {
	mat4 qt_Matrix;
	float qt_Opacity;
	float fieldWidth;
	float fieldHeight;
	float thickness;
	float radius;
	float smoothing;
	vec4 panel0;
	vec4 panel1;
	vec4 panel2;
	vec4 panel3;
	vec4 panelRadius;
	vec4 surface;
	vec4 panel4;
	float panel4Radius;
	vec4 panel5;
	float panel5Radius;
	vec4 panel6;
	float panel6Radius;
	vec4 border;
	float borderWidth;
};

// Signed distance to a rounded box centered at origin.
// Negative inside, positive outside, zero on the edge.
float sdRoundBox(vec2 p, vec2 halfSize, float r) {
	vec2 box = max(halfSize, vec2(0.0));
	float cr = min(max(r, 0.0), min(box.x, box.y));
	vec2 q = abs(p) - box + vec2(cr);
	return length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - cr;
}

// Distance to the frame border: the band between the screen edge and an
// inner rounded rect inset by `thickness`. Returns a large value when the
// frame is disabled (thickness < 0.5) so it contributes nothing.
float sdFrame(vec2 p) {
	if (thickness < 0.5)
		return 1e4;
	vec2 halfSize = vec2(fieldWidth, fieldHeight) * 0.5;
	vec2 innerHalf = max(halfSize - vec2(thickness), vec2(0.0));
	float outer = sdRoundBox(p - halfSize, halfSize + vec2(1.0), 0.0);
	float inner = sdRoundBox(p - halfSize, innerHalf, radius);
	return max(outer, -inner);
}

// Distance to a widget panel. Panels are cut out of the frame, so their
// distance is subtracted via smin() in shapeDistance().
float sdPanel(vec2 p, vec4 box, float r) {
	if (box.z < 1.0 || box.w < 1.0)
		return 1e4;
	vec2 center = box.xy + box.zw * 0.5;
	return sdRoundBox(p - center, box.zw * 0.5, r);
}

// Polynomial smooth minimum. Blends two distances over a range of `k`
// so panels merge into the frame without a visible seam.
float smin(float a, float b, float k) {
	if (k < 0.001)
		return min(a, b);
	float h = clamp(0.5 + 0.5 * (b - a) / k, 0.0, 1.0);
	return mix(b, a, h) - k * h * (1.0 - h);
}

// Drop shadow parameters. The shadow is a gaussian-blurred silhouette of the
// shape, offset down and slightly spread. Sigma controls blur radius.
const float shadowSigma = 2.0;
const float shadowSpread = 2.0;
const vec2 shadowOffset = vec2(0.0, 2.0);
const vec4 shadowColor = vec4(0.0, 0.0, 0.0, 112.0 / 255.0);

// Abramowitz & Stegun 7.1.26 erf approximation. Used to convert the shadow's
// signed distance into a smooth alpha falloff.
float erfApprox(float x) {
	float s = sign(x);
	float a = abs(x);
	float t = 1.0 + (0.278393 + (0.230389 + 0.078108 * (a * a)) * a) * a;
	t *= t;
	return s - s / (t * t);
}

// Combined distance field: the frame minus all visible panels, blended with
// smin() so panel edges curve smoothly into the frame border.
float shapeDistance(vec2 p) {
	float d = sdFrame(p);
	d = smin(d, sdPanel(p, panel0, panelRadius.x), smoothing);
	d = smin(d, sdPanel(p, panel1, panelRadius.y), smoothing);
	d = smin(d, sdPanel(p, panel2, panelRadius.z), smoothing);
	d = smin(d, sdPanel(p, panel3, panelRadius.w), smoothing);
	d = smin(d, sdPanel(p, panel4, panel4Radius), smoothing);
	d = smin(d, sdPanel(p, panel5, panel5Radius), smoothing);
	d = smin(d, sdPanel(p, panel6, panel6Radius), smoothing);
	return d;
}

// Convert a distance in pixels to a normalized unit distance by dividing by
// the local gradient magnitude. This keeps antialiasing consistent regardless
// of how steeply the distance field changes at that point.
float unitDistance(vec2 p, float d) {
	float gx = shapeDistance(p + vec2(1.0, 0.0)) - shapeDistance(p - vec2(1.0, 0.0));
	float gy = shapeDistance(p + vec2(0.0, 1.0)) - shapeDistance(p - vec2(0.0, 1.0));
	float grad = max(length(vec2(gx, gy)) * 0.5, 0.001);
	return d / grad;
}

void main() {
	// Convert normalized texture coords to pixel space and sample the SDF.
	vec2 p = qt_TexCoord0 * vec2(fieldWidth, fieldHeight);
	float d = shapeDistance(p);

	// Base fill: smooth antialiased edge over ~2px around the shape boundary.
	float fill = smoothstep(1.25, -0.75, d);

	// Early-out: skip pixels far outside the shape and its shadow margin.
	if (d > 32.0) {
		fragColor = vec4(0.0);
		return;
	}

	// Border stroke: a thin band just inside the screen edge. Only computed
	// near the edge to save cost. The stroke fades the fill underneath it.
	float stroke = 0.0;
	if (borderWidth >= 0.05 && d < 1.5 && d > -(borderWidth + 2.0)) {
		vec2 halfSize = vec2(fieldWidth, fieldHeight) * 0.5;
		float screen = sdRoundBox(p - halfSize, halfSize, 0.0);
		float ud = unitDistance(p, d);
		float edge = smoothstep(0.5, 0.0, ud);
		float band = edge * smoothstep(-borderWidth - 0.5, -borderWidth, ud);
		float inset = smoothstep(0.25, 0.75, abs(ud - screen));
		fill = mix(fill, fill * edge, inset);
		stroke = band * inset;
	}

	// Composite the border color over the surface color. Border color is
	// stored premultiplied; unpremultiply for the mix.
	float amount = stroke * border.a;
	vec3 borderRgb = border.a > 0.001 ? border.rgb / border.a : surface.rgb;
	float cover = max(fill, amount);
	vec3 rgb = mix(surface.rgb, borderRgb, amount);
	vec4 frame = vec4(rgb, surface.a) * cover;

	// Drop shadow: sample the SDF at an offset point, convert to a gaussian
	// falloff via erf, and composite under the frame. Only computed where the
	// frame is not fully opaque.
	vec4 drop = vec4(0.0);
	if (fill < 1.0) {
		vec2 shadowPoint = p - shadowOffset;
		float shadowD = shapeDistance(shadowPoint);
		float shadowDistance = unitDistance(shadowPoint, shadowD) - shadowSpread;
		float shade = 0.5 * (1.0 - erfApprox(shadowDistance / (shadowSigma * 1.41421356)));
		drop = shadowColor * shade * (1.0 - fill);
	}

	// Final composite: frame over shadow, scaled by global opacity.
	// The qt_Matrix term is a no-op that forces the matrix to be recognized
	// as used by the Qt shader pipeline.
	fragColor = (frame + drop * (1.0 - frame.a)) * qt_Opacity;
	fragColor.r += qt_Matrix[3][3] * 0.0;
}
