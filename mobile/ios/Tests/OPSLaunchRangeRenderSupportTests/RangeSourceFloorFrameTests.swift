import XCTest
@testable import OPSLaunchRangeRenderSupport

final class RangeSourceFloorFrameTests:XCTestCase {
    private let keys=["sourcePositionsSHA256","sourcePointNormalsSHA256","sourceAssociationsSHA256","originalIndicesSHA256","sourceSlotsSHA256","nativeIndicesSHA256","nativeToSourceSHA256","sectionsSHA256"]
    private func words(_ a:[UInt32])->Data { var d=Data();for var w in a.map(\.littleEndian) { withUnsafeBytes(of:&w){d.append(contentsOf:$0)} };return d }
    private func set(_ d:inout Data,_ offset:Int,_ value:UInt32) { d.replaceSubrange(offset..<offset+4,with:words([value])) }
    private func fixture()->Data {
        var d=Data(repeating:0,count:352);d.replaceSubrange(0..<8,with:"N29FFRM1".utf8)
        d.replaceSubrange(8..<48,with:words([1,96,9,9,3,2,864,36,12,32]))
        for t in 0..<3 { for c in 0..<3 {
            let p:[Float]=c==0 ? [Float(t*2),0,0]:c==1 ? [Float(t*2+1),0,0]:[Float(t*2),1,0]
            let uv:[Float]=c==0 ? [0,0]:c==1 ? [1,0]:[0,1]
            let values=p+[0]+[0,0,1,0]+[1,0,0,0]+[0,1,0,0]+uv+[0,0]+[Float(c),0,2,0]
            d.append(words(values.map(\.bitPattern)))
        } }
        d.append(words([3,4,5,0,1,2,6,7,8]));d.append(words([1,0,2]));d.append(words([0,0,3,0,1,3,6,1]));return d
    }
    // Re-sign mutations deliberately so rejection exercises structure, not only
    // the outer hash. Semantic source slots are fixed as [1,0,1].
    private func identify(_ input:Data)throws->(Data,RangeSourceFloorFrameIdentity) {
        var d=input
        let hashes=[RangeCanonicalWire.sha256Hex(Data("P".utf8)),RangeCanonicalWire.sha256Hex(Data("N".utf8)),RangeCanonicalWire.sha256Hex(Data("association".utf8)),RangeCanonicalWire.sha256Hex(words(Array(0..<9))),RangeCanonicalWire.sha256Hex(words([1,0,1])),RangeCanonicalWire.sha256Hex(d.subdata(in:1216..<1252)),RangeCanonicalWire.sha256Hex(d.subdata(in:1252..<1264)),RangeCanonicalWire.sha256Hex(d.subdata(in:1264..<1296))]
        for (i,h) in hashes.enumerated() { let bytes=stride(from:0,to:64,by:2).map { n in UInt8(h.dropFirst(n).prefix(2),radix:16)! };d.replaceSubrange(48+i*32..<80+i*32,with:bytes) }
        let id=try JSONDecoder().decode(RangeSourceFloorFrameIdentity.self,from:JSONSerialization.data(withJSONObject:Dictionary(uniqueKeysWithValues:zip(keys,hashes))))
        return(d,id)
    }
    private func decoded(_ input:Data)throws->RangeSourceFloorFrame { let(d,id)=try identify(input);return try .init(data:d,sha256:RangeCanonicalWire.sha256Hex(d),identity:id,cornerCount:9,sectionCount:2) }
    func testStableGatherPreservesSourceOrderedVerticesAndBothParts()throws {
        let f=try decoded(fixture());XCTAssertEqual(f.cornerCount,9);XCTAssertEqual(f.parts.map(\.indexCount),[3,6]);XCTAssertEqual(f.parts.map(\.sourceSlot),[0,1]);XCTAssertEqual(f.nativeGeometryBytes,900);XCTAssertEqual(f.retainedProofBytes,44)
        XCTAssertEqual(f.nativeToSourceData,words([1,0,2]));XCTAssertEqual(f.indexData,words([3,4,5,0,1,2,6,7,8]))
        XCTAssertEqual(try RangeSourceFloorFrame.expectedBytes(cornerCount:9,sectionCount:2),1296)
    }
    func testHeadersFiniteReservedAndBasisRejectEvenAfterResigning()throws {
        for (offset,value) in [(0,UInt32(0)),(8,2),(12,112),(16,12),(20,8),(24,4),(28,1),(32,863),(304,1),(352+12,1),(352+72,1),(352+76,1),(352+92,1),(352+80,0x7fc00000),(352+16,0x3f800000),(352+64,0x3f000000)] {
            var d=fixture();set(&d,offset,value);XCTAssertThrowsError(try decoded(d),"offset \(offset)")
        }
        var degenerate=fixture();for i in 0..<3 { set(&degenerate,352+96+i*4,0) };XCTAssertThrowsError(try decoded(degenerate))
        XCTAssertThrowsError(try RangeSourceFloorFrame.expectedBytes(cornerCount:Int.max,sectionCount:1))
        XCTAssertThrowsError(try RangeSourceFloorFrame.expectedBytes(cornerCount:9,sectionCount:0))
    }
    func testBijectionStableWithinSlotAndWindingReject()throws {
        for (offset,value) in [(1216,UInt32(4)),(1252,0),(1256,1),(1260,0),(1264,1),(1268,3),(1272,6),(1288,3),(1292,0)] {
            var d=fixture();set(&d,offset,value);XCTAssertThrowsError(try decoded(d),"offset \(offset)")
        }
        // Same complete bijection but slot1 triangles reversed, with matching indices.
        var d=fixture();d.replaceSubrange(1216..<1252,with:words([3,4,5,6,7,8,0,1,2]));d.replaceSubrange(1252..<1264,with:words([1,2,0]));XCTAssertThrowsError(try decoded(d))
    }
    func testOuterLengthHashAndSourceIdentityReject()throws {
        let(d,id)=try identify(fixture());var wrong=d;wrong[352]^=1
        XCTAssertThrowsError(try RangeSourceFloorFrame(data:wrong,sha256:RangeCanonicalWire.sha256Hex(d),identity:id,cornerCount:9,sectionCount:2))
        XCTAssertThrowsError(try RangeSourceFloorFrame(data:d+Data([0]),sha256:RangeCanonicalWire.sha256Hex(d+Data([0])),identity:id,cornerCount:9,sectionCount:2))
        var source=d;source[48]^=1;XCTAssertThrowsError(try RangeSourceFloorFrame(data:source,sha256:RangeCanonicalWire.sha256Hex(source),identity:id,cornerCount:9,sectionCount:2))
    }
    func testOpenedHandleReaderRejectsTraversalSymlinksLengthAndCancellation()throws {
        let base=URL(fileURLWithPath:ProcessInfo.processInfo.environment["TMPDIR"]!).appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:base,withIntermediateDirectories:true);defer{try? FileManager.default.removeItem(at:base)}
        let(d,id)=try identify(fixture());try d.write(to:base.appendingPathComponent("valid.floorframe"));try Data([0]).write(to:base.appendingPathComponent("short.floorframe"))
        try FileManager.default.createSymbolicLink(atPath:base.appendingPathComponent("linked.floorframe").path,withDestinationPath:base.appendingPathComponent("valid.floorframe").path)
        let package=try RangeSourceFloorFramePackage(root:base),hash=RangeCanonicalWire.sha256Hex(d)
        XCTAssertEqual(try package.read(relativePath:"valid.floorframe",sha256:hash,identity:id,cornerCount:9,sectionCount:2).indexData,words([3,4,5,0,1,2,6,7,8]))
        for path in ["../valid.floorframe","/valid.floorframe","linked.floorframe","short.floorframe"] { XCTAssertThrowsError(try package.read(relativePath:path,sha256:hash,identity:id,cornerCount:9,sectionCount:2)) }
        XCTAssertThrowsError(try package.read(relativePath:"valid.floorframe",sha256:hash,identity:id,cornerCount:9,sectionCount:2,cancelled:{true}))
        XCTAssertThrowsError(try package.read(relativePath:"missing",sha256:hash,identity:id,cornerCount:Int.max,sectionCount:2))
    }
}
