import XCTest
@testable import OPSLaunchRangeRenderSupport

final class RangeSourceFloorGenuineFrameTests:XCTestCase {
    private struct Pin:Decodable { let local:String;let bytes:Int;let sha256:String }
    private struct Row:Decodable {
        let prototypeID,path,sha256:String;let bytes,cornerCount,triangleCount:Int
        let identity:RangeSourceFloorFrameIdentity;let sections:[Section];let rawInputPins:[String:Pin]
        struct Section:Decodable { let sourceSlot,indexOffset,indexCount,materialIndex:Int }
    }
    private struct Report:Decodable { let frames:[Row] }
    func testAllActualOrderedSourceCornersAndStableSlotBijections()throws {
        guard let path=ProcessInfo.processInfo.environment["NATIVE29_SOURCE_FLOOR_FRAMES"] else { throw XCTSkip("requires retained authenticated external source-floor fixtures") }
        let report=try JSONDecoder().decode(Report.self,from:Data(contentsOf:URL(fileURLWithPath:path)))
        XCTAssertEqual(report.frames.count,12);var total=0,parts=0
        func word(_ d:Data,_ i:Int)->UInt32 { d.withUnsafeBytes{(r:UnsafeRawBufferPointer) in UInt32(r[i])|UInt32(r[i+1])<<8|UInt32(r[i+2])<<16|UInt32(r[i+3])<<24} }
        for r in report.frames {
            var raw:[String:Data]=[:]
            for (n,p) in r.rawInputPins { let d=try Data(contentsOf:URL(fileURLWithPath:p.local));XCTAssertEqual(d.count,p.bytes);XCTAssertEqual(RangeCanonicalWire.sha256Hex(d),p.sha256);raw[n]=d }
            let frame=try RangeSourceFloorFrame(data:Data(contentsOf:URL(fileURLWithPath:r.path)),sha256:r.sha256,identity:r.identity,cornerCount:r.cornerCount,sectionCount:r.sections.count)
            XCTAssertEqual(frame.parts.map(\.indexCount),r.sections.map(\.indexCount));total+=r.triangleCount;parts+=frame.parts.count
            for corner in 0..<r.cornerCount {
                let point=Int(word(raw["triangleVertices"]!,corner*4)),loop=Int(word(raw["triangleLoops"]!,corner*4))
                XCTAssertEqual(word(raw["loopVertex"]!,loop*4),UInt32(point))
                let p=raw["positions"]!,n=raw["vertexNormals"]!,cn=raw["cornerNormals"]!,offset=corner*96
                let q=[word(p,point*12+4)^0x80000000,word(p,point*12+8),word(p,point*12)^0x80000000]
                for component in 0..<3 {
                    XCTAssertEqual(word(frame.vertexData,offset+component*4),q[component])
                    XCTAssertEqual(word(frame.vertexData,offset+80+component*4),word(n,point*12+component*4))
                    XCTAssertEqual(word(n,point*12+component*4),word(cn,loop*12+component*4))
                }
            }
            var recovered=[UInt32](repeating:UInt32.max,count:r.cornerCount),sourceSlots=[UInt32](repeating:UInt32.max,count:r.triangleCount)
            for part in frame.parts {
                var previous:Int?=nil
                for native in part.indexOffset/3..<(part.indexOffset+part.indexCount)/3 {
                    let source=Int(word(frame.nativeToSourceData,native*4));XCTAssertLessThan(source,r.triangleCount)
                    if let previous { XCTAssertGreaterThan(source,previous) };previous=source
                    sourceSlots[source]=UInt32(part.sourceSlot)
                    let polygon=word(raw["trianglePolygon"]!,source*4)
                    XCTAssertEqual(word(raw["polygonSlot"]!,Int(polygon)*4),UInt32(part.sourceSlot))
                    for c in 0..<3 { let i=word(frame.indexData,(native*3+c)*4);XCTAssertEqual(i,UInt32(source*3+c));XCTAssertEqual(recovered[source*3+c],UInt32.max);recovered[source*3+c]=i }
                }
            }
            XCTAssertEqual(recovered,Array(0..<UInt32(r.cornerCount)))
            XCTAssertEqual(sourceSlots,(0..<r.triangleCount).map{word(raw["triangleSlot"]!,$0*4)})
            if r.prototypeID=="prototype-8ae1105a27374122" { XCTAssertEqual(r.triangleCount,9440);XCTAssertEqual(frame.parts.map{$0.indexCount/3},[4834,4606]) }
        }
        XCTAssertEqual(total,26226);XCTAssertEqual(parts,13)
    }
}
