import Foundation
import XCTest
@testable import OPSLaunchRangeRenderSupport

final class RangeSourceFloorIntegrationTests:XCTestCase {
    private func proposal()throws->URL {
        guard let p=ProcessInfo.processInfo.environment["NATIVE29_SOURCE_FLOOR_PROPOSAL"] else {throw XCTSkip("external source-floor proposal required")}
        return URL(fileURLWithPath:p)
    }
    private func records()throws->([RangeBakedMaterial],[RangeBakedResource]) {
        let root=try proposal(),d=JSONDecoder()
        return(try d.decode([RangeBakedMaterial].self,from:Data(contentsOf:root.appendingPathComponent("materials.json"))),
               try d.decode([RangeBakedResource].self,from:Data(contentsOf:root.appendingPathComponent("resources.json"))))
    }
    func testNewProgramSurvivesMaterialWire()throws {
        let (m,_)=try records();XCTAssertEqual(m.count,2)
        for x in m {let j=try JSONSerialization.jsonObject(with:JSONEncoder().encode(x))as![String:Any];XCTAssertNotNil(j["sourceFloor"])}
    }
    func testNewProgramParticipatesInClosure()throws {
        let(m,r)=try records(),by=Dictionary(uniqueKeysWithValues:r.map{($0.id,$0)})
        let raw=try JSONSerialization.jsonObject(with:Data(contentsOf:proposal().appendingPathComponent("materials.json")))as![[String:Any]]
        for(i,x)in m.enumerated() {var removed=raw[i];removed.removeValue(forKey:"sourceFloor")
            let legacy=try JSONDecoder().decode(RangeBakedMaterial.self,from:JSONSerialization.data(withJSONObject:removed))
            XCTAssertNotEqual(x.sourceMaterialClosureDigest(resourcesByID:by),legacy.sourceMaterialClosureDigest(resourcesByID:by))}
    }
    func testLegacyNilWireAndClosureGolden()throws {
        let m=RangeBakedMaterial(id:"legacy-floor-nil",mode:.pbr,scalarParameters:["Alpha":1],opacityMode:"opaque")
        let j=try JSONSerialization.jsonObject(with:JSONEncoder().encode(m))as![String:Any]
        XCTAssertNil(j["sourceFloor"])
        XCTAssertEqual(m.sourceMaterialClosureDigest(resourcesByID:[:]),"c2066821235de0098717aeca77f4f136372d95468d5c8ad4fd291e3238e9bb2e")
    }
}
