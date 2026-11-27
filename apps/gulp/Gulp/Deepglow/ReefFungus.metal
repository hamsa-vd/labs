#include <metal_stdlib>
#include <RealityKit/RealityKit.h>
using namespace metal;

/// Glowing fungi on the rocks: their own colours and glow, with the glow scaled by depth. Faint where the
/// sun reaches, bright in the dark (but well below Gulp's light), and slowly breathing. custom.x is the world y (metres, negative) where
/// the glow is at its brightest; custom.y is a per-cluster phase so they don't pulse together.
[[visible]]
void reefFungus(realitykit::surface_parameters params) {
    constexpr sampler s(filter::linear, mip_filter::linear, address::repeat);
    auto textures = params.textures();
    auto constants = params.material_constants();
    float2 uv = params.geometry().uv0();
    uv.y = 1.0 - uv.y;

    half3 base = half3(textures.base_color().sample(s, uv).rgb) * half3(constants.base_color_tint());
    half3 emissive = half3(textures.emissive_color().sample(s, uv).rgb) * half3(constants.emissive_color());
    half roughness = half(textures.roughness().sample(s, uv).r) * half(constants.roughness_scale());

    float3 world = params.geometry().world_position();
    float4 custom = params.uniforms().custom_parameter();
    float deep = saturate(world.y / min(custom.x, -1.0));
    float breathe = 0.85 + 0.15 * sin(params.uniforms().time() * 1.3 + custom.y);
    half glow = half((0.12 + 2.2 * deep * deep) * breathe);

    // Like ghost fungus, the whole mushroom glows, not just the gills (which are a sliver seen side-on).
    // The pale flesh (caps, stems) gets a soft green light of its own; the dark crust underneath stays unlit.
    half paleness = smoothstep(0.15h, 0.4h, dot(base, half3(0.2126h, 0.7152h, 0.0722h)));
    half3 flesh = base * half3(0.45h, 1.0h, 0.55h) * paleness * 0.35h;

    params.surface().set_base_color(base);
    params.surface().set_roughness(roughness);
    params.surface().set_metallic(0.0h);
    params.surface().set_emissive_color((emissive * 2.0h + flesh) * glow);
}
