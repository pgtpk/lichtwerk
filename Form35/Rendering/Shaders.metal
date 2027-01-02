#include <metal_stdlib>
using namespace metal;

// Muss in Reihenfolge und Typ mit RenderUniforms in FilmMath.swift übereinstimmen.
struct Uniforms {
    float4 srcRect;
    float4 sensor;
    float4 frame;
    float4 wbExp;
    float4 lens;
    float4 contrast;
    float4 offset;
    float4 mono;
    float4 tone;
    float4 shadowTint;
    float4 highlightTint;
    float4 grain;
    float4 halation;
    float4 misc;
    float4 view;
    float4 size;
    float4 matrix0;
    float4 matrix1;
    float4 matrix2;
    float4 lens2;
};

struct VertexOut {
    float4 position [[position]];
    float2 uv;
};

// Ein Dreieck, das den Bildschirm überdeckt. uv hat den Ursprung oben links.
vertex VertexOut f35Vertex(uint vid [[vertex_id]]) {
    float2 p = float2(float((vid << 1) & 2), float(vid & 2));
    VertexOut out;
    out.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
    out.uv = float2(p.x, 1.0 - p.y);
    return out;
}

static float2 toSource(float2 f, constant Uniforms &u) {
    return u.srcRect.xy + (f * u.frame.zw + u.frame.xy) * u.srcRect.zw;
}

// 06 Objektiv: Verzeichnung, Farbsaum, Randunschärfe und Wirbel, bezogen auf die Rahmenmitte. Ergebnis linear.
// Der Wirbel dreht den Rand um die Mitte: fünf Proben auf einem kurzen Kreisbogen, dessen Länge zum Rand wächst.
static float3 lensSample(texture2d<float> src, sampler smp, constant Uniforms &u, float2 uv, thread float &r2) {
    float2 c = (uv - u.frame.xy) / u.frame.zw - 0.5;
    float aspect = u.size.w;
    float2 q = float2(c.x, c.y * aspect) / (0.5 * sqrt(1.0 + aspect * aspect));
    r2 = dot(q, q);
    float lod = u.lens.z * r2 * 2.5;
    float k = 1.0 + u.lens.x * r2;
    float ca = u.lens.y * r2;
    int taps = u.lens2.x > 0.0005 ? 5 : 1;
    float3 acc = float3(0.0);
    for (int i = 0; i < taps; i++) {
        float angle = taps == 1 ? 0.0 : (float(i) / float(taps - 1) - 0.5) * u.lens2.x * r2;
        float cs = cos(angle);
        float sn = sin(angle);
        float2 p = float2(c.x, c.y * aspect);
        float2 d = float2(p.x * cs - p.y * sn, (p.x * sn + p.y * cs) / aspect);
        float3 s;
        s.r = src.sample(smp, toSource(d * (k + ca) + 0.5, u), level(lod)).r;
        s.g = src.sample(smp, toSource(d * k + 0.5, u), level(lod)).g;
        s.b = src.sample(smp, toSource(d * (k - ca) + 0.5, u), level(lod)).b;
        acc += pow(max(s, 0.0), float3(2.2));
    }
    return acc / float(taps);
}

// Lichterauszug für Bloom und Halation, als Wurzel gespeichert.
fragment float4 f35Highlights(VertexOut in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                              texture2d<float> src [[texture(0)]], sampler smp [[sampler(0)]]) {
    float r2;
    float3 lin = lensSample(src, smp, u, in.uv, r2) * u.wbExp.a * u.wbExp.rgb;
    float y = dot(lin, float3(0.2126, 0.7152, 0.0722));
    float3 h = lin * smoothstep(0.5, 1.3, y);
    return float4(sqrt(clamp(h / 4.0, 0.0, 1.0)), 1.0);
}

static float3 hiTap(texture2d<float> hi, sampler smp, float2 uv, float lod) {
    float3 s = hi.sample(smp, uv, level(lod)).rgb;
    return s * s * 4.0;
}

