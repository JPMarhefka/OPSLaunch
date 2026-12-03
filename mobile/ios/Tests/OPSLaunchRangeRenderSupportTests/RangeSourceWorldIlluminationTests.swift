import XCTest
import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport
#if canImport(CoreGraphics)
import CoreGraphics
#endif

final class RangeSourceWorldIlluminationTests: XCTestCase {
    private let sourceEnvironmentID = "source.environment"
    private let sourceEnvironmentSHA = "05539bc75f0a3c53403e393174b42a299e38345fdcc2a07cd6328699a511d7c0"

    private func program() -> RangeBakedSourceWorldIlluminationProgram {
        RangeBakedSourceWorldIlluminationProgram(
            schemaID: "native29.source-world.constant-background.v1",
            sourceBuildID: "blender-9e2066aef7ef",
            sourceBuildSHA256: "284f4041f98e113f3dc10654a7193ffaaa9bfdfec8b87fa116620a48b5f6d4cb",
            lightPathShaderSHA256: "1650fa31fbf0a0b165a666060c96d18353b2354460eb878d3ffa552e24efd1dc",
            eeveeViewSHA256: "967ef321e6ee69fb4055ffb4f3a489f662038b2e4488cf6f2d3604e2168a6da7",
            surfaceShaderSHA256: "ee9f2593ac4b2a419825f23fd0eebb85a4cf4b92aa0dd8d1fce05ea11fcd5297",
            worldMixNodeID: "CentralCoast_SkyMix",
            lightPathSelector: "IsCameraRay",
            isCameraRayValue: 0,
            constantSocketIndex: 1,
            constantSocketName: "Background",
            linearRGBRec709: Vector3D(0.17000000178813934, 0.2800000011920929, 0.4000000059604645),
            strength: 0.41999998688697815,
            environmentResourceID: sourceEnvironmentID,
            environmentResourceSHA256: sourceEnvironmentSHA,
            arithmetic: "float32-linear-rgb-times-strength-once"
        )
    }

    func testAuthenticatedConstantBranchResolvesExactFloat32RadianceOnce() throws {
        let p = program()
        XCTAssertNoThrow(try p.validate())
        let radiance = try p.finalRadianceFloat32()
        XCTAssertEqual(radiance.x.bitPattern, 0x3d923a2a)
        XCTAssertEqual(radiance.y.bitPattern, 0x3df0d844)
        XCTAssertEqual(radiance.z.bitPattern, 0x3e2c0831)
    }

    func testProgramRejectsInvalidValuesAndWrongBranchPins() {
        var invalid = program()
        invalid = invalid.replacing(linearRGBRec709: Vector3D(-0.1, 0.28, 0.4))
        XCTAssertThrowsError(try invalid.validate())

        invalid = program().replacing(strength: .nan)
        XCTAssertThrowsError(try invalid.validate())

        invalid = program().replacing(constantSocketIndex: 2)
        XCTAssertThrowsError(try invalid.validate())

        invalid = program().replacing(lightPathSelector: "CameraRay")
        XCTAssertThrowsError(try invalid.validate())

        invalid = program().replacing(environmentResourceSHA256: String(repeating: "0", count: 64))
        XCTAssertThrowsError(try invalid.validate())

        invalid = program().replacing(isCameraRayValue: 1)
        XCTAssertThrowsError(try invalid.validate())
    }

    func testLegacyLightingWithoutProgramRemainsValidAndDoesNotAdmitCameraSky() throws {
        let lighting = RangeBakedLightingContract(environmentResourceID: sourceEnvironmentID)
        XCTAssertNil(lighting.sourceWorldIlluminationProgram)
        XCTAssertNil(lighting.cameraSkyResourceID)
        XCTAssertNoThrow(try lighting.validateSourceWorldProgram(environmentResourceSHA256: sourceEnvironmentSHA))
    }

    func testProgramIsOptInAndDoesNotAuthorizeCameraSky() throws {
        let lighting = RangeBakedLightingContract(environmentResourceID: sourceEnvironmentID,
                                                   cameraSkyResourceID: nil,
                                                   sourceWorldIlluminationProgram: program())
        XCTAssertNil(lighting.cameraSkyResourceID)
        XCTAssertNoThrow(try lighting.validateSourceWorldProgram(environmentResourceSHA256: sourceEnvironmentSHA))

        let wrongID = RangeBakedLightingContract(environmentResourceID: "alias.environment",
                                                  cameraSkyResourceID: nil,
                                                  sourceWorldIlluminationProgram: program())
        XCTAssertThrowsError(try wrongID.validateSourceWorldProgram(environmentResourceSHA256: sourceEnvironmentSHA))
    }

