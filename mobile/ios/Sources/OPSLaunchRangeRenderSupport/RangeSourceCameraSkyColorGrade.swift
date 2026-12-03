// SPDX-License-Identifier: AGPL-3.0-or-later
// Algorithm references: Blender Authors, 2019-2023, GPL-2.0-or-later.
import Foundation

/// Pointwise translation of the captured Blender camera-world color branch.
///
/// The HSV conversion and gamma edge behavior follow Blender's GPU shader
/// sources at commit `9e2066aef7ef` (GPL-2.0-or-later):
/// `gpu_shader_common_color_utils.glsl`,
/// `gpu_shader_material_hue_sat_val.glsl`,
/// `gpu_shader_material_gamma.glsl`,
/// `gpu_shader_material_mix_color.glsl`, and
/// `gpu_shader_material_background.glsl`. This is a source-authored,
/// scene-linear operation; it deliberately does not apply display transforms,
/// gamut clamps, exposure, or normalization.
public struct RangeSourceCameraSkyColorGrade: Codable, Equatable, Sendable {
    public let hue: Float
    public let saturation: Float
    public let value: Float
    public let fac: Float
    public let gamma: Float
    public let tintFactor: Float
    public let tintRGBA: SIMD4<Float>
    public let backgroundStrength: Float
    public let sourceProvenance: String

    /// Exact Float32 values recovered from the captured
    /// `EnvImageKloppenheim03_PureSky_2K.Color -> HueSat -> Gamma ->
    /// MIXTintColor1 -> CameraBackgroundStrength` branch.
    public static let sourceKloppenheim03 = RangeSourceCameraSkyColorGrade(
        hue: Float(bitPattern: 0x3f000000),
        saturation: Float(bitPattern: 0x3fc66666),
        value: Float(bitPattern: 0x3f8f5c29),
        fac: Float(bitPattern: 0x3f800000),
        gamma: Float(bitPattern: 0x3f51eb85),
        tintFactor: Float(bitPattern: 0x3ed70a3d),
        tintRGBA: SIMD4(
            Float(bitPattern: 0x3dcccccd),
            Float(bitPattern: 0x3eae147b),
            Float(bitPattern: 0x3f7ae148),
            Float(bitPattern: 0x3f800000)),
        backgroundStrength: Float(bitPattern: 0x3f47ae14),
        sourceProvenance: "blender-gpu-9e2066aef7ef|hue_sat_val|gamma|mix_color|background|linear-rec709")

    /// Descriptive aliases for call sites that name the captured graph rather
    /// than the recovered HDRI file.
    public static let capturedCameraWorldHDRI = sourceKloppenheim03
    public static let sourceCameraWorldHDRI = sourceKloppenheim03
    public static let sourceCameraWorldHDRIColorGrade = sourceKloppenheim03

    public init(hue: Float,
                saturation: Float,
                value: Float,
                fac: Float,
                gamma: Float,
                tintFactor: Float,
                tintRGBA: SIMD4<Float>,
                backgroundStrength: Float,
                sourceProvenance: String) {
        self.hue = hue
        self.saturation = saturation
        self.value = value
        self.fac = fac
        self.gamma = gamma
        self.tintFactor = tintFactor
        self.tintRGBA = tintRGBA
        self.backgroundStrength = backgroundStrength
        self.sourceProvenance = sourceProvenance
    }

    /// Convenience labels matching the Blender socket names used in the
    /// recovered graph.
    public init(hue: Float,
                sat: Float,
                value: Float,
                fac: Float,
                gamma: Float,
                tintFactor: Float,
                tintRGBA: SIMD4<Float>,
                backgroundStrength: Float,
                sourceProvenance: String) {
        self.init(hue: hue, saturation: sat, value: value, fac: fac,
                  gamma: gamma, tintFactor: tintFactor, tintRGBA: tintRGBA,
                  backgroundStrength: backgroundStrength,
                  sourceProvenance: sourceProvenance)
    }

    public var sat: Float { saturation }
    public var factor: Float { fac }