// Weicher Lichthof: Mittelpunkt plus acht Proben auf einem Ring, Radius als Anteil der Rahmenbreite.
static float3 glow(texture2d<float> hi, sampler smp, constant Uniforms &u, float2 uv, float radius) {
    float2 r = float2(radius * u.frame.z, radius * u.frame.z * u.size.y);
    float lod = max(0.0, log2(max(radius * u.frame.z * u.size.z, 1.0) * 0.7));
    float3 acc = hiTap(hi, smp, uv, lod) * 0.2;
    for (int i = 0; i < 8; i++) {
        float t = float(i) * 0.7854 + 0.39;
        acc += hiTap(hi, smp, uv + float2(cos(t), sin(t)) * r, lod) * 0.1;
    }
    return acc;
}

static float shoulder(float v, float knee) {
    return v < knee ? v : knee + (1.0 - knee) * tanh((v - knee) / (1.0 - knee));
}

// 10 Filmkurve: Dichtekurve über der log-Belichtung mit Fuß und Schulter. Identisch mit FilmMath.tone.
static float3 filmCurve(float3 v, constant Uniforms &u) {
    float3 le = log(max(v, 1e-5) / 0.18) * 0.4343 + u.offset.rgb;
    le += u.shadowTint.a * 0.35 * (1.0 - smoothstep(-1.6, 0.0, le)) + u.highlightTint.a * 0.35 * smoothstep(0.0, 1.2, le);
    float3 y = 0.459 * exp(1.0466 * u.contrast.rgb * le);
    y *= 1.0 - u.mono.a * exp(-y * y / 0.045);
    float knee = u.tone.x;
    y = float3(shoulder(y.r, knee), shoulder(y.g, knee), shoulder(y.b, knee)) / shoulder(1.12, knee);
    return mix(float3(u.tone.y), float3(u.tone.z), y);
}

static uint pcg(uint v) {
    uint s = v * 747796405u + 2891336453u;
    uint w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u;
    return (w >> 22u) ^ w;
}

static float rnd(int2 p, uint seed) {
    return float(pcg(uint(p.x) + pcg(uint(p.y) + pcg(seed)))) * (1.0 / 4294967295.0);
}

static float valueNoise(float2 x, uint seed) {
    float2 i = floor(x);
    float2 f = fract(x);
    f = f * f * (3.0 - 2.0 * f);
    int2 p = int2(i);
    float a = mix(rnd(p, seed), rnd(p + int2(1, 0), seed), f.x);
    float b = mix(rnd(p + int2(0, 1), seed), rnd(p + int2(1, 1), seed), f.x);
    return mix(a, b, f.y) * 2.0 - 1.0;
}

// 13 Korn: drei gedrehte Frequenzbänder, damit weder Raster noch Wiederholung sichtbar werden.
static float grainLayer(float2 g, uint seed) {
    float2x2 rot = float2x2(float2(0.8, 0.6), float2(-0.6, 0.8));
    return valueNoise(g + 31.0, seed) * 0.62
         + valueNoise(rot * g * 2.13 + 57.0, seed + 11u) * 0.38
         + valueNoise(rot * rot * g * 0.43 + 83.0, seed + 23u) * 0.3;
}

