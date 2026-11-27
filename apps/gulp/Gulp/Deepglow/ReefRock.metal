#include <metal_stdlib>
#include <RealityKit/RealityKit.h>
using namespace metal;

/// Reef rock: stone on the sides, moss on whatever faces up, a little darker underneath.
/// It colours by which way the surface faces in the world, so it works however a rock is stretched.
[[visible]]
void reefRock(realitykit::surface_parameters params) {
    float3 n = normalize(params.geometry().normal());
    half3 stone = half3(0.12h, 0.11h, 0.15h);
    half3 moss = half3(0.05h, 0.19h, 0.11h);
    half up = half(smoothstep(0.35, 0.72, n.y));
    half under = half(smoothstep(-0.9, 0.1, n.y));
    half3 colour = mix(stone, moss, up) * mix(0.7h, 1.0h, under);
    params.surface().set_base_color(colour);
    params.surface().set_roughness(0.9h);
    params.surface().set_metallic(0.0h);
}
