#include <metal_stdlib>
#include <RealityKit/RealityKit.h>
using namespace metal;

/// Brightness of sunlight focused by surface ripples: a moving net of bright lines, 0 to about 1.
/// `p` is a position in metres; `t` is seconds.
static float caustic(float2 p, float t) {
    const float tau = 6.2831853;
    float2 q = fmod(p * 1.6, tau) - 250.0;
    float2 i = q;
    float c = 1.0;
    const float sharpness = 0.005;
    for (int n = 0; n < 4; n++) {
        float s = t * (1.0 - 3.5 / float(n + 1));
        i = q + float2(cos(s - i.x) + sin(s + i.y), sin(s - i.y) + cos(s + i.x));
        c += 1.0 / length(float2(q.x / (sin(i.x + s) / sharpness), q.y / (cos(i.y + s) / sharpness)));
    }
    c /= 4.0;
    c = 1.17 - pow(c, 1.4);
    return saturate(pow(abs(c), 8.0));
}

/// A scanned reef rock: its own colour, normal, roughness and occlusion textures, plus caustics from the
/// surface rippling over it. custom.x is how deep the caustics fade out by (world y, metres, negative).
[[visible]]
void reefScan(realitykit::surface_parameters params) {
    constexpr sampler s(filter::linear, mip_filter::linear, address::repeat);
    auto textures = params.textures();
    auto constants = params.material_constants();
    float2 uv = params.geometry().uv0();
    uv.y = 1.0 - uv.y;

    half3 base = half3(textures.base_color().sample(s, uv).rgb) * half3(constants.base_color_tint());
    half3 normal = half3(textures.normal().sample(s, uv).rgb) * 2.0h - 1.0h;
    half roughness = half(textures.roughness().sample(s, uv).r) * half(constants.roughness_scale());
    half occlusion = half(textures.ambient_occlusion().sample(s, uv).r);

    // Caustics land on what faces the surface, and fade as the dive goes deeper.
    float3 world = params.geometry().world_position();
    float3 n = normalize(params.geometry().normal());
    float facing = saturate(n.y * 0.8 + 0.35);
    float fadeOutBy = min(params.uniforms().custom_parameter().x, -1.0);
    float shallow = pow(saturate(1.0 - world.y / fadeOutBy), 1.6);
    float t = params.uniforms().time() * 0.55;
    // Projected from above onto tops and head-on onto fronts, so neither shows the pattern smeared into
    // streaks. Two layers at different scales, so it never looks like a tiled sheet.
    float top = abs(n.y);
    float2 p = mix(world.xy, world.xz, top);
    float light = caustic(p * 0.9, t) * 0.65 + caustic(p * 0.55 + 17.0, t * 0.8) * 0.45;
    half glow = half(light * facing * shallow * 0.9);

    params.surface().set_base_color(base);
    params.surface().set_normal(float3(normal));
    params.surface().set_roughness(roughness);
    params.surface().set_metallic(0.0h);
    params.surface().set_ambient_occlusion(occlusion);
    params.surface().set_emissive_color(base * glow * half3(0.95h, 1.0h, 0.9h));
}
