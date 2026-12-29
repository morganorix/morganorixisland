// a: contrast, saturation, blue shift, red shift (parts of the chroma range)
fn shade(s: Shader) -> vec4<f32> {
    let p = inside(s, s.pos);
    let y = dot(p.rgb, vec3<f32>(0.2126, 0.7152, 0.0722));
    let cb = clamp((p.b - y) / 1.8556 * s.a.y + s.a.z, -0.5, 0.5);
    let cr = clamp((p.r - y) / 1.5748 * s.a.y + s.a.w, -0.5, 0.5);
    let l = clamp((y - 0.5) * s.a.x + 0.5, 0.0, 1.0);
    let c = vec3<f32>(l + 1.5748 * cr, l - 0.18732 * cb - 0.46812 * cr, l + 1.8556 * cb);
    return vec4<f32>(clamp(c, vec3<f32>(0.0), vec3<f32>(1.0)), p.a);
}
