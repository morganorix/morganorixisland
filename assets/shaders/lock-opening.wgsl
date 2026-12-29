// Opening of the lock screen (Service/OpeningMotion): the bubble holed from its centre, fourteen drops which fly
// out in a crown and come back, and the folded bar of the menu they form, whose liquid edge sets. Formulas of the
// validated mock-up. The box is centred on the bar.
// s.a.x: seconds since the burst; s.a.y: radius of the bubble (units); s.a.z: seed of the drops and pixels per
// unit, packed; s.a.w: where the burst comes from, from the centre of the box, packed; s.b.x, s.b.y: half size
// of the bar; s.b.z: its corner once set; s.b.w: width of the box, pixels. No clock of the engine.
// s.color: the matter.
const PACK_SHIFT: f32 = 4096.0;
const PACK_MAX: f32 = 4095.0;
const ORIGIN_RANGE: f32 = 512.0;
const SCALE_RANGE: f32 = 2.0;
const DROPS: u32 = 14u;
const PRIME: u32 = 4093u;
const TURN: f32 = 6.2831853;
// light falling on the matter (rim and relief)
const LIGHT: vec3<f32> = vec3<f32>(0.91, 0.894, 0.847);

// Two numbers of [0, 1] packed in one integer under 2^24 (`pack` in Controller/LockBubble).
fn unpack2(value: f32) -> vec2<f32> {
    let high = floor(value / PACK_SHIFT);
    return vec2<f32>(high, value - high * PACK_SHIFT) / PACK_MAX;
}

// A number of [0, 1[ for the property `kind` of drop `index` (`draw` in Service/OpeningMotion).
fn draw(seed: u32, index: u32, kind: u32) -> f32 {
    var value = (seed + index * 421u + kind * 1093u) % PRIME;
    value = (value * value + value * 7u + 13u) % PRIME;
    value = (value * value + 5u) % PRIME;
    return f32(value) / f32(PRIME);
}

// Smooth minimum: two shapes melt into each other within `k`.
fn smin(a: f32, b: f32, k: f32) -> f32 {
    let h = max(k - abs(a - b), 0.0) / k;
    return min(a, b) - h * h * k * 0.25;
}

// Rectangle of half size `half`, corners of radius `corner`.
fn rect(p: vec2<f32>, half: vec2<f32>, corner: f32) -> f32 {
    let q = abs(p) - half + vec2<f32>(corner);
    return length(max(q, vec2<f32>(0.0))) + min(max(q.x, q.y), 0.0) - corner;
}

// A round drop of radius `r` at `at`, with a thin tail of length `tail` toward `way`.
fn splash(p: vec2<f32>, at: vec2<f32>, way: vec2<f32>, r: f32, tail: f32) -> f32 {
    let h = clamp(dot(p - at, way), 0.0, tail);
    let thin = mix(1.0, 0.06, smoothstep(0.0, r * 3.0, tail));
    return length(p - at - way * h) - r * mix(1.0, thin, smoothstep(0.0, 1.0, h / max(tail, 1.0)));
}

