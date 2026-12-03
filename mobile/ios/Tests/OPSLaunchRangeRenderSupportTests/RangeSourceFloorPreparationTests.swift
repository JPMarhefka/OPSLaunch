import XCTest
@testable import OPSLaunchRangeRenderSupport

final class RangeSourceFloorPreparationTests:XCTestCase {
    private func fixture<T:Decodable>(_ name:String,_ type:T.Type)throws->T {
        let url=try XCTUnwrap(Bundle.module.url(forResource:name,withExtension:"json",subdirectory:"SourceFloorFixtures"));return try JSONDecoder().decode(type,from:Data(contentsOf:url))
    }
    private func resources(_ b:RangeSourceFloorBinding)->[RangeBakedResource] {
        b.maps.enumerated().map { i,m in .init(id:m.resourceID,kind:.texture,path:"fixtures/\(m.resourceID).rgba16f",sha256:m.payloadSHA256,residencyGroup:"fixture-floor",estimatedDecodedBytes:11_184_808,width:1024,height:1024,mipLevels:11,colorSpace:i==0 ? "Linear Display P3 D65":"Non-Color",semantic:i==0 ? "baseColor":"raw",channels:4,format:RangeSuppliedTextureContract.format,suppliedTextureMips:m.suppliedTextureMips) }
    }
    private func cohort(context:String="TEST-ONLY-no-admission",green:Bool=true)throws->RangeResolvedSourceFloorCohort {
        let b=try fixture(green ? "Target_Green":"Target_Fringe",RangeSourceFloorBinding.self)
        let models=try fixture("models",[RangeSourceFloorModelBinding].self)
        let m=try XCTUnwrap(models.first{$0.prototypeID==(green ? "prototype-8ae1105a27374122":"prototype-04b37c83c230c1cc")})
        return try .init(contextIdentity:context,binding:b,model:m,resources:resources(b))
    }
    func testGenuineTwoPartModelAndStrictResourceRolePreparation()throws {
        let c=try cohort();XCTAssertEqual(c.model.sections.map(\.triangleCount),[4834,4606]);XCTAssertEqual(c.dependencyIDs.count,5)
        XCTAssertThrowsError(try RangeResolvedSourceFloorCohort(contextIdentity:"",binding:c.binding,model:c.model,resources:c.resources))
        XCTAssertThrowsError(try RangeResolvedSourceFloorCohort(contextIdentity:"TEST",binding:c.binding,model:c.model,resources:Array(c.resources.dropLast())))
        var swapped=c.resources;swapped.swapAt(1,2);XCTAssertThrowsError(try RangeResolvedSourceFloorCohort(contextIdentity:"TEST",binding:c.binding,model:c.model,resources:swapped))
        XCTAssertNotEqual(c.identity,try cohort(context:"TEST-OTHER").identity)
        var alias=try JSONSerialization.jsonObject(with:JSONEncoder().encode(c.model)) as! [String:Any]
        alias["resourceID"]=c.resources[0].id
        let aliasedModel=try JSONDecoder().decode(RangeSourceFloorModelBinding.self,from:JSONSerialization.data(withJSONObject:alias))
        XCTAssertThrowsError(try RangeResolvedSourceFloorCohort(contextIdentity:"TEST",binding:c.binding,model:aliasedModel,resources:c.resources))
    }
    func testModelIdentityAndPermutationWordsCannotDisappearFromCanonical()throws {
        let c=try cohort(),original=try c.model.canonicalBytes(program:.green)
        let object=try JSONSerialization.jsonObject(with:JSONEncoder().encode(c.model)) as! [String:Any]
        for key in ["sourcePayloadSHA256","framePayloadSHA256","ownerID"] {
            var j=object;j[key]=key=="ownerID" ? "other-owner":String(repeating:"b",count:64)
            let m=try JSONDecoder().decode(RangeSourceFloorModelBinding.self,from:JSONSerialization.data(withJSONObject:j))
            XCTAssertNotEqual(original,try m.canonicalBytes(program:.green))
        }
        for key in ["nativeIndicesSHA256","nativeToSourceSHA256","sourceSlotsSHA256","sourceAssociationsSHA256","originalIndicesSHA256"] {
            var j=object,f=j["frameIdentity"] as! [String:Any];f[key]=String(repeating:"c",count:64);j["frameIdentity"]=f
            let m=try JSONDecoder().decode(RangeSourceFloorModelBinding.self,from:JSONSerialization.data(withJSONObject:j));XCTAssertNotEqual(original,try m.canonicalBytes(program:.green))
        }
        for mode in ["matrix","slot","override","count"] {
            var j=object
            if mode=="matrix" { var a=j["sourceOwnerMatrixBits"] as! [UInt32];a[12]=1065353216;j["sourceOwnerMatrixBits"]=a }
            else if mode=="count" { j["cornerCount"]=9 }
            else { var s=j["sections"] as! [[String:Any]];if mode=="slot" {s.reverse()}else{s[0]["link"]="DATA"};j["sections"]=s }
            let m=try JSONDecoder().decode(RangeSourceFloorModelBinding.self,from:JSONSerialization.data(withJSONObject:j));XCTAssertThrowsError(try m.validate(program:.green))
        }
    }
    func testAllMapsAndModelMustArriveAndRetirementInvalidatesWholeCohort()throws {
        let c=try cohort();var state=RangeSourceFloorPreparation()
        for missing in c.dependencyIDs { XCTAssertNil(state.begin(cohort:c,residentIDs:c.dependencyIDs.subtracting([missing]))) }
        let a=try XCTUnwrap(state.begin(cohort:c,residentIDs:c.dependencyIDs));XCTAssertFalse(state.isReady(a))
        XCTAssertFalse(state.publish(a,residentIDs:c.dependencyIDs.subtracting([c.resources[0].id])))
        XCTAssertTrue(state.publish(a,residentIDs:c.dependencyIDs));XCTAssertTrue(state.isReady(a))
        XCTAssertEqual(state.retire(dependingOn:c.resources[0].id),[a]);XCTAssertFalse(state.isReady(a));XCTAssertFalse(state.publish(a,residentIDs:c.dependencyIDs))
        let b=try XCTUnwrap(state.begin(cohort:c,residentIDs:c.dependencyIDs));XCTAssertNotEqual(a,b)
        XCTAssertThrowsError(try state.requireCurrent(a,cohort:c,residentIDs:c.dependencyIDs))
        XCTAssertThrowsError(try state.requireCurrent(b,cohort:cohort(context:"TEST-OTHER"),residentIDs:c.dependencyIDs))
        try state.requireCurrent(b,cohort:c,residentIDs:c.dependencyIDs)
    }
    @MainActor func testActualAwaitOrderReacquiresAfterRetireCancelAndProviderLoss()async throws {
        final class Owner { var state=RangeSourceFloorPreparation();var live=Set<String>() }
        for mode in ["pass","retire","new-generation","missing","unavailable","cancel"] {
            let c=try cohort();var owner:Owner?=Owner();owner!.live=c.dependencyIDs
            let t=try XCTUnwrap(owner!.state.begin(cohort:c,residentIDs:c.dependencyIDs));var providerCalls=0,programCalls=0,builds=0
            func validate()throws { providerCalls+=1;guard let o=owner else {throw CancellationError()};try o.state.requireCurrent(t,cohort:c,residentIDs:o.live) }
            let task=Task { @MainActor in
                try await RangeSourceFloorPreparation.withProgram(preflight:validate,createProgram:{
                    programCalls+=1
                    if mode=="retire" || mode=="new-generation" { owner!.state.retire(dependingOn:c.model.resourceID) }
                    if mode=="new-generation" {_=owner!.state.begin(cohort:c,residentIDs:c.dependencyIDs)}
                    if mode=="missing" {owner!.live.remove(c.resources[3].id)}
                    if mode=="unavailable" {owner=nil}
                    if mode=="cancel" {withUnsafeCurrentTask{$0?.cancel()}}
                    return 7
                },construct:{ p in try validate();builds+=1;return p })
            }
            do { let value=try await task.value;XCTAssertEqual(mode,"pass");XCTAssertEqual(value,7) }
            catch {XCTAssertNotEqual(mode,"pass")}
            XCTAssertEqual(programCalls,1);XCTAssertEqual(builds,mode=="pass" ? 1:0)
            XCTAssertEqual(providerCalls,mode=="cancel" ? 1:2)
        }
    }
    func testUniformLayoutAndSourceLaneBits()throws {
        for p in RangeSourceFloorProgram.allCases {
            let b=try fixture(p.rawValue,RangeSourceFloorBinding.self),u=try RangeSourceFloorUniforms(b)
            XCTAssertEqual(MemoryLayout<RangeSourceFloorUniforms>.stride,256)
            XCTAssertEqual(u.objectLocationRotation.w.bitPattern,b.operationBits["objectRotation"]![2])
            XCTAssertEqual(u.objectScaleScan.w.bitPattern,b.operationBits["fineScan"]![0])
            XCTAssertEqual(u.factors.z.bitPattern,b.operationBits["multiplyFactors"]![2])
            XCTAssertEqual(u.bump.y.bitPattern,b.operationBits["bump"]![1]);XCTAssertEqual(u.weights.w.bitPattern,0)
            XCTAssertEqual(u.weights.x.bitPattern,1046068752)
        }
    }
}