    public func validate() throws {
        let scalars = [hue, saturation, value, fac, gamma, tintFactor,
                       backgroundStrength]
        guard scalars.allSatisfy(\.isFinite),
              fac >= 0, fac <= 1,
              saturation >= 0,
              value >= 0,
              gamma > 0,
              tintFactor >= 0, tintFactor <= 1,
              backgroundStrength >= 0,
              tintRGBA.allSatisfy(\.isFinite),
              !sourceProvenance.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RangeSourceCameraSkyError.invalid("camera-color-grade")
        }
    }

    /// Checked public entry point for one source-image pixel.
    public func applying(to color: SIMD4<Float>) throws -> SIMD4<Float> {
        try validate()
        guard color.allSatisfy(\.isFinite) else {
            throw RangeSourceCameraSkyError.invalid("camera-color-pixel")
        }
        let result = applyingUnchecked(to: color)
        guard result.allSatisfy(\.isFinite) else {
            throw RangeSourceCameraSkyError.invalid("camera-color-result")
        }
        return result
    }

    /// Canonical grade bytes used only by the versioned camera-sky program
    /// fingerprint. Float32 bit patterns prevent decimal JSON formatting from
    /// changing the authenticated recipe.
    internal func canonicalFingerprintComponent() throws -> String {
        try validate()
        let values = [hue, saturation, value, fac, gamma, tintFactor,
                      tintRGBA.x, tintRGBA.y, tintRGBA.z, tintRGBA.w,
                      backgroundStrength]
        let bits = values.map { Self.lowercaseHex32($0.bitPattern) }.joined(separator: ",")
        return "provenance=\(sourceProvenance)|bits=\(bits)"
    }

    /// Unchecked hot-loop operation. The sampler context validates the grade
    /// once before entering the cube-face loops; this method performs no
    /// allocation or per-pixel parameter validation.
    @inline(__always)
    internal func applyingUnchecked(to color: SIMD4<Float>) -> SIMD4<Float> {
        let hsv = rgbToHSV(color)
        let shiftedHue = fract(hsv.x + hue + 0.5)
        let changedHSV = SIMD4(
            shiftedHue,
            min(1, max(0, hsv.y * saturation)),
            hsv.z * value,
            hsv.w)
        let changed = hsvToRGB(changedHSV)
        let hueSatMixed = color * (1 - fac) + changed * fac

        var gammaChanged = hueSatMixed
        // Blender's Gamma node starts from `outcol = col` and invokes
        // compatible_pow only for strictly positive RGB components. Zero and
        // negative channels are intentionally preserved unchanged.
        if hueSatMixed.x > 0 { gammaChanged.x = compatiblePow(hueSatMixed.x, gamma) }
        if hueSatMixed.y > 0 { gammaChanged.y = compatiblePow(hueSatMixed.y, gamma) }
        if hueSatMixed.z > 0 { gammaChanged.z = compatiblePow(hueSatMixed.z, gamma) }

        // Blender's RGBA MIX operation interpolates all four components. The
        // captured tint alpha is opaque, while the final background strength
        // applies to RGB only, matching the Background node's shader.
        let mixed = gammaChanged * (1 - tintFactor) + tintRGBA * tintFactor
        return SIMD4(mixed.x * backgroundStrength,
                     mixed.y * backgroundStrength,
                     mixed.z * backgroundStrength,
                     mixed.w)
    }

    @inline(__always)
    private func rgbToHSV(_ color: SIMD4<Float>) -> SIMD4<Float> {
        let cmax = max(color.x, max(color.y, color.z))
        let cmin = min(color.x, min(color.y, color.z))
        let cdelta = cmax - cmin
        let v = cmax
        var h: Float = 0
        let s: Float
        if cmax != 0 {
            s = cdelta / cmax
        } else {
            s = 0
        }

        if s != 0 {
            let c = (SIMD3(repeating: cmax) - SIMD3(color.x, color.y, color.z)) / cdelta
            if color.x == cmax {
                h = c.z - c.y
            } else if color.y == cmax {
                h = 2 + c.x - c.z
            } else {
                h = 4 + c.y - c.x
            }
            h /= 6
            if h < 0 { h += 1 }
        }
        return SIMD4(h, s, v, color.w)
    }

    @inline(__always)
    private func hsvToRGB(_ hsv: SIMD4<Float>) -> SIMD4<Float> {
        let h0 = hsv.x
        let s = hsv.y
        let v = hsv.z
        if s == 0 {
            return SIMD4(v, v, v, hsv.w)
        }
        let h = h0 == 1 ? 0 : h0
        let scaled = h * 6
        let i = floor(scaled)
        let f = scaled - i
        let p = v * (1 - s)
        let q = v * (1 - s * f)
        let t = v * (1 - s * (1 - f))
        let rgb: SIMD3<Float>
        if i == 0 {
            rgb = SIMD3(v, t, p)
        } else if i == 1 {
            rgb = SIMD3(q, v, p)
        } else if i == 2 {
            rgb = SIMD3(p, v, t)
        } else if i == 3 {
            rgb = SIMD3(p, q, v)
        } else if i == 4 {
            rgb = SIMD3(t, p, v)
        } else {
            rgb = SIMD3(v, p, q)
        }
        return SIMD4(rgb.x, rgb.y, rgb.z, hsv.w)
    }

    @inline(__always)
    private func fract(_ value: Float) -> Float {
        value - floor(value)
    }

    /// Blender's `compatible_pow`: zero exponent returns one, negative bases
    /// use the parity rule shown in `gpu_shader_math_safe_lib.glsl`, and zero
    /// bases return zero after the zero-exponent case.
    @inline(__always)
    private func compatiblePow(_ x: Float, _ y: Float) -> Float {
        if y == 0 { return 1 }
        if x < 0 {
            let magnitude = Float(Foundation.pow(Double(-x), Double(y)))
            let even = (-y).truncatingRemainder(dividingBy: 2) == 0
            return even ? magnitude : -magnitude
        }
        if x == 0 { return 0 }
        return Float(Foundation.pow(Double(x), Double(y)))
    }

    private static func lowercaseHex32(_ value: UInt32) -> String {
        let raw = String(value, radix: 16, uppercase: false)
        return String(repeating: "0", count: max(0, 8 - raw.count)) + raw
    }
}

private extension SIMD4 where Scalar == Float {
    func allSatisfy(_ predicate: (Float) -> Bool) -> Bool {
        predicate(x) && predicate(y) && predicate(z) && predicate(w)
    }
}