// Signed distance to all the matter at `p` (pixels from the centre of the box).
fn matter_at(s: Shader, p: vec2<f32>) -> f32 {
    let e = s.a.x;
    let pair = unpack2(s.a.z);
    let seed = u32(round(pair.x * PACK_MAX));
    let scale = pair.y * SCALE_RANGE;
    let origin = (unpack2(s.a.w) - vec2<f32>(0.5)) * 2.0 * ORIGIN_RANGE;
    var d = 100000.0;
    // the bubble, holed from the centre
    let radius = s.a.y * scale;
    let hole = radius * min(1.4, e / 0.07);
    if (hole < radius) {
        let reach = length(p - origin);
        d = max(reach - radius, hole - reach);
    }
    for (var i = 0u; i < DROPS; i += 1u) {
        let back = smoothstep(0.0, 1.0, (e - 0.34 - draw(seed, i, 3u) * 0.3) / 0.42);
        if (back >= 1.0) { continue; }
        let angle = (f32(i) + 0.5 + (draw(seed, i, 0u) - 0.5) * 0.7) / f32(DROPS) * TURN;
        let dir = vec2<f32>(cos(angle), sin(angle));
        let distance = 85.0 + draw(seed, i, 1u) * 130.0;
        let fade = exp(-9.0 * e);
        let out = (s.a.y - 8.0 + distance * (1.0 - fade)) * (1.0 - back);
        let speed = distance * 9.0 * fade * (1.0 - back);
        let queue = min(out * 0.8, speed * 0.1) - 85.0 * sin(3.14159265 * back) * (1.0 - back);
        let r = (8.0 + draw(seed, i, 2u) * 9.0 + 11.0 * exp(-14.0 * e)) * (1.0 - 0.45 * back);
        let at = origin * (1.0 - back) + dir * out * scale;
        var way = -dir;
        if (queue < 0.0) { way = dir; }
        let tail = abs(queue) * step(4.0, abs(queue));
        d = smin(d, splash(p, at, way, r * scale, tail * scale), 34.0 * scale);
    }
    // the bar, its edge waving then set
    if (s.b.x > 1.0) {
        let wave = 6.5 * smoothstep(0.0, 1.0, (e - 0.5) / 0.3) * exp(-max(e - 0.95, 0.0) * 2.3)
            * (1.0 - smoothstep(0.0, 1.0, (e - 2.15) / 0.3))
            // the edges wave again as the bar rises and hits the top (Service/OpeningMotion), then calm down
            + (1.3 * smoothstep(0.0, 1.0, (e - 2.15) / 0.35) + 1.3 * smoothstep(0.0, 1.0, (e - 2.56) / 0.1))
            * exp(-max(e - 2.66, 0.0) * 3.5) * (1.0 - smoothstep(0.0, 1.0, (e - 3.07) / 0.2));
        let phase = e * 9.0;
        let w = wave * (sin(p.x * 0.062 + phase) * cos(p.y * 0.05 - phase * 0.7)
            + 0.45 * sin(p.x * 0.105 - phase * 1.4 + p.y * 0.06));
        // rounder while forming, and again during the bounce
        let corner = min(s.b.y, s.b.z + 13.0 * (1.0 - smoothstep(0.0, 1.0, (e - 1.0) / 0.9))
            + 13.0 * smoothstep(0.0, 1.0, (e - 2.15) / 0.35) * (1.0 - smoothstep(0.0, 1.0, (e - 2.69) / 0.5)));
        let blend = 30.0 * (1.0 - smoothstep(0.0, 1.0, (e - 0.9) / 0.6)) + 1.0;
        d = smin(d, rect(p, s.b.xy, corner) + w, blend);
    }
    return d;
}

// Paints the matter, its light and its shadow, by the rules of lock-bubble.wgsl (its measures in units).
fn shade(s: Shader) -> vec4<f32> {
    let unit = max(s.size.x / max(s.b.w, 1.0), 0.001);
    let p = (s.pos - s.size * 0.5) / unit;
    let px = matter_at(s, p);
    let scale = max(unpack2(s.a.z).y * SCALE_RANGE, 0.001);
    let d = px / scale;
    let matter = s.color.rgb;
    let rim = mix(matter, LIGHT, 0.17);
    var colour = mix(matter, rim, smoothstep(2.6, 0.6, abs(d + 1.4)) * 0.9);
    let slope = vec2<f32>(dpdx(px), dpdy(px));
    let normal = slope / max(length(slope), 0.001);
    var round_side = 1.0 - clamp(-d / 26.0, 0.0, 1.0);
    let day = dot(normal, normalize(vec2<f32>(-0.45, -0.9)));
    round_side = round_side * round_side;
    colour += round_side * max(day, 0.0) * 0.10 * LIGHT - vec3<f32>(round_side * max(-day, 0.0) * 0.04);
    let cover = smoothstep(0.8, -0.8, px * unit);
    // the shadow of the menu's bar: DRIP_SHADOW_SHADE, DRIP_SHADOW_SPREAD (px), from 8 px inside as the engine does
    let shadow = 0.45 * (1.0 - smoothstep(-8.0, 6.0, px));
    let alpha = cover + (1.0 - cover) * shadow;
    return vec4<f32>(colour * cover / max(alpha, 0.0001), alpha);
}
