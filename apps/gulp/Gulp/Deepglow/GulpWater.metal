#include <metal_stdlib>
#include <RealityKit/RealityKit.h>
using namespace metal;

/// Gulp's belly water. The level is a flat line in the world, so the water stays level however Gulp turns.
/// custom.x = water line (world y), custom.y = bottom of the belly, custom.z = top of the belly,
/// custom.w = brightness (pulses when light is low).
[[visible]]
void gulpWater(realitykit::surface_parameters params)
{
    float4 custom = params.uniforms().custom_parameter();
    float3 world = params.geometry().world_position();
    float t = saturate((world.y - custom.y) / max(custom.z - custom.y, 0.0001));

    // Deep blue at the bottom to bright sky blue at the top (linear colour).
    half3 deep = half3(0.006h, 0.107h, 0.85h);
    half3 bright = half3(0.11h, 0.52h, 1.0h);
    // A glowing core: brightest where the belly faces you, softer towards its edges.
    float facing = saturate(abs(normalize(params.geometry().normal()).z));
    half core = half(0.75 + 0.45 * facing * facing);
    half3 colour = mix(deep, bright, half(t)) * half(custom.w) * core;

    params.surface().set_base_color(colour);
    params.surface().set_emissive_color(colour);
    // Above the water line: fully see-through, which the opacity threshold discards.
    params.surface().set_opacity(world.y > custom.x ? 0.0h : 1.0h);
}
