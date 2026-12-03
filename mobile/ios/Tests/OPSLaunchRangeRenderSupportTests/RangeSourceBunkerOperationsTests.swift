import XCTest
@testable import OPSLaunchRangeRenderSupport

final class RangeSourceBunkerOperationsTests: XCTestCase {
    private let identity: [SIMD3<Float>] = [[1,0,0],[0,1,0],[0,0,1]]
    private func close(_ a: SIMD3<Float>, _ b: SIMD3<Double>, file: StaticString = #filePath, line: UInt = #line) {
        for i in 0..<3 { XCTAssertEqual(Double(a[i]),b[i],accuracy:2e-6,file:file,line:line) }
    }
    private func mapped(_ rgb: SIMD3<Float>, raw: SIMD3<Float> = [0,0,2], t: SIMD3<Float> = [2,0,0],
                        sign: Float = 0.25, strength: Float = 0.35, ng: SIMD3<Float> = [0,0,1],
                        back: Bool = false, matrix: [SIMD3<Float>]? = nil) throws -> SIMD3<Float> {
        try RangeSourceBunkerOperations.mappedNormal(rgb:rgb,rawNormal:raw,tangent:t,sign:sign,strength:strength,
            geometricNormalSource:ng,normalTransformRows:matrix ?? identity,backFacing:back)
    }
    func testLiteralTAndFractionalSignActAfterSmoothNormalAndBeforeWorldTransform() throws {
        // Independent Float64 equation using exact recorded Float32 inputs.
        let actual=try mapped([0.8,0.7,0.1])
        close(actual,[-0.12409317836675336,0.6559211567878374,-0.7445591441658227])
        let normalizeT=try mapped([0.8,0.7,0.1],t:[1,0,0])
        let snapSign=try mapped([0.8,0.7,0.1],sign:1)
        XCTAssertGreaterThan(abs(actual.z-normalizeT.z),0.1)
        XCTAssertGreaterThan(abs(actual.x-snapSign.x),0.2)
        close(try mapped([0.8,0.7,0.1],back:true),SIMD3<Double>(-Double(actual.x),-Double(actual.y),-Double(actual.z)))
    }
    func testGenuineZeroTDoesNotRemoveNormalAxisAndSignedBlueIsNotReconstructed() throws {
        let raw=SIMD3<Float>(Float(bitPattern:998640365),Float(bitPattern:1019144977),Float(bitPattern:1065348520))
        let a=try mapped([0.9,0.1,0.2],raw:raw,t:[0,0,0],sign:-1)
        close(a,[-0.023305446037051432,0.999720022158834,-0.004090657618820546])
        close(try mapped([0.5,0.5,0],strength:1),[0,-1,0])
        close(try mapped([0.8,0.1,0],strength:0),[0,1,0])
    }
    func testInterpolatedZeroUsesGeometricNormalAndFinalZeroOrNonfiniteUsesUnperturbedNormal() throws {
        // A cancelled smooth interpolant must use explicit source Ng, not +Z.
        close(try mapped([0.5,0.5,1],raw:[0,0,0],ng:[0,1,0]),[-1,0,0])
        close(try mapped([0.5,0.5,0.5],strength:1),[0,1,0])
        close(try mapped([.nan,0.5,1]),[0,1,0])
        close(try mapped([.infinity,0.5,1],back:true),[0,-1,0])
        XCTAssertThrowsError(try mapped([0.5,0.5,1],ng:[0,0,0]))
        XCTAssertThrowsError(try mapped([0.5,0.5,1],raw:[.nan,0,1]))
        XCTAssertThrowsError(try mapped([0.5,0.5,1],matrix:[[1,0,0],[0,0,0],[0,0,1]]))
    }
    func testInverseTransposeAndQAreSeparateFromSourceBasis() throws {
        // Source N=(1,1,1), neutral image -> Q=(-1,1,-1), then declared
        // inverse transpose diag(.5,2,1); no native-frame replacement.
        let v=try mapped([0.5,0.5,1],raw:[1,1,1],matrix:[[0.5,0,0],[0,2,0],[0,0,1]])
        close(v,[-0.2182178902359924,0.8728715609439696,-0.4364357804719848])
    }
    func testBackFaceZeroInterpolantUsesAlreadyOrientedNgButFinalFallbackUsesSdN() throws {
        // Source triangle.h returns sd.Ng here, which setup already flipped.
        // With the admitted identity source owners: Nmap=-Ng, then the final
        // backface inversion cancels that sign for the neutral normal image.
        close(try mapped([0.5,0.5,1],raw:[0,0,0],ng:[0,1,0],back:true),[-1,0,0])
        // A zero mapped vector instead takes sd.N, retaining its face sign.
        close(try mapped([0.5,0.5,0.5],raw:[0,0,0],strength:1,ng:[0,1,0],back:true),[1,0,0])
    }
}
