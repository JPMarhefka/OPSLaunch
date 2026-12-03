#include <metal_stdlib>
using namespace metal;

// Declaration of class wrapper

struct ocioOCIOMain
{
ocioOCIOMain(
  texture3d<float> ocio_lut3d_0
  , sampler ocio_lut3d_0Sampler
)
{
  this->ocio_lut3d_0 = ocio_lut3d_0;
  this->ocio_lut3d_0Sampler = ocio_lut3d_0Sampler;
}



// Declaration of all textures

texture3d<float> ocio_lut3d_0;
sampler ocio_lut3d_0Sampler;

// Declaration of the OCIO shader function

float4 OCIOMain(float4 inPixel)
{
  float4 outColor = inPixel;
  
  // Add Matrix processing
  
  {
    float4 res = float4(outColor.rgb.r, outColor.rgb.g, outColor.rgb.b, outColor.a);
    float4 tmp = res;
    res = float4x4(0.55937113331007737, 0.076220705483506207, 0.065526711778770189, 0., 0.30478334662300921, 0.78797177010284625, 0.16454675460372414, 0., 0.13584556048047711, 0.13580746617472153, 0.76992650165037446, 0., 0., 0., 0., 1.) * tmp;
    outColor.rgb = float3(res.x, res.y, res.z);
    outColor.a = res.w;
  }
  
  // Add Log processing
  
  {
    outColor.rgb = max( float3(1.17549435e-38, 1.17549435e-38, 1.17549435e-38), outColor.rgb);
    outColor.rgb = log2(outColor.rgb);
  }
  
  // Add Matrix processing
  
  {
    float4 res = float4(outColor.rgb.r, outColor.rgb.g, outColor.rgb.b, outColor.a);
    res = float4(0.0400000028, 0.0400000028, 0.0400000028, 1.) * res;
    res = float4(0.498957247, 0.498957247, 0.498957247, 0.) + res;
    outColor.rgb = float3(res.x, res.y, res.z);
    outColor.a = res.w;
  }
  
  // Add LUT 3D processing for ocio_lut3d_0
  
  {
    float3 coords = outColor.rgb * float3(56., 56., 56.); 
    float3 baseInd = floor(coords);
    float3 frac = coords - baseInd;
    float3 f1, f4;
    baseInd = ( baseInd.zyx + float3(0.5, 0.5, 0.5) ) / float3(57., 57., 57.);
    float3 v1 = ocio_lut3d_0.sample(ocio_lut3d_0Sampler, baseInd).rgb;
    float3 nextInd = baseInd + float3(0.0175438598, 0.0175438598, 0.0175438598);
    float3 v4 = ocio_lut3d_0.sample(ocio_lut3d_0Sampler, nextInd).rgb;
    if (frac.r >= frac.g)
    {
      if (frac.g >= frac.b)
      {
        nextInd = baseInd + float3(0., 0., 0.0175438598);
        float3 v2 = ocio_lut3d_0.sample(ocio_lut3d_0Sampler, nextInd).rgb;
        nextInd = baseInd + float3(0., 0.0175438598, 0.0175438598);
        float3 v3 = ocio_lut3d_0.sample(ocio_lut3d_0Sampler, nextInd).rgb;
        f1 = float3(1. - frac.r, 1. - frac.r, 1. - frac.r);
        f4 = float3(frac.b, frac.b, frac.b);
        float3 f2 = float3(frac.r - frac.g, frac.r - frac.g, frac.r - frac.g);
        float3 f3 = float3(frac.g - frac.b, frac.g - frac.b, frac.g - frac.b);
        outColor.rgb = (f2 * v2) + (f3 * v3);
      }
      else if (frac.r >= frac.b)
      {
        nextInd = baseInd + float3(0., 0., 0.0175438598);
        float3 v2 = ocio_lut3d_0.sample(ocio_lut3d_0Sampler, nextInd).rgb;
        nextInd = baseInd + float3(0.0175438598, 0., 0.0175438598);
        float3 v3 = ocio_lut3d_0.sample(ocio_lut3d_0Sampler, nextInd).rgb;
        f1 = float3(1. - frac.r, 1. - frac.r, 1. - frac.r);
        f4 = float3(frac.g, frac.g, frac.g);
        float3 f2 = float3(frac.r - frac.b, frac.r - frac.b, frac.r - frac.b);
        float3 f3 = float3(frac.b - frac.g, frac.b - frac.g, frac.b - frac.g);
        outColor.rgb = (f2 * v2) + (f3 * v3);
      }
      else
      {
        nextInd = baseInd + float3(0.0175438598, 0., 0.);
        float3 v2 = ocio_lut3d_0.sample(ocio_lut3d_0Sampler, nextInd).rgb;
        nextInd = baseInd + float3(0.0175438598, 0., 0.0175438598);
        float3 v3 = ocio_lut3d_0.sample(ocio_lut3d_0Sampler, nextInd).rgb;
        f1 = float3(1. - frac.b, 1. - frac.b, 1. - frac.b);
        f4 = float3(frac.g, frac.g, frac.g);
        float3 f2 = float3(frac.b - frac.r, frac.b - frac.r, frac.b - frac.r);
        float3 f3 = float3(frac.r - frac.g, frac.r - frac.g, frac.r - frac.g);
        outColor.rgb = (f2 * v2) + (f3 * v3);
      }
    }
    else
    {
      if (frac.g <= frac.b)
      {
        nextInd = baseInd + float3(0.0175438598, 0., 0.);
        float3 v2 = ocio_lut3d_0.sample(ocio_lut3d_0Sampler, nextInd).rgb;
        nextInd = baseInd + float3(0.0175438598, 0.0175438598, 0.);
        float3 v3 = ocio_lut3d_0.sample(ocio_lut3d_0Sampler, nextInd).rgb;
        f1 = float3(1. - frac.b, 1. - frac.b, 1. - frac.b);
        f4 = float3(frac.r, frac.r, frac.r);
        float3 f2 = float3(frac.b - frac.g, frac.b - frac.g, frac.b - frac.g);
        float3 f3 = float3(frac.g - frac.r, frac.g - frac.r, frac.g - frac.r);
        outColor.rgb = (f2 * v2) + (f3 * v3);
      }
      else if (frac.r >= frac.b)
      {
        nextInd = baseInd + float3(0., 0.0175438598, 0.);
        float3 v2 = ocio_lut3d_0.sample(ocio_lut3d_0Sampler, nextInd).rgb;
        nextInd = baseInd + float3(0., 0.0175438598, 0.0175438598);
        float3 v3 = ocio_lut3d_0.sample(ocio_lut3d_0Sampler, nextInd).rgb;
        f1 = float3(1. - frac.g, 1. - frac.g, 1. - frac.g);
        f4 = float3(frac.b, frac.b, frac.b);
        float3 f2 = float3(frac.g - frac.r, frac.g - frac.r, frac.g - frac.r);
        float3 f3 = float3(frac.r - frac.b, frac.r - frac.b, frac.r - frac.b);
        outColor.rgb = (f2 * v2) + (f3 * v3);
      }
      else
      {
        nextInd = baseInd + float3(0., 0.0175438598, 0.);
        float3 v2 = ocio_lut3d_0.sample(ocio_lut3d_0Sampler, nextInd).rgb;
        nextInd = baseInd + float3(0.0175438598, 0.0175438598, 0.);
        float3 v3 = ocio_lut3d_0.sample(ocio_lut3d_0Sampler, nextInd).rgb;
        f1 = float3(1. - frac.g, 1. - frac.g, 1. - frac.g);
        f4 = float3(frac.r, frac.r, frac.r);
        float3 f2 = float3(frac.g - frac.b, frac.g - frac.b, frac.g - frac.b);
        float3 f3 = float3(frac.b - frac.r, frac.b - frac.r, frac.b - frac.r);
        outColor.rgb = (f2 * v2) + (f3 * v3);
      }
    }
    outColor.rgb = outColor.rgb + (f1 * v1) + (f4 * v4);
  }
  
  // Add Gamma 'basicFwd' processing
  
  {
    float4 gamma = float4(2.3999999999999999, 2.3999999999999999, 2.3999999999999999, 1.);
    float4 res = pow( max( float4(0., 0., 0., 0.), outColor ), gamma );
    outColor.rgb = float3(res.x, res.y, res.z);
    outColor.a = res.w;
  }
  
  // Add Gamma 'monCurveRev' processing
  
  {
    float4 breakPnt = float4(0.00303993467, 0.00303993467, 0.00303993467, 1.);
    float4 slope = float4(12.9232101, 12.9232101, 12.9232101, 1.);
    float4 scale = float4(1.05499995, 1.05499995, 1.05499995, 1.00000095);
    float4 offset = float4(0.0549999997, 0.0549999997, 0.0549999997, 9.99999997e-07);
    float4 gamma = float4(0.416666657, 0.416666657, 0.416666657, 0.999998987);
    float4 isAboveBreak = float4((outColor[0] > breakPnt[0]) ? 1.0 : 0.0, (outColor[1] > breakPnt[1]) ? 1.0 : 0.0, (outColor[2] > breakPnt[2]) ? 1.0 : 0.0, (outColor[3] > breakPnt[3]) ? 1.0 : 0.0);
    float4 linSeg = outColor * slope;
    float4 powSeg = pow( max( float4(0., 0., 0., 0.), outColor ), gamma ) * scale - offset;
    float4 res = isAboveBreak * powSeg + ( float4(1., 1., 1., 1.) - isAboveBreak ) * linSeg;
    outColor.rgb = float3(res.x, res.y, res.z);
    outColor.a = res.w;
  }

  return outColor;
}

// Close class wrapper


};
float4 OCIOMain(
  texture3d<float> ocio_lut3d_0
  , sampler ocio_lut3d_0Sampler
  , float4 inPixel)
{
  return ocioOCIOMain(
    ocio_lut3d_0
    , ocio_lut3d_0Sampler
  ).OCIOMain(inPixel);
}
// Native29 wrapper: generated OCIO consumes scene-linear Linear Rec.709
// after the caller applies exposure exactly once. The output is display
// encoded sRGB in an RGBA32Float texture; alpha is explicitly preserved.
kernel void opsLaunchRangeSourceAgXDisplayRGBA32F(
    texture2d<float, access::read> linearInput [[texture(0)]],
    texture2d<float, access::write> encodedOutput [[texture(1)]],
    texture3d<float> ocio_lut3d_0 [[texture(2)]],
    uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= linearInput.get_width() || gid.y >= linearInput.get_height()) { return; }
    float4 source = linearInput.read(gid);
    // R3 source exposure is +1 stop. The generated OCIO shader contains no
    // exposure operation; this is the single caller-side multiplier.
    source.rgb *= 2.0f;
    constexpr sampler ocio_lut3d_0Sampler(address::clamp_to_edge, filter::nearest);
    float4 encoded = OCIOMain(ocio_lut3d_0, ocio_lut3d_0Sampler, source);
    encoded.a = source.a;
    encodedOutput.write(encoded, gid);
}