fragment float4 f35Film(VertexOut in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                        texture2d<float> src [[texture(0)]], texture2d<float> hi [[texture(1)]],
                        sampler smp [[sampler(0)]]) {
    float r2;
    float3 lin = lensSample(src, smp, u, in.uv, r2);
    float2 f = (in.uv - u.frame.xy) / u.frame.zw;

    // Mikrokontrast gegen eine unscharfe Mip-Stufe
    float3 blurred = pow(max(src.sample(smp, toSource(f, u), level(u.tone.w)).rgb, 0.0), float3(2.2));
    lin = max(lin + (lin - blurred) * u.misc.z, 0.0);
    float luma = dot(lin, float3(0.333));
    float edge = fwidth(luma) / (luma + 0.05);

    // 04/05 Weißabgleich und Belichtung
    lin *= u.wbExp.a * u.wbExp.rgb;

    float3 y;
    if (u.view.w > 0.5) {
        y = pow(clamp(lin, 0.0, 1.0), float3(1.0 / 2.2));
    } else {
        // Streulicht im Glas: ein Schleier in der mittleren Farbe des Bilds, der die Schatten hebt
        float3 scene = pow(max(src.sample(smp, toSource(float2(0.5), u), level(20.0)).rgb, 0.0), float3(2.2));
        lin += scene * u.wbExp.a * u.wbExp.rgb * u.lens2.y;
        lin *= max(1.0 - u.lens.w * mix(r2, r2 * r2, u.lens2.w) * 0.8, 0.05);          // Vignette
        lin += glow(hi, smp, u, in.uv, 0.012 * u.lens2.z) * u.misc.y;                   // 07 Bloom
        lin += u.halation.rgb * dot(glow(hi, smp, u, in.uv, u.misc.x), float3(0.6, 0.3, 0.1)) * u.halation.a; // 08 Halation

        // 09 Spektrale Näherung
        float3 c = max(float3(dot(u.matrix0.xyz, lin), dot(u.matrix1.xyz, lin), dot(u.matrix2.xyz, lin)), 0.0);
        if (u.contrast.a > 0.5) { c = float3(dot(lin, u.mono.rgb)); }

        y = filmCurve(c, u);
        float L = dot(y, float3(0.2126, 0.7152, 0.0722));
        if (u.contrast.a < 0.5) { y = mix(float3(L), y, u.offset.a); }
        y += u.shadowTint.rgb * (1.0 - smoothstep(0.0, 0.5, L)) + u.highlightTint.rgb * smoothstep(0.5, 1.0, L);

        // Korn in Rahmenkoordinaten: gleiche sichtbare Größe in Sucher und Export
        float cells = min(u.grain.y, u.size.x);
        float2 g = f * float2(cells, cells * u.size.w);
        uint seed = uint(u.misc.w);
        float mono = grainLayer(g, seed);
        float3 gr = float3(mono);
        if (u.grain.z < 0.99) {
            float3 perChannel = float3(grainLayer(g, seed + 101u), grainLayer(g, seed + 202u), grainLayer(g, seed + 303u));
            gr = mix(perChannel, gr, u.grain.z);
        }
        float weight = mix(1.0, 4.0 * L * (1.0 - L), u.grain.w);
        y += gr * u.grain.x * clamp(u.size.x / u.grain.y, 0.35, 1.0) * (0.25 + 0.75 * weight);
    }

    // Sucherhilfen
    float L2 = dot(y, float3(0.2126, 0.7152, 0.0722));
    if (u.view.y > 0.5 && edge > 0.3) { y = float3(0.68, 0.58, 0.39); }
    if (u.view.z > 0.5 && L2 > 0.96 && fmod(in.position.x + in.position.y, 10.0) < 5.0) { y = float3(0.08); }
    float2 inFrame = step(float2(0.0), f) * step(f, float2(1.0));
    y *= mix(1.0 - u.view.x, 1.0, inFrame.x * inFrame.y);
    float2 sv = (toSource(f, u) - u.sensor.xy) / u.sensor.zw;
    float2 inSensor = step(float2(0.0), sv) * step(sv, float2(1.0));
    y *= inSensor.x * inSensor.y;

    return float4(clamp(y, 0.0, 1.0), 1.0);
}

// Schärfentiefe aus der Tiefenkarte. Muss mit BokehUniforms in Bokeh.swift übereinstimmen.
struct BokehUniforms {
    float4 a;   // Schärfeebene, größter Radius (Anteil der Breite), Toleranz, Verstärkung
    float4 b;   // Seitenverhältnis Breite/Höhe, Randbetonung, Lichterbetonung, Bildbreite in Pixeln
};

