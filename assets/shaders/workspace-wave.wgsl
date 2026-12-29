// Pastille de bureau qui devient une onde (src/View/Theme/Motion.plm, WaveDot) : une gélule dont
// la longueur va de 0 (la pastille ronde) à la largeur de la boîte, dont le centre glisse de la
// pastille au milieu de la boîte, dont l'épaisseur va du rayon de la pastille à celle d'un trait,
// et dont l'axe ondule (deux sinusoïdes propres au rang), en fuseau : immobile aux deux bouts.
// s.a.x : morphose 0..1 ; s.a.y : centre de la pastille (x, px dans la boîte) ; s.a.z : rayon de la
// pastille ; s.a.w : demi-épaisseur du trait. s.b.x : amplitude au plus (px) ; s.b.y : rang (0..) ;
// s.b.z : opacité. s.color : teinte.
fn axis(x: f32, cx: f32, half: f32, amp: f32, rank: f32, w: f32, t: f32) -> f32 {
    let u = clamp((x - cx) / max(half, 0.001), -1.0, 1.0);
    let env = (1.0 - u * u) * (1.0 - u * u);                 // fuseau : nul aux bouts, plein au milieu
    let k = 6.2831853 / w;                                    // une ondulation sur la largeur de la boîte
    let dir = 1.0 - 2.0 * (rank % 2.0);                       // sens alterné d'une onde à l'autre
    let a = sin(k * (1.6 + 0.45 * rank) * x - dir * (3.0 + 0.7 * rank) * t + 1.9 * rank);
    let b = sin(k * (3.1 - 0.35 * rank) * x + dir * (4.4 - 0.5 * rank) * t + 0.8 * rank);
    return amp * env * (a + 0.5 * b) / 1.5;                   // 1,5 = somme des poids : ±amp au plus
}

fn shade(s: Shader) -> vec4<f32> {
    let m = clamp(s.a.x, 0.0, 1.0);
    let w = s.size.x;
    let cy = s.size.y * 0.5;
    let rad = mix(s.a.z, s.a.w, m);                           // demi-épaisseur
    let cx = mix(s.a.y, w * 0.5, m);                          // centre
    let half = m * (w * 0.5 - rad);                           // demi-longueur de l'axe
    let amp = s.b.x * m;
    let rank = s.b.y;
    let p = s.pos;
    var d = 0.0;
    if (abs(p.x - cx) <= half) {
        let y0 = axis(p.x, cx, half, amp, rank, w, s.time);
        let y1 = axis(p.x + 1.0, cx, half, amp, rank, w, s.time);
        let slope = y1 - y0;
        d = abs(p.y - cy - y0) / sqrt(1.0 + slope * slope);   // distance à l'axe, corrigée de la pente
    } else {
        let ex = cx + sign(p.x - cx) * half;                  // bouts arrondis (l'axe y est au milieu)
        d = length(p - vec2<f32>(ex, cy));
    }
    let cover = clamp(rad - d + 0.5, 0.0, 1.0);               // bord adouci d'1 px
    return vec4<f32>(s.color.rgb, cover * s.color.a * s.b.z);
}
