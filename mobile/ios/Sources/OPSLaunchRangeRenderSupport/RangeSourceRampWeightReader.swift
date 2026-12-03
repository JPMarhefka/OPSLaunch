// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Darwin

/// Authenticated caller-owned package root retained as a directory handle.
/// No child component or final file may be a symbolic link. Returned bytes are
/// from the one validated open handle, ready for a later supported uploader.
public final class RangeSourceRampWeightPackage {
    private let directory: Int32
    public convenience init(root: URL) throws {
        try self.init(root:root,denyPlatformForTesting:false)
    }
    // Internal denial-only test seam. It cannot turn an unsupported real OS
    // into a supported one: actual availability is always checked first.
    init(root: URL, denyPlatformForTesting: Bool) throws {
        try RangeSourceRampWeightContract.requirePlatform()
        guard !denyPlatformForTesting else { throw RangeSourceRampWeightError.unsupportedPlatform(requiredIOS:18) }
        guard root.isFileURL else { throw RangeSourceRampWeightError.invalid("package-url") }
        directory=Darwin.open(root.path,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC)
        guard directory>=0 else { throw RangeSourceRampWeightError.invalid("package-open:\(errno)") }
    }
    deinit { Darwin.close(directory) }
    private func opened(_ path:String) throws -> Int32 {
        let components=try RangeSourceRampWeightContract.relativeComponents(path)
        var parent=Darwin.dup(directory)
        guard parent>=0 else { throw RangeSourceRampWeightError.invalid("package-dup") }
        defer { Darwin.close(parent) }
        for component in components.dropLast() {
            let next=Darwin.openat(parent,component,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC)
            guard next>=0 else { throw RangeSourceRampWeightError.invalid("component-open:\(errno)") }
            Darwin.close(parent);parent=next
        }
        let fd=Darwin.openat(parent,components.last!,O_RDONLY|O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC)
        guard fd>=0 else { throw RangeSourceRampWeightError.invalid("file-open:\(errno)") }
        return fd
    }
    public func readDescriptor(relativePath:String, cancelled: () -> Bool = { false }) throws -> RangeBakedResource {
        if cancelled() { throw RangeSourceRampWeightError.invalid("cancelled") }
        let fd=try opened(relativePath);defer { Darwin.close(fd) }
        let data=try Self.readOpened(fd,exactBytes:nil,maximumBytes:RangeSourceRampWeightContract.descriptorLimit,cancelled:cancelled)
        return try RangeSourceRampWeightContract.decodeDescriptor(data)
    }
    public func readPayload(resource:RangeBakedResource, cancelled: () -> Bool = { false }) throws -> Data {
        try RangeSourceRampWeightContract.validate(resource:resource)
        if cancelled() { throw RangeSourceRampWeightError.invalid("cancelled") }
        let fd=try opened(resource.path);defer { Darwin.close(fd) }
        let data=try Self.readOpened(fd,exactBytes:Int(RangeSourceRampWeightContract.payloadBytes),maximumBytes:Int(RangeSourceRampWeightContract.payloadBytes),cancelled:cancelled)
        try RangeSourceRampWeightContract.validatePayload(data,resource:resource)
        if cancelled() { throw RangeSourceRampWeightError.invalid("cancelled") }
        return data
    }
    // Narrow deterministic software-test seams. Public consumers cannot supply
    // replacement I/O/metadata or bypass openat/fstat/payload validation.
    struct ReadHooks {
        var beforeRead: ((Int)->Void)? = nil
        var read: (Int32,UnsafeMutableRawPointer,Int)->Int = { Darwin.read($0,$1,$2) }
    }
    static func readOpened(_ fd:Int32, exactBytes:Int?, maximumBytes:Int,
                           cancelled:()->Bool, hooks:ReadHooks = .init()) throws -> Data {
        func metadata() throws -> stat {
            var s=stat()
            guard Darwin.fstat(fd,&s)==0 else { throw RangeSourceRampWeightError.invalid("file-stat") }
            return s
        }
        let before=try metadata()
        try RangeSourceRampWeightContract.require((before.st_mode & S_IFMT)==S_IFREG && before.st_size>=0 &&
            before.st_size<=maximumBytes && (exactBytes == nil || before.st_size==exactBytes!), "file-type-or-length")
        let expected=Int(before.st_size)
        var data=Data();data.reserveCapacity(expected)
        var buffer=[UInt8](repeating:0,count:65_536),call=0
        while data.count<expected {
            if cancelled() { throw RangeSourceRampWeightError.invalid("cancelled") }
            hooks.beforeRead?(call);call += 1
            let wanted=min(buffer.count,expected-data.count)
            let count=buffer.withUnsafeMutableBytes { hooks.read(fd,$0.baseAddress!,wanted) }
            if count<0 && errno==EINTR { continue }
            try RangeSourceRampWeightContract.require(count>0 && count<=wanted,"short-or-read-error")
            data.append(contentsOf:buffer.prefix(count))
        }
        if cancelled() { throw RangeSourceRampWeightError.invalid("cancelled") }
        hooks.beforeRead?(call)
        var extra:UInt8=0
        var eof:Int
        repeat { eof=withUnsafeMutablePointer(to:&extra) { hooks.read(fd,$0,1) } } while eof<0 && errno==EINTR && !cancelled()
        try RangeSourceRampWeightContract.require(eof==0,"extra-or-read-error")
        let after=try metadata()
        try RangeSourceRampWeightContract.require(before.st_dev==after.st_dev && before.st_ino==after.st_ino &&
            before.st_size==after.st_size && before.st_mode==after.st_mode &&
            before.st_mtimespec.tv_sec==after.st_mtimespec.tv_sec && before.st_mtimespec.tv_nsec==after.st_mtimespec.tv_nsec &&
            before.st_ctimespec.tv_sec==after.st_ctimespec.tv_sec && before.st_ctimespec.tv_nsec==after.st_ctimespec.tv_nsec,
            "file-changed")
        if cancelled() { throw RangeSourceRampWeightError.invalid("cancelled") }
        return data
    }
}
