import XCTest
@testable import OPSLaunchRangeRenderSupport

final class RangeSourceBunkerFrameTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Pin: Decodable { let sha256: String }
        let identity: RangeSourceBunkerFrameIdentity
        let corners: Int
        let payload: Pin
        let selectedCorner: Int
        let selectedWords: [UInt32]
    }
    private func fixture() throws -> (Data, Fixture) {
        let url = Bundle.module.url(forResource: "BunkerFrameFixtures", withExtension: nil)!
        return (try Data(contentsOf: url.appendingPathComponent("zero-t.bunkerframe")),
                try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url.appendingPathComponent("zero-t.json"))))
    }
    private func word(_ d: Data, _ i: Int) -> UInt32 {
        (0..<4).reduce(UInt32(0)) { $0 | UInt32(d[i+$1]) << ($1*8) }
    }
    private func set(_ d: inout Data, _ i: Int, _ value: UInt32) {
        for j in 0..<4 { d[i+j] = UInt8(truncatingIfNeeded: value >> (j*8)) }
    }
    private func decode(_ data: Data, _ f: Fixture, rehash: Bool = true, count: Int? = nil) throws -> RangeSourceBunkerFrame {
        try .init(data: data, sha256: rehash ? RangeCanonicalWire.sha256Hex(data) : f.payload.sha256,
                  identity: f.identity, cornerCount: count ?? f.corners)
    }

    // Omitting a zero source tangent, normalizing source fields, reordering corners,
    // or gathering Generated from another vertex must corrupt this genuine fixture.
    func testGenuineZeroTOrderedCornerBytesArePreserved() throws {
        let (data,f) = try fixture()
        let frame = try decode(data,f,rehash:false)
        XCTAssertEqual(frame.cornerCount, 2394)
        XCTAssertEqual(frame.vertexData.count, 268128)
        XCTAssertEqual(frame.indexData.count, 9576)
        XCTAssertEqual((0..<28).map { word(frame.vertexData,f.selectedCorner*112+$0*4) },f.selectedWords)
        XCTAssertEqual((24..<27).map { word(frame.vertexData,1511*112+$0*4) },[0,0,0])
        XCTAssertEqual(word(frame.vertexData,1511*112+92),3212836864) // literal source -1 sign
        XCTAssertEqual((0..<frame.cornerCount).map { word(frame.indexData,$0*4) },(0..<2394).map(UInt32.init))
        XCTAssertEqual(frame.identity,f.identity)
    }

    func testPayloadIdentityHeaderAndCornerCountFailClosed() throws {
        let (data,f) = try fixture()
        for offset in [0,8,12,16,20,24,28,32,40,48,80,112,144] {
            var changed=data;changed[offset] ^= 1
            XCTAssertThrowsError(try decode(changed,f),"header offset \(offset)")
        }
        var changed=data;changed[160+80] ^= 1
        XCTAssertThrowsError(try decode(changed,f,rehash:false))
        XCTAssertThrowsError(try decode(data,f,count:f.corners-3))
        XCTAssertThrowsError(try decode(data.dropLast(),f))
        XCTAssertThrowsError(try decode(data+Data([0]),f))
    }

    func testNonfinitePaddingIndicesAndInvalidNativeCarrierRejectEvenWithRehashedPayload() throws {
        let (data,f) = try fixture()
        for offset in [0,16,32,48,64,72,80,92,96,108] {
            var changed=data;set(&changed,160+offset,0x7fc00000)
            XCTAssertThrowsError(try decode(changed,f),"nonfinite lane \(offset)")
        }
        for offset in [12,28,44,60] {
            var changed=data;set(&changed,160+offset,0x3f800000)
            XCTAssertThrowsError(try decode(changed,f))
        }
        var changed=data;set(&changed,160+f.corners*112,1)
        XCTAssertThrowsError(try decode(changed,f))
        changed=data;for offset in [16,20,24] { set(&changed,160+offset,0) }
        XCTAssertThrowsError(try decode(changed,f))
    }

    // Explicit synthetic conflict: these two corners represent one source loop
    // with different literal T/sign. The real Bunker cohort has zero such conflicts.
    func testSyntheticSharedLoopConflictAndFractionalSourceFieldsRemainDistinct() throws {
        let (data,f) = try fixture();var changed=data
        for (corner,tangent,sign) in [(0,SIMD3<Float>(2,3,4),Float(0.25)),(1,SIMD3<Float>(-2,0,7),Float(-0.75))] {
            for j in 0..<3 { set(&changed,160+corner*112+96+j*4,tangent[j].bitPattern) }
            set(&changed,160+corner*112+92,sign.bitPattern)
        }
        let frame=try decode(changed,f)
        XCTAssertEqual(word(frame.vertexData,96),Float(2).bitPattern)
        XCTAssertEqual(word(frame.vertexData,112+96),Float(-2).bitPattern)
        XCTAssertEqual(word(frame.vertexData,92),Float(0.25).bitPattern)
        XCTAssertEqual(word(frame.vertexData,112+92),Float(-0.75).bitPattern)
    }
}
