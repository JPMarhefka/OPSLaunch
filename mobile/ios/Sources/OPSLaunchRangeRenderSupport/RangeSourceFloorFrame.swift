// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Darwin

public struct RangeSourceFloorFrameIdentity: Codable, Equatable, Sendable {
    public let sourcePositionsSHA256: String
    public let sourcePointNormalsSHA256: String
    public let sourceAssociationsSHA256: String
    public let originalIndicesSHA256: String
    public let sourceSlotsSHA256: String
    public let nativeIndicesSHA256: String
    public let nativeToSourceSHA256: String
    public let sectionsSHA256: String
    private enum CodingKeys: String,CodingKey,CaseIterable { case sourcePositionsSHA256,sourcePointNormalsSHA256,sourceAssociationsSHA256,originalIndicesSHA256,sourceSlotsSHA256,nativeIndicesSHA256,nativeToSourceSHA256,sectionsSHA256 }
    public init(from decoder:Decoder)throws {
        let c=try rangeImageWireContainer(decoder,CodingKeys.self)
        sourcePositionsSHA256=try c.decode(String.self,forKey:.sourcePositionsSHA256)
        sourcePointNormalsSHA256=try c.decode(String.self,forKey:.sourcePointNormalsSHA256)
        sourceAssociationsSHA256=try c.decode(String.self,forKey:.sourceAssociationsSHA256)
        originalIndicesSHA256=try c.decode(String.self,forKey:.originalIndicesSHA256)
        sourceSlotsSHA256=try c.decode(String.self,forKey:.sourceSlotsSHA256)
        nativeIndicesSHA256=try c.decode(String.self,forKey:.nativeIndicesSHA256)
        nativeToSourceSHA256=try c.decode(String.self,forKey:.nativeToSourceSHA256)
        sectionsSHA256=try c.decode(String.self,forKey:.sectionsSHA256)
    }
    var orderedHashes:[String] { [sourcePositionsSHA256,sourcePointNormalsSHA256,sourceAssociationsSHA256,originalIndicesSHA256,sourceSlotsSHA256,nativeIndicesSHA256,nativeToSourceSHA256,sectionsSHA256] }
}
public struct RangeSourceFloorFrame: Equatable, Sendable {
    public static let format="application/x-native29-source-floor-frame-v1"
    public static let headerBytes=352, vertexStride=96
    public struct Part: Equatable, Sendable { public let sourceSlot,indexOffset,indexCount,materialIndex:Int }
    public let identity:RangeSourceFloorFrameIdentity
    public let cornerCount:Int
    public let vertexData,indexData,nativeToSourceData:Data
    public let parts:[Part]
    public let payloadSHA256:String
    public let minimum,maximum:SIMD3<Float>
    public var nativeGeometryBytes:Int { vertexData.count+indexData.count }
    public var retainedProofBytes:Int { nativeToSourceData.count+parts.count*16 }
    public static func expectedBytes(cornerCount:Int,sectionCount:Int)throws->Int {
        try RangeSourceFloorContract.require(cornerCount>0 && cornerCount<=1_000_000 && cornerCount%3==0 && (1...2).contains(sectionCount),"floor-frame-counts")
        return headerBytes+cornerCount*vertexStride+cornerCount*4+(cornerCount/3)*4+sectionCount*16
    }
    public init(data:Data,sha256:String,identity:RangeSourceFloorFrameIdentity,cornerCount:Int,sectionCount:Int)throws {
        let expected=try Self.expectedBytes(cornerCount:cornerCount,sectionCount:sectionCount)
        try RangeSourceFloorContract.require(RangeSuppliedTextureContract.hash(sha256) && identity.orderedHashes.allSatisfy(RangeSuppliedTextureContract.hash),"floor-frame-hashes")
        try RangeSourceFloorContract.require(data.count==expected && RangeCanonicalWire.sha256Hex(data)==sha256,"floor-frame-payload")
        let vb=cornerCount*96,ib=cornerCount*4,triangles=cornerCount/3,mb=triangles*4
        let io=Self.headerBytes+vb,mo=io+ib,so=mo+mb
        let vertices=data.subdata(in:Self.headerBytes..<io),indices=data.subdata(in:io..<mo),mapping=data.subdata(in:mo..<so),sections=data.subdata(in:so..<expected)
        try RangeSourceFloorContract.require(RangeCanonicalWire.sha256Hex(indices)==identity.nativeIndicesSHA256 && RangeCanonicalWire.sha256Hex(mapping)==identity.nativeToSourceSHA256 && RangeCanonicalWire.sha256Hex(sections)==identity.sectionsSHA256,"floor-frame-native-streams")
        let parsed:([Part],SIMD3<Float>,SIMD3<Float>)=try data.withUnsafeBytes { (bytes:UnsafeRawBufferPointer) in
            func require(_ b:Bool,_ why:String)throws { try RangeSourceFloorContract.require(b,why) }
            func word(_ i:Int)->UInt32 { UInt32(bytes[i])|UInt32(bytes[i+1])<<8|UInt32(bytes[i+2])<<16|UInt32(bytes[i+3])<<24 }
            func value(_ i:Int)->Float { Float(bitPattern:word(i)) }
            func vector(_ i:Int)->SIMD3<Double> { [Double(value(i)),Double(value(i+4)),Double(value(i+8))] }
            func cross(_ a:SIMD3<Double>,_ b:SIMD3<Double>)->SIMD3<Double> { [a.y*b.z-a.z*b.y,a.z*b.x-a.x*b.z,a.x*b.y-a.y*b.x] }
            func unit(_ a:SIMD3<Double>)throws->SIMD3<Double> { let s=((a.x*a.x+a.y*a.y)+a.z*a.z).squareRoot();try require(s.isFinite && s>0,"floor-frame-degenerate");return a/s }
            func close(_ a:SIMD3<Double>,_ b:SIMD3<Double>)->Bool { (0..<3).allSatisfy{abs(a[$0]-b[$0])<=2e-6} }
            try require(Array(bytes[0..<8])==Array("N29FFRM1".utf8) && word(8)==1 && word(12)==96 && word(16)==UInt32(cornerCount) && word(20)==UInt32(cornerCount) && word(24)==UInt32(triangles) && word(28)==UInt32(sectionCount) && word(32)==UInt32(vb) && word(36)==UInt32(ib) && word(40)==UInt32(mb) && word(44)==UInt32(sectionCount*16) && bytes[304..<352].allSatisfy{$0==0},"floor-frame-header")
            for (i,hash) in identity.orderedHashes.enumerated() {
                let actual=bytes[48+i*32..<80+i*32].map{String(format:"%02x",$0)}.joined()
                try require(actual==hash,"floor-frame-source-identity")
            }
            var lo=SIMD3<Float>(repeating:.infinity),hi=SIMD3<Float>(repeating:-.infinity)
            for triangle in 0..<triangles {
                let start=352+triangle*3*96
                for corner in 0..<3 {
                    let base=start+corner*96
                    try require((0..<24).allSatisfy{value(base+$0*4).isFinite},"floor-frame-nonfinite")
                    try require([12,28,44,60,72,76,92].allSatisfy{word(base+$0)==0},"floor-frame-reserved")
                    let uv:[UInt32]=corner==0 ? [0,0]:corner==1 ? [1065353216,0]:[0,1065353216]
                    try require(word(base+64)==uv[0] && word(base+68)==uv[1],"floor-frame-carrier-uv")
                    for c in 0..<3 { lo[c]=min(lo[c],value(base+c*4));hi[c]=max(hi[c],value(base+c*4)) }
                }
                let e1=vector(start+96)-vector(start),e2=vector(start+192)-vector(start)
                let n=try unit(cross(e1,e2)),t=try unit(e1),b=cross(n,t)
                for corner in 0..<3 { let base=start+corner*96;try require(close(vector(base+16),n) && close(vector(base+32),t) && close(vector(base+48),b),"floor-frame-flat-native-basis") }
            }
            var result:[Part]=[],next=0,seen=[Bool](repeating:false,count:triangles),sourceSlots=[UInt32](repeating:UInt32.max,count:triangles)
            for section in 0..<sectionCount {
                let base=so+section*16,slot=Int(word(base)),offset=Int(word(base+4)),count=Int(word(base+8)),material=Int(word(base+12))
                try require(slot==section && material==section && offset==next && count>0 && count%3==0 && count<=cornerCount-next,"floor-frame-sections")
                var previous:Int?=nil
                for nativeTriangle in offset/3..<(offset+count)/3 {
                    let source=Int(word(mo+nativeTriangle*4))
                    try require(source<triangles && !seen[source] && (previous==nil || source>previous!),"floor-frame-stable-bijection")
                    seen[source]=true;sourceSlots[source]=UInt32(slot);previous=source
                    for c in 0..<3 { try require(word(io+(nativeTriangle*3+c)*4)==UInt32(source*3+c),"floor-frame-source-corner-order") }
                }
                result.append(Part(sourceSlot:slot,indexOffset:offset,indexCount:count,materialIndex:material));next+=count
            }
            try require(next==cornerCount && seen.allSatisfy{$0},"floor-frame-complete-bijection")
            var original=RangeFourImageWriter(),slots=RangeFourImageWriter()
            for i in 0..<cornerCount { original.uint(UInt32(i)) };sourceSlots.forEach{slots.uint($0)}
            try require(RangeCanonicalWire.sha256Hex(original.data)==identity.originalIndicesSHA256 && RangeCanonicalWire.sha256Hex(slots.data)==identity.sourceSlotsSHA256,"floor-frame-original-reconstruction")
            return(result,lo,hi)
        }
        self.identity=identity;self.cornerCount=cornerCount;self.vertexData=vertices;self.indexData=indices;self.nativeToSourceData=mapping;self.parts=parsed.0;self.minimum=parsed.1;self.maximum=parsed.2;self.payloadSHA256=sha256
    }
}

