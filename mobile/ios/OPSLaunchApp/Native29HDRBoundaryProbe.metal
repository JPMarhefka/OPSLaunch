// SPDX-License-Identifier: AGPL-3.0-or-later

#include <metal_stdlib>
#include <RealityKit/RealityKit.h>

using namespace metal;

// Generated-only diagnostic surface.  The six patch colors are supplied by
// CustomMaterial.custom.value and are emitted directly; no lighting, texture,
// Source asset, camera sky, or production material path is consulted.
[[stitchable]] void native29HDRBoundarySurface(realitykit::surface_parameters p)
{
    const float4 value = p.uniforms().custom_parameter();
    auto surface = p.surface();
    surface.set_base_color(half3(0.0h));
    surface.set_emissive_color(half3(value.xyz));
    surface.set_opacity(half(1.0h));
    surface.set_roughness(half(1.0h));
    surface.set_metallic(half(0.0h));
    surface.set_specular(half(0.0h));
    surface.set_ambient_occlusion(half(1.0h));
}

struct Native29HDRBoundaryCopyVertexOut {
    float4 position [[position]];
    float2 uv;
};

vertex Native29HDRBoundaryCopyVertexOut native29HDRBoundaryCopyVertex(uint vertexID [[vertex_id]])
{
    constexpr float2 positions[3] = {
        float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0)
    };
    constexpr float2 uvs[3] = {
        float2(0.0, 1.0), float2(2.0, 1.0), float2(0.0, -1.0)
    };
    Native29HDRBoundaryCopyVertexOut out;
    out.position = float4(positions[vertexID], 0.0, 1.0);
    out.uv = uvs[vertexID];
    return out;
}

fragment float4 native29HDRBoundaryCopyFragment(
    Native29HDRBoundaryCopyVertexOut in [[stage_in]],
    texture2d<float> source [[texture(0)]])
{
    constexpr sampler linearClamp(address::clamp_to_edge, filter::linear);
    return source.sample(linearClamp, in.uv);
}

struct Native29HDRBoundaryCaptureParameters {
    uint rowStrideFloat4;
    uint roiCount;
    uint roiWidth;
    uint roiHeight;
    uint4 roiRects[6];
};

// Reads only the six bounded ROIs from the RealityKit-supplied typed source
// texture. Metal performs the source-format conversion for texture.read(); the
// output is an explicit float4 capture representation, never source-memory
// bytes or a hand-coded XR transfer function.
kernel void native29HDRBoundaryCaptureROIs(
    texture2d<float, access::read> source [[texture(0)]],
    device float4 *output [[buffer(1)]],
    constant Native29HDRBoundaryCaptureParameters &parameters [[buffer(0)]],
    uint2 threadPosition [[thread_position_in_grid]])
{
    if (parameters.roiWidth == 0 || parameters.roiHeight == 0 ||
        parameters.roiCount == 0 || parameters.roiCount > 6) {
        return;
    }
    const uint globalX = threadPosition.x;
    const uint globalY = threadPosition.y;
    const uint totalWidth = parameters.roiCount * parameters.roiWidth;
    if (globalX >= totalWidth || globalY >= parameters.roiHeight) {
        return;
    }
    const uint roiIndex = globalX / parameters.roiWidth;
    const uint roiX = globalX % parameters.roiWidth;
    const uint4 roi = parameters.roiRects[roiIndex];
    const uint2 sourcePosition = uint2(roi.x + roiX, roi.y + globalY);
    if (sourcePosition.x >= source.get_width() || sourcePosition.y >= source.get_height()) {
        return;
    }
    const uint destinationIndex = roiIndex * parameters.roiHeight * parameters.rowStrideFloat4 +
        globalY * parameters.rowStrideFloat4 + roiX;
    output[destinationIndex] = source.read(sourcePosition);
}
