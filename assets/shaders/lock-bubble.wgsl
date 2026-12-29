// Bubble of the lock screen (src/View/Widget/Lock.plm, moved by Service/BubbleMotion): a circle whose edge
// vibrates with four modes, a tongue pulled by the pointer, tight ripples and a red heart in anger, and its
// shadow. Formulas of the validated mock-up. The box is a square of 800 reference units around the centre.
// s.a.x: radius; s.a.yzw, s.b.x: the four edge modes (2, 3, 5, 8), a cosine and a sine packed in each;
// s.b.y: tip of the tongue from the centre, both coordinates packed; s.b.z: its thickness and the rage, packed;
// s.b.w: clock of the ripples, 0..2 pi (Service/BubbleMotion). No clock of the engine: reading it would repaint
// the whole screen at every frame.
// s.color: the matter; s.color2: the red to add at the heart, black when calm.
const BOX_UNITS: f32 = 800.0;
const PACK_SHIFT: f32 = 4096.0;
const PACK_MAX: f32 = 4095.0;
const MODE_RANGE: f32 = 0.1;
const TONGUE_RANGE: f32 = 64.0;
const TIP_RANGE: f32 = 400.0;
// light falling on the matter (rim and relief)
const LIGHT: vec3<f32> = vec3<f32>(0.91, 0.894, 0.847);

// Two numbers of [0, 1] packed in one integer under 2^24 (`pack` in Controller/LockBubble).
fn unpack2(value: f32) -> vec2<f32> {
    let high = floor(value / PACK_SHIFT);
    return vec2<f32>(high, value - high * PACK_SHIFT) / PACK_MAX;
}

// Cosine and sine amplitudes of one edge mode.
fn edge_mode(value: f32) -> vec2<f32> {
    return (unpack2(value) - vec2<f32>(0.5)) * 2.0 * MODE_RANGE;
}

// Smooth minimum: two shapes melt into each other within `k`.
fn smin(a: f32, b: f32, k: f32) -> f32 {
    let h = max(k - abs(a - b), 0.0) / k;
    return min(a, b) - h * h * k * 0.25;
}

// Segment from `a` to `b`, `ra` thick at the start and `rb` at the end, pinched in the middle.
fn thread(p: vec2<f32>, a: vec2<f32>, b: vec2<f32>, ra: f32, rb: f32, pinch: f32) -> f32 {
    let v = b - a;
    let h = clamp(dot(p - a, v) / max(dot(v, v), 1.0), 0.0, 1.0);
    return length(p - a - v * h) - mix(ra, rb, h) * (1.0 - pinch * 4.0 * h * (1.0 - h));
}

// Signed distance to the bubble at `p` (from its centre). Worked twice as large, so that ripples and
// tongue keep their proportions.
fn bubble(s: Shader, p: vec2<f32>) -> f32 {
    let v = p * 2.0;
    let a = atan2(v.y, v.x);
    let z = s.a.x * 2.0;
    let edge = 1.0 + dot(edge_mode(s.a.y), vec2<f32>(cos(2.0 * a), sin(2.0 * a)))
        + dot(edge_mode(s.a.z), vec2<f32>(cos(3.0 * a), sin(3.0 * a)))
        + dot(edge_mode(s.a.w), vec2<f32>(cos(5.0 * a), sin(5.0 * a)))
        + dot(edge_mode(s.b.x), vec2<f32>(cos(8.0 * a), sin(8.0 * a)));
    var d = length(v) - z * edge;
    let pair = unpack2(s.b.z);
    let thick = pair.x * TONGUE_RANGE;
    let rage = pair.y;
    // anger: small tight ripples running both ways along the edge, in gusts
    if (rage > 0.01) {
        let t = s.b.w;
        let gust = 0.65 + 0.35 * sin(3.0 * a + t * 5.0);
        let first = 13.0 * a + t * 30.0;
        let second = 19.0 * a - t * 38.0;
        let wave = 4.6 * sin(first) + 0.7 * sin(second);
        let slope = (60.0 * cos(first) + 13.0 * cos(second)) / max(length(v), 40.0);
        let force = 1.25 * rage * gust * (1.0 - smoothstep(16.0, 60.0, abs(d)));
        d = (d - wave * force) / sqrt(1.0 + slope * slope * force * force);
    }
    if (thick > 0.5) {
        let tip = (unpack2(s.b.y) - vec2<f32>(0.5)) * 2.0 * TIP_RANGE * 2.0;
        let root = tip * min(1.0, z * 0.72 / max(length(tip), 1.0));
        let e = thick * 2.0;
        d = smin(d, thread(v, root, tip, e * 1.3, e, 0.35), 90.0);
    }
    return d * 0.5;
}

// Paints the matter, its light, its red heart and its shadow.
fn shade(s: Shader) -> vec4<f32> {
    let unit = max(s.size.x / BOX_UNITS, 0.001);
    let p = (s.pos - s.size * 0.5) / unit;
    let d = bubble(s, p);
    let matter = s.color.rgb;
    // rim: a little light just inside the edge
    let rim = mix(matter, LIGHT, 0.17);
    var colour = mix(matter, rim, smoothstep(2.6, 0.6, abs(d + 1.4)) * 0.9);
    let slope = vec2<f32>(dpdx(d), dpdy(d));
    let normal = slope / max(length(slope), 0.001);
    var round = 1.0 - clamp(-d / 26.0, 0.0, 1.0);
    let day = dot(normal, normalize(vec2<f32>(-0.45, -0.9)));
    round = round * round;
    colour += round * max(day, 0.0) * 0.10 * LIGHT - vec3<f32>(round * max(-day, 0.0) * 0.04);
    // red at the heart only
    let heart = length(p) / max(s.a.x, 1.0);
    colour += s.color2.rgb * 0.20 * exp(-heart * heart * 3.6);
    let cover = smoothstep(0.8, -0.8, d * unit);
    // the shadow of the menu's bar: DRIP_SHADOW_SHADE, DRIP_SHADOW_SPREAD (px), from 8 px inside as the engine does
    let shadow = 0.45 * (1.0 - smoothstep(-8.0, 6.0, d * unit));
    let alpha = cover + (1.0 - cover) * shadow;
    return vec4<f32>(colour * cover / max(alpha, 0.0001), alpha);
}