/// Opens only a caller-owned exact package directory. Each child is opened with
/// openat/O_NOFOLLOW and read from the same bounded, stat-checked regular handle.
public final class RangeSourceFloorFramePackage {
    private let directory:Int32
    public init(root:URL)throws {
        if #available(iOS 18.0,macOS 15.0,*) {} else { throw RangeSuppliedTextureError.unsupportedPlatform(requiredIOS:18) }
        guard root.isFileURL else { throw RangeSourceFloorError.invalid("floor-package-url") }
        directory=Darwin.open(root.path,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC)
        guard directory>=0 else { throw RangeSourceFloorError.invalid("floor-package-open") }
    }
    deinit { Darwin.close(directory) }
    public func read(relativePath:String,sha256:String,identity:RangeSourceFloorFrameIdentity,cornerCount:Int,sectionCount:Int,cancelled:()->Bool = {false})throws->RangeSourceFloorFrame {
        let length=try RangeSourceFloorFrame.expectedBytes(cornerCount:cornerCount,sectionCount:sectionCount)
        try RangeSourceFloorContract.require(RangeSuppliedTextureContract.hash(sha256) && identity.orderedHashes.allSatisfy(RangeSuppliedTextureContract.hash),"floor-read-identity")
        let components=try RangeSourceRampWeightContract.relativeComponents(relativePath)
        if cancelled() { throw CancellationError() }
        var parent=Darwin.dup(directory);guard parent>=0 else { throw RangeSourceFloorError.invalid("floor-package-dup") };defer{Darwin.close(parent)}
        for part in components.dropLast() {
            let next=Darwin.openat(parent,part,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC)
            guard next>=0 else { throw RangeSourceFloorError.invalid("floor-component-open") };Darwin.close(parent);parent=next
        }
        let fd=Darwin.openat(parent,components.last!,O_RDONLY|O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC)
        guard fd>=0 else { throw RangeSourceFloorError.invalid("floor-file-open") };defer{Darwin.close(fd)}
        // Reuse only the existing format-independent fstat/read/EOF/race checks.
        let bytes=try RangeSourceRampWeightPackage.readOpened(fd,exactBytes:length,maximumBytes:length,cancelled:cancelled)
        let frame=try RangeSourceFloorFrame(data:bytes,sha256:sha256,identity:identity,cornerCount:cornerCount,sectionCount:sectionCount)
        if cancelled() { throw CancellationError() };return frame
    }
}
