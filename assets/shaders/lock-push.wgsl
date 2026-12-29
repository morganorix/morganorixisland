// Hour and date of the lock screen (src/View/Widget/Lock.plm), on the group holding them: the letters near
// the bubble are pushed away from it, as a soft matter. The box is the zone of the hour and date.
// s.a.x, s.a.y: centre of the bubble (px, from the box); s.a.z: its radius (reference units); s.a.w: px
// per unit; s.b: share of the radius moved, radius the push starts at, its growth and its fade (units).
// Moves what is under the pixel away from the bubble.
fn shade(s: Shader) -> vec4<f32> {
    let radius = s.a.z;
    let unit = max(s.a.w, 0.001);
    let away = s.pos - s.a.xy;
    let distance = max(length(away), 1.0);
    let grown = smoothstep(0.0, 1.0, (radius - s.b.y) / s.b.z);
    // distance to the circle only, in reference units
    let outside = max(distance / unit - radius, 0.0);
    let amount = radius * s.b.x * grown * exp(-outside / s.b.w) * unit;
    return inside(s, s.pos - away / distance * amount);
}
