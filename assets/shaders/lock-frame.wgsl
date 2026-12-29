// Wallpaper of the lock screen (src/View/Widget/Lock.plm): a veil over the photo that gives it the dim and the
// dark frame, as if its colour were multiplied by the light. The box is the screen.
// s.a.x: corner radius (px); s.a.y, s.a.z: ends of the frame ramp (signed distance, negative inside);
// s.a.w: darkest share of the frame; s.b.x: light of the photo; s.b.y: leaving, 0..1 (1: photo intact);
// s.b.z: share of the photo, 0..1. s.color: the plain backdrop under the photo.
// Signed distance to a rounded rectangle centred on the origin.
fn rounded(p: vec2<f32>, half: vec2<f32>, radius: f32) -> f32 {
    let q = abs(p) - half + vec2<f32>(radius);
    return length(max(q, vec2<f32>(0.0))) + min(max(q.x, q.y), 0.0) - radius;
}

// Black once the photo is whole. While it fades in, the backdrop still under it must not darken: the veil
// gives back its share of the backdrop's colour.
fn shade(s: Shader) -> vec4<f32> {
    let half = s.size * 0.5;
    let frame = smoothstep(s.a.y, s.a.z, rounded(s.pos - half, half, s.a.x));
    let leaving = clamp(s.b.y, 0.0, 1.0);
    let light = mix(s.b.x, 1.0, leaving) * (1.0 - s.a.w * frame * (1.0 - leaving));
    return vec4<f32>(s.color.rgb * (1.0 - clamp(s.b.z, 0.0, 1.0)), 1.0 - light);
}
