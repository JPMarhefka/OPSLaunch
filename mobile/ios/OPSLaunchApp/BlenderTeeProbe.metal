#include <metal_stdlib>
using namespace metal;

struct BlenderTeeProbeUniforms {
    float2 viewport;
    float2 sourceViewport;
    float2 frameHalf;
    float3 sphereCenterCamera;
    float sphereRadius;
    float sentinel;
};

struct BlenderTeeProbeVertexOut {
    float4 position [[position]];
};

vertex BlenderTeeProbeVertexOut blenderTeeProbeVertex(uint vertexID [[vertex_id]]) {
    const float2 positions[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };
    BlenderTeeProbeVertexOut out;
    out.position = float4(positions[vertexID], 0.0, 1.0);
    return out;
}

fragment float4 blenderTeeProbeFragment(BlenderTeeProbeVertexOut in [[stage_in]],
                                         constant BlenderTeeProbeUniforms &u [[buffer(0)]],
                                         texture2d<float, access::sample> colorTexture [[texture(0)]],
                                         texture2d<float, access::sample> depthTexture [[texture(1)]]) {
    // Metal fragment coordinates are top-origin for this drawable. Convert to
    // the receipt's bottom-origin v before constructing the authored ray.
    float2 drawableUV = in.position.xy / u.viewport;
    float sourceAspect = u.sourceViewport.x / u.sourceViewport.y;
    float2 fittedSize = u.viewport;
    if (u.viewport.x / u.viewport.y > sourceAspect) {
        fittedSize.x = u.viewport.y * sourceAspect;
    } else {
        fittedSize.y = u.viewport.x / sourceAspect;
    }
    float2 fittedOrigin = (u.viewport - fittedSize) * 0.5;
    bool outsideFit = any(in.position.xy < fittedOrigin) || any(in.position.xy > fittedOrigin + fittedSize);
    float2 topUV = clamp((in.position.xy - fittedOrigin) / fittedSize, 0.0, 1.0);
    if (outsideFit) return float4(0.0);
    float2 receiptUV = float2(topUV.x, 1.0 - topUV.y);
    float3 ray = normalize(float3((receiptUV.x - 0.5) * 2.0 * u.frameHalf.x,
                                  (receiptUV.y - 0.5) * 2.0 * u.frameHalf.y,
                                  -1.0));
    float b = dot(u.sphereCenterCamera, ray);
    float c = dot(u.sphereCenterCamera, u.sphereCenterCamera) - u.sphereRadius * u.sphereRadius;
    float discriminant = b * b - c;
    bool sphereHit = discriminant >= 0.0;
    float frontCameraZ = 0.0;
    if (sphereHit) {
        float nearT = b - sqrt(discriminant);
        sphereHit = nearT > 0.0;
        frontCameraZ = -(nearT * ray.z);
    }
    // Float EXR textures are read with nearest addressing. In particular,
    // depth must never interpolate a finite surface with the 1e10 sentinel.
    constexpr sampler nearestClamp(address::clamp_to_edge, filter::nearest);
    uint2 depthPixel = uint2(clamp(topUV * u.sourceViewport, float2(0.0), u.sourceViewport - 1.0));
    float4 sceneLinear = colorTexture.sample(nearestClamp, topUV);
    float staticCameraZ = depthTexture.read(depthPixel).r;
    bool hasStaticSurface = isfinite(staticCameraZ) && staticCameraZ > 0.0 && staticCameraZ < u.sentinel;
    bool occluded = sphereHit && hasStaticSurface && staticCameraZ <= frontCameraZ + 0.0005;
    // The source color remains scene-linear here. The drawable conversion is
    // a diagnostic display only; it is never claimed as Blender AgX parity.
    if (occluded) return float4(sceneLinear.rgb * 0.35 + float3(0.55, 0.04, 0.03), 1.0);
    if (sphereHit) return float4(sceneLinear.rgb * 0.55 + float3(0.04, 0.45, 0.18), 1.0);
    return float4(sceneLinear.rgb, 1.0);
}