    func testProgramFingerprintChangesWithSourceWorldRecipe() throws {
        let lighting = RangeBakedLightingContract(environmentResourceID: sourceEnvironmentID,
                                                   sourceWorldIlluminationProgram: program())
        let baseline = RangeRoleScopedShadowSelection.lightingFingerprint(
            lighting,
            environment: RangeBakedResource(id: sourceEnvironmentID, kind: .environment, path: "lighting/source.environment.exr",
                               sha256: sourceEnvironmentSHA, residencyGroup: "lighting", estimatedDecodedBytes: 16)
        )
        let changed = RangeBakedLightingContract(environmentResourceID: sourceEnvironmentID)
        let changedFingerprint = RangeRoleScopedShadowSelection.lightingFingerprint(
            changed,
            environment: RangeBakedResource(id: sourceEnvironmentID, kind: .environment, path: "lighting/source.environment.exr",
                               sha256: sourceEnvironmentSHA, residencyGroup: "lighting", estimatedDecodedBytes: 16)
        )
        XCTAssertEqual(changedFingerprint,
                       "environment=source.environment:catalog=\(sourceEnvironmentSHA):rotation=0.0,0.0,0.0:intensity=0.0:exposure=0.0:sunDirection=0.0,-1.0,0.0:sunColor=1.0,1.0,1.0:sunIntensity=0.0:twin=none")
        XCTAssertNotEqual(baseline, changedFingerprint)
    }

#if canImport(CoreGraphics)
    func testConstantImageFactoryUsesLinearExtendedSRGBTwoToOneImageAndExactPixels() throws {
        let p = program()
        let radiance = try p.finalRadianceFloat32()
        let image = try RangeSourceWorldConstantImageFactory.makeLinearRGBA32FloatImage(program: p)
        XCTAssertEqual(image.width, 2)
        XCTAssertEqual(image.height, 1)
        XCTAssertEqual(image.bitsPerComponent, 32)
        XCTAssertEqual(image.bitsPerPixel, 128)
        XCTAssertEqual(image.colorSpace?.name, CGColorSpace.extendedLinearSRGB)

        let provider = try XCTUnwrap(image.dataProvider)
        let providerData = try XCTUnwrap(provider.data)
        let data = providerData as Data
        XCTAssertEqual(data.count, 2 * 4 * MemoryLayout<Float>.size)
        let words = data.withUnsafeBytes { rawBuffer -> [UInt32] in
            Array(rawBuffer.bindMemory(to: UInt32.self))
        }
        let expectedPixel = [radiance.x.bitPattern, radiance.y.bitPattern,
                             radiance.z.bitPattern, Float(1).bitPattern]
        XCTAssertEqual(words, expectedPixel + expectedPixel)
    }
#endif

    func testCanonicalLightingRoundTripPreservesTypedProgram() throws {
        let lighting = RangeBakedLightingContract(environmentResourceID: sourceEnvironmentID,
                                                   sourceWorldIlluminationProgram: program())
        let encoded = try JSONEncoder().encode(lighting)
        let decoded = try JSONDecoder().decode(RangeBakedLightingContract.self, from: encoded)
        XCTAssertEqual(decoded.sourceWorldIlluminationProgram, program())
        XCTAssertNoThrow(try decoded.validateSourceWorldProgram(environmentResourceSHA256: sourceEnvironmentSHA))
    }

    func testTypedProgramWithLegacyAliasesIsRejected() throws {
        let lighting = RangeBakedLightingContract(environmentResourceID: sourceEnvironmentID,
                                                   sourceWorldIlluminationProgram: program())
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(lighting)) as? [String: Any])
        object["resourceID"] = sourceEnvironmentID
        object["sourceRotationAndExposure"] = [
            "rotationEulerRadians": ["x": 0.0, "y": 0.0, "z": 0.0],
            "exposure": 0.0
        ]
        let mixed = try JSONSerialization.data(withJSONObject: object)
        XCTAssertThrowsError(try JSONDecoder().decode(RangeBakedLightingContract.self, from: mixed))
    }
}

private extension RangeBakedSourceWorldIlluminationProgram {
    func replacing(linearRGBRec709: Vector3D? = nil,
                   strength: Double? = nil,
                   constantSocketIndex: Int? = nil,
                   lightPathSelector: String? = nil,
                   isCameraRayValue: Int? = nil,
                   environmentResourceSHA256: String? = nil) -> Self {
        .init(schemaID: schemaID, sourceBuildID: sourceBuildID, sourceBuildSHA256: sourceBuildSHA256,
              lightPathShaderSHA256: lightPathShaderSHA256, eeveeViewSHA256: eeveeViewSHA256,
              surfaceShaderSHA256: surfaceShaderSHA256, worldMixNodeID: worldMixNodeID,
              lightPathSelector: lightPathSelector ?? self.lightPathSelector,
              isCameraRayValue: isCameraRayValue ?? self.isCameraRayValue,
              constantSocketIndex: constantSocketIndex ?? self.constantSocketIndex,
              constantSocketName: constantSocketName, linearRGBRec709: linearRGBRec709 ?? self.linearRGBRec709,
              strength: strength ?? self.strength, environmentResourceID: environmentResourceID,
              environmentResourceSHA256: environmentResourceSHA256 ?? self.environmentResourceSHA256,
              arithmetic: arithmetic)
    }
}
