// One session drop of the lock screen (src/View/Widget/Lock.plm, LockButton): a hump stuck to the bottom
// edge that rises on a short thread, stretched by its speed, and fills while held. Matter, rim, relief and
// shadow as in lock-bubble.wgsl. The box is 200 × 220 reference units, the drop in its middle, the screen
// edge at its bottom.
// s.a.x: lift of the drop (negative: sunk); s.a.y: fill level 0..1; s.a.z: speed of the lift, units per second.
// s.color: the matter; s.color2: the tint of the filling.
const BOX_UNITS: vec2<f32> = vec2<f32>(200.0, 220.0);
const REST_Y: f32 = 195.0;
const FLOOR_Y: f32 = 226.0;
const RADIUS: f32 = 31.0;
const STRETCH_RATE: f32 = 0.0005;
const STRETCH_MAX: f32 = 0.3;
// light falling on the matter (rim and relief)
const LIGHT: vec3<f32> = vec3<f32>(0.91, 0.894, 0.847);

// Smooth minimum: two shapes melt into each other within `k`.
fn smin(a: f32, b: f32, k: f32) -> f32 {
    let h = max(k - abs(a - b), 0.0) / k;
    return min(a, b) - h * h * k * 0.25;
}

// Height factor of a drop moving at `speed`.
fn stretch(speed: f32) -> f32 {
    return 1.0 + clamp(abs(speed) * STRETCH_RATE, 0.0, STRETCH_MAX);
}

// Signed distance at `p` to the drop lifted by `lift`: x with the floor and the thread, y the drop and thread alone.
fn drop(p: vec2<f32>, lift: f32, e: f32) -> vec2<f32> {
    let x = 0.5 * BOX_UNITS.x;
    let y = REST_Y - lift;
    let q = vec2<f32>(p.x - x, p.y - y) * vec2<f32>(sqrt(e), 1.0 / e);
    let t = smoothstep(3.0, 29.0, lift);
    var g = length(q) - RADIUS;
    if (lift > 1.0) {
        let w = mix(24.0, 1.7, t);
        let thread = max(abs(p.x - x) - w, y - p.y);
        g = smin(g, thread, mix(10.0, 20.0, t));
    }
    let k = mix(26.0, 24.0, t) * smoothstep(-60.0, -10.0, lift) + 0.01;
    return vec2<f32>(smin(g, FLOOR_Y - p.y, k), g);
}

// Paints the matter, its light, the filling while held and the shadow.
fn shade(s: Shader) -> vec4<f32> {
    let unit = max(s.size.x / BOX_UNITS.x, 0.001);
    let p = s.pos / unit;
    let e = stretch(s.a.z);
    let pair = drop(p, s.a.x, e);
    let d = pair.x;
    let matter = s.color.rgb;
    let rim = mix(matter, LIGHT, 0.17);
    // the ring widens on a small drop, never under 1 px
    let thin = max(1.0, 1.0 / (3.2 * unit));
    var colour = mix(matter, rim, smoothstep(2.6 * thin, 0.6 * thin, abs(d + 1.4 * thin)) * 0.9);
    // filling: rises in the tint from the screen edge to the top of the drop
    if (s.a.y > 0.0) {
        let line = mix(BOX_UNITS.y, REST_Y - s.a.x - RADIUS * e, s.a.y);
        colour = mix(colour, s.color2.rgb, smoothstep(-0.8, 0.8, (p.y - line) * unit));
    }
    let slope = vec2<f32>(dpdx(d), dpdy(d));
    let normal = slope / max(length(slope), 0.001);
    var edge = 1.0 - clamp(-d / 26.0, 0.0, 1.0);
    let day = dot(normal, normalize(vec2<f32>(-0.45, -0.9)));
    edge = edge * edge;
    colour += edge * max(day, 0.0) * 0.10 * LIGHT - vec3<f32>(edge * max(-day, 0.0) * 0.04);
    let cover = smoothstep(0.8, -0.8, d * unit);
    // the floor alone casts nothing: the shadow dies away from the drop
    let shadow = 0.30 * exp(-max(d, 0.0) / 26.0) * (1.0 - smoothstep(30.0, 68.0, pair.y));
    let alpha = cover + (1.0 - cover) * shadow;
    return vec4<f32>(colour * cover / max(alpha, 0.0001), alpha);
}