static float cocOf(float d, constant BokehUniforms &u) {
    return clamp((abs(d - u.a.x) - u.a.z) * u.a.w, 0.0, 1.0) * u.a.y;
}

// Sammelt je Bildpunkt eine Scheibe aus der Umgebung. Eine Probe zählt nur, wenn ihr eigener Unschärfekreis
// bis hierher reicht: Scharfes im Vordergrund läuft so nicht in den unscharfen Hintergrund aus.
fragment float4 f35Bokeh(VertexOut in [[stage_in]], constant BokehUniforms &u [[buffer(0)]],
                         texture2d<float> src [[texture(0)]], texture2d<float> depth [[texture(1)]],
                         sampler smp [[sampler(0)]]) {
    float2 uv = in.uv;
    float3 sharp = src.sample(smp, uv, level(0.0)).rgb;
    float c0 = cocOf(depth.sample(smp, uv).r, u);
    float px = c0 * u.b.w;
    if (px < 0.5) { return float4(sharp, 1.0); }

    const int count = 72;
    float lod = max(0.0, log2(px / 6.0));
    float3 acc = pow(max(src.sample(smp, uv, level(lod)).rgb, 0.0), float3(2.2));
    float total = 1.0;
    for (int i = 0; i < count; i++) {
        float r = sqrt((float(i) + 0.5) / float(count));
        float t = float(i) * 2.39996323;
        float2 p = uv + float2(cos(t), sin(t) * u.b.x) * r * c0;
        float cs = cocOf(depth.sample(smp, p).r, u);
        float w = clamp(1.0 + (cs - r * c0) / (0.3 * c0), 0.0, 1.0);
        float3 s = pow(max(src.sample(smp, p, level(lod)).rgb, 0.0), float3(2.2));
        float luma = dot(s, float3(0.2126, 0.7152, 0.0722));
        w *= 1.0 + u.b.z * luma * luma * luma;
        w *= 1.0 + u.b.y * pow(r, 6.0);
        acc += s * w;
        total += w;
    }
    float3 blurred = pow(acc / total, float3(1.0 / 2.2));
    return float4(mix(sharp, blurred, smoothstep(0.5, 1.5, px)), 1.0);
}

// Gemaltes Licht: hellt die Quelle nach einer Maske auf oder dunkelt sie ab. p.x ist der volle Ausschlag in Blenden.
fragment float4 f35Light(VertexOut in [[stage_in]], constant float4 &p [[buffer(0)]],
                         texture2d<float> src [[texture(0)]], texture2d<float> mask [[texture(1)]],
                         sampler smp [[sampler(0)]]) {
    float3 lin = pow(max(src.sample(smp, in.uv, level(0.0)).rgb, 0.0), float3(2.2));
    float m = (mask.sample(smp, in.uv).r * 255.0 - 128.0) / 127.0;
    lin *= exp2(m * p.x);
    return float4(pow(clamp(lin, 0.0, 1.0), float3(1.0 / 2.2)), 1.0);
}

// Ausschnitt und Drehung: bildet die Ausgabe über eine Matrix auf die Quelle ab. Muss mit ReframeUniforms übereinstimmen.
struct ReframeUniforms {
    float4 m;
    float4 t;
};

fragment float4 f35Reframe(VertexOut in [[stage_in]], constant ReframeUniforms &u [[buffer(0)]],
                           texture2d<float> src [[texture(0)]], sampler smp [[sampler(0)]]) {
    float2 p = float2(dot(u.m.xy, in.uv), dot(u.m.zw, in.uv)) + u.t.xy;
    return float4(src.sample(smp, clamp(p, 0.0, 1.0), level(0.0)).rgb, 1.0);
}
