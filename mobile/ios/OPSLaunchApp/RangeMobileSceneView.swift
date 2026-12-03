// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import SwiftUI
import RealityKit
import Metal
import Combine
import CryptoKit
import ImageIO
import UIKit
import os
#if DEBUG
import Darwin
#endif
import OPSLaunchCore
import OPSLaunchRangeRenderSupport

#if DEBUG
private let native29RangeLogger = Logger(subsystem: "com.omnipresense", category: "native29-range")

#if DEBUG && targetEnvironment(simulator)
private let native29PlannerMemoWitnessEnabled =
    ProcessInfo.processInfo.environment["OPSLAUNCH_NATIVE29_PLANNER_MEMO_WITNESS"] == "1"
private let native29FloorPrelightWitnessMode =
    Native29FloorPrelightWitnessPolicy.mode(
        environmentValue: ProcessInfo.processInfo.environment["OPSLAUNCH_NATIVE29_FLOOR_PRELIGHT_WITNESS"])
private let native29FloorOrdinaryDrawEnvironmentValue =
    ProcessInfo.processInfo.environment[Native29FloorOrdinaryDrawPolicy.environmentKey]
#else
private let native29PlannerMemoWitnessEnabled = false
private let native29FloorPrelightWitnessMode: Native29FloorPrelightWitnessPolicy.Mode? = nil
private let native29FloorOrdinaryDrawEnvironmentValue: String? = nil
#endif

#if DEBUG && targetEnvironment(simulator)
private let native29ResourceTraceDiagnosticEnabled =
    ProcessInfo.processInfo.environment["OPSLAUNCH_NATIVE29_RESOURCE_TRACE_DIAGNOSTIC"] == "1"
private let native29TeeElevatedViewpointRequested =
    ProcessInfo.processInfo.environment["OPSLAUNCH_NATIVE29_TEE_ELEVATED_VIEWPOINT"] == "1"
#else
private let native29ResourceTraceDiagnosticEnabled = false
private let native29TeeElevatedViewpointRequested = false
#endif

/// Bounded on-device phase trace for the Native29 loading stall.  The normal
/// logger is intentionally not the only diagnostic channel: simulator log
/// collection can be unavailable when the app's subsystem lookup fails.  The
/// trace contains only phase names, manifest resource IDs, timestamps and
/// durations; it never serializes source records or payload bytes.
private final class Native29LoadingTrace: @unchecked Sendable {
    static let shared = Native29LoadingTrace()

    struct Token {
        let id: UInt64
        let phase: String
        let resourceID: String?
        let startedAt: TimeInterval
        let recorded: Bool
    }

    private let focusMode: Bool
    private let capBytes: Int
    private let lock = NSLock()
    private var bytesWritten = 0
    private var nextID: UInt64 = 0
    private var fileURL: URL?
    private var plannerMemoWitnessRecordCount = 0
    private var controlsObservationRecordCount = 0
    private var roleQualificationRecordCount = 0

    private init() {
#if targetEnvironment(simulator)
        let traceFocus = ProcessInfo.processInfo.environment["OPSLAUNCH_NATIVE29_TRACE_FOCUS"] == "1"
        focusMode = traceFocus
        capBytes = !traceFocus && native29ResourceTraceDiagnosticEnabled
            ? 2 * 1024 * 1024
            : 512 * 1024
#else
        focusMode = false
        capBytes = 512 * 1024
#endif
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        let url = caches?.appendingPathComponent("native29-loading-trace.jsonl", isDirectory: false)
        fileURL = url
        if let url {
            try? Data().write(to: url, options: .atomic)
        }
        mark(phase: focusMode ? "trace-focus-enabled" : "trace-normal")
    }

    func begin(phase: String, resourceID: String? = nil) -> Token {
        let startedAt = Date().timeIntervalSince1970
        let recorded = !focusMode || !Self.isNoisyPhase(phase)
        lock.lock()
        nextID &+= 1
        let id = nextID
        lock.unlock()
        let token = Token(id: id, phase: phase, resourceID: resourceID, startedAt: startedAt, recorded: recorded)
        if recorded {
            append(event: "begin", token: token, at: startedAt, duration: nil)
        }
        return token
    }

    func end(_ token: Token) {
        guard token.recorded else { return }
        let endedAt = Date().timeIntervalSince1970
        append(event: "end", token: token, at: endedAt, duration: max(0, endedAt - token.startedAt))
    }

    func mark(phase: String) {
        let token = begin(phase: phase)
        end(token)
    }

    func withSpan<T>(_ phase: String, operation: () throws -> T) rethrows -> T {
        let token = begin(phase: phase)
        defer { end(token) }
        return try operation()
    }

    func recordPlannerMemoWitness(phase: String,
                                  cameraID: String,
                                  requestEpoch: UInt64,
                                  intentSerial: UInt64,
                                  witness: RangeResidencyPlannerMemoWitness) {
#if targetEnvironment(simulator)
        let object: [String: Any] = [
            "event": "planner-memo-witness",
            "phase": phase,
            "cameraID": cameraID,
            "requestEpoch": requestEpoch,
            "intentSerial": intentSerial,
            "sampleCount": witness.sampleCount,
            "prefetchSampleCount": witness.prefetchSampleCount,
            "currentTimeSeconds": witness.currentTimeSeconds,
            "profileID": witness.profileID,
            "residentResourceCount": witness.residentResourceCount,
            "forestShadowEnabled": witness.forestShadowEnabled,
            "qualifiedForestMaterialCount": witness.qualifiedForestMaterialCount,
            "memoEntriesBefore": witness.memoEntriesBefore,
            "memoEntriesAfter": witness.memoEntriesAfter,
            "memoAggregateIDsBefore": witness.memoAggregateIDsBefore,
            "memoAggregateIDsAfter": witness.memoAggregateIDsAfter,
            "memoHits": witness.memoHits,
            "memoMisses": witness.memoMisses,
            "memoEvictions": witness.memoEvictions,
            "memoOversizedFallbacks": witness.memoOversizedFallbacks,
            "memoDisabledExpansions": witness.memoDisabledExpansions,
            "candidateMemoHits": witness.candidateMemoHits,
            "candidateMemoMisses": witness.candidateMemoMisses,
            "candidateMemoFallbacks": witness.candidateMemoFallbacks,
            "candidateMemoEntriesBefore": witness.candidateMemoEntriesBefore,
            "candidateMemoEntriesAfter": witness.candidateMemoEntriesAfter,
            "candidateMemoAggregateIDsBefore": witness.candidateMemoAggregateIDsBefore,
            "candidateMemoAggregateIDsAfter": witness.candidateMemoAggregateIDsAfter,
            "candidateMemoGeometryExpansionsAvoided": witness.candidateMemoGeometryExpansionsAvoided,
            "resourceSelectionCallCount": witness.resourceSelectionCallCount,
            "resourceSeedDurationNanoseconds": witness.resourceSeedDurationNanoseconds,
            "resourceTurfDurationNanoseconds": witness.resourceTurfDurationNanoseconds,
            "resourceInstanceDurationNanoseconds": witness.resourceInstanceDurationNanoseconds,
            "chooseLODCallCount": witness.chooseLODCallCount,
            "chooseLODDurationNanoseconds": witness.chooseLODDurationNanoseconds,
            "geometryExpansionCallCount": witness.geometryExpansionCallCount,
            "geometryExpansionDurationNanoseconds": witness.geometryExpansionDurationNanoseconds,
            "turfPrototypeIterations": witness.turfPrototypeIterations,
            "turfLODIterations": witness.turfLODIterations,
            "touchCalls": witness.touchCalls,
            "touchSearchSteps": witness.touchSearchSteps,
            "touchShiftedEntries": witness.touchShiftedEntries,
            "touchMaxOrderLength": witness.touchMaxOrderLength,
            "uncachedExpansionCalls": witness.uncachedExpansionCalls,
            "closureCalls": witness.closureCalls,
            "closureVisitedIDs": witness.closureVisitedIDs,
            "closureOutputIDs": witness.closureOutputIDs,
            "authorityCalls": witness.authorityCalls,
            "touchDurationNanoseconds": witness.touchDurationNanoseconds,
            "uncachedExpansionDurationNanoseconds": witness.uncachedExpansionDurationNanoseconds,
            "resourceSelectionDurationNanoseconds": witness.resourceSelectionDurationNanoseconds,
            "resourceClosureDurationNanoseconds": witness.resourceClosureDurationNanoseconds,
            "authorityCheckDurationNanoseconds": witness.authorityCheckDurationNanoseconds,
            "totalUpdateDurationNanoseconds": witness.totalUpdateDurationNanoseconds,
            "requiredResourceCount": witness.requiredResourceCount,
            "admissionResourceCount": witness.admissionResourceCount,
            "preloadResourceCount": witness.preloadResourceCount
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              data.count + 1 <= 4 * 1024 else { return }
        lock.lock()
        defer { lock.unlock() }
        guard plannerMemoWitnessRecordCount < 32,
              bytesWritten < capBytes,
              let fileURL,
              bytesWritten + data.count + 1 <= capBytes else { return }
        var line = data
        line.append(0x0A)
        do {
            let handle = try FileHandle(forWritingTo: fileURL)
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
            try handle.close()
            bytesWritten += line.count
            plannerMemoWitnessRecordCount += 1
        } catch {
            // Diagnostics must never change loader behavior.
        }
#else
        _ = (phase, cameraID, requestEpoch, intentSerial, witness)
#endif
    }

    func recordPlannerRequestShape(phase: String,
                                   cameraID: String,
                                   requestEpoch: UInt64,
                                   intentSerial: UInt64,
                                   currentTimeSeconds: Double,
                                   nowSeconds: Double,
                                   sampleCount: Int,
                                   prefetchSampleCount: Int?,
                                   residentResourceCount: Int,
                                   roleDescriptorPresent: Bool,
                                   roleProofPresent: Bool,
                                   roleProofVerified: Bool,
                                   usesVerifiedChildPartitions: Bool,
                                   forestShadowEnabled: Bool,
                                   qualifiedForestMaterialCount: Int) {
#if targetEnvironment(simulator)
        guard native29PlannerMemoWitnessEnabled else { return }
        var object: [String: Any] = [
            "event": "planner-request-shape",
            "phase": String(decoding: phase.utf8.prefix(48), as: UTF8.self),
            "cameraID": String(decoding: cameraID.utf8.prefix(64), as: UTF8.self),
            "requestEpoch": requestEpoch,
            "intentSerial": intentSerial,
            "currentTimeSeconds": currentTimeSeconds,
            "nowSeconds": nowSeconds,
            "sampleCount": sampleCount,
            "residentResourceCount": residentResourceCount,
            "roleDescriptorPresent": roleDescriptorPresent,
            "roleProofPresent": roleProofPresent,
            "roleProofVerified": roleProofVerified,
            "usesVerifiedChildPartitions": usesVerifiedChildPartitions,
            "forestShadowEnabled": forestShadowEnabled,
            "qualifiedForestMaterialCount": qualifiedForestMaterialCount
        ]
        if let prefetchSampleCount {
            object["prefetchSampleCount"] = prefetchSampleCount
        }
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              data.count + 1 <= 4 * 1024 else { return }
        lock.lock()
        defer { lock.unlock() }
        guard plannerMemoWitnessRecordCount < 32,
              bytesWritten < capBytes,
              let fileURL,
              bytesWritten + data.count + 1 <= capBytes else { return }
        var line = data
        line.append(0x0A)
        do {
            let handle = try FileHandle(forWritingTo: fileURL)
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
            try handle.close()
            bytesWritten += line.count
            plannerMemoWitnessRecordCount += 1
        } catch {
            // Diagnostics must never change planner behavior.
        }
#else
        _ = (phase, cameraID, requestEpoch, intentSerial, currentTimeSeconds,
             nowSeconds, sampleCount, prefetchSampleCount, residentResourceCount,
             roleDescriptorPresent, roleProofPresent, roleProofVerified,
             usesVerifiedChildPartitions, forestShadowEnabled,
             qualifiedForestMaterialCount)
#endif
    }

    func recordRoleQualificationOutcome(cameraID: String,
                                        requestEpoch: UInt64,
                                        intentSerial: UInt64,
                                        profilePresent: Bool,
                                        outcome: String,
                                        detail: String? = nil) {
#if targetEnvironment(simulator)
        guard native29PlannerMemoWitnessEnabled else { return }
        let boundedCameraID = String(decoding: cameraID.utf8.prefix(64), as: UTF8.self)
        let boundedOutcome = String(decoding: outcome.utf8.prefix(32), as: UTF8.self)
        var object: [String: Any] = [
            "event": "role-qualification-outcome",
            "phase": "residency-role-qualification",
            "cameraID": boundedCameraID,
            "requestEpoch": requestEpoch,
            "intentSerial": intentSerial,
            "profilePresent": profilePresent,
            "outcome": boundedOutcome
        ]
        if let detail, !detail.isEmpty {
            object["detail"] = String(decoding: detail.utf8.prefix(96), as: UTF8.self)
        }
        lock.lock()
        nextID &+= 1
        let recordID = nextID
        lock.unlock()
        object["id"] = recordID
        object["time"] = Date().timeIntervalSince1970
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              data.count + 1 <= 1024 else { return }
        var line = data
        line.append(0x0A)
        lock.lock()
        defer { lock.unlock() }
        guard roleQualificationRecordCount < 32,
              bytesWritten < capBytes,
              let fileURL,
              bytesWritten + line.count <= capBytes else { return }
        do {
            let handle = try FileHandle(forWritingTo: fileURL)
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
            try handle.close()
            bytesWritten += line.count
            roleQualificationRecordCount += 1
        } catch {
            // Diagnostics must never change loader behavior.
        }
#else
        _ = (cameraID, requestEpoch, intentSerial, profilePresent, outcome, detail)
#endif
    }

    func recordControlsObservation(phase: String,
                                   viewIdentity: String,
                                   controlsPresented: Bool?,
                                   overlayMounted: Bool?) {
#if targetEnvironment(simulator)
        guard native29PlannerMemoWitnessEnabled else { return }
        let boundedPhase = String(decoding: phase.utf8.prefix(48), as: UTF8.self)
        let boundedIdentity = String(decoding: viewIdentity.utf8.prefix(64), as: UTF8.self)
        var object: [String: Any] = [
            "event": "controls-observation",
            "phase": boundedPhase,
            "viewIdentity": boundedIdentity
        ]
        if let controlsPresented { object["controlsPresented"] = controlsPresented }
        if let overlayMounted { object["overlayMounted"] = overlayMounted }
        lock.lock()
        nextID &+= 1
        let recordID = nextID
        lock.unlock()
        object["id"] = recordID
        object["time"] = Date().timeIntervalSince1970
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              data.count + 1 <= 1024 else { return }
        var line = data
        line.append(0x0A)
        lock.lock()
        defer { lock.unlock() }
        guard controlsObservationRecordCount < 32,
              bytesWritten < capBytes,
              let fileURL,
              bytesWritten + line.count <= capBytes else { return }
        do {
            let handle = try FileHandle(forWritingTo: fileURL)
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
            try handle.close()
            bytesWritten += line.count
            controlsObservationRecordCount += 1
        } catch {
            // Diagnostics must never change loader behavior.
        }
#else
        _ = (phase, viewIdentity, controlsPresented, overlayMounted)
#endif
    }

    private static func isNoisyPhase(_ phase: String) -> Bool {
        phase == "resource-load" ||
            phase == "model-load" ||
            phase == "texture-load" ||
            phase == "portable-rebind" ||
            phase == "coordinator-perform-load-enter" ||
            phase == "coordinator-before-loader" ||
            phase == "coordinator-after-loader" ||
            phase == "coordinator-scheduler-dispatch"
    }

    private func append(event: String,
                        token: Token,
                        at: TimeInterval,
                        duration: TimeInterval?) {
        lock.lock()
        defer { lock.unlock() }
        guard bytesWritten < capBytes else { return }
        var object: [String: Any] = [
            "event": event,
            "id": token.id,
            "phase": token.phase,
            "time": at
        ]
        if let resourceID = token.resourceID { object["resourceID"] = resourceID }
        if let duration { object["duration"] = duration }
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let newline = "\n".data(using: .utf8) else { return }
        var line = Data()
        line.append(data)
        line.append(newline)
        guard bytesWritten + line.count <= capBytes,
              let fileURL else { return }
        do {
            let handle = try FileHandle(forWritingTo: fileURL)
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
            try handle.close()
            bytesWritten += line.count
        } catch {
            // Diagnostics must never change loader behavior.
        }
    }
}

#if DEBUG && targetEnvironment(simulator)
func native29RecordControlsObservation(phase: String,
                                       viewIdentity: String,
                                       controlsPresented: Bool? = nil,
                                       overlayMounted: Bool? = nil) {
    Native29LoadingTrace.shared.recordControlsObservation(phase: phase,
                                                          viewIdentity: viewIdentity,
                                                          controlsPresented: controlsPresented,
                                                          overlayMounted: overlayMounted)
}
#endif

/// Separate bounded memory census for the Native29 loader.  The phase trace is
/// intentionally resource-dense and reaches its cap before a long load ends;
/// keeping this census in its own small file preserves high-level working-set
/// evidence without serializing payloads, source records, or paths.  It is
/// DEBUG-only and has no effect on admission, scheduling, or cache lifetime.
private final class Native29LoaderMemoryTrace {
    static let shared = Native29LoaderMemoryTrace()

    private let capBytes = 64 * 1024
    private let latestSnapshotCapBytes = 4 * 1024
    // Keep a small tail available for a future high-level terminal marker;
    // ordinary samples stop before this boundary instead of consuming the
    // entire file with repeated resource rows.
    private let reservedTailBytes = 8 * 1024
    private var bytesWritten = 0
    private var fileURL: URL?
    private let latestSnapshotURL: URL?
    private let sessionID = UUID().uuidString
    private let sessionStartTime = Date().timeIntervalSince1970

    private init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        fileURL = caches?.appendingPathComponent("native29-loader-memory.jsonl", isDirectory: false)
        latestSnapshotURL = caches?.appendingPathComponent("native29-loader-memory-latest.json", isDirectory: false)
        if let url = fileURL {
            try? Data().write(to: url, options: .atomic)
        }
        if let url = latestSnapshotURL {
            let initial: [String: Any] = [
                "schemaVersion": 1,
                "snapshotState": "initialized",
                "sessionID": sessionID,
                "sessionStartTime": sessionStartTime,
                "time": sessionStartTime
            ]
            if let data = try? JSONSerialization.data(withJSONObject: initial),
               data.count <= latestSnapshotCapBytes {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    func record(phase: String,
                resourceID: String?,
                loadedResourceCount: Int,
                loadedModelCount: Int,
                rawModelCount: Int,
                modelVariantCount: Int,
                loadedTextureCount: Int,
                decodedTextureHandleCount: Int,
                loadedTurfStreamCount: Int,
                estimatedLoadedBytes: Int64,
                estimatedModelBytes: Int64,
                estimatedTextureBytes: Int64,
                estimatedTurfBytes: Int64,
                nativeTextureFormatHistogram: [String: Int] = [:]) {
        let boundedHistogram = nativeTextureFormatHistogram
            .sorted { $0.key < $1.key }
            .reduce(into: [String: Int]()) { result, entry in
                guard result.count < 16 else { return }
                result[entry.key] = entry.value
            }
        var object: [String: Any] = [
            "schemaVersion": 1,
            "snapshotState": "sample",
            "sessionID": sessionID,
            "sessionStartTime": sessionStartTime,
            "phase": phase,
            "time": Date().timeIntervalSince1970,
            "accountingScope": "currently-loaded-logical-resource-leases;not-final-GPU-residency",
            "loadedResourceCount": loadedResourceCount,
            "loadedModelCount": loadedModelCount,
            "rawModelCount": rawModelCount,
            "modelVariantCount": modelVariantCount,
            "loadedTextureCount": loadedTextureCount,
            "decodedTextureHandleCount": decodedTextureHandleCount,
            "loadedTurfStreamCount": loadedTurfStreamCount,
            "estimatedLoadedBytes": estimatedLoadedBytes,
            "estimatedModelBytes": estimatedModelBytes,
            "estimatedTextureBytes": estimatedTextureBytes,
            "estimatedTurfBytes": estimatedTurfBytes,
            "nativeTextureFormatHistogram": boundedHistogram
        ]
        if let resourceID { object["resourceID"] = resourceID }
        var taskInfo = task_vm_info_data_t()
        var taskInfoCount = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let taskInfoResult = withUnsafeMutablePointer(to: &taskInfo) { pointer -> kern_return_t in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(taskInfoCount)) { rebound in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), rebound, &taskInfoCount)
            }
        }
        object["taskInfoKernReturn"] = Int32(taskInfoResult)
        object["taskInfoReturnedCount"] = Int(taskInfoCount)
        if taskInfoResult == KERN_SUCCESS {
            object["physFootprintBytes"] = UInt64(taskInfo.phys_footprint)
            object["residentBytes"] = UInt64(taskInfo.resident_size)
            if let offset = MemoryLayout<task_vm_info_data_t>.offset(of: \task_vm_info_data_t.limit_bytes_remaining) {
                let end = offset + MemoryLayout.size(ofValue: taskInfo.limit_bytes_remaining)
                let requiredCount = (end + MemoryLayout<natural_t>.size - 1) / MemoryLayout<natural_t>.size
                if taskInfoCount >= mach_msg_type_number_t(requiredCount) {
                    object["taskDirtyMemoryLimitBytesRemaining"] = UInt64(taskInfo.limit_bytes_remaining)
                    object["taskDirtyMemoryLimitScope"] = "remaining-process-dirty-memory-limit-headroom-bytes"
                }
            }
        }
        let encodedData = try? JSONSerialization.data(withJSONObject: object)
        if let encodedData,
           encodedData.count <= latestSnapshotCapBytes,
           let latestSnapshotURL {
            // Atomic replacement keeps the previous valid snapshot if this
            // diagnostic write fails, while session identity prevents stale
            // data from being mistaken for this logger lifetime.
            try? encodedData.write(to: latestSnapshotURL, options: .atomic)
        }
        guard bytesWritten < capBytes,
              let data = encodedData,
              let newline = "\n".data(using: .utf8),
              let fileURL,
              bytesWritten + data.count + newline.count <= capBytes - reservedTailBytes else { return }
        var line = Data()
        line.append(data)
        line.append(newline)
        do {
            let handle = try FileHandle(forWritingTo: fileURL)
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
            try handle.close()
            bytesWritten += line.count
        } catch {
            // Diagnostics must never change loader behavior.
        }
    }
}

/// One bounded, read-only witness for the authenticated RangeLandform owner.
/// This is deliberately separate from the phase trace: it is written only
/// after the first successful render ACK, is scoped to the simulator
/// diagnostic validation mode, and never participates in admission or
/// material construction.
#if DEBUG && targetEnvironment(simulator)
private final class Native29LandformWitnessStore {
    static let shared = Native29LandformWitnessStore()

    private let lock = NSLock()
    private var hasWritten = false
    private let fileURL: URL?
    private let byteLimit = 8 * 1024

    private init() {
        fileURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("native29-landform-witness.json", isDirectory: false)
    }

    /// JSONSerialization raises an Objective-C exception for bridged Swift
    /// collection types such as ArraySlice, rather than returning Swift Error.
    /// Validate before calling it so a diagnostic payload can never terminate
    /// the render/ACK route.
    private static func encodedJSONObject(_ object: [String: Any]) -> Data? {
        guard JSONSerialization.isValidJSONObject(object) else { return nil }
        return try? JSONSerialization.data(withJSONObject: object,
                                           options: [.sortedKeys, .withoutEscapingSlashes])
    }

    /// The once bit advances only after an atomic write succeeds. A write
    /// failure therefore cannot make a later valid ACK look observed.
    @discardableResult
    func write(_ object: [String: Any]) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !hasWritten, let fileURL else { return false }

        guard let data = Self.encodedJSONObject(object) else { return false }
        if data.count > byteLimit {
            let overflow: [String: Any] = [
                "schema": "native29-landform-witness.v2",
                "status": "rejected-size",
                "error": "bounded-witness-encoded-size-exceeded",
                "encodedBytes": data.count,
                "byteLimit": byteLimit
            ]
            guard let fallback = Self.encodedJSONObject(overflow),
                  fallback.count <= byteLimit else { return false }
            do {
                try fallback.write(to: fileURL, options: .atomic)
                hasWritten = true
                return true
            } catch {
                return false
            }
        }
        do {
            try data.write(to: fileURL, options: .atomic)
            hasWritten = true
            return true
        } catch {
            return false
        }
    }
}
#endif
#endif

/// Hashable compact identity for a decoded turf record.  The previous string
/// key formatted three floating-point values for every candidate before the
/// frustum/density gates, which made Follow replans allocate millions of
/// temporary strings.  Bit patterns preserve the existing exact de-duplication
/// semantics without a provenance-sized per-record allocation.
private struct RangeTurfPointAdmissionKey: Hashable, Sendable {
    let streamID: String
    let sourcePointID: Int64
    let prototypeVariant: Int
    let xBits: UInt64
    let yBits: UInt64
    let zBits: UInt64

    init(streamID: String, record: RangeTurfRecord) {
        self.streamID = streamID
        self.sourcePointID = record.sourcePointID
        self.prototypeVariant = record.prototypeVariant
        self.xBits = record.positionRK.x.bitPattern
        self.yBits = record.positionRK.y.bitPattern
        self.zBits = record.positionRK.z.bitPattern
    }
}

private final class CombineLoadState<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Error>?
    private var cancellable: AnyCancellable?
    private var cancelled = false
    private var completed = false

    func installContinuation(_ continuation: CheckedContinuation<Value, Error>) {
        lock.lock()
        if cancelled {
            lock.unlock()
            continuation.resume(throwing: CancellationError())
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    func installCancellable(_ cancellable: AnyCancellable) {
        lock.lock()
        if cancelled {
            lock.unlock()
            cancellable.cancel()
            return
        }
        self.cancellable = cancellable
        lock.unlock()
    }

    func resolve(_ result: Result<Value, Error>) {
        lock.lock()
        guard !completed else { lock.unlock(); return }
        completed = true
        let continuation = self.continuation
        self.continuation = nil
        self.cancellable = nil
        lock.unlock()
        continuation?.resume(with: result)
    }

    func cancel() {
        lock.lock()
        guard !completed else { lock.unlock(); return }
        cancelled = true
        completed = true
        let continuation = self.continuation
        self.continuation = nil
        let cancellable = self.cancellable
        self.cancellable = nil
        lock.unlock()
        cancellable?.cancel()
        continuation?.resume(throwing: CancellationError())
    }
}

#if DEBUG
/// Values sampled by the opt-in runtime profiler.  `estimated*` fields come
/// from manifest declarations and batch accounting; they intentionally do not
/// pretend to be an OS or GPU memory query.
struct RangeDebugProfileSnapshot: Codable {
    let targetID: String
    let cameraID: String
    let qualityID: String
    let requestedFrameRate: Int
    let declaredResidentBudgetBytes: Int64
    let estimatedResidentBytes: Int64
    let residentResourceCount: Int
    let visibleBatchCount: Int
    let visibleInstanceCount: Int
    let visibleEstimatedGPUBytes: Int64
    let sceneGeneration: UInt64
    let transactionReady: Bool
}

private struct RangeDebugProfileSample: Codable {
    let monotonicNanoseconds: UInt64
    let elapsedSeconds: Double
    let callbackDeltaSeconds: Double
    let callbackGapSeconds: Double
    let phase: String
    let boundary: String?
    let thermalState: String
    let snapshot: RangeDebugProfileSnapshot
}

private struct RangeDebugProfileReceipt: Codable {
    let schemaVersion: String
    let status: String
    let startedAtUTC: String
    let endedAtUTC: String
    let sampleLimit: Int
    let warmupSeconds: Double
    let pauseGapSeconds: Double
    let sampleCount: Int
    let warmupSampleCount: Int
    let activeCallbackCount: Int
    let hitchCallbackCount: Int
    let invalidCallbackCount: Int
    let lifecycleInactiveCallbackCount: Int
    let resumeCallbackCount: Int
    let transitionCount: Int
    let callbackIntervalMeanSeconds: Double?
    let callbackIntervalP50Seconds: Double?
    let callbackIntervalP95Seconds: Double?
    let callbackCadenceP50Hz: Double?
    let targetIDs: [String]
    let qualityIDs: [String]
    let cameraIDs: [String]
    let samples: [RangeDebugProfileSample]
    let limits: [String]
}

/// Opt-in DEBUG-only profiler for the actual RealityKit update event stream.
/// It records callback cadence and runtime state; callback cadence is not a
/// renderer/GPU FPS measurement.  Enable with `--range-runtime-profile` and
/// retrieve the JSON from the app Documents directory after a graceful stop.
@MainActor
final class RangeDebugProfiler {
    struct Configuration {
        let enabled: Bool
        let outputURL: URL
        let warmupSeconds: Double
        let pauseGapSeconds: Double
        let sampleLimit: Int

        static func fromLaunchArguments() -> Configuration {
            let arguments = ProcessInfo.processInfo.arguments
            let enabled = arguments.contains("--range-runtime-profile")
            let outputArgument = arguments.first(where: { $0.hasPrefix("--range-runtime-profile-output=") })
                .map { String($0.dropFirst("--range-runtime-profile-output=".count)) }
                .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            let defaultDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            let defaultName = "range-runtime-profile-" + String(Int(Date().timeIntervalSince1970)) + ".json"
            let defaultURL = defaultDirectory.appendingPathComponent(defaultName, isDirectory: false)
            return Configuration(enabled: enabled,
                                 outputURL: outputArgument ?? defaultURL,
                                 warmupSeconds: 2.0,
                                 pauseGapSeconds: 0.25,
                                 sampleLimit: 1_800)
        }
    }

    private let configuration: Configuration
    private let snapshotProvider: () -> RangeDebugProfileSnapshot
    private var subscription: (any Cancellable)?
    private var samples: [RangeDebugProfileSample] = []
    private var activeIntervals: [Double] = []
    private var startedUptimeNanoseconds: UInt64?
    private var previousUptimeNanoseconds: UInt64?
    private var warmupUntilUptimeNanoseconds: UInt64?
    private var previousSnapshot: RangeDebugProfileSnapshot?
    private var lifecycleInactive = false
    private var resumePending = false
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var startedAt = Date()
    private var stopped = false
    private var warmupCount = 0
    private var activeCount = 0
    private var hitchCount = 0
    private var invalidCount = 0
    private var lifecycleInactiveCount = 0
    private var resumeCount = 0
    private var transitionCount = 0

    init(configuration: Configuration,
         snapshotProvider: @escaping () -> RangeDebugProfileSnapshot) {
        self.configuration = configuration
        self.snapshotProvider = snapshotProvider
    }

    func start(on view: ARView) {
        guard configuration.enabled, subscription == nil, !stopped else { return }
        startedAt = Date()
        let start = DispatchTime.now().uptimeNanoseconds
        startedUptimeNanoseconds = start
        previousUptimeNanoseconds = start
        warmupUntilUptimeNanoseconds = start + UInt64(configuration.warmupSeconds * 1_000_000_000.0)
        lifecycleInactive = UIApplication.shared.applicationState != .active
        resumePending = lifecycleInactive
        installLifecycleObservers()
        subscription = view.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            self?.record(deltaTime: event.deltaTime)
        }
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        subscription?.cancel()
        subscription = nil
        lifecycleObservers.forEach { NotificationCenter.default.removeObserver($0) }
        lifecycleObservers.removeAll()
        exportReceipt()
    }

    deinit {
        // The main-actor dismantle path calls stop() to export its receipt.
        // Deinit only releases resources and must not call actor methods.
        subscription?.cancel()
        lifecycleObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    private func installLifecycleObservers() {
        let center = NotificationCenter.default
        lifecycleObservers.append(center.addObserver(forName: UIApplication.willResignActiveNotification,
                                                     object: nil,
                                                     queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.lifecycleInactive = true
                self?.resumePending = false
            }
        })
        lifecycleObservers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                                     object: nil,
                                                     queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.lifecycleInactive = true
                self?.resumePending = false
            }
        })
        lifecycleObservers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification,
                                                     object: nil,
                                                     queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.lifecycleInactive = false
                self?.resumePending = true
            }
        })
        lifecycleObservers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                                     object: nil,
                                                     queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.lifecycleInactive = false
                self?.resumePending = true
            }
        })
    }

    private func record(deltaTime: TimeInterval) {
        guard !stopped, let startedUptimeNanoseconds else { return }
        let now = DispatchTime.now().uptimeNanoseconds
        let elapsed = Double(now - startedUptimeNanoseconds) / 1_000_000_000.0
        let previous = previousUptimeNanoseconds ?? now
        previousUptimeNanoseconds = now
        let callbackGap = Double(now - previous) / 1_000_000_000.0
        let snapshot = snapshotProvider()
        var boundary: String?
        if let previousSnapshot {
            var changes: [String] = []
            if previousSnapshot.targetID != snapshot.targetID { changes.append("target") }
            if previousSnapshot.cameraID != snapshot.cameraID { changes.append("camera") }
            if previousSnapshot.qualityID != snapshot.qualityID { changes.append("profile") }
            if previousSnapshot.transactionReady != snapshot.transactionReady { changes.append("readiness") }
            if !changes.isEmpty {
                transitionCount += 1
                boundary = changes.joined(separator: "+")
                warmupUntilUptimeNanoseconds = now + UInt64(configuration.warmupSeconds * 1_000_000_000.0)
            }
        }
        previousSnapshot = snapshot
        let warmup = now < (warmupUntilUptimeNanoseconds ?? now)
        let finiteDelta = deltaTime.isFinite ? deltaTime : .nan
        let decision = RangeRuntimeProfileSampler.classify(
            deltaTime: finiteDelta,
            callbackGap: callbackGap,
            warmup: warmup,
            lifecycleInactive: lifecycleInactive,
            resumePending: resumePending,
            gapThresholdSeconds: configuration.pauseGapSeconds)
        if warmup { warmupCount += 1 }
        switch decision.phase {
        case .hitch:
            hitchCount += 1
        case .invalid:
            invalidCount += 1
        case .inactive:
            lifecycleInactiveCount += 1
        case .resume:
            resumeCount += 1
            resumePending = false
        case .warmup, .active:
            break
        }
        if decision.includeInCadence, let cadenceInterval = decision.cadenceIntervalSeconds {
            activeCount += 1
            // Aggregate the measured monotonic callback interval. Keep the
            // SceneEvents.Update delta in the sample for simulation-step
            // diagnostics; it can remain nominal during a foreground hitch.
            activeIntervals.append(cadenceInterval)
            if activeIntervals.count > configuration.sampleLimit {
                activeIntervals.removeFirst(activeIntervals.count - configuration.sampleLimit)
            }
        }
        let sample = RangeDebugProfileSample(
            monotonicNanoseconds: now,
            elapsedSeconds: elapsed,
            callbackDeltaSeconds: finiteDelta,
            callbackGapSeconds: callbackGap,
            phase: decision.phase.rawValue,
            boundary: boundary,
            thermalState: Self.thermalStateName,
            snapshot: snapshot)
        samples.append(sample)
        if samples.count > configuration.sampleLimit {
            samples.removeFirst(samples.count - configuration.sampleLimit)
        }
    }

    private func exportReceipt() {
        let sorted = activeIntervals.sorted()
        let mean = sorted.isEmpty ? nil : sorted.reduce(0, +) / Double(sorted.count)
        let p50 = percentile(sorted, 0.50)
        let p95 = percentile(sorted, 0.95)
        let cadence = p50.flatMap { $0 > 0 ? 1.0 / $0 : nil }
        let receipt = RangeDebugProfileReceipt(
            schemaVersion: "range-runtime-profile.v1",
            status: activeCount > 0 ? "completed-callback-samples" : "no-active-callback-samples",
            startedAtUTC: Self.iso8601.string(from: startedAt),
            endedAtUTC: Self.iso8601.string(from: Date()),
            sampleLimit: configuration.sampleLimit,
            warmupSeconds: configuration.warmupSeconds,
            pauseGapSeconds: configuration.pauseGapSeconds,
            sampleCount: samples.count,
            warmupSampleCount: warmupCount,
            activeCallbackCount: activeCount,
            hitchCallbackCount: hitchCount,
            invalidCallbackCount: invalidCount,
            lifecycleInactiveCallbackCount: lifecycleInactiveCount,
            resumeCallbackCount: resumeCount,
            transitionCount: transitionCount,
            callbackIntervalMeanSeconds: mean,
            callbackIntervalP50Seconds: p50,
            callbackIntervalP95Seconds: p95,
            callbackCadenceP50Hz: cadence,
            targetIDs: RangeCanonicalWire.utf8Sorted(Array(Set(samples.map { $0.snapshot.targetID }))),
            qualityIDs: RangeCanonicalWire.utf8Sorted(Array(Set(samples.map { $0.snapshot.qualityID }))),
            cameraIDs: RangeCanonicalWire.utf8Sorted(Array(Set(samples.map { $0.snapshot.cameraID }))),
            samples: samples,
            limits: [
                "SceneEvents.Update callback cadence only; not GPU/renderer FPS.",
                "Resident and visible geometry bytes are declared/estimated values, not OS memory telemetry.",
                "Only explicit lifecycle inactive/resume samples are excluded; foreground hitches remain measured in cadence statistics.",
                "Warmup resets on target, camera, profile, and readiness transitions; boundaries are retained on samples.",
                "Use Instruments Metal System Trace, Game Performance, and Memory Graph for GPU/frame/memory proof."
            ])
        do {
            let data = try JSONEncoder().encode(receipt)
            try FileManager.default.createDirectory(at: configuration.outputURL.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            try data.write(to: configuration.outputURL, options: .atomic)
        } catch {
            // DEBUG-only tool: an export failure is visible in the debug log,
            // never converted into a product status or a performance pass.
            print("RangeDebugProfiler export failed: \(error)")
        }
    }

    private func percentile(_ sorted: [Double], _ fraction: Double) -> Double? {
        guard !sorted.isEmpty else { return nil }
        let index = min(sorted.count - 1, max(0, Int(Double(sorted.count - 1) * fraction)))
        return sorted[index]
    }

    private static let iso8601: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static var thermalStateName: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }
}
#endif

/// The immutable source-derived inputs used to construct one live tree-leaf
/// material. A variant is made by constructing a new CustomMaterial from
/// this PhysicallyBasedMaterial base; it never clones a CustomMaterial and
/// mutates its uniform storage. The base retains the imported
/// TextureResource handles, so bucket variants do not duplicate image data.
private struct RangeTreeLeafMaterialFactory {
    let base: PhysicallyBasedMaterial
    let materialID: String
    let uvIndex: Int
    let uvScale: SIMD2<Float>
    let uvOffset: SIMD2<Float>
    let uvRotationRadians: Float
    let hasNormalTexture: Bool
    let hasRoughnessTexture: Bool
    let hasMetallicTexture: Bool
    let hasOpacityTexture: Bool
    let hasEmissiveTexture: Bool

    @available(iOS 26.0, *)
    @MainActor
    func make(sourceRandom: Float) throws -> CustomMaterial {
        try RangeGrassMaterialRuntime.makeLiveLeafMaterial(
            from: base,
            sourceRandom: sourceRandom,
            materialID: materialID,
            uvIndex: uvIndex,
            uvScale: uvScale,
            uvOffset: uvOffset,
            uvRotationRadians: uvRotationRadians,
            hasNormalTexture: hasNormalTexture,
            hasRoughnessTexture: hasRoughnessTexture,
            hasMetallicTexture: hasMetallicTexture,
            hasOpacityTexture: hasOpacityTexture,
            hasEmissiveTexture: hasEmissiveTexture)
    }
}

/// Immutable slot identity attached to every rebound ModelEntity.  Entity
/// cloning preserves components, so the later per-instance material variant
/// path can use the authenticated manifest binding even when RealityKit has
/// omitted or replaced Material.name.
struct RangeCanonicalMaterialSlotIdentityComponent: Component {
    let table: RangeCanonicalMaterialSlotIdentityTable
}

private enum RangeTreeLeafVariantInstallationFailure: Error, CustomStringConvertible {
    case invalidSourceRandom
    case variantUnavailable
    case missingIdentity(resourceID: String)
    case missingBindingSignature(resourceID: String)
    case identityMismatch(resourceID: String, expectedBindingSignature: String, actualResourceID: String, actualBindingSignature: String)
    case materialCountMismatch(resourceID: String, expected: Int, actual: Int)
    case variantSetMismatch(expected: Set<String>, actual: Set<String>)
    case missingMaterialIdentity(index: Int)
    case materialNotCustom(materialID: String, index: Int)
    case unqualifiedVariantMaterial(materialID: String)
    case factoryFailure(materialID: String, detail: String)
    case incompleteCoverage(expected: Set<String>, found: Set<String>)

    private func sorted(_ values: Set<String>) -> String {
        RangeCanonicalWire.utf8Sorted(Array(values)).joined(separator: ",")
    }

    var description: String {
        switch self {
        case .invalidSourceRandom:
            return "source-random-invalid"
        case .variantUnavailable:
            return "source-random-variant-unavailable"
        case .missingIdentity(let resourceID):
            return "canonical-slot-identity-missing:\(resourceID)"
        case .missingBindingSignature(let resourceID):
            return "canonical-slot-binding-signature-missing:\(resourceID)"
        case let .identityMismatch(resourceID, _, actualResourceID, _):
            if resourceID == actualResourceID {
                return "canonical-slot-identity-binding-signature-mismatch:resource=\(resourceID)"
            }
            return "canonical-slot-identity-resource-mismatch:expected=\(resourceID):actual=\(actualResourceID)"
        case let .materialCountMismatch(resourceID, expected, actual):
            return "canonical-slot-count-mismatch:\(resourceID):expected=\(expected):actual=\(actual)"
        case let .variantSetMismatch(expected, actual):
            return "canonical-variant-set-mismatch:expected=\(sorted(expected)):actual=\(sorted(actual))"
        case .missingMaterialIdentity(let index):
            return "canonical-slot-material-missing:\(index)"
        case let .materialNotCustom(materialID, index):
            return "canonical-variant-material-type:\(materialID):slot=\(index)"
        case .unqualifiedVariantMaterial(let materialID):
            return "canonical-variant-contract:\(materialID)"
        case let .factoryFailure(materialID, detail):
            return "canonical-variant-factory:\(materialID):\(detail)"
        case let .incompleteCoverage(expected, found):
            return "canonical-variant-coverage:expected=\(sorted(expected)):found=\(sorted(found))"
        }
    }
}

/// A material binding is part of a model template's identity even when the
/// imported mesh bytes are shared.  Profile/distance aliases intentionally
/// reuse a resourceID while changing slot maps, custom recipes, or the bytes
/// behind a stable logical map ID.  Keep this identity deterministic and
/// include resource content/decode semantics so a stale template can never be
/// selected merely because its mesh resource is the same.
private func rangeEffectiveMaterialBindingSignature(
    bindings: [String: String],
    materialsByID: [String: RangeBakedMaterial],
    resourcesByID: [String: RangeBakedResource],
    modelResourceID: String,
    preparedSourceImageGrade: [String: RangeResolvedSourceImageGrade],
    preparedSourceNormalMap: [String: RangeResolvedSourceNormalMap],
    preparedSourceFourImagePBR: [String: RangeResolvedSourceFourImagePBR],
    preparedMulchLinearDiagnostic: [String: RangeResolvedMulchLinearDiagnostic],
    preparedSourceBunker: [String: RangeResolvedSourceBunkerMaterial],
    preparedSourceFloor: [String: RangeResolvedSourceFloorVariant],
    sourceDefaultAuthorityIdentity: String? = nil) -> String {
    let context = Native29MaterialBindingSignatureContext(
        materialsByID: materialsByID,
        resourcesByID: resourcesByID,
        preparedSourceImageGrade: preparedSourceImageGrade,
        preparedSourceNormalMap: preparedSourceNormalMap,
        preparedSourceFourImagePBR: preparedSourceFourImagePBR,
        preparedMulchLinearDiagnostic: preparedMulchLinearDiagnostic,
        preparedSourceBunker: preparedSourceBunker,
        preparedSourceFloor: preparedSourceFloor)
    let baseSignature = context.uncachedBaseSignature(
        bindings: bindings,
        modelResourceID: modelResourceID)
    return Native29MaterialBindingSignatureComposition.applyCurrentAuthorityFence(
        baseSignature: baseSignature,
        bindings: bindings,
        preparedAuthorityIdentity: sourceDefaultAuthorityIdentity)
}

/// The twin-sun role resolver can run while the shared loader is detached.
/// Keep its lookup-side signature on the same actual normal transport variant
/// as the loader-owned store, including an authenticated profile override.
private func rangeEffectiveMaterialBindingSignatureWithNormalTransport(
    bindings: [String: String],
    materialsByID: [String: RangeBakedMaterial],
    resourcesByID: [String: RangeBakedResource],
    modelResourceID: String,
    usedSlots: Set<String>? = nil,
    preparedSourceImageGrade: [String: RangeResolvedSourceImageGrade],
    preparedSourceNormalMap: [String: RangeResolvedSourceNormalMap],
    preparedSourceFourImagePBR: [String: RangeResolvedSourceFourImagePBR],
    preparedMulchLinearDiagnostic: [String: RangeResolvedMulchLinearDiagnostic],
    preparedSourceBunker: [String: RangeResolvedSourceBunkerMaterial],
    preparedSourceFloor: [String: RangeResolvedSourceFloorVariant],
    sourceDefaultAuthorityIdentity: String? = nil,
    forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy? = nil
) -> String {
    let baseSignature = rangeEffectiveMaterialBindingSignature(
        bindings: bindings,
        materialsByID: materialsByID,
        resourcesByID: resourcesByID,
        modelResourceID: modelResourceID,
        preparedSourceImageGrade: preparedSourceImageGrade,
        preparedSourceNormalMap: preparedSourceNormalMap,
        preparedSourceFourImagePBR: preparedSourceFourImagePBR,
        preparedMulchLinearDiagnostic: preparedMulchLinearDiagnostic,
        preparedSourceBunker: preparedSourceBunker,
        preparedSourceFloor: preparedSourceFloor,
        sourceDefaultAuthorityIdentity: sourceDefaultAuthorityIdentity)
    let profileOverrideMaterialIDs: Set<String>
    if forestShadowPolicy?.enabled == true {
        profileOverrideMaterialIDs = Set(materialsByID.values.compactMap { material in
            guard forestShadowPolicy?.selectedPackedResourceID != nil,
                  forestShadowPolicy?.qualifies(materialID: material.id) == true else { return nil }
            return material.id
        })
    } else {
        profileOverrideMaterialIDs = []
    }
    let shaderIdentityBySlot = Native29FloorNumericTransportPolicy.shaderIdentities(
        bindings: bindings,
        materialsByID: materialsByID,
        usedSlots: usedSlots,
        forestShadowProfileOverrideMaterialIDs: profileOverrideMaterialIDs)
    return Native29FloorNumericTransportPolicy.variantKey(
        baseSignature: baseSignature,
        shaderIdentityBySlot: shaderIdentityBySlot)
}

/// Resolve a source-preserving partition child without borrowing the
/// parent's complete material table. Typed children carry imported slot/name
/// keys and used-slot IDs from the independent Source fragment. When a role
/// proof is present, those IDs must be covered by the validated parent
/// used-slot map before the child can participate in field admission.
private func rangePartitionedChildBindings(
    _ child: RangeBakedPartitionedChild,
    prototypeID: String,
    manifest: RangeBakedAssetManifest,
    parentBindings: [String: String],
    verifiedChildPartitionSelection: Bool
) -> [String: String]? {
    // A mixed optimized partition cannot infer importer slots from a copied
    // parent table. The independent Source appendix/catalog must carry both
    // the exact used-slot set and imported-name mapping for every child.
    guard verifiedChildPartitionSelection,
          child.usedSlotIDs != nil,
          child.materialBindingsByImportedKey != nil else {
        return nil
    }
    guard let bindings = child.resolvedMaterialBindings(parentBindings: parentBindings) else {
        return nil
    }
    if let usedSlotIDs = child.usedSlotIDs {
        guard let selection = manifest.roleScopedShadowSelection,
              let roleProof = selection.roleProof,
              let parentSlots = roleProof.usedSlotIDsByPrototype[prototypeID],
              Set(usedSlotIDs).isSubset(of: Set(parentSlots)),
              usedSlotIDs.allSatisfy({ slot in
                  guard let parentMaterial = parentBindings["slot\(slot)"] ?? parentBindings[String(slot)] else { return false }
                  return bindings.values.contains(parentMaterial)
              }) else {
            return nil
        }
    }
    return bindings
}

/// Bundle-backed loader used by the shipping range scene.  The generated
/// package contains USDZ/model resources and role-specific texture resources;
/// this loader deliberately validates the package-relative path before doing
/// any RealityKit work.  Meshbin resources remain explicit diagnostics until
/// the Mac build supplies their USDZ counterparts, rather than being silently
/// interpreted as a different format.
struct RangeForestShadowProfileBinding: Equatable, Sendable {
    let profileID: String
    let packedResourceID: String
    let boundsNativeXY: [Double]
    let dimensions: [Int]
    let materialIDs: Set<String>

    var isValid: Bool {
        !profileID.isEmpty && !packedResourceID.isEmpty && !materialIDs.isEmpty &&
            boundsNativeXY.count == 4 && boundsNativeXY.allSatisfy(\.isFinite) &&
            boundsNativeXY[2] > boundsNativeXY[0] && boundsNativeXY[3] > boundsNativeXY[1] &&
            dimensions.count == 2 && dimensions.allSatisfy { $0 > 0 }
    }
}

/// Immutable field decision carried by one residency/render token.  The
/// loader owns reusable detached variants, but it is not the authority for
/// what UIKit is currently presenting; that authority is this token snapshot.
private struct RangeForestShadowRenderPolicy: Equatable, Sendable {
    let token: UInt64
    let profileID: String?
    let enabled: Bool
    let fieldConsumerReady: Bool
    let packedResourceIDs: [String]
    let effectiveBindingSignature: String
    let proofSignature: String
}

@MainActor
final class RangeBundleAssetLoader: RangeAssetLoading {
    private let root: URL
    private let manifest: RangeBakedAssetManifest
    private let sourceImageGradeBindings: Result<[String: RangeResolvedSourceImageGrade], Error>
    var preparedSourceImageGradeBindings: [String: RangeResolvedSourceImageGrade] {
        (try? sourceImageGradeBindings.get()) ?? [:]
    }
    private let sourceNormalMapBindings: Result<[String: RangeResolvedSourceNormalMap], Error>
    var preparedSourceNormalMapBindings: [String: RangeResolvedSourceNormalMap] {
        (try? sourceNormalMapBindings.get()) ?? [:]
    }
    private let mulchLinearDiagnosticBindings: Result<[String: RangeResolvedMulchLinearDiagnostic], Error>
    var preparedMulchLinearDiagnosticBindings: [String: RangeResolvedMulchLinearDiagnostic] {
        (try? mulchLinearDiagnosticBindings.get()) ?? [:]
    }
    private let sourceFourImagePBRBindings: Result<[String: RangeResolvedSourceFourImagePBR], Error>
    var preparedSourceFourImagePBRBindings: [String: RangeResolvedSourceFourImagePBR] {
        (try? sourceFourImagePBRBindings.get()) ?? [:]
    }
    private let sourceRampWeightBinding: Result<RangeResolvedSourceRampWeightCohort?, Error>
    private let sourceRampWeightDeclaredMaterialIDs: Set<String>
    private var preparedSourceRampWeightCohort: RangeResolvedSourceRampWeightCohort? {
        (try? sourceRampWeightBinding.get()) ?? nil
    }
    private var sourceRampWeightPreparation = RangeSourceRampWeightPreparation()
    private var sourceRampWeightTasks: [RangeSourceRampWeightPreparation.Ticket: Task<[String: CustomMaterial], Error>] = [:]
    private var sourceRampWeightBatch: (ticket: RangeSourceRampWeightPreparation.Ticket, materials: [String: CustomMaterial])?
    private var sourceRampWeightEpochs: [String: UInt64] = [:]
    private var sourceRampWeightNextLoadToken: UInt64 = 0
    private var sourceRampWeightLoadAcquisitions: [UInt64: String] = [:]
    private let sourceBunkerBindings: Result<[String: RangeResolvedSourceBunkerMaterial], Error>
    private let sourceBunkerDeclaredMaterialIDs: Set<String>
    var preparedSourceBunkerBindings: [String: RangeResolvedSourceBunkerMaterial] {
        (try? sourceBunkerBindings.get()) ?? [:]
    }
    private var sourceBunkerPreparation = RangeSourceBunkerPreparation()
    private var sourceBunkerMaterialTasks: [RangeSourceBunkerPreparation.Ticket: Task<CustomMaterial, Error>] = [:]
    private var sourceBunkerMaterials: [String: (ticket: RangeSourceBunkerPreparation.Ticket, material: CustomMaterial)] = [:]
    private var sourceBunkerResourceEpochs: [String: UInt64] = [:]
    private var sourceBunkerNextLoadToken: UInt64 = 0
    // Provisional acquisitions belong to load continuations until they return.
    // Cancellation retires those exact acquisitions, never a newer same-ID load.
    private var sourceBunkerLoadAcquisitions: [UInt64: String] = [:]
    private var sourceBunkerMeshTasks: [String: (epoch: UInt64, task: Task<RangeSourceBunkerMeshObservation, Error>)] = [:]
    /// The manifest material table is immutable for one loader. Keep this
    /// exact value projection separate from live suffix state so the base
    /// formatter memo cannot capture authority, forest, shader, permit,
    /// residency, or publication decisions.
    private let materialBindingSignatureMaterialsByID: [String: RangeBakedMaterial]
    private let resources: [String: RangeBakedResource]
    private var materialBindingSignatureMemo: Native29MaterialBindingSignatureMemo?
    private let effectiveResourceCosts: RangeEffectiveResourceCostMap
    private var native29DiagnosticPermit: Native29DiagnosticPermit?
    /// New authenticated Native29 TextureResource creation is serialized to
    /// keep decode/mip/upload peaks from overlapping. Cache hits and shared
    /// in-flight tasks return before this gate is reached.
    private let native29TextureCreationPermit = RangeNativeTextureCreationPermit()
#if DEBUG
    private var sourceDefaultDiagnosticAuthority: Native29SourceDefaultDiagnosticAuthority?
    private var sourceDefaultDiagnosticLifecycle = Native29SourceDefaultDiagnosticLifecycle()
    private let native29LoadingTrace = Native29LoadingTrace.shared
    private var native29FirstSceneTraceRecorded = false
    private var native29MemoryLoadOrdinal: UInt64 = 0
    private var native29MemorySampledLargeResourceIDs = Set<String>()
#endif
    private var rawCameraSkyBinding: RangeAuthenticatedRawCameraSkyBinding?
    private let ceilingResourceAdmission: RangeSourceRampWeightLoadAdmission
    private let sourceFloorAdmission: RangeSourceFloorLoadAdmission
    private var preparedSourceFloorFamily: RangeResolvedSourceFloorFamily? { try? sourceFloorAdmission.prepared.get() }
    var preparedSourceFloorBindings: [String: RangeResolvedSourceFloorVariant] {
        Dictionary(uniqueKeysWithValues: (preparedSourceFloorFamily?.variants ?? []).map { ($0.modelResource.id, $0) })
    }
    private var sourceFloorPreparation = RangeSourceFloorPreparation()
    private var sourceFloorMaterials: [String:(ticket:RangeSourceFloorPreparation.Ticket, materials:[CustomMaterial])] = [:]
    private var sourceFloorTasks: [RangeSourceFloorPreparation.Ticket:Task<[CustomMaterial],Error>] = [:]
    private var sourceFloorMeshTasks: [String:(epoch:UInt64, task:Task<RangeSourceFloorMeshObservation,Error>)] = [:]
    private var sourceFloorEpochs: [String:UInt64] = [:]
    private var sourceFloorNextLoadToken: UInt64 = 0
    private var sourceFloorLoadAcquisitions: [UInt64:String] = [:]
    private let porchAdmission: RangePorchLoadAdmission
    private var porchLoadGeneration = RangePorchLoadGeneration()
    private var preparedPorchCohort: RangeResolvedPorchCohort? { try? porchAdmission.prepared.get() }
    private var loadedIDs = Set<String>()
    /// Raw imported entities are retained as the immutable geometry/material
    /// source.  `models` contains the default bound variant for legacy callers;
    /// profile aliases are materialized in `modelVariants` without mutating a
    /// shared entity that another LOD may still be using.
    private var rawModels: [String: Entity] = [:]
    private var models: [String: Entity] = [:]
    private var modelVariants: [String: [String: Entity]] = [:]
    private var grassTeeRawModelGenerations: [String: UInt64] = [:]
    private var grassTeeNativeImportCache = RangeGrassTeeNativeImportMemo<Bool>()
    private struct WaterUV1LoadRecord {
        enum State: Equatable {
            case preparing
            case acquired
            case canceled
        }

        let resourceID: String
        let ticket: RangeWaterUV1Preparation.Ticket
        let waiterID: UInt64
        var state: State
    }
    /// Eligible coastal-water models retain their imported Entity as the raw
    /// source. This cache owns one explicit UV1 carrier per resource/source
    /// identity and is applied only to detached material variants.
    private var waterUV1Preparation = RangeWaterUV1Preparation()
    // Keep this erased in the iOS 17 loader so the unavailable LowLevelMesh
    // carrier never becomes an unguarded stored-property type. Every access
    // is inside an iOS 18 availability branch and casts back to the retained
    // native carrier.
    private var waterUV1PreparedMeshes: [RangeWaterUV1Preparation.Ticket: AnyObject] = [:]
    private var waterUV1PreparationTasks: [RangeWaterUV1Preparation.Ticket: Task<AnyObject, Error>] = [:]
    private var waterUV1LoadRecords: [UInt64: WaterUV1LoadRecord] = [:]
    private var waterUV1NextLoadToken: UInt64 = 0
    /// Per-owner opaque caster clones deliberately keep geometry and slot
    /// count while replacing every imported material with a constant opaque
    /// PBR surface. They are used only after the Source proof and owner role
    /// gate pass; visible owners continue using `modelVariants`.
    private var shadowOnlyCasterVariants: [String: Entity] = [:]
    /// Exact decoded inputs used by each detached material variant.  Geometry
    /// may be shared, but a retired map must invalidate only variants that
    /// consumed that map; unrelated profile aliases remain usable.
    private var modelVariantDependencies: [String: [String: Set<String>]] = [:]
    private var textures: [String: TextureResource] = [:]
#if DEBUG
    private var sourceBaselineTexturePilotData: Data?
    private var sourceBaselineOriginalTextureEvidence: [String: Any]?
    var onSourceBaselineTexturePilotEvidence: (([String: Any]) -> Void)?
#endif
    /// Texture handles are still addressed by logical manifest ID at every
    /// material boundary. Equal, fully-qualified decode identities share one
    /// underlying handle and are retired only after every logical lease ends.
    private var decodedTexturesByKey: [RangeTextureContentKey: TextureResource] = [:]
    private var textureLoadTasks: [RangeTextureContentKey: Task<TextureResource, Error>] = [:]
    /// Unique waiter tokens, rather than logical IDs, are the lifecycle
    /// identity for one key generation. Two requests for the same logical ID
    /// must be independently cancellable; a stale continuation must never
    /// remove a newer request merely because their IDs match.
    private var textureDecodeLifecycle = RangeTextureDecodeLifecycle<RangeTextureContentKey>()
    /// Each logical load continuation gets a token. `cancel(resourceID:)`
    /// invalidates every token for that ID, including same-ID callers that
    /// are awaiting one aliased decode; a late continuation therefore cannot
    /// commit a lease after its coordinator transaction was canceled.
    private var textureLoadRequestTokens: [String: Set<UInt64>] = [:]
    private var nextTextureLoadRequestToken: UInt64 = 0
    private var textureLeaseBook = RangeTextureStorageLeaseBook()
    private var environments: [String: EnvironmentResource] = [:]
#if DEBUG && targetEnvironment(simulator)
    /// Evidence from the exact typed Source World EnvironmentResource
    /// constructor. It is retained only while the corresponding environment
    /// lease is resident and is read by the transaction-bound ACK witness.
    private var native29SourceWorldEvidence: [String: [String: Any]] = [:]
#endif
    private var sourceRoleQualificationCatalogs: [String: RangeSourceRoleQualificationCatalog] = [:]
    /// Child substitutions are disabled until the exact immutable catalog and
    /// typed partition digest for this manifest have been verified.  This is a
    /// runtime gate, never inferred from child self-claims or parent metadata.
    private(set) var verifiedChildPartitionSelection = false
    private var scalarFields: [String: RangeGrassScalarField] = [:]
    private var turfStreams: [String: RangeTurfSpatialStream] = [:]
    private var turfBlockCaches: [String: RangeTurfSpatialBlockCache] = [:]
    private var turfOperationStreams: [String: RangeTurfOperationStream] = [:]
    private var grassFieldAtlases: [String: TextureResource] = [:]
    private var grassFieldAtlasLayouts: [String: RangeGrassAtlasLayout] = [:]
    private var grassCompatibilityAtlases: [String: TextureResource] = [:]
    /// Decoded qualification bytes are immutable for one verified resource
    /// lease. The SHA key prevents a changed manifest/resource identity from
    /// reusing an old catalog, while avoiding an 8 MB file hash on every
    /// camera tick after the coordinator has already verified the lease.
    private var sourceRoleQualificationCatalogVerifiedSHA256: [String: String] = [:]
    /// IDs proven to be bound into the mutable forest receiver floor shader.
    /// Material residency alone is deliberately insufficient for twin-sun
    /// admission because the compatibility floor path may be active.
    private var boundForestShadowResourceIDs = Set<String>()
    /// Per-effective-material proof for the currently enabled field policy.
    /// Resource residency is shared, but every model/signature that can
    /// receive the field must have successfully constructed its enabled
    /// CustomMaterial before the twin-sun transaction can commit.
    private var boundForestShadowVariantKeys = Set<String>()
    private var expectedForestShadowVariantKeys = Set<String>()
    /// Exact enabled-consumer proof retained with each detached material
    /// variant. Residency and a disabled variant cannot prove a later field
    /// activation; the policy bit is part of this proof key.
    private var forestShadowVariantProof: [String: Set<String>] = [:]
    /// The aggregate proof above is useful for lease retirement, but it must
    /// not let one successful receiver slot stand in for another slot that
    /// happens to use the same packed texture. Keep the exact used-slot proof
    /// alongside every enabled detached variant.
    private var forestShadowVariantSlotProof: [String: [String: Set<String>]] = [:]
    /// Set only while one detached material variant is being constructed.
    /// `boundForestShadowResourceIDs` is an aggregate retirement/diagnostic
    /// index and must never be used to manufacture proof for a new variant:
    /// doing so lets an unrelated model's successful field binding admit a
    /// model whose own receiver slot never got an enabled material handle.
    private var activeForestShadowVariantProof: Set<String>?
    private var activeForestShadowVariantSlotProof: [String: Set<String>]?
    private var activeForestShadowSlotKey: String?
    private(set) var forestShadowProfileID: String?
    private(set) var forestShadowProfileBinding: RangeForestShadowProfileBinding?
    /// One committed transaction controls both the mutable forest-field
    /// multiplier and the Apple6 twin-sun caster split.  Keep this disabled
    /// while a field is merely staged/resident so the source fallback cannot
    /// be darkened before its corresponding shadow policy is live.
    private(set) var forestShadowConsumerEnabled = false
    private var boundMaterialSignatures: [String: String] = [:]
    /// Source-qualified leaf factories are keyed by material identity. The
    /// resource map lets release(resourceID:) drop factories whose imported
    /// texture handles are no longer leased.
    private var treeLeafMaterialFactories: [String: RangeTreeLeafMaterialFactory] = [:]
    private var treeLeafFactoryMaterialIDsByResource: [String: Set<String>] = [:]
    private var treeLeafFactoryResourcesByMaterialID: [String: Set<String>] = [:]
    private var treeLeafFactoryGenerations: [String: UInt64] = [:]
    /// CustomMaterial is iOS 26+, so keep this cache explicitly availability
    /// scoped. Entries are immutable after insertion and shared by every
    /// instance in the same source bucket.
    private var treeLeafVariantCache: [String: CustomMaterial] = [:]
    // Legacy lifecycle cleanup index retained for previously staged imported
    // models. Canonical slot identity now lives in the clone-retained
    // RangeCanonicalMaterialSlotIdentityComponent below.
    private var sourceMaterialKeys: [ObjectIdentifier: [String]] = [:]
    private var leases: [String: Int] = [:]
    private var cancelRequests: [String: () -> Void] = [:]
    /// One immutable, per-loader projection of the complete Tee authority.
    /// The constructor validates it once; cache/variant gates use its O(1)
    /// membership result and retain the fresh material constructor checks.
    private let grassTeeAuthorityContext: RangeGrassTeeLiveAuthorityContext

    var sourceDefaultDiagnosticAuthorityIdentity: String? {
#if DEBUG
        sourceDefaultDiagnosticLifecycle.currentAuthorityIdentity
#else
        nil
#endif
    }

    init(root: URL, manifest: RangeBakedAssetManifest, sourceImageGradeAuthority: RangeSourceImageGradeAuthority? = nil,
         sourceNormalMapAuthority: RangeSourceNormalMapAuthority? = nil,
         sourceFourImagePBRAuthority: RangeSourceFourImagePBRAuthority? = nil,
         mulchLinearDiagnosticAuthority: RangeMulchLinearDiagnosticAuthority? = nil,
         sourceBunkerAuthority: RangeSourceBunkerAuthority? = nil,
         sourceRampWeightAuthority: RangeSourceRampWeightAuthority? = nil,
         porchAuthority: RangePorchDiagnosticAuthority? = nil,
         sourceFloorAuthority: RangeSourceFloorDiagnosticAuthority? = nil,
         effectiveResourceCosts: RangeEffectiveResourceCostMap = .empty,
         rawCameraSkyBinding: RangeAuthenticatedRawCameraSkyBinding? = nil) {
        self.root = root
        self.manifest = manifest
        self.effectiveResourceCosts = effectiveResourceCosts
        self.rawCameraSkyBinding = rawCameraSkyBinding
        self.grassTeeAuthorityContext = RangeGrassTeeLiveAuthorityContext(manifest: manifest)
        self.sourceFloorAdmission = RangeSourceFloorLoadAdmission(manifest: manifest, authority: sourceFloorAuthority)
        self.porchAdmission = RangePorchLoadAdmission(manifest: manifest, authority: porchAuthority)
        self.sourceImageGradeBindings = Result {
            guard manifest.materials.contains(where: { $0.sourceImageGrade != nil }) else { return [:] }
            guard let authority = sourceImageGradeAuthority else { throw RangeSourceImageGradeError.missingAuthority }
            return try authority.prepare(manifest: manifest)
        }
        self.sourceNormalMapBindings = Result {
            guard manifest.materials.contains(where: {
                $0.sourceNormalMap != nil || $0.shaderRecipeID == RangeSourceNormalMapContract.recipeID
            }) else { return [:] }
            guard let authority = sourceNormalMapAuthority else { throw RangeSourceNormalMapError.missingAuthority }
            return try authority.prepare(manifest: manifest)
        }
        self.mulchLinearDiagnosticBindings = Result {
            guard manifest.materials.contains(where: {
                $0.mulchLinearDiagnostic != nil || $0.shaderRecipeID == RangeMulchLinearDiagnosticContract.recipeID
            }) else { return [:] }
            guard let authority = mulchLinearDiagnosticAuthority else { throw RangeMulchLinearDiagnosticError.missingAuthority }
            return try authority.prepare(manifest: manifest)
        }
        self.sourceFourImagePBRBindings = Result {
            guard manifest.materials.contains(where: {
                $0.sourceFourImagePBR != nil || $0.shaderRecipeID == RangeSourceFourImagePBRContract.recipeID
            }) else { return [:] }
            guard let authority = sourceFourImagePBRAuthority else { throw RangeSourceFourImageError.missingAuthority }
            return try authority.prepare(manifest: manifest)
        }
        let rampAdmission = RangeSourceRampWeightLoadAdmission(manifest: manifest, authority: sourceRampWeightAuthority)
        self.ceilingResourceAdmission = rampAdmission
        self.sourceRampWeightBinding = rampAdmission.prepared
        self.sourceRampWeightDeclaredMaterialIDs = Set(manifest.materials.filter {
            $0.sourceRampWeight != nil || $0.shaderRecipeID == RangeSourceRampWeightMaterialContract.recipeID
        }.map(\.id))
        self.sourceBunkerBindings = Result {
            guard manifest.materials.contains(where: { $0.sourceBunker != nil || $0.shaderRecipeID == RangeSourceBunkerContract.recipeID }) else { return [:] }
            guard let authority = sourceBunkerAuthority else { throw RangeSourceBunkerError.missingAuthority }
            return try authority.prepare(manifest: manifest)
        }
        self.sourceBunkerDeclaredMaterialIDs = Set(manifest.materials.filter {
            $0.sourceBunker != nil || $0.shaderRecipeID == RangeSourceBunkerContract.recipeID
        }.map(\.id))
        self.materialBindingSignatureMaterialsByID = Dictionary(uniqueKeysWithValues: manifest.materials.map { ($0.id, $0) })
        self.resources = Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })
#if DEBUG
        debugRecordMemory(phase: "loader-init", resourceID: nil)
#endif
    }

#if DEBUG
    /// Records only bounded counters and the app task's own VM footprint. The
    /// declared byte totals are logical manifest estimates, not a claim about
    /// GPU allocation; the OS counters make that distinction explicit in the
    /// next simulator run.
    private func debugRecordMemory(phase: String, resourceID: String?) {
        var estimatedLoadedBytes: Int64 = 0
        var estimatedModelBytes: Int64 = 0
        var estimatedTextureBytes: Int64 = 0
        var estimatedTurfBytes: Int64 = 0
        for id in loadedIDs {
            guard let resource = resources[id] else { continue }
            let bytes = effectiveResourceCosts.effectiveBytes(for: resource)
            let (total, totalOverflow) = estimatedLoadedBytes.addingReportingOverflow(bytes)
            estimatedLoadedBytes = totalOverflow ? Int64.max : total
            switch resource.kind {
            case .model:
                let (value, overflow) = estimatedModelBytes.addingReportingOverflow(bytes)
                estimatedModelBytes = overflow ? Int64.max : value
            case .texture:
                let (value, overflow) = estimatedTextureBytes.addingReportingOverflow(bytes)
                estimatedTextureBytes = overflow ? Int64.max : value
            case .turfSpatialStream:
                let (value, overflow) = estimatedTurfBytes.addingReportingOverflow(bytes)
                estimatedTurfBytes = overflow ? Int64.max : value
            default:
                break
            }
        }
        Native29LoaderMemoryTrace.shared.record(
            phase: phase,
            resourceID: resourceID,
            loadedResourceCount: loadedIDs.count,
            loadedModelCount: loadedIDs.reduce(into: 0) { count, id in
                if resources[id]?.kind == .model { count += 1 }
            },
            rawModelCount: rawModels.count,
            modelVariantCount: modelVariants.values.reduce(0) { $0 + $1.count },
            loadedTextureCount: loadedIDs.reduce(into: 0) { count, id in
                if resources[id]?.kind == .texture { count += 1 }
            },
            decodedTextureHandleCount: decodedTexturesByKey.count,
            loadedTurfStreamCount: turfStreams.count,
            estimatedLoadedBytes: estimatedLoadedBytes,
            estimatedModelBytes: estimatedModelBytes,
            estimatedTextureBytes: estimatedTextureBytes,
            estimatedTurfBytes: estimatedTurfBytes,
            nativeTextureFormatHistogram: decodedTexturesByKey.values.reduce(into: [String: Int]()) { histogram, texture in
                let semantic = texture.semantic.map { String(describing: $0) } ?? "none"
                let key: String
                if #available(iOS 18.0, *) {
                    key = "\(semantic)/mtl-\(texture.pixelFormat.rawValue)"
                } else {
                    key = "\(semantic)/native"
                }
                histogram[key, default: 0] += 1
            })
    }
#endif

    private func installRawModel(_ entity: Entity, resourceID: String) {
        rawModels[resourceID] = entity
        grassTeeRawModelGenerations[resourceID, default: 0] &+= 1
        grassTeeNativeImportCache.invalidate(resourceID: resourceID)
    }

    private func retireRawModel(resourceID: String) {
        rawModels[resourceID] = nil
        grassTeeRawModelGenerations[resourceID, default: 0] &+= 1
        grassTeeNativeImportCache.invalidate(resourceID: resourceID)
    }

#if DEBUG
    private var sourceImageGradeFixtureModelIDs: Set<String>?
    private var static17FixtureModels: [String: Native29Static17DiagnosticContext.FixtureModel] = [:]
    private var sourceImageGradeFixtureActiveIDs: Set<String>?
    private var sourceImageGradeFixtureGeneration: UInt64 = 0

    static func grade31Fixture(context: Native29SourceImageGrade31DiagnosticContext,
                               cameraComposed: Bool = false) throws -> RangeBundleAssetLoader {
        let assets = cameraComposed ? context.cameraComposedAssets : context.source.visualManifest
        let authority = cameraComposed ? context.cameraComposedAuthority : context.sourceImageGradeAuthority
        let loader = RangeBundleAssetLoader(root: URL(fileURLWithPath: context.source.rootPath),
            manifest: assets, sourceImageGradeAuthority: authority)
        let bindings = try loader.sourceImageGradeBindings.get()
        loader.sourceImageGradeFixtureModelIDs = Set(bindings.values.flatMap { $0.binding.models.map(\.modelResourceID) })
        loader.setNative29DiagnosticPermit(context.permit)
        return loader
    }

    static func static17Fixture(context: Native29Static17DiagnosticContext,
                                cameraComposed: Bool = false) throws -> RangeBundleAssetLoader {
        let assets = cameraComposed ? context.cameraComposedAssets : context.source.visualManifest
        let authority = cameraComposed ? context.cameraComposedAuthority : context.sourceImageGradeAuthority
        let loader = RangeBundleAssetLoader(root: URL(fileURLWithPath: context.source.rootPath),
                                           manifest: assets, sourceImageGradeAuthority: authority)
        let bindings = try loader.sourceImageGradeBindings.get()
        loader.static17FixtureModels = context.staticFixtureModels
        loader.sourceImageGradeFixtureModelIDs = Set(bindings.values.flatMap { $0.binding.models.map(\.modelResourceID) })
            .union(context.staticFixtureModels.keys)
        loader.setNative29DiagnosticPermit(context.permit)
        return loader
    }

    static func ball92Fixture(context: Native29Ball92DiagnosticContext,
                              cameraComposed: Bool = false) throws -> RangeBundleAssetLoader {
        let assets = cameraComposed ? context.cameraComposedAssets : context.source.visualManifest
        let grade = cameraComposed ? context.cameraComposedAuthority : context.sourceImageGradeAuthority
        let normal = cameraComposed ? context.cameraComposedNormalAuthority : context.sourceNormalMapAuthority
        let loader = RangeBundleAssetLoader(root: URL(fileURLWithPath: context.source.rootPath),
            manifest: assets, sourceImageGradeAuthority: grade, sourceNormalMapAuthority: normal)
        let bindings = try loader.sourceImageGradeBindings.get()
        let normalBindings = try loader.sourceNormalMapBindings.get()
        loader.static17FixtureModels = context.staticFixtureModels
        loader.static17FixtureModels[Native29Ball92DiagnosticContext.ballModelID] = context.ballFixtureModel
        loader.sourceImageGradeFixtureModelIDs = Set(bindings.values.flatMap { $0.binding.models.map(\.modelResourceID) })
            .union(loader.static17FixtureModels.keys).union(normalBindings.values.flatMap(\.modelResourceIDs))
        loader.setNative29DiagnosticPermit(context.permit)
        return loader
    }

    static func planter5Fixture(context: Native29Planter5DiagnosticContext,
                                cameraComposed: Bool = false) throws -> RangeBundleAssetLoader {
        let assets = cameraComposed ? context.cameraComposedAssets : context.source.visualManifest
        let grade = cameraComposed ? context.cameraComposedAuthority : context.sourceImageGradeAuthority
        let normal = cameraComposed ? context.cameraComposedNormalAuthority : context.sourceNormalMapAuthority
        let four = cameraComposed ? context.cameraComposedFourImageAuthority : context.sourceFourImagePBRAuthority
        let loader = RangeBundleAssetLoader(root: URL(fileURLWithPath: context.source.rootPath), manifest: assets,
            sourceImageGradeAuthority: grade, sourceNormalMapAuthority: normal, sourceFourImagePBRAuthority: four)
        let bindings = try loader.sourceImageGradeBindings.get()
        _ = try loader.sourceNormalMapBindings.get()
        _ = try loader.sourceFourImagePBRBindings.get()
        loader.static17FixtureModels = context.staticFixtureModels
        loader.static17FixtureModels[Native29Planter5DiagnosticContext.ballModelID] = context.ballFixtureModel
        loader.static17FixtureModels.merge(context.planterFixtureModels) { old, _ in old }
        loader.sourceImageGradeFixtureModelIDs = Set(bindings.values.flatMap { $0.binding.models.map(\.modelResourceID) })
            .union(loader.static17FixtureModels.keys)
        loader.setNative29DiagnosticPermit(context.permit)
        return loader
    }

    static func chairTableFixture(context: Native29ChairTableDiagnosticContext,
                                cameraComposed: Bool = false) throws -> RangeBundleAssetLoader {
        let assets = cameraComposed ? context.cameraComposedAssets : context.source.visualManifest
        let grade = cameraComposed ? context.cameraComposedAuthority : context.sourceImageGradeAuthority
        let normal = cameraComposed ? context.cameraComposedNormalAuthority : context.sourceNormalMapAuthority
        let four = cameraComposed ? context.cameraComposedFourImageAuthority : context.sourceFourImagePBRAuthority
        let loader = RangeBundleAssetLoader(root: URL(fileURLWithPath: context.source.rootPath), manifest: assets,
            sourceImageGradeAuthority: grade, sourceNormalMapAuthority: normal, sourceFourImagePBRAuthority: four)
        let bindings = try loader.sourceImageGradeBindings.get()
        _ = try loader.sourceNormalMapBindings.get()
        _ = try loader.sourceFourImagePBRBindings.get()
        loader.static17FixtureModels = context.staticFixtureModels
        loader.static17FixtureModels[Native29ChairTableDiagnosticContext.ballModelID] = context.ballFixtureModel
        loader.static17FixtureModels.merge(context.planterFixtureModels) { old, _ in old }
        loader.static17FixtureModels.merge(context.chairFixtureModels) { old, _ in old }
        loader.sourceImageGradeFixtureModelIDs = Set(bindings.values.flatMap { $0.binding.models.map(\.modelResourceID) })
            .union(loader.static17FixtureModels.keys)
        loader.setNative29DiagnosticPermit(context.permit)
        return loader
    }

    static func mulch6Fixture(context: Native29Mulch6DiagnosticContext,
                                cameraComposed: Bool = false) throws -> RangeBundleAssetLoader {
        let assets = cameraComposed ? context.cameraComposedAssets : context.source.visualManifest
        let grade = cameraComposed ? context.cameraComposedAuthority : context.sourceImageGradeAuthority
        let normal = cameraComposed ? context.cameraComposedNormalAuthority : context.sourceNormalMapAuthority
        let four = cameraComposed ? context.cameraComposedFourImageAuthority : context.sourceFourImagePBRAuthority
        let mulch = cameraComposed ? context.cameraComposedMulchAuthority : context.mulchLinearDiagnosticAuthority
        let loader = RangeBundleAssetLoader(root: URL(fileURLWithPath: context.source.rootPath), manifest: assets,
            sourceImageGradeAuthority: grade, sourceNormalMapAuthority: normal, sourceFourImagePBRAuthority: four, mulchLinearDiagnosticAuthority: mulch)
        let bindings = try loader.sourceImageGradeBindings.get()
        _ = try loader.sourceNormalMapBindings.get()
        _ = try loader.sourceFourImagePBRBindings.get()
        _ = try loader.mulchLinearDiagnosticBindings.get()
        loader.static17FixtureModels = context.staticFixtureModels
        loader.static17FixtureModels[Native29Mulch6DiagnosticContext.ballModelID] = context.ballFixtureModel
        loader.static17FixtureModels.merge(context.planterFixtureModels) { old, _ in old }
        loader.static17FixtureModels.merge(context.chairFixtureModels) { old, _ in old }
        loader.static17FixtureModels.merge(context.mulchFixtureModels) { old, _ in old }
        loader.sourceImageGradeFixtureModelIDs = Set(bindings.values.flatMap { $0.binding.models.map(\.modelResourceID) })
            .union(loader.static17FixtureModels.keys)
        loader.setNative29DiagnosticPermit(context.permit)
        return loader
    }

    static func bunker12Fixture(context: Native29Bunker12DiagnosticContext,
                                cameraComposed: Bool = false) throws -> RangeBundleAssetLoader {
        let assets = cameraComposed ? context.cameraComposedAssets : context.source.visualManifest
        let grade = cameraComposed ? context.cameraComposedAuthority : context.sourceImageGradeAuthority
        let normal = cameraComposed ? context.cameraComposedNormalAuthority : context.sourceNormalMapAuthority
        let four = cameraComposed ? context.cameraComposedFourImageAuthority : context.sourceFourImagePBRAuthority
        let mulch = cameraComposed ? context.cameraComposedMulchAuthority : context.mulchLinearDiagnosticAuthority
        let bunker = cameraComposed ? context.cameraComposedBunkerAuthority : context.sourceBunkerAuthority
        let loader = RangeBundleAssetLoader(root: URL(fileURLWithPath: context.source.rootPath), manifest: assets,
            sourceImageGradeAuthority: grade, sourceNormalMapAuthority: normal, sourceFourImagePBRAuthority: four, mulchLinearDiagnosticAuthority: mulch, sourceBunkerAuthority: bunker)
        let bindings = try loader.sourceImageGradeBindings.get()
        _ = try loader.sourceNormalMapBindings.get()
        _ = try loader.sourceFourImagePBRBindings.get()
        _ = try loader.mulchLinearDiagnosticBindings.get()
        _ = try loader.sourceBunkerBindings.get()
        loader.static17FixtureModels = context.staticFixtureModels
        loader.static17FixtureModels[Native29Bunker12DiagnosticContext.ballModelID] = context.ballFixtureModel
        loader.static17FixtureModels.merge(context.planterFixtureModels) { old, _ in old }
        loader.static17FixtureModels.merge(context.chairFixtureModels) { old, _ in old }
        loader.static17FixtureModels.merge(context.mulchFixtureModels) { old, _ in old }
        loader.static17FixtureModels.merge(context.bunkerFixtureModels) { old, _ in old }
        loader.sourceImageGradeFixtureModelIDs = Set(bindings.values.flatMap { $0.binding.models.map(\.modelResourceID) })
            .union(loader.static17FixtureModels.keys)
        loader.setNative29DiagnosticPermit(context.permit)
        return loader
    }

    static func ceilingRampFixture(context: Native29CeilingRampDiagnosticContext,
                                cameraComposed: Bool = false) throws -> RangeBundleAssetLoader {
        let assets = cameraComposed ? context.cameraComposedAssets : context.source.visualManifest
        let grade = cameraComposed ? context.cameraComposedAuthority : context.sourceImageGradeAuthority
        let normal = cameraComposed ? context.cameraComposedNormalAuthority : context.sourceNormalMapAuthority
        let four = cameraComposed ? context.cameraComposedFourImageAuthority : context.sourceFourImagePBRAuthority
        let mulch = cameraComposed ? context.cameraComposedMulchAuthority : context.mulchLinearDiagnosticAuthority
        let bunker = cameraComposed ? context.cameraComposedBunkerAuthority : context.sourceBunkerAuthority
        let ramp = cameraComposed ? context.cameraComposedRampAuthority : context.sourceRampWeightAuthority
        let loader = RangeBundleAssetLoader(root: URL(fileURLWithPath: context.source.rootPath), manifest: assets,
            sourceImageGradeAuthority: grade, sourceNormalMapAuthority: normal, sourceFourImagePBRAuthority: four, mulchLinearDiagnosticAuthority: mulch, sourceBunkerAuthority: bunker, sourceRampWeightAuthority: ramp)
        let bindings = try loader.sourceImageGradeBindings.get()
        _ = try loader.sourceNormalMapBindings.get()
        _ = try loader.sourceFourImagePBRBindings.get()
        _ = try loader.mulchLinearDiagnosticBindings.get()
        _ = try loader.sourceBunkerBindings.get()
        loader.static17FixtureModels = context.staticFixtureModels
        loader.static17FixtureModels[Native29CeilingRampDiagnosticContext.ballModelID] = context.ballFixtureModel
        loader.static17FixtureModels.merge(context.planterFixtureModels) { old, _ in old }
        loader.static17FixtureModels.merge(context.chairFixtureModels) { old, _ in old }
        loader.static17FixtureModels.merge(context.mulchFixtureModels) { old, _ in old }
        loader.static17FixtureModels.merge(context.bunkerFixtureModels) { old, _ in old }
        loader.sourceImageGradeFixtureModelIDs = Set(bindings.values.flatMap { $0.binding.models.map(\.modelResourceID) })
            .union(loader.static17FixtureModels.keys)
        _ = try loader.sourceRampWeightBinding.get()
        loader.setNative29DiagnosticPermit(context.permit)
        return loader
    }

    static func porchFixture(context: Native29PorchDiagnosticContext,
                                cameraComposed: Bool = false) throws -> RangeBundleAssetLoader {
        let assets = cameraComposed ? context.cameraComposedAssets : context.source.visualManifest
        let grade = cameraComposed ? context.cameraComposedAuthority : context.sourceImageGradeAuthority
        let normal = cameraComposed ? context.cameraComposedNormalAuthority : context.sourceNormalMapAuthority
        let four = cameraComposed ? context.cameraComposedFourImageAuthority : context.sourceFourImagePBRAuthority
        let mulch = cameraComposed ? context.cameraComposedMulchAuthority : context.mulchLinearDiagnosticAuthority
        let bunker = cameraComposed ? context.cameraComposedBunkerAuthority : context.sourceBunkerAuthority
        let ramp = cameraComposed ? context.cameraComposedRampAuthority : context.sourceRampWeightAuthority
        let loader = RangeBundleAssetLoader(root: URL(fileURLWithPath: context.source.rootPath), manifest: assets,
            sourceImageGradeAuthority: grade, sourceNormalMapAuthority: normal, sourceFourImagePBRAuthority: four, mulchLinearDiagnosticAuthority: mulch, sourceBunkerAuthority: bunker, sourceRampWeightAuthority: ramp,
            porchAuthority: cameraComposed ? context.cameraComposedPorchAuthority : context.porchAuthority)
        let bindings = try loader.sourceImageGradeBindings.get()
        _ = try loader.sourceNormalMapBindings.get()
        _ = try loader.sourceFourImagePBRBindings.get()
        _ = try loader.mulchLinearDiagnosticBindings.get()
        _ = try loader.sourceBunkerBindings.get()
        loader.static17FixtureModels = context.staticFixtureModels
        loader.static17FixtureModels[Native29PorchDiagnosticContext.ballModelID] = context.ballFixtureModel
        loader.static17FixtureModels.merge(context.planterFixtureModels) { old, _ in old }
        loader.static17FixtureModels.merge(context.chairFixtureModels) { old, _ in old }
        loader.static17FixtureModels.merge(context.mulchFixtureModels) { old, _ in old }
        loader.static17FixtureModels.merge(context.bunkerFixtureModels) { old, _ in old }
        loader.sourceImageGradeFixtureModelIDs = Set(bindings.values.flatMap { $0.binding.models.map(\.modelResourceID) })
            .union(loader.static17FixtureModels.keys)
        _ = try loader.sourceRampWeightBinding.get()
        _ = try loader.porchAdmission.prepared.get()
        loader.sourceImageGradeFixtureModelIDs?.formUnion(context.porchCohort.variants.map { $0.model.id })
        loader.setNative29DiagnosticPermit(context.permit)
        return loader
    }

    static func sourceFloorFixture(context: Native29SourceFloorDiagnosticContext,
                                cameraComposed: Bool = false) throws -> RangeBundleAssetLoader {
        let assets = cameraComposed ? context.cameraComposedAssets : context.source.visualManifest
        let grade = cameraComposed ? context.cameraComposedAuthority : context.sourceImageGradeAuthority
        let normal = cameraComposed ? context.cameraComposedNormalAuthority : context.sourceNormalMapAuthority
        let four = cameraComposed ? context.cameraComposedFourImageAuthority : context.sourceFourImagePBRAuthority
        let mulch = cameraComposed ? context.cameraComposedMulchAuthority : context.mulchLinearDiagnosticAuthority
        let bunker = cameraComposed ? context.cameraComposedBunkerAuthority : context.sourceBunkerAuthority
        let ramp = cameraComposed ? context.cameraComposedRampAuthority : context.sourceRampWeightAuthority
        let loader = RangeBundleAssetLoader(root: URL(fileURLWithPath: context.source.rootPath), manifest: assets,
            sourceImageGradeAuthority: grade, sourceNormalMapAuthority: normal, sourceFourImagePBRAuthority: four, mulchLinearDiagnosticAuthority: mulch, sourceBunkerAuthority: bunker, sourceRampWeightAuthority: ramp,
            porchAuthority: cameraComposed ? context.cameraComposedPorchAuthority : context.porchAuthority,
            sourceFloorAuthority: cameraComposed ? context.cameraComposedFloorAuthority : context.sourceFloorAuthority)
        let bindings = try loader.sourceImageGradeBindings.get()
        _ = try loader.sourceNormalMapBindings.get()
        _ = try loader.sourceFourImagePBRBindings.get()
        _ = try loader.mulchLinearDiagnosticBindings.get()
        _ = try loader.sourceBunkerBindings.get()
        loader.static17FixtureModels = context.staticFixtureModels
        loader.static17FixtureModels[Native29SourceFloorDiagnosticContext.ballModelID] = context.ballFixtureModel
        loader.static17FixtureModels.merge(context.planterFixtureModels) { old, _ in old }
        loader.static17FixtureModels.merge(context.chairFixtureModels) { old, _ in old }
        loader.static17FixtureModels.merge(context.mulchFixtureModels) { old, _ in old }
        loader.static17FixtureModels.merge(context.bunkerFixtureModels) { old, _ in old }
        loader.sourceImageGradeFixtureModelIDs = Set(bindings.values.flatMap { $0.binding.models.map(\.modelResourceID) })
            .union(loader.static17FixtureModels.keys)
        _ = try loader.sourceRampWeightBinding.get()
        _ = try loader.porchAdmission.prepared.get()
        loader.sourceImageGradeFixtureModelIDs?.formUnion(context.porchCohort.variants.map { $0.model.id })
        _ = try loader.sourceFloorAdmission.prepared.get()
        loader.sourceImageGradeFixtureModelIDs?.formUnion(context.floorFamily.variants.map { $0.modelResource.id })
        loader.setNative29DiagnosticPermit(context.permit)
        return loader
    }

    @available(iOS 26.0, *)
    func loadGrade31FixtureModel(resourceID: String) async throws -> (entity: Entity, resourceIDs: Set<String>, signature: String) {
        guard sourceImageGradeFixtureModelIDs?.contains(resourceID) == true,
              let prototype = manifest.prototypes.first(where: { $0.lods.contains(where: { $0.resourceID == resourceID }) }),
              let lod = prototype.lods.first(where: { $0.resourceID == resourceID }) else {
            throw RangeSourceImageGradeError.invalid("grade31-fixture-model")
        }
        let slots = prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings
        let prepared = try sourceImageGradeBindings.get()
        let bindings: [RangeResolvedSourceImageGrade]
        let maps: Set<String>
        if let fixture = static17FixtureModels[resourceID] {
            guard fixture.prototypeID == prototype.id, fixture.lodID == lod.id,
                  fixture.materialBindings == slots else {
                throw RangeSourceImageGradeError.invalid("static17-fixture-binding")
            }
            bindings = []
            maps = fixture.mapResourceIDs
        } else {
            bindings = try Set(slots.values).map { id -> RangeResolvedSourceImageGrade in
                guard let b = prepared[id] else { throw RangeSourceImageGradeError.missingAuthority }; return b
            }
            maps = Set(bindings.flatMap { $0.requiredResourceIDs })
        }
        // This fixture owns its loader and serializes acquisitions. A count
        // snapshot therefore covers every acquisition on this owned loader,
        // including increments of already resident shared map leases.
        guard sourceImageGradeFixtureActiveIDs == nil else {
            throw RangeSourceImageGradeError.invalid("grade31-fixture-load-in-progress")
        }
        let requested = maps.union([resourceID]), beforeLeases = leases
        let generation = sourceImageGradeFixtureGeneration
        sourceImageGradeFixtureActiveIDs = requested
        defer { sourceImageGradeFixtureActiveIDs = nil }
        func checkCurrent() throws {
            try Task.checkCancellation()
            guard generation == sourceImageGradeFixtureGeneration else { throw CancellationError() }
        }
        do {
            try checkCurrent()
            for id in maps.sorted() where !loadedIDs.contains(id) {
                try await load(resourceID: id, admissionMode: .diagnosticValidation)
                try checkCurrent()
            }
            if !loadedIDs.contains(resourceID) {
                try await load(resourceID: resourceID, admissionMode: .diagnosticValidation)
                try checkCurrent()
            }
            let signature = resolvedMaterialBindingSignature(
                bindings: slots,
                modelResourceID: resourceID)
            guard let entity = entity(for: resourceID, materialBindingSignature: signature) else {
                throw RangeSourceImageGradeError.invalid("grade31-fixture-bound-variant")
            }
            let leased = Set(leases.filter { $0.value > 0 }.keys)
            guard requested.isSubset(of: leased) else {
                throw RangeSourceImageGradeError.invalid("diagnostic-fixture-missing-lease")
            }
            for binding in bindings { try binding.requireLeases(leased) }
            return (entity.clone(recursive: true), requested, signature)
        } catch {
            // Explicit release invalidates the whole fixture. Otherwise roll
            // back only acquisitions made by this failed/cancelled operation.
            restoreGrade31FixtureLeases(to: generation == sourceImageGradeFixtureGeneration ? beforeLeases : [:])
            throw error
        }
    }

    private func restoreGrade31FixtureLeases(to baseline: [String: Int]) {
        guard sourceImageGradeFixtureModelIDs != nil else { return }
        for id in Array(leases.keys) {
            while (leases[id] ?? 0) > (baseline[id] ?? 0) { release(resourceID: id) }
        }
    }

    func releaseGrade31Fixture() {
        guard sourceImageGradeFixtureModelIDs != nil else { return }
        sourceImageGradeFixtureGeneration &+= 1
        for id in sourceImageGradeFixtureActiveIDs ?? [] { cancel(resourceID: id) }
        restoreGrade31FixtureLeases(to: [:])
        // A publisher already completing may resume later. checkCurrent then
        // rejects it and drains any late acquisitions before the load returns.
    }
#endif

 #if DEBUG
    private var sourceDefaultProtectedResourceIDs: Set<String> {
        Set(Native29SourceDefaultDiagnosticEvidence.pinned.proofs.map(\.resourceID))
    }

    private func clearSourceDefaultDiagnosticCaches() {
        for resourceID in sourceDefaultProtectedResourceIDs {
            if let entity = models[resourceID] {
                for modelEntity in modelEntities(in: entity) {
                    sourceMaterialKeys[ObjectIdentifier(modelEntity)] = nil
                }
            }
            if let variants = modelVariants[resourceID] {
                for entity in variants.values {
                    for modelEntity in modelEntities(in: entity) {
                        sourceMaterialKeys[ObjectIdentifier(modelEntity)] = nil
                    }
                }
            }
            if let raw = rawModels[resourceID] {
                for modelEntity in modelEntities(in: raw) {
                    sourceMaterialKeys[ObjectIdentifier(modelEntity)] = nil
                }
            }
            models[resourceID] = nil
            modelVariants[resourceID] = nil
            modelVariantDependencies[resourceID] = nil
            boundMaterialSignatures[resourceID] = nil
        }
    }

    private func retireSourceDefaultDiagnosticAuthority() {
        sourceDefaultDiagnosticAuthority = nil
        sourceDefaultDiagnosticLifecycle.retire()
        for resourceID in sourceDefaultProtectedResourceIDs {
            cancelRequests[resourceID]?()
            cancelRequests[resourceID] = nil
        }
        clearSourceDefaultDiagnosticCaches()
    }

    private func ensureSourceDefaultDiagnosticLoadIsCurrent(resourceID: String,
                                                             generation: UInt64) throws {
        guard !sourceDefaultProtectedResourceIDs.contains(resourceID) ||
                sourceDefaultDiagnosticLifecycle.generation == generation else {
            throw CancellationError()
        }
    }
#endif

    func setNative29DiagnosticPermit(_ permit: Native29DiagnosticPermit?) {
#if DEBUG
        // Replacing or retiring a permit invalidates every preserved source
        // default before the new context can publish any detached template.
        retireSourceDefaultDiagnosticAuthority()
#endif
        native29DiagnosticPermit = permit
        if permit == nil {
            rawCameraSkyBinding = nil
        }
    }

#if DEBUG
    func setNative29SourceDefaultDiagnosticAuthority(_ authority: Native29SourceDefaultDiagnosticAuthority?) {
        if let authority {
            if sourceDefaultDiagnosticLifecycle.currentAuthorityIdentity != nil {
                retireSourceDefaultDiagnosticAuthority()
            } else {
                clearSourceDefaultDiagnosticCaches()
            }
            sourceDefaultDiagnosticAuthority = authority
            sourceDefaultDiagnosticLifecycle.install(authority)
            try? rebindPortableMaterials()
        } else {
            retireSourceDefaultDiagnosticAuthority()
        }
    }
#endif

    private func admits(_ resource: RangeBakedResource,
                        mode: RangeBakedTurfAdmissionMode) -> Bool {
        guard let descriptor = resource.turfSpatial else { return true }
        if mode == .diagnosticValidation {
            return native29DiagnosticPermit?.admits(resource: resource) == true
        }
        return descriptor.admits(mode)
    }

    /// Selects the immutable packed-field policy for a quality profile. The
    /// profile ID participates in every material residency signature, so a
    /// Q→P switch rebuilds detached consumers and cannot reuse a Q texture
    /// under a P lease. A profile whose resource is not in the selected kit
    /// remains fail-closed until staging adds that exact hashed resource.
    func setForestShadowProfile(_ profile: RangeForestShadowProfileBinding?) throws {
        guard profile == nil || profile?.isValid == true else {
            throw RangeResidencyCoordinatorError.loadFailed("forest-shadow-profile-invalid")
        }
        let previousID = forestShadowProfileID
        let previousBinding = forestShadowProfileBinding
        forestShadowProfileID = profile?.profileID
        forestShadowProfileBinding = profile
        do {
            try rebindPortableMaterials()
        } catch {
            forestShadowProfileID = previousID
            forestShadowProfileBinding = previousBinding
            try? rebindPortableMaterials()
            throw error
        }
    }

    private func effectiveForestShadowMaterialPolicy(
        enabled: Bool,
        profile: RangeForestShadowProfileBinding?
    ) -> RangeEffectiveForestShadowMaterialPolicy {
        return RangeEffectiveForestShadowMaterialPolicy(
            enabled: enabled,
            profileID: profile?.profileID,
            selectedPackedResourceID: profile?.packedResourceID,
            qualifiedMaterialIDs: profile?.materialIDs ?? [])
    }

    private func effectiveForestShadowMaterialPolicy() -> RangeEffectiveForestShadowMaterialPolicy {
        effectiveForestShadowMaterialPolicy(
            enabled: forestShadowConsumerEnabled,
            profile: forestShadowProfileBinding)
    }

    private func selectedForestShadowPackedID(for material: RangeBakedMaterial) -> String? {
        // A disabled/fallback transaction must not acquire a profile alias as
        // an implicit dependency.  Profile resources are selected only by an
        // enabled consumer transaction; the authored material remains the
        // source-compatible fallback until that decision commits.
        guard forestShadowConsumerEnabled else { return nil }
        guard let profile = forestShadowProfileBinding else {
            return material.floorField?.forestShadowPackedResourceID ?? material.floorLive?.forestShadowPackedResourceID
        }
        // A profile override applies only to an explicitly field-enabled
        // floor consumer. It never turns bunker/wood/water/PBR materials into
        // receivers merely because a packed texture is resident.
        guard profile.materialIDs.contains(material.id) else { return nil }
        return profile.packedResourceID
    }

    private func selectedForestShadowBounds(for material: RangeBakedMaterial) -> [Double]? {
        if selectedForestShadowPackedID(for: material) != nil {
            return forestShadowProfileBinding?.boundsNativeXY
        }
        return material.floorField?.forestShadowBoundsNativeXY ?? material.floorLive?.forestShadowBoundsNativeXY
    }

    /// Explicitly exposes the diagnostic candidate surface without weakening
    /// `load(resourceID:)`.  Candidate tools can inspect a typed pending turf
    /// stream after manifest validation; the production loader always invokes
    /// this same method with `.production` before reading any payload bytes.
    func validateTurfAdmission(resourceID: String,
                                mode: RangeBakedTurfAdmissionMode) throws -> RangeBakedTurfSpatialStreamDescriptor {
        guard let resource = resources[resourceID],
              resource.kind == .turfSpatialStream,
              let descriptor = resource.turfSpatial,
              admits(resource, mode: mode) else {
            throw RangeResidencyCoordinatorError.loadFailed("turf-admission:\(resourceID):\(mode.rawValue)")
        }
        return descriptor
    }

    /// Production residency entry point.  Candidate rows are never admitted
    /// through this selector, even when they were previously decoded by an
    /// explicit QA load.
    func load(resourceID: String) async throws {
        try await load(resourceID: resourceID, admissionMode: .production)
    }

    /// Explicit candidate-QA loader.  This is intentionally separate from the
    /// production coordinator protocol so an offline/diagnostic scene can
    /// compare pending source-final rows without weakening normal package
    /// admission.
    func loadCandidateQA(resourceID: String) async throws {
        try await load(resourceID: resourceID, admissionMode: .candidateQA)
    }

    func load(resourceID: String,
              admissionMode: RangeBakedTurfAdmissionMode) async throws {
        guard let resource = resources[resourceID] else { throw RangeResidencyCoordinatorError.loadFailed(resourceID) }
#if DEBUG
        let resourceLoadTrace = native29LoadingTrace.begin(
            phase: "resource-load",
            resourceID: resourceID)
        defer { native29LoadingTrace.end(resourceLoadTrace) }
        let sourceDefaultLoadGeneration = sourceDefaultDiagnosticLifecycle.generation
        native29MemoryLoadOrdinal &+= 1
        let largeResourceSample = resource.estimatedDecodedBytes >= 32 * 1024 * 1024 &&
            native29MemorySampledLargeResourceIDs.insert(resourceID).inserted
        let recordMemoryForLoad = native29MemoryLoadOrdinal <= 3 ||
            native29MemoryLoadOrdinal.isMultiple(of: 16) ||
            largeResourceSample
        if recordMemoryForLoad {
            debugRecordMemory(phase: "resource-load-begin", resourceID: resourceID)
        }
        defer {
            if recordMemoryForLoad {
                debugRecordMemory(phase: "resource-load-end", resourceID: resourceID)
            }
        }
#endif
        do {
            try effectiveResourceCosts.validateBinding(for: resource)
        } catch {
            throw RangeResidencyCoordinatorError.loadFailed("effective-cost:\(resourceID):\(error)")
        }
        let isWaterUV1Resource = waterUV1EligibleResource(resourceID)
        let waterLoadToken: UInt64?
        if isWaterUV1Resource {
            waterUV1NextLoadToken &+= 1
            waterLoadToken = waterUV1NextLoadToken
            guard let identity = waterUV1PreparationKey(for: resourceID),
                  let ticket = waterUV1Preparation.begin(identity: identity, resourceID: resourceID),
                  let waiterID = waterUV1Preparation.registerWaiter(for: ticket) else {
                throw RangeResidencyCoordinatorError.loadFailed("water-uv1-preparation-generation:\(resourceID)")
            }
            waterUV1LoadRecords[waterLoadToken!] = WaterUV1LoadRecord(
                resourceID: resourceID, ticket: ticket, waiterID: waiterID, state: .preparing)
        } else {
            waterLoadToken = nil
        }
        var waterLoadCompleted = false
        defer {
            if let token = waterLoadToken {
                finishWaterUV1Load(token: token, completed: waterLoadCompleted)
            }
        }
        try ceilingResourceAdmission.requireResource(resourceID)
        try porchAdmission.requireResource(resourceID)
        try sourceFloorAdmission.requireResource(resourceID)
        let floorFamily = try sourceFloorAdmission.prepared.get()
        let floorVariant = floorFamily?.variants.first { $0.modelResource.id == resourceID }
        let isFloorResource = floorFamily?.resourceIDs.contains(resourceID) == true
        if resource.format == RangeSourceFloorFrame.format || isFloorResource {
            guard #available(iOS 18.0, macOS 15.0, *), isFloorResource else { throw RangeSourceFloorDiagnosticError.missingAuthority }
        }
        let floorEpoch: UInt64? = isFloorResource ? sourceFloorEpochs[resourceID, default: 0] : nil
        let floorLoadToken: UInt64?
        if isFloorResource { sourceFloorNextLoadToken &+= 1; floorLoadToken = sourceFloorNextLoadToken } else { floorLoadToken = nil }
        var floorLoadCompleted = false
        defer {
            if let token = floorLoadToken, sourceFloorLoadAcquisitions.removeValue(forKey: token) != nil, !floorLoadCompleted { release(resourceID: resourceID) }
        }
        let isPorchResource = preparedPorchCohort?.resourceIDs.contains(resourceID) == true
        let porchTicket = isPorchResource ? porchLoadGeneration.ticket(for: resourceID) : nil
        if resource.suppliedTextureMips != nil {
            // Reject unsupported transport before even probing the payload
            // path, and require this exact prepared candidate's direct maps.
            guard #available(iOS 18.0, *) else { throw RangeSuppliedTextureError.unsupportedPlatform(requiredIOS: 18) }
            let four = try sourceFourImagePBRBindings.get().values.contains { $0.resources.contains(resource) }
            let mulch = try mulchLinearDiagnosticBindings.get().values.contains { $0.resources.contains(resource) }
            let bunker = try sourceBunkerBindings.get().values.contains { $0.resources.contains(resource) }
            let floor = floorFamily?.variants.contains { $0.cohort.resources.contains(resource) } == true
            guard four || mulch || bunker || floor else { throw RangeSourceFourImageError.missingAuthority }
        }
        // No new platform or file I/O is reached through an unprepared JSON
        // name. The exact internal cohort owns all four consumed identities.
        let ramp = try sourceRampWeightBinding.get()
        let isRampResource = ramp?.requiredResourceIDs.contains(resourceID) == true
        if resource.sourceRampWeightMips != nil || isRampResource {
            guard #available(iOS 18.0, macOS 15.0, *) else { throw RangeSourceRampWeightError.unsupportedPlatform(requiredIOS: 18) }
            guard let ramp, isRampResource,
                  resource == ramp.model || ramp.resources.contains(resource) else { throw RangeSourceRampWeightError.missingAuthority }
        }
        let rampEpoch: UInt64? = isRampResource ? sourceRampWeightEpochs[resourceID, default: 0] : nil
        let rampLoadToken: UInt64?
        if isRampResource { sourceRampWeightNextLoadToken &+= 1; rampLoadToken = sourceRampWeightNextLoadToken } else { rampLoadToken = nil }
        var rampLoadCompleted = false
        defer {
            if let token = rampLoadToken, sourceRampWeightLoadAcquisitions.removeValue(forKey: token) != nil, !rampLoadCompleted {
                release(resourceID: resourceID)
            }
        }
        // Authenticate exactly one opened payload handle before the cache.
        // These same bytes enter upload; the generic hash/reopen/image path is
        // intentionally bypassed only for this strict scalar descriptor.
        let verifiedRampData: Data?
        if resource.sourceRampWeightMips != nil {
            let package = try RangeSourceRampWeightPackage(root: root)
            verifiedRampData = try package.readPayload(resource: resource, cancelled: { Task.isCancelled })
        } else { verifiedRampData = nil }
        let bunkerModel = resource.format == RangeSourceBunkerFrame.format
        let bunkerResolved = try sourceBunkerBindings.get().values.first { $0.modelResourceIDs.contains(resourceID) }
        if bunkerModel {
            guard #available(iOS 18.0, *) else { throw RangeSuppliedTextureError.unsupportedPlatform(requiredIOS: 18) }
            guard bunkerResolved != nil else { throw RangeSourceBunkerError.missingAuthority }
        }
        let isBunkerResource = bunkerResolved != nil || preparedSourceBunkerBindings.values.contains { $0.requiredResourceIDs.contains(resourceID) }
        let bunkerEpoch: UInt64? = isBunkerResource ? sourceBunkerResourceEpochs[resourceID, default: 0] : nil
        let bunkerLoadToken: UInt64?
        if isBunkerResource { sourceBunkerNextLoadToken &+= 1; bunkerLoadToken = sourceBunkerNextLoadToken } else { bunkerLoadToken = nil }
        var bunkerLoadCompleted = false
        defer {
            if let token = bunkerLoadToken, sourceBunkerLoadAcquisitions.removeValue(forKey: token) != nil, !bunkerLoadCompleted {
                release(resourceID: resourceID)
            }
        }
        let url = try resolvedURL(for: resource)
        let packageRoot = root.standardizedFileURL
        let rawSourceURL = rawCameraSkyBinding?.sourceURL.standardizedFileURL
        let isRawSourceURL = rawSourceURL.map { url.standardizedFileURL == $0 } ?? false
        let allowed = url.standardizedFileURL.path.hasPrefix(packageRoot.path + "/") ||
            isRawSourceURL
        guard allowed, verifiedRampData != nil || FileManager.default.fileExists(atPath: url.path) else {
            throw RangeResidencyCoordinatorError.loadFailed("missing:\(resource.path)")
        }
        let textureRequestToken: UInt64?
        if resource.kind == .texture {
            nextTextureLoadRequestToken &+= 1
            let token = nextTextureLoadRequestToken
            textureLoadRequestTokens[resourceID, default: []].insert(token)
            textureRequestToken = token
        } else {
            textureRequestToken = nil
        }
        defer {
            if let textureRequestToken {
                textureLoadRequestTokens[resourceID]?.remove(textureRequestToken)
                if textureLoadRequestTokens[resourceID]?.isEmpty == true {
                    textureLoadRequestTokens[resourceID] = nil
                }
                removeTextureLoadWaiter(textureRequestToken)
            }
        }
        // Check the requested mode before the loaded-ID fast path. Otherwise
        // a candidate QA decode could leave a pending stream cached and let a
        // later production request reuse it without rechecking admission.
        if resource.kind == .turfSpatialStream {
            guard resource.turfSpatial != nil,
                  admits(resource, mode: admissionMode) else {
                throw RangeResidencyCoordinatorError.loadFailed(
                    "turf-admission:\(resourceID):\(admissionMode.rawValue)")
            }
        }
        // Verify bytes and the manifest's semantic contract before consulting
        // any decoded-resource cache. Asset swaps in an installed bundle must
        // fail closed instead of rebinding a previous TextureResource. The
        // catalog path intentionally returns the exact bounded Data buffer
        // that will be decoded below; it is never hash-then-reopened.
        var verifiedSourceRoleQualificationData: Data?
        var verifiedEXRTextureData: Data?
        var verifiedEXREnvironmentData: Data?
        if resource.kind == .sourceRoleQualificationCatalog {
            verifiedSourceRoleQualificationData = try readSourceRoleQualificationCatalogData(
                resource: resource,
                url: url,
                expectedSHA256: resource.sha256)
        } else if (resource.kind == .texture || resource.kind == .environment),
                  url.pathExtension.lowercased() == "exr" {
            let verifiedEXRData = try await readVerifiedEXRData(resource: resource, url: url)
            if resource.kind == .texture {
                verifiedEXRTextureData = verifiedEXRData
            } else {
                verifiedEXREnvironmentData = verifiedEXRData
            }
        } else if verifiedRampData == nil {
            try await verify(resource: resource, url: url)
        }
#if DEBUG
        if resourceID == Native29SourceBaselineTexturePilot.sourceID,
           sourceBaselineOriginalTextureEvidence != nil {
            recordOriginalBaselineTextureStage("sourceVerified")
        }
#endif
        // Derive the EXR transport from the complete signed material table
        // before creating either the coalescing key or the load task.  The
        // same decision is passed through both boundaries so a raw-XYZ
        // custom-normal handle can never alias a semantic-import handle.
        let textureTransportPolicy = resource.kind == .texture
            ? RangeOpenEXRTransportPolicyResolver.resolve(
                resource: resource, materials: manifest.materials).policy
            : .semanticImportV1
        let textureKey: RangeTextureContentKey?
        if resource.kind == .texture {
            textureKey = try textureContentKey(for: resource, transportPolicy: textureTransportPolicy)
        } else {
            textureKey = nil
        }
        try ensureTextureLoadIsCurrent(resourceID: resourceID, token: textureRequestToken)
        try ensureSourceFloorLoadIsCurrent(resourceID: resourceID, epoch: floorEpoch)
        try ensureSourceBunkerLoadIsCurrent(resourceID: resourceID, epoch: bunkerEpoch)
        try ensureSourceRampWeightLoadIsCurrent(resourceID: resourceID, epoch: rampEpoch)
        if let porchTicket { try porchLoadGeneration.requireCurrent(porchTicket) }
        if let waterLoadToken {
            try ensureWaterUV1LoadIsCurrent(resourceID: resourceID, token: waterLoadToken)
        }
#if DEBUG
        try ensureSourceDefaultDiagnosticLoadIsCurrent(resourceID: resourceID,
                                                        generation: sourceDefaultLoadGeneration)
#endif
        if loadedIDs.contains(resourceID) {
            if isWaterUV1Resource {
                guard #available(iOS 18.0, *),
                      let token = waterLoadToken,
                      let record = waterUV1LoadRecords[token],
                      waterUV1Preparation.isReady(record.ticket),
                      waterUV1PreparedMeshes[record.ticket] is RangeWaterUV1PreparedMesh else {
                    throw RangeResidencyCoordinatorError.loadFailed("water-uv1-cache-missing:\(resourceID)")
                }
            }
            if let textureKey {
                do {
                    _ = try textureLeaseBook.acquire(logicalID: resourceID, key: textureKey)
                } catch {
                    throw RangeResidencyCoordinatorError.loadFailed("texture-lease-identity:\(resourceID)")
                }
            }
            leases[resourceID, default: 0] += 1
            if let token = floorLoadToken { sourceFloorLoadAcquisitions[token] = resourceID }
            if isFloorResource { try await prepareReadySourceFloorMaterials(); try ensureSourceFloorLoadIsCurrent(resourceID: resourceID, epoch: floorEpoch); try rebindPortableMaterials() }
            floorLoadCompleted = true
            if let token = bunkerLoadToken { sourceBunkerLoadAcquisitions[token] = resourceID }
            if isBunkerResource { try await prepareReadySourceBunkerMaterials(); try ensureSourceBunkerLoadIsCurrent(resourceID: resourceID, epoch: bunkerEpoch); try rebindPortableMaterials() }
            if let token = rampLoadToken { sourceRampWeightLoadAcquisitions[token] = resourceID }
            if isRampResource { try await prepareReadySourceRampWeightBatch(); try ensureSourceRampWeightLoadIsCurrent(resourceID: resourceID, epoch: rampEpoch); try rebindPortableMaterials() }
            rampLoadCompleted = true
            bunkerLoadCompleted = true
            if let token = waterLoadToken {
                try ensureWaterUV1LoadIsCurrent(resourceID: resourceID, token: token)
                markWaterUV1LoadAcquired(token)
            }
            waterLoadCompleted = true
            return
        }
        switch resource.kind {
        case .model:
            if let variant = floorVariant {
                guard #available(iOS 18.0, *) else { throw RangeSuppliedTextureError.unsupportedPlatform(requiredIOS: 18) }
                let entity = try await loadSourceFloorEntity(variant: variant, epoch: floorEpoch!)
                try ensureSourceFloorLoadIsCurrent(resourceID: resourceID, epoch: floorEpoch)
                if loadedIDs.contains(resourceID) {
                    leases[resourceID, default: 0] += 1
                    if let token = floorLoadToken { sourceFloorLoadAcquisitions[token] = resourceID }
                    try await prepareReadySourceFloorMaterials()
                    try ensureSourceFloorLoadIsCurrent(resourceID: resourceID, epoch: floorEpoch)
                    try rebindPortableMaterials(); floorLoadCompleted = true
                    return
                }
#if DEBUG
                try ensureSourceDefaultDiagnosticLoadIsCurrent(resourceID: resourceID,
                                                                generation: sourceDefaultLoadGeneration)
#endif
                installRawModel(entity, resourceID: resourceID); models[resourceID] = nil
            } else if let resolved = bunkerResolved {
                guard #available(iOS 18.0, *) else { throw RangeSuppliedTextureError.unsupportedPlatform(requiredIOS: 18) }
                let entity = try await loadSourceBunkerEntity(resolved: resolved, resourceID: resourceID, url: url, epoch: bunkerEpoch!)
                try ensureSourceBunkerLoadIsCurrent(resourceID: resourceID, epoch: bunkerEpoch)
                if loadedIDs.contains(resourceID) {
                    leases[resourceID, default: 0] += 1
                    if let token = bunkerLoadToken { sourceBunkerLoadAcquisitions[token] = resourceID }
                    try await prepareReadySourceBunkerMaterials()
                    try ensureSourceBunkerLoadIsCurrent(resourceID: resourceID, epoch: bunkerEpoch)
                    try rebindPortableMaterials(); bunkerLoadCompleted = true
                    return
                }
#if DEBUG
                try ensureSourceDefaultDiagnosticLoadIsCurrent(resourceID: resourceID,
                                                                generation: sourceDefaultLoadGeneration)
#endif
                installRawModel(entity, resourceID: resourceID)
                // No raw placeholder is ever a selectable/published variant.
                models[resourceID] = nil
            } else {
                let entity = try await loadEntity(
                    resourceID: resourceID,
                    url: url,
                    cancellationKey: waterLoadToken.map { waterUV1CancellationKey($0) })
                if let porchTicket { try porchLoadGeneration.requireCurrent(porchTicket) }
                try ensureSourceRampWeightLoadIsCurrent(resourceID: resourceID, epoch: rampEpoch)
                if let token = waterLoadToken {
                    try ensureWaterUV1LoadIsCurrent(resourceID: resourceID, token: token)
                }
                if isWaterUV1Resource {
                    guard #available(iOS 18.0, *) else {
                        throw RangeResidencyCoordinatorError.loadFailed("water-uv1-api-unavailable:\(resourceID)")
                    }
                    try Task.checkCancellation()
                    guard let token = waterLoadToken,
                          let record = waterUV1LoadRecords[token] else {
                        throw RangeResidencyCoordinatorError.loadFailed("water-uv1-load-token:\(resourceID)")
                    }
                    try await prepareWaterUV1Mesh(resourceID: resourceID,
                                                  sourceEntity: entity,
                                                  ticket: record.ticket,
                                                  waiterID: record.waiterID,
                                                  loadToken: token)
                    try ensureWaterUV1LoadIsCurrent(resourceID: resourceID, token: token)
                    try Task.checkCancellation()
                }
                if isRampResource && loadedIDs.contains(resourceID) {
                    leases[resourceID, default: 0] += 1
                    if let token = rampLoadToken { sourceRampWeightLoadAcquisitions[token] = resourceID }
                    try await prepareReadySourceRampWeightBatch()
                    try ensureSourceRampWeightLoadIsCurrent(resourceID: resourceID, epoch: rampEpoch)
                    try rebindPortableMaterials(); rampLoadCompleted = true
                    return
                }
                if isWaterUV1Resource && loadedIDs.contains(resourceID) {
                    leases[resourceID, default: 0] += 1
                    if let token = waterLoadToken { markWaterUV1LoadAcquired(token) }
                    waterLoadCompleted = true
                    return
                }
#if DEBUG
                try ensureSourceDefaultDiagnosticLoadIsCurrent(resourceID: resourceID,
                                                                generation: sourceDefaultLoadGeneration)
#endif
                installRawModel(entity, resourceID: resourceID)
                // The imported source materials are never a Ramp-ready model.
                models[resourceID] = (isRampResource || isPorchResource || isWaterUV1Resource) ? nil : entity
            }
        case .texture:
            guard let textureKey else {
                throw RangeResidencyCoordinatorError.loadFailed("texture-identity:\(resourceID)")
            }
            registerTextureLoadWaiter(textureRequestToken, key: textureKey)
            let texture = try await loadTextureShared(resource: resource, url: url, key: textureKey,
                                                      verifiedRampData: verifiedRampData,
                                                      verifiedEXRTextureData: verifiedEXRTextureData,
                                                      transportPolicy: textureTransportPolicy)
            try ensureTextureLoadIsCurrent(resourceID: resourceID, token: textureRequestToken)
            try ensureSourceRampWeightLoadIsCurrent(resourceID: resourceID, epoch: rampEpoch)
#if DEBUG
            if resourceID == Native29SourceBaselineTexturePilot.sourceID,
               sourceBaselineOriginalTextureEvidence != nil, #available(iOS 18.0, *) {
                sourceBaselineOriginalTextureEvidence?["observedTexture"] = [
                    "width": texture.width, "height": texture.height,
                    "pixelFormatRawValue": texture.pixelFormat.rawValue,
                    "mipLevels": texture.mipmapLevelCount,
                    "semantic": String(describing: texture.semantic)]
                recordOriginalBaselineTextureStage("originalTextureImported")
            }
#endif
            // Two callers for one logical ID can both pass the initial
            // loadedIDs check before the shared decode task completes. The
            // first continuation commits the resource and its material
            // bindings; a later continuation is only another logical lease.
            // Re-acquire that lease without repeating the commit or replacing
            // the logical count with `1` (which would leak one physical ref).
            if loadedIDs.contains(resourceID) {
                do {
                    _ = try textureLeaseBook.acquire(logicalID: resourceID, key: textureKey)
                } catch {
                    if textureLeaseBook.physicalReferenceCount(for: textureKey) == 0 {
                        decodedTexturesByKey[textureKey] = nil
                    }
                    throw RangeResidencyCoordinatorError.loadFailed("texture-lease-identity:\(resourceID)")
                }
                decodedTexturesByKey[textureKey] = texture
                leases[resourceID, default: 0] += 1
                if let token = bunkerLoadToken { sourceBunkerLoadAcquisitions[token] = resourceID }
                if isBunkerResource { try await prepareReadySourceBunkerMaterials(); try ensureSourceBunkerLoadIsCurrent(resourceID: resourceID, epoch: bunkerEpoch); try rebindPortableMaterials() }
                if let token = rampLoadToken { sourceRampWeightLoadAcquisitions[token] = resourceID }
                if isRampResource { try await prepareReadySourceRampWeightBatch(); try ensureSourceRampWeightLoadIsCurrent(resourceID: resourceID, epoch: rampEpoch); try rebindPortableMaterials() }
                rampLoadCompleted = true
                bunkerLoadCompleted = true
                return
            }
            textures[resourceID] = texture
            do {
                _ = try textureLeaseBook.acquire(logicalID: resourceID, key: textureKey)
            } catch {
                textures[resourceID] = nil
                if textureLeaseBook.physicalReferenceCount(for: textureKey) == 0 {
                    decodedTexturesByKey[textureKey] = nil
                }
                throw RangeResidencyCoordinatorError.loadFailed("texture-lease-identity:\(resourceID)")
            }
            // Publish a decoded handle only after its first live logical
            // lease is committed. A canceled/stale shared task can therefore
            // never leave zero-reference storage in the cache.
            decodedTexturesByKey[textureKey] = texture
            // The completed result belongs to this key generation. The task
            // remains reachable until every registered waiter has either
            // acquired its lease or retired; an alias that is still resuming
            // can therefore use the same result without a second decode.
        case .environment:
            let environment = try await loadEnvironment(resourceID: resourceID,
                                                         url: url,
                                                         verifiedEXRData: verifiedEXREnvironmentData)
            environments[resourceID] = environment
        case .scalarField:
            guard let descriptor = resource.scalarField else {
                throw RangeResidencyCoordinatorError.loadFailed("scalar-field-descriptor:\(resourceID)")
            }
            let data = try Data(contentsOf: url, options: [.mappedIfSafe])
            let field = try RangeGrassScalarField(data: data, descriptor: descriptor)
            guard #available(iOS 18.0, *) else {
                throw RangeResidencyCoordinatorError.loadFailed("grass-field-requires-iOS18:\(resourceID)")
            }
            let layout = try RangeGrassMaterialRuntime.layout(for: field)
            let compatibilityUsages = grassCompatibilityUsages(fieldResourceID: resourceID)
            let residentEstimate = field.estimatedResidentBytes(
                layout: layout,
                compatibilityMaterialCount: RangeGrassMaterialRuntime.requiresCompatibilityPath ? compatibilityUsages.count : 0
            )
            guard resource.estimatedDecodedBytes >= residentEstimate else {
                throw RangeResidencyCoordinatorError.loadFailed("grass-field-residency-estimate:\(resourceID)")
            }
            let atlas = try await RangeGrassMaterialRuntime.makeAtlas(for: field, name: resourceID)
            var compatibilityAtlases: [String: TextureResource] = [:]
            if RangeGrassMaterialRuntime.requiresCompatibilityPath {
                for usage in compatibilityUsages {
                    guard let material = manifest.materials.first(where: { $0.id == usage.materialID }),
                          let binding = material.grassField, binding.fieldResourceID == resourceID else { continue }
                    let key = compatibilityAtlasKey(fieldResourceID: resourceID, modelResourceID: usage.modelResourceID, materialID: material.id)
                    let maps = material.mapResourceIDs
                    let flags = SIMD4<Float>(
                        maps["normal"] != nil || maps["normalResourceID"] != nil ? 1 : 0,
                        maps["metallic"] != nil || maps["metallicResourceID"] != nil || maps["Metallic"] != nil ? 1 : 0,
                        maps["roughness"] != nil || maps["roughnessResourceID"] != nil ? 1 : 0,
                        maps["emission"] != nil || maps["emissive"] != nil || maps["emissionResourceID"] != nil ? 1 : 0
                    )
                    compatibilityAtlases[key] = try await RangeGrassMaterialRuntime.makeCompatibilityAtlas(
                        for: field, binding: binding, name: key, layout: layout, mapFlags: flags,
                        textureLookupAllowed: usage.textureLookupAllowed)
                }
            }
            scalarFields[resourceID] = field
            grassFieldAtlasLayouts[resourceID] = layout
            grassFieldAtlases[resourceID] = atlas
            grassCompatibilityAtlases.merge(compatibilityAtlases) { _, new in new }
        case .turfSpatialStream:
            guard let descriptor = resource.turfSpatial else {
                throw RangeResidencyCoordinatorError.loadFailed("turf-stream-descriptor:\(resourceID)")
            }
            // A candidate stream is intentionally available only through the
            // explicit QA admission method above.  The normal loader must not
            // become permissive just because its JSON index is well-formed.
            guard admits(resource, mode: admissionMode) else {
                throw RangeResidencyCoordinatorError.loadFailed(
                    "turf-admission:\(resourceID):\(admissionMode.rawValue)")
            }
            let indexPath = url.path
            let indexData = try await Task.detached(priority: .userInitiated) {
                try Data(contentsOf: URL(fileURLWithPath: indexPath), options: [.mappedIfSafe])
            }.value
            // Mesh-only sparse turf is represented by profile-specific USDZ
            // model dependencies. The JSON index is still hash-bound by the
            // resource loader, but it has no point stream to decode; the
            // scene selector consumes descriptor.sparseLODResources and the
            // normal model loader owns each selected chunk.
            if descriptor.meshOnlySparse == true {
                let sparseRowsAdmitted: Bool
                if admissionMode == .candidateQA {
                    sparseRowsAdmitted = !(descriptor.sparseLODResources ?? []).isEmpty
                } else if admissionMode == .diagnosticValidation {
                    guard let permit = native29DiagnosticPermit else {
                        throw RangeResidencyCoordinatorError.loadFailed("diagnostic-permit-missing:\(resourceID)")
                    }
                    sparseRowsAdmitted = (descriptor.sparseLODResources ?? []).allSatisfy { permit.admits(row: $0) }
                } else {
                    sparseRowsAdmitted = (descriptor.sparseLODResources ?? []).allSatisfy(\.isFinalRuntimeLoadable)
                }
                guard let sparse = descriptor.sparseLODResources, !sparse.isEmpty,
                      sparseRowsAdmitted,
                      indexData.count <= Int(descriptor.indexDecodedBytes) else {
                    throw RangeResidencyCoordinatorError.loadFailed("turf-sparse-descriptor-mismatch:\(resourceID)")
                }
                turfStreams[resourceID] = nil
                turfBlockCaches[resourceID] = nil
                loadedIDs.insert(resourceID)
                leases[resourceID] = 1
                do {
                    try rebindPortableMaterials()
                } catch {
                    loadedIDs.remove(resourceID)
                    leases[resourceID] = nil
                    throw error
                }
                return
            }
            let streamURL = root.appendingPathComponent(descriptor.streamPath)
            guard streamURL.path.hasPrefix(root.path + "/"),
                  FileManager.default.fileExists(atPath: streamURL.path) else {
                throw RangeResidencyCoordinatorError.loadFailed("missing-turf-stream:\(descriptor.streamPath)")
            }
            let streamPath = streamURL.path
            let expectedStreamHash = descriptor.streamSHA256.lowercased()
            let streamDigest = try await Task.detached(priority: .userInitiated) {
                try Self.sha256File(at: URL(fileURLWithPath: streamPath))
            }.value
            guard streamDigest == expectedStreamHash else {
                throw RangeResidencyCoordinatorError.loadFailed("sha256:turf-stream:\(resourceID)")
            }
            let preparation: RangeTurfSpatialLoadPreparation
            do {
                preparation = try await Task.detached(priority: .userInitiated) {
                    try RangeTurfSpatialLoadPreparation.prepare(
                        indexData: indexData,
                        streamURL: streamURL,
                        descriptor: descriptor)
                }.value
            } catch let error as RangeTurfSpatialStreamError {
                // Keep the exact portable decoder stage visible to the
                // coordinator. The normal UI still receives a bounded
                // loadFailed string, but diagnostic evidence can distinguish
                // schema/descriptor/hash failures without exposing paths or
                // swallowing the underlying contract reason.
                throw RangeResidencyCoordinatorError.loadFailed(
                    "turf-stream-decode:\(resourceID):\(error.diagnosticDescription)")
            } catch {
                throw RangeResidencyCoordinatorError.loadFailed(
                    "turf-stream-decode:\(resourceID):unknown")
            }
            turfStreams[resourceID] = preparation.stream
            turfBlockCaches[resourceID] = preparation.blockCache
        case .turfOperationFields:
            guard let descriptor = resource.turfOperationFields else {
                throw RangeResidencyCoordinatorError.loadFailed("turf-operation-descriptor:\(resourceID)")
            }
            let operationURL = root.appendingPathComponent(descriptor.operationPath)
            guard operationURL.path.hasPrefix(root.path + "/"),
                  FileManager.default.fileExists(atPath: operationURL.path) else {
                throw RangeResidencyCoordinatorError.loadFailed("missing-turf-operation:\(descriptor.operationPath)")
            }
            let operationPath = operationURL.path
            let expectedOperationHash = descriptor.operationSHA256.lowercased()
            let operationDigest = try await Task.detached(priority: .userInitiated) {
                try Self.sha256File(at: URL(fileURLWithPath: operationPath))
            }.value
            guard operationDigest == expectedOperationHash else {
                throw RangeResidencyCoordinatorError.loadFailed("sha256:turf-operation:\(resourceID)")
            }
            let operation = try await Task.detached(priority: .userInitiated) {
                try RangeTurfOperationStream(operationURL: operationURL,
                                              expectedSourceHash: descriptor.sourceHash,
                                              expectedPointCount: descriptor.pointCount,
                                              expectedHeaderBytes: descriptor.headerBytes)
            }.value
            try await Task.detached(priority: .userInitiated) {
                try operation.verifyHash(expected: descriptor.operationSHA256)
            }.value
            turfOperationStreams[resourceID] = operation
        case .sourceRoleQualificationCatalog:
            guard let data = verifiedSourceRoleQualificationData else {
                throw RangeResidencyCoordinatorError.loadFailed("source-role-qualification-buffer:\(resourceID)")
            }
            guard let catalog = try? JSONDecoder().decode(RangeSourceRoleQualificationCatalog.self, from: data),
                  (catalog.schemaID == RangeSourceRoleQualificationCatalog.schema ||
                   catalog.schemaID == RangeSourceRoleQualificationCatalog.compactSchema),
                  catalog.isStructurallyValid else {
                throw RangeResidencyCoordinatorError.loadFailed("source-role-qualification-catalog:\(resourceID)")
            }
            sourceRoleQualificationCatalogs[resourceID] = catalog
            sourceRoleQualificationCatalogVerifiedSHA256[resourceID] = resource.sha256
        }
        if let porchTicket { try porchLoadGeneration.requireCurrent(porchTicket) }
        try ensureSourceFloorLoadIsCurrent(resourceID: resourceID, epoch: floorEpoch)
        if let token = waterLoadToken {
            try ensureWaterUV1LoadIsCurrent(resourceID: resourceID, token: token)
        }
#if DEBUG
        try ensureSourceDefaultDiagnosticLoadIsCurrent(resourceID: resourceID,
                                                        generation: sourceDefaultLoadGeneration)
#endif
        loadedIDs.insert(resourceID)
        leases[resourceID] = 1
        if let token = waterLoadToken {
            markWaterUV1LoadAcquired(token)
        }
        if let token = floorLoadToken { sourceFloorLoadAcquisitions[token] = resourceID }
        if let token = bunkerLoadToken { sourceBunkerLoadAcquisitions[token] = resourceID }
        if let token = rampLoadToken { sourceRampWeightLoadAcquisitions[token] = resourceID }
        do {
            if isFloorResource {
                try await prepareReadySourceFloorMaterials()
                try ensureSourceFloorLoadIsCurrent(resourceID: resourceID, epoch: floorEpoch)
            }
            if isRampResource {
                try await prepareReadySourceRampWeightBatch()
                try ensureSourceRampWeightLoadIsCurrent(resourceID: resourceID, epoch: rampEpoch)
            }
            if isBunkerResource {
                try await prepareReadySourceBunkerMaterials()
                try ensureSourceBunkerLoadIsCurrent(resourceID: resourceID, epoch: bunkerEpoch)
            }
            try rebindPortableMaterials()
            rampLoadCompleted = true
            bunkerLoadCompleted = true
            floorLoadCompleted = true
            if let token = waterLoadToken {
                try ensureWaterUV1LoadIsCurrent(resourceID: resourceID, token: token)
            }
            waterLoadCompleted = true
        } catch {
            // Its defer releases only this continuation's live acquisition.
            // A canceled old await cannot erase a newer same-ID load/cache.
            if isBunkerResource || isRampResource || isFloorResource || isWaterUV1Resource { throw error }
            if let entity = models[resourceID] {
                for modelEntity in modelEntities(in: entity) { sourceMaterialKeys[ObjectIdentifier(modelEntity)] = nil }
            }
            loadedIDs.remove(resourceID)
            leases[resourceID] = nil
            models[resourceID] = nil
            retireRawModel(resourceID: resourceID)
            modelVariants[resourceID] = nil
            modelVariantDependencies[resourceID] = nil
            shadowOnlyCasterVariants = shadowOnlyCasterVariants.filter { !$0.key.hasPrefix("\(resourceID)|") }
            boundMaterialSignatures[resourceID] = nil
            textures[resourceID] = nil
            if let textureKey {
                _ = textureLeaseBook.release(logicalID: resourceID)
                if textureLeaseBook.physicalReferenceCount(for: textureKey) == 0 {
                    decodedTexturesByKey[textureKey] = nil
                }
            }
            environments[resourceID] = nil
#if DEBUG && targetEnvironment(simulator)
            native29SourceWorldEvidence[resourceID] = nil
#endif
            scalarFields[resourceID] = nil
            grassFieldAtlases[resourceID] = nil
            grassFieldAtlasLayouts[resourceID] = nil
            grassCompatibilityAtlases = grassCompatibilityAtlases.filter { !$0.key.hasPrefix("\(resourceID):") }
            turfStreams[resourceID] = nil
            turfBlockCaches[resourceID] = nil
            turfOperationStreams[resourceID] = nil
            sourceRoleQualificationCatalogs[resourceID] = nil
            sourceRoleQualificationCatalogVerifiedSHA256[resourceID] = nil
            throw error
        }
    }

    private func resolvedURL(for resource: RangeBakedResource) throws -> URL {
#if DEBUG
        if manifest.lighting?.cameraSkyResourceID == resource.id,
           manifest.lighting?.sourceCameraSkyProgram?.schemaID == RangeBakedSourceCameraSkyProgram.expectedRawSchemaID {
            guard native29DiagnosticPermit != nil,
                  resource.id == RangeBakedSourceCameraSkyProgram.expectedRawResourceID,
                  resource.kind == .environment,
                  resource.sha256.caseInsensitiveCompare(RangeBakedSourceCameraSkyProgram.expectedRawResourceSHA256) == .orderedSame,
                  resource.path == "\(RangeSourceCameraSkyRawContext.namespace)/\(RangeSourceCameraSkyRawContext.sourceFilename)",
                  manifest.lighting?.environmentResourceID != resource.id else {
                throw RangeResidencyCoordinatorError.loadFailed("raw-camera-sky-binding-invalid")
            }
            guard let binding = rawCameraSkyBinding else {
                throw RangeResidencyCoordinatorError.loadFailed("raw-camera-sky-context-binding-invalid")
            }
            do {
                try binding.validate(resource: resource,
                                     lighting: manifest.lighting,
                                     packageRoot: root,
                                     diagnosticPermit: native29DiagnosticPermit)
            } catch {
                throw RangeResidencyCoordinatorError.loadFailed(
                    "raw-camera-sky-context-binding-invalid:\(error)")
            }
            return binding.sourceURL
        }
#endif
        return root.appendingPathComponent(resource.path)
    }

#if DEBUG
    /// Loads only the allowlisted V75 source baseline. This stays separate
    /// from planner/residency admission: the manifest and the diagnostic
    /// permit are still validated, but no production/candidate decision is
    /// mutated and no forest instance is assembled.
    @available(iOS 26.0, *)
    func loadSourceBaseline(contract: Native29SourceBaselineContract,
                            profileID: String) async throws -> (entity: Entity,
                                                                environment: EnvironmentResource,
                                                                resourceIDs: Set<String>) {
        guard contract.validate(manifest: manifest).isEmpty else {
            throw RangeResidencyCoordinatorError.loadFailed("source-baseline-contract-manifest")
        }
        guard let lod = contract.resolvedLOD(in: manifest, profileID: profileID),
              let model = resources[lod.resourceID],
              model.kind == .model,
              model.sha256.caseInsensitiveCompare(Native29SourceBaselineContract.expectedCanonicalUSDZSHA256) == .orderedSame,
              let environmentResource = resources[contract.environment.resourceID],
              environmentResource.kind == .environment else {
            throw RangeResidencyCoordinatorError.loadFailed("source-baseline-resource-allowlist")
        }
        let textureIDs = contract.materials.flatMap { $0.mapResourceIDs.values }
        let requestedIDs = Set(textureIDs + [contract.environment.resourceID, lod.resourceID])
        guard requestedIDs.allSatisfy({ resources[$0] != nil }) else {
            throw RangeResidencyCoordinatorError.loadFailed("source-baseline-dependency-allowlist")
        }
        // Only this dedicated baseline loader may opt into the separately
        // staged representation. Normal Range/candidate loading never sets it.
        let pilotRoot = root.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(Native29SourceBaselineTexturePilot.namespace, isDirectory: true)
        if FileManager.default.fileExists(atPath: pilotRoot.path) {
            guard loadedIDs.isEmpty, let source = resources[Native29SourceBaselineTexturePilot.sourceID] else {
                throw RangeResidencyCoordinatorError.loadFailed("source-baseline-pilot-loader-not-fresh")
            }
            let contextData = try Data(contentsOf: pilotRoot.appendingPathComponent(Native29SourceBaselineTexturePilot.contextFile))
            let derivativeData = try Data(contentsOf: pilotRoot.appendingPathComponent(Native29SourceBaselineTexturePilot.derivativeMember))
            try Native29SourceBaselineTexturePilot.validate(source: source, contextData: contextData, derivativeData: derivativeData)
            sourceBaselineTexturePilotData = derivativeData
        } else {
            sourceBaselineOriginalTextureEvidence = [
                "representation": "originalSealedSource", "pilotNamespaceStaged": false,
                "originalResourceID": Native29SourceBaselineTexturePilot.sourceID,
                "originalSHA256": Native29SourceBaselineTexturePilot.sourceSHA256,
                "originalBytes": 2_462_999, "importedRepresentationSHA256": NSNull(),
                "semantic": "normal", "colorSpace": "linear-non-color",
                "stage": "originalSelected", "gpuAllocationBytes": NSNull(),
                "numericReadbackPerformed": false]
            recordOriginalBaselineTextureStage("originalSelected")
        }
        let initiallyLoaded = loadedIDs
        do {
            // Decode maps/environment first so the existing material rebinder
            // can construct the exact branch UV1 and leaf live-color variants
            // when the canonical model is committed last.
            for resourceID in textureIDs.sorted() {
                try Task.checkCancellation()
                try await load(resourceID: resourceID, admissionMode: .diagnosticValidation)
            }
            try Task.checkCancellation()
            try await load(resourceID: contract.environment.resourceID, admissionMode: .diagnosticValidation)
            try Task.checkCancellation()
            try await load(resourceID: lod.resourceID, admissionMode: .diagnosticValidation)
            guard let sourceEntity = entity(for: lod.resourceID),
                  let environment = environment(for: contract.environment.resourceID) else {
                throw RangeResidencyCoordinatorError.loadFailed("source-baseline-loaded-resources")
            }
            return (sourceEntity.clone(recursive: true), environment, requestedIDs)
        } catch {
            // A failed source-baseline load is private to this loader. Release
            // every lease acquired by this attempt, including a partial map or
            // model load, before the caller can discard the loader.
            for resourceID in loadedIDs.subtracting(initiallyLoaded) {
                release(resourceID: resourceID)
            }
            throw error
        }
    }

    /// Loads one already-validated canonical model row into this retained
    /// baseline loader. Texture/environment/context validation belongs to the
    /// initial load; picker changes reuse those leases and only resolve a
    /// different profile model when necessary.
    @available(iOS 26.0, *)
    func loadSourceBaselineModel(resourceID: String) async throws -> Entity {
        guard let resource = resources[resourceID],
              resource.kind == .model,
              resource.sha256.caseInsensitiveCompare(Native29SourceBaselineContract.expectedCanonicalUSDZSHA256) == .orderedSame else {
            throw RangeResidencyCoordinatorError.loadFailed("source-baseline-model-allowlist")
        }
        if leases[resourceID] == nil {
            try await load(resourceID: resourceID, admissionMode: .diagnosticValidation)
        }
        guard let sourceEntity = entity(for: resourceID) else {
            throw RangeResidencyCoordinatorError.loadFailed("source-baseline-model-loaded")
        }
        return sourceEntity.clone(recursive: true)
    }

    /// Rebinds only the authored leaf slot on a baseline clone. The existing
    /// loader has already constructed the full source map variants; this
    /// method changes the typed sourceRandom uniform without touching any
    /// other material slot or the shared cached template.
    @available(iOS 26.0, *)
    func sourceBaselineEntity(_ entity: Entity,
                              contract: Native29SourceBaselineContract,
                              resourceID: String,
                              sourceRandom: Double,
                              transformColumnMajor: [Double]) throws -> (entity: Entity, matchedLeafSlots: Int, modelEntityCount: Int) {
        guard let prototype = manifest.prototypes.first(where: { $0.id == contract.prototypeID }),
              let lod = prototype.lods.first(where: { $0.resourceID == resourceID }),
              let leafID = contract.materials.first(where: { $0.shaderRecipeID == "treeSmall02LiveV1" })?.id,
              let leafRandom = try? RangeTreeLeafMaterialVariant(sourceRandom: sourceRandom),
              transformColumnMajor.count == 16,
              transformColumnMajor.allSatisfy(\.isFinite),
              abs(transformColumnMajor[15] - 1) <= 0.0001,
              abs(transformColumnMajor[3]) <= 0.0001,
              abs(transformColumnMajor[7]) <= 0.0001,
              abs(transformColumnMajor[11]) <= 0.0001 else {
            throw RangeResidencyCoordinatorError.loadFailed("source-baseline-leaf-binding")
        }
        let clone = entity.clone(recursive: true)
        let transform = simd_float4x4(columns: (
            SIMD4(Float(transformColumnMajor[0]), Float(transformColumnMajor[1]), Float(transformColumnMajor[2]), Float(transformColumnMajor[3])),
            SIMD4(Float(transformColumnMajor[4]), Float(transformColumnMajor[5]), Float(transformColumnMajor[6]), Float(transformColumnMajor[7])),
            SIMD4(Float(transformColumnMajor[8]), Float(transformColumnMajor[9]), Float(transformColumnMajor[10]), Float(transformColumnMajor[11])),
            SIMD4(Float(transformColumnMajor[12]), Float(transformColumnMajor[13]), Float(transformColumnMajor[14]), Float(transformColumnMajor[15]))))
        var matchedLeafSlots = 0
        var modelEntityCount = 0
        for modelEntity in modelEntities(in: clone) {
            guard var component = modelEntity.model else { continue }
            guard let identity = modelEntity.components[
                RangeCanonicalMaterialSlotIdentityComponent.self]?.table,
                  identity.resourceID == resourceID else {
                throw RangeResidencyCoordinatorError.loadFailed(
                    "source-baseline-leaf-slot-identity-missing")
            }
            guard identity.slots.count == component.materials.count else {
                throw RangeResidencyCoordinatorError.loadFailed(
                    "source-baseline-leaf-slot-identity-count")
            }
            modelEntityCount += 1
            guard identity.variantMaterialIDs.contains(leafID) else {
                continue
            }
            var materials = component.materials
            for index in materials.indices {
                guard identity.isUsed(at: index), identity.materialID(at: index) == leafID else {
                    continue
                }
                guard materials[index] is CustomMaterial else {
                    throw RangeResidencyCoordinatorError.loadFailed(
                        "source-baseline-leaf-slot-material-type")
                }
                materials[index] = try makeTreeLeafMaterial(materialID: leafID,
                                                             sourceRandom: Float(leafRandom.sourceRandom))
                matchedLeafSlots += 1
            }
            component.materials = materials
            modelEntity.model = component
        }
        guard matchedLeafSlots > 0, modelEntityCount > 0 else {
            throw RangeResidencyCoordinatorError.loadFailed("source-baseline-leaf-slot-not-found")
        }
        // Keep imported node transforms intact. The sealed placement belongs
        // to an explicit owner container, just as normal scene assembly keeps
        // prototype-local transforms below the instance transform.
        let ownerRoot = Entity()
        ownerRoot.name = "native29.source-baseline.owner-root"
        ownerRoot.transform.matrix = transform
        ownerRoot.addChild(clone)
        return (ownerRoot, matchedLeafSlots, modelEntityCount)
    }
#endif

    func release(resourceID: String) {
        guard let count = leases[resourceID] else {
            // A release may race an unpublished water import. There is no
            // logical lease to decrement yet, but the in-flight waiters still
            // own the preparation generation and must be retired explicitly.
            let waterTokens = waterUV1LoadRecords
                .filter { $0.value.resourceID == resourceID && $0.value.state == .preparing }
                .map(\.key)
            for token in waterTokens {
                cancelWaterUV1Load(token)
            }
            return
        }
        let textureKey = textureLeaseBook.key(for: resourceID)
        if count > 1 {
            leases[resourceID] = count - 1
            if textureKey != nil {
                _ = textureLeaseBook.release(logicalID: resourceID)
            }
            return
        }
        retireSourceFloorPreparation(dependingOn: resourceID)
        sourceFloorLoadAcquisitions = sourceFloorLoadAcquisitions.filter { $0.value != resourceID }
        retirePorchPreparation(dependingOn: resourceID)
        retireSourceRampWeightPreparation(dependingOn: resourceID)
        sourceRampWeightLoadAcquisitions = sourceRampWeightLoadAcquisitions.filter { $0.value != resourceID }
        retireSourceBunkerPreparation(dependingOn: resourceID)
        sourceBunkerLoadAcquisitions = sourceBunkerLoadAcquisitions.filter { $0.value != resourceID }
        if !waterUV1LoadRecords.values.contains(where: {
            $0.resourceID == resourceID && $0.state == .preparing
        }) {
            retireWaterUV1Preparation(resourceID: resourceID)
        }
        // Only an input bound by the currently committed material variants
        // can invalidate the coupled decision. A profile alias may declare
        // the same field in the manifest while remaining inactive; retiring
        // that unselected resource must not darken the displayed transaction.
        let retiresForestShadowInput = boundForestShadowResourceIDs.contains(resourceID)
        // Retiring an active field input invalidates the coupled activation
        // decision before any source material can be reused. The next load
        // starts from the unmultiplied fallback and must earn activation again.
        if retiresForestShadowInput && forestShadowConsumerEnabled {
            forestShadowConsumerEnabled = false
        }
        if let entity = models[resourceID] {
            for modelEntity in modelEntities(in: entity) { sourceMaterialKeys[ObjectIdentifier(modelEntity)] = nil }
        }
        if let entity = rawModels[resourceID] {
            for modelEntity in modelEntities(in: entity) { sourceMaterialKeys[ObjectIdentifier(modelEntity)] = nil }
        }
        if let variants = modelVariants[resourceID] {
            for entity in variants.values {
                for modelEntity in modelEntities(in: entity) { sourceMaterialKeys[ObjectIdentifier(modelEntity)] = nil }
            }
        }
        // A released texture/field can participate in many material aliases.
        // Invalidate only dependent aliases; raw imported geometry and
        // unrelated profile variants stay resident until their own lease
        // retires. The next dependency completion rebuilds exact signatures.
        if resources[resourceID]?.kind == .texture || resources[resourceID]?.kind == .scalarField {
            invalidateMaterialVariants(dependingOn: resourceID)
        }
        leases[resourceID] = nil
        loadedIDs.remove(resourceID)
        models[resourceID] = nil
        retireRawModel(resourceID: resourceID)
        modelVariants[resourceID] = nil
        modelVariantDependencies[resourceID] = nil
        shadowOnlyCasterVariants = shadowOnlyCasterVariants.filter { !$0.key.hasPrefix("\(resourceID)|") }
        boundMaterialSignatures[resourceID] = nil
        if let materialIDs = treeLeafFactoryMaterialIDsByResource.removeValue(forKey: resourceID) {
            let stillReferenced = Set(treeLeafFactoryMaterialIDsByResource.values.joined())
            for materialID in materialIDs where !stillReferenced.contains(materialID) {
                treeLeafMaterialFactories[materialID] = nil
                treeLeafFactoryResourcesByMaterialID[materialID] = nil
                treeLeafFactoryGenerations[materialID, default: 0] &+= 1
                if #available(iOS 26.0, *) {
                    treeLeafVariantCache = treeLeafVariantCache.filter { !$0.key.hasPrefix("factory=\(materialID):") }
                }
            }
        }
        textures[resourceID] = nil
        if let textureKey {
            let retirement = textureLeaseBook.release(logicalID: resourceID)
            if retirement == .physicalStorageRetired {
                decodedTexturesByKey[textureKey] = nil
            }
        }
        environments[resourceID] = nil
#if DEBUG && targetEnvironment(simulator)
        native29SourceWorldEvidence[resourceID] = nil
#endif
        scalarFields[resourceID] = nil
        grassFieldAtlases[resourceID] = nil
        grassFieldAtlasLayouts[resourceID] = nil
        grassCompatibilityAtlases = grassCompatibilityAtlases.filter { !$0.key.hasPrefix("\(resourceID):") }
        turfStreams[resourceID] = nil
        turfBlockCaches[resourceID] = nil
        turfOperationStreams[resourceID] = nil
        sourceRoleQualificationCatalogs[resourceID] = nil
        sourceRoleQualificationCatalogVerifiedSHA256[resourceID] = nil
        boundForestShadowResourceIDs.remove(resourceID)
        boundForestShadowVariantKeys = boundForestShadowVariantKeys.filter { !$0.hasPrefix("\(resourceID)|") }
        expectedForestShadowVariantKeys = expectedForestShadowVariantKeys.filter { !$0.hasPrefix("\(resourceID)|") }
        forestShadowVariantProof = forestShadowVariantProof.filter { !$0.key.hasPrefix("\(resourceID)|") }
        forestShadowVariantSlotProof = forestShadowVariantSlotProof.filter { !$0.key.hasPrefix("\(resourceID)|") }
        if retiresForestShadowInput {
            try? rebindPortableMaterials()
        }
    }

    func cancel(resourceID: String) {
        retireSourceFloorPreparation(dependingOn: resourceID)
        for token in sourceFloorLoadAcquisitions.filter({ $0.value == resourceID }).map(\.key) {
            sourceFloorLoadAcquisitions[token] = nil; release(resourceID: resourceID)
        }
        retirePorchPreparation(dependingOn: resourceID)
        retireSourceRampWeightPreparation(dependingOn: resourceID)
        for token in sourceRampWeightLoadAcquisitions.filter({ $0.value == resourceID }).map(\.key) {
            sourceRampWeightLoadAcquisitions[token] = nil
            release(resourceID: resourceID)
        }
        retireSourceBunkerPreparation(dependingOn: resourceID)
        let acquired = sourceBunkerLoadAcquisitions.filter { $0.value == resourceID }.map(\.key)
        for token in acquired {
            sourceBunkerLoadAcquisitions[token] = nil
            release(resourceID: resourceID)
        }
        // UV1 preparation is an unpublished native carrier. Cancel only the
        // exact waiter(s) owned by this resource ID. A sibling waiter keeps
        // the shared preparation task alive; the final unpublished waiter
        // retires its ticket and cache, which makes every late completion
        // fail the current-generation check.
        let waterTokens = waterUV1LoadRecords
            .filter { $0.value.resourceID == resourceID }
            .map(\.key)
        for token in waterTokens {
            cancelWaterUV1Load(token)
        }
        // Invalidate every active continuation for this logical ID before
        // touching the shared physical task. A different logical alias may
        // keep that task alive, but this ID must still fail closed when its
        // await resumes.
        let tokens = textureLoadRequestTokens.removeValue(forKey: resourceID) ?? []
        // Model/environment/field publishers are not aliased by the texture
        // content-key ledger, so retain their direct cancellation hook. The
        // texture hook belongs to the shared key generation and is therefore
        // intentionally reached only from removeTextureLoadWaiter when the
        // final key waiter retires.
        if resources[resourceID]?.kind != .texture {
            cancelRequests[resourceID]?()
            cancelRequests[resourceID] = nil
        }
        // Remove only the exact waiter continuations owned by this request.
        // A later same-ID request has different tokens and remains live. The
        // shared TextureResource publisher is canceled by
        // `retireCompletedTextureLoadGeneration` only after this is the last
        // key waiter; canceling the creator's resource-ID closure here would
        // incorrectly kill an alias that is still awaiting the same decode.
        for token in tokens {
            removeTextureLoadWaiter(token)
        }
    }

    private var sourceRampWeightResidentIDs: Set<String> {
        Set(leases.filter { $0.value > 0 && loadedIDs.contains($0.key) && decodedResourceIsResident($0.key) }.keys)
    }

    private func retirePorchPreparation(dependingOn resourceID: String) {
        guard let cohort = preparedPorchCohort, cohort.resourceIDs.contains(resourceID) else { return }
        porchLoadGeneration.retire(resourceID)
        // Keep raw imported geometry and unrelated profile aliases. Detached
        // templates holding this retired input become unavailable immediately,
        // including cancellation before the next material rebind.
        for modelID in Set(cohort.variants.map { $0.model.id }) {
            let dependencies = modelVariantDependencies[modelID] ?? [:]
            let affected = RangePorchDiagnosticContract.retiredVariantSignatures(
                resourceID: resourceID, modelResourceID: modelID, dependenciesBySignature: dependencies)
            guard !affected.isEmpty else { continue }
            for signature in affected {
                if let entity = modelVariants[modelID]?.removeValue(forKey: signature) {
                    for modelEntity in modelEntities(in: entity) { sourceMaterialKeys[ObjectIdentifier(modelEntity)] = nil }
                }
                modelVariantDependencies[modelID]?[signature] = nil
            }
            boundMaterialSignatures[modelID] = nil
            let remaining = modelVariantDependencies[modelID] ?? [:]
            if let replacement = RangeCanonicalWire.utf8Sorted(Array(remaining.keys)).first {
                models[modelID] = modelVariants[modelID]?[replacement]
            } else { models[modelID] = nil }
        }
    }

    private func ensureSourceRampWeightLoadIsCurrent(resourceID: String, epoch: UInt64?) throws {
        guard let epoch else { return }
        try Task.checkCancellation()
        guard sourceRampWeightEpochs[resourceID, default: 0] == epoch else { throw CancellationError() }
    }

    private func retireSourceRampWeightPreparation(dependingOn resourceID: String) {
        guard let cohort = preparedSourceRampWeightCohort, cohort.requiredResourceIDs.contains(resourceID) else { return }
        sourceRampWeightEpochs[resourceID, default: 0] &+= 1
        for ticket in sourceRampWeightPreparation.retire(dependingOn: resourceID) {
            sourceRampWeightTasks.removeValue(forKey: ticket)?.cancel()
            if sourceRampWeightBatch?.ticket == ticket { sourceRampWeightBatch = nil }
        }
        // Raw geometry can remain leased. No bound three-slot template may
        // survive the loss of one sibling, a generation or a live texture.
        models[cohort.model.id] = nil
        modelVariants[cohort.model.id] = nil
        modelVariantDependencies[cohort.model.id] = nil
        boundMaterialSignatures[cohort.model.id] = nil
    }

    private func prepareReadySourceRampWeightBatch() async throws {
        guard let cohort = try sourceRampWeightBinding.get(), rawModels[cohort.model.id] != nil else { return }
        guard #available(iOS 18.0, *) else { throw RangeSourceRampWeightError.unsupportedPlatform(requiredIOS: 18) }
        guard let ticket = sourceRampWeightPreparation.begin(identity: cohort.preparationIdentity,
            modelResourceID: cohort.model.id, materialIDs: cohort.materialIDs,
            mapIDs: cohort.mapResourceIDs, residentIDs: sourceRampWeightResidentIDs) else { return }
        if sourceRampWeightPreparation.isReady(ticket), sourceRampWeightBatch?.ticket == ticket { return }
        let task: Task<[String: CustomMaterial], Error>
        if let existing = sourceRampWeightTasks[ticket] { task = existing }
        else {
            task = Task { @MainActor [weak self] in
                try await RangeSourceRampWeightMaterialRuntime.makeBatch(resolved: cohort, ticket: ticket,
                    resources: { [weak self] in
                        guard let self else { throw CancellationError() }
                        let live = self.sourceRampWeightResidentIDs
                        try self.sourceRampWeightPreparation.requireCurrent(ticket, residentIDs: live)
                        return (ticket, self.textures.filter { cohort.mapResourceIDs.contains($0.key) }, live)
                    })
            }
            sourceRampWeightTasks[ticket] = task
        }
        do {
            let materials = try await task.value
            sourceRampWeightTasks[ticket] = nil
            guard sourceRampWeightPreparation.isCurrent(ticket) else { return }
            guard sourceRampWeightPreparation.publish(ticket, materialIDs: Set(materials.keys),
                residentIDs: sourceRampWeightResidentIDs) else {
                retireSourceRampWeightPreparation(dependingOn: cohort.model.id)
                return
            }
            sourceRampWeightBatch = (ticket, materials)
        } catch {
            sourceRampWeightTasks[ticket] = nil
            guard sourceRampWeightPreparation.isCurrent(ticket) else { return }
            retireSourceRampWeightPreparation(dependingOn: cohort.model.id)
            throw error
        }
    }

    private func porchReadinessIdentity(bindings: [String:String], modelResourceID: String) -> String {
        guard let c = preparedPorchCohort, !Set(bindings.values).isDisjoint(with: c.materialIDs),
              let v = try? c.variant(modelResourceID:modelResourceID,bindings:bindings) else { return "" }
        return "|porch=" + v.preparationIdentity + "|epochs=" + porchLoadGeneration.identity(v.requiredResourceIDs)
    }

    // Validate every imported component before changing the unpublished clone.
    // There is one observed component/slot. No generic slot0/name fallback.
    @available(iOS 18.0, *)
    private func applyPorchMaterial(to root: Entity, variant: RangeResolvedPorchVariant) throws {
        var visited = Set<ObjectIdentifier>(), observed: [RangePorchSlotObservation] = []
        var components: [(Entity, ModelComponent)] = []
        func visit(_ e: Entity, parent: String) throws {
            guard visited.insert(ObjectIdentifier(e)).inserted, visited.count <= 32, !e.name.contains("/") else { throw RangePorchDiagnosticError.invalid("porch-hierarchy-bound") }
            let path = e.name.isEmpty ? parent : parent + "/" + e.name
            if let component = e.components[ModelComponent.self] {
                guard !e.name.isEmpty, component.materials.count == 1 else { throw RangePorchDiagnosticError.invalid("porch-material-count") }
                guard let name = component.materials[0].name, !name.isEmpty else { throw RangePorchDiagnosticError.invalid("porch-missing-native-name") }
                observed.append(.init(path:path,materialName:name,localIndex:0));components.append((e,component))
            }
            for child in e.children { try visit(child,parent:path) }
        }
        try visit(root,parent:"")
        try RangePorchDiagnosticContract.requireSlots(observed,expected:variant.slot)
        try variant.requireLeases(sourceRampWeightResidentIDs)
        try Task.checkCancellation()
        // Shared native constructor used by the app and bounded Mac witness.
        // Exact slot/variant/live-lease checks above remain before construction.
        let material = try RangePorchMaterialRuntime.makeMaterial(variant: variant,
            textures: textures, leasedResourceIDs: sourceRampWeightResidentIDs)
        for (entity, original) in components {
            var component=original;component.materials=[material];entity.components.set(component)
        }
    }

    private func sourceRampWeightReadinessIdentity(bindings: [String: String], modelResourceID: String) -> String {
        guard !Set(bindings.values).isDisjoint(with: sourceRampWeightDeclaredMaterialIDs) else { return "" }
        guard let cohort = preparedSourceRampWeightCohort,
              (try? cohort.requireBindings(bindings, modelResourceID: modelResourceID)) != nil,
              let batch = sourceRampWeightBatch, batch.ticket.identity == cohort.preparationIdentity,
              sourceRampWeightPreparation.isReady(batch.ticket),
              batch.ticket.dependencyIDs.isSubset(of: sourceRampWeightResidentIDs) else { return ":ramp-pending" }
        return ":ramp-ready=\(cohort.preparationIdentity):\(batch.ticket.generation)"
    }

    private func ensureSourceFloorLoadIsCurrent(resourceID:String, epoch:UInt64?) throws {
        guard let epoch else { return };try Task.checkCancellation()
        guard sourceFloorEpochs[resourceID,default:0] == epoch else { throw CancellationError() }
    }
    private func retireSourceFloorPreparation(dependingOn resourceID:String) {
        guard let family=preparedSourceFloorFamily, family.resourceIDs.contains(resourceID) else { return }
        sourceFloorEpochs[resourceID,default:0] &+= 1
        for v in family.variants where v.cohort.dependencyIDs.contains(resourceID) {
            let modelID=v.modelResource.id
            if modelID != resourceID { sourceFloorEpochs[modelID,default:0] &+= 1 }
            sourceFloorMeshTasks.removeValue(forKey:modelID)?.task.cancel()
            // Pending and already detached templates both lose authority now,
            // even if cancellation happens before any Program ticket exists.
            sourceFloorMaterials[v.cohort.identity]=nil
            models[modelID]=nil;modelVariants[modelID]=nil
            modelVariantDependencies[modelID]=nil;boundMaterialSignatures[modelID]=nil
        }
        for ticket in sourceFloorPreparation.retire(dependingOn:resourceID) {
            sourceFloorTasks.removeValue(forKey:ticket)?.cancel()
        }
    }
    @available(iOS 18.0, *)
    private func loadSourceFloorEntity(variant:RangeResolvedSourceFloorVariant, epoch:UInt64) async throws -> Entity {
        let modelID=variant.modelResource.id, cohort=variant.cohort
        let task:Task<RangeSourceFloorMeshObservation,Error>
        if let old=sourceFloorMeshTasks[modelID], old.epoch==epoch { task=old.task }
        else {
            let package=try RangeSourceFloorFramePackage(root:root)
            let frame=try package.read(relativePath:variant.modelResource.path,sha256:cohort.model.framePayloadSHA256,
                identity:cohort.model.frameIdentity,cornerCount:Int(cohort.model.cornerCount),sectionCount:cohort.model.sections.count,cancelled:{Task.isCancelled})
            try cohort.validate(frame:frame)
            task=Task { @MainActor in try await RangeSourceFloorMeshRuntime.makeMesh(cohort:cohort,frame:frame) }
            sourceFloorMeshTasks[modelID]=(epoch,task)
        }
        defer { if sourceFloorMeshTasks[modelID]?.epoch==epoch {sourceFloorMeshTasks[modelID]=nil} }
        let observation=try await task.value
        try ensureSourceFloorLoadIsCurrent(resourceID:modelID,epoch:epoch)
        guard observation.partSourceSlots==cohort.model.sections.map({Int($0.sourceSlot)}),
              observation.partIndexCounts==cohort.model.sections.map({Int($0.triangleCount)*3}),
              observation.partMaterialIndices==Array(cohort.model.sections.indices) else {throw RangeSourceFloorDiagnosticError.invalid("floor-native-parts")}
        // Raw placeholders are never published; the complete prepared array
        // replaces them atomically in rebindPortableMaterials.
        return ModelEntity(mesh:observation.mesh,materials:cohort.model.sections.map{_ in PhysicallyBasedMaterial()})
    }
    private func prepareReadySourceFloorMaterials() async throws {
        guard let family=try sourceFloorAdmission.prepared.get() else{return}
        guard #available(iOS 18.0, *) else {throw RangeSuppliedTextureError.unsupportedPlatform(requiredIOS:18)}
        for v in family.variants where rawModels[v.modelResource.id] != nil {
            let cohort=v.cohort
            guard let ticket=sourceFloorPreparation.begin(cohort:cohort,residentIDs:sourceRampWeightResidentIDs) else {continue}
            if sourceFloorPreparation.isReady(ticket),sourceFloorMaterials[cohort.identity]?.ticket==ticket {continue}
            let task:Task<[CustomMaterial],Error>
            if let existing=sourceFloorTasks[ticket] {task=existing}
            else {
                task=Task { @MainActor [weak self] in
                    try await RangeSourceFloorMaterialRuntime.makeMaterials(cohort:cohort,ticket:ticket,resources:{ [weak self] in
                        guard let self else {throw CancellationError()}
                        let live=self.sourceRampWeightResidentIDs
                        try self.sourceFloorPreparation.requireCurrent(ticket,cohort:cohort,residentIDs:live)
                        return .init(preparation:self.sourceFloorPreparation,ticket:ticket,
                            textures:self.textures.filter{cohort.dependencyIDs.contains($0.key)},residentResourceIDs:live)
                    })
                };sourceFloorTasks[ticket]=task
            }
            do {
                let materials=try await task.value
                sourceFloorTasks[ticket]=nil
                try Task.checkCancellation()
                guard (try? sourceFloorPreparation.requireCurrent(ticket,cohort:cohort,residentIDs:sourceRampWeightResidentIDs)) != nil else {continue}
                guard materials.count==cohort.model.sections.count,
                      sourceFloorPreparation.publish(ticket,residentIDs:sourceRampWeightResidentIDs) else {throw RangeSourceFloorDiagnosticError.invalid("floor-publish-sections")}
                sourceFloorMaterials[cohort.identity]=(ticket,materials)
            } catch {
                sourceFloorTasks[ticket]=nil
                if (try? sourceFloorPreparation.requireCurrent(ticket,cohort:cohort,residentIDs:sourceRampWeightResidentIDs)) != nil {
                    retireSourceFloorPreparation(dependingOn:v.modelResource.id)
                }
                throw error
            }
        }
    }
    private func sourceFloorReadinessIdentity(bindings:[String:String],modelResourceID:String)->String {
        guard let family=preparedSourceFloorFamily,!Set(bindings.values).isDisjoint(with:family.materialIDs) else{return ""}
        guard let v=try? family.variant(modelResourceID:modelResourceID,bindings:bindings),
              let entry=sourceFloorMaterials[v.cohort.identity],sourceFloorPreparation.isReady(entry.ticket),
              (try? sourceFloorPreparation.requireCurrent(entry.ticket,cohort:v.cohort,residentIDs:sourceRampWeightResidentIDs)) != nil else{return ":floor-pending"}
        return ":floor-ready=\(v.cohort.identity):\(entry.ticket.generation)"
    }

    private var sourceBunkerResidentIDs: Set<String> {
        Set(leases.filter { $0.value > 0 && loadedIDs.contains($0.key) && decodedResourceIsResident($0.key) }.keys)
    }

    private func ensureSourceBunkerLoadIsCurrent(resourceID: String, epoch: UInt64?) throws {
        guard let epoch else { return }
        try Task.checkCancellation()
        guard sourceBunkerResourceEpochs[resourceID, default: 0] == epoch else { throw CancellationError() }
    }

    private func retireSourceBunkerPreparation(dependingOn resourceID: String) {
        guard preparedSourceBunkerBindings.values.contains(where: { $0.modelResourceIDs.contains(resourceID) || $0.requiredResourceIDs.contains(resourceID) }) else { return }
        sourceBunkerResourceEpochs[resourceID, default: 0] &+= 1
        sourceBunkerMeshTasks.removeValue(forKey: resourceID)?.task.cancel()
        for ticket in sourceBunkerPreparation.retire(dependingOn: resourceID) {
            sourceBunkerMaterialTasks.removeValue(forKey: ticket)?.cancel()
            if sourceBunkerMaterials[ticket.identity]?.ticket == ticket { sourceBunkerMaterials[ticket.identity] = nil }
            // Only this new family is retired. Its raw carrier may stay leased,
            // but the old material template must not survive a missing map.
            models[ticket.modelResourceID] = nil
            modelVariants[ticket.modelResourceID] = nil
            modelVariantDependencies[ticket.modelResourceID] = nil
            boundMaterialSignatures[ticket.modelResourceID] = nil
        }
    }

    @available(iOS 18.0, *)
    private func loadSourceBunkerEntity(resolved: RangeResolvedSourceBunkerMaterial, resourceID: String,
                                        url: URL, epoch: UInt64) async throws -> Entity {
        let task: Task<RangeSourceBunkerMeshObservation, Error>
        if let existing = sourceBunkerMeshTasks[resourceID], existing.epoch == epoch {
            task = existing.task
        } else {
            // The capability validates the model and platform before the only
            // payload read. Native construction receives that authenticated frame.
            let frame = try resolved.readFrame(modelResourceID: resourceID, supportsNativeTransport: true) { try Data(contentsOf: url) }
            task = Task { @MainActor in try await RangeSourceBunkerMeshRuntime.makeMesh(frame: frame) }
            sourceBunkerMeshTasks[resourceID] = (epoch, task)
        }
        defer { if sourceBunkerMeshTasks[resourceID]?.epoch == epoch { sourceBunkerMeshTasks[resourceID] = nil } }
        let observation = try await task.value
        try ensureSourceBunkerLoadIsCurrent(resourceID: resourceID, epoch: epoch)
        let slot = PhysicallyBasedMaterial()
        return ModelEntity(mesh: observation.mesh, materials: [slot])
    }

    private func prepareReadySourceBunkerMaterials() async throws {
        guard !preparedSourceBunkerBindings.isEmpty else { return }
        guard #available(iOS 18.0, *) else { throw RangeSuppliedTextureError.unsupportedPlatform(requiredIOS: 18) }
        for resolved in try sourceBunkerBindings.get().values.sorted(by: { $0.material.id < $1.material.id }) {
            for modelID in resolved.modelResourceIDs.sorted() where rawModels[modelID] != nil {
                let identity = try resolved.preparationIdentity(modelResourceID: modelID)
                guard let ticket = sourceBunkerPreparation.begin(identity: identity, modelResourceID: modelID,
                    mapIDs: resolved.requiredResourceIDs, residentIDs: sourceBunkerResidentIDs) else { continue }
                if sourceBunkerPreparation.isReady(ticket), sourceBunkerMaterials[identity]?.ticket == ticket { continue }
                let task: Task<CustomMaterial, Error>
                if let existing = sourceBunkerMaterialTasks[ticket] { task = existing }
                else {
                    task = Task { @MainActor [weak self] in
                        try await RangeSourceBunkerMaterialRuntime.makeMaterial(resolved: resolved, modelResourceID: modelID,
                            resources: { [weak self] in
                                guard let self else { throw CancellationError() }
                                try self.sourceBunkerPreparation.requireCurrent(ticket, residentIDs: self.sourceBunkerResidentIDs)
                                return (self.textures.filter { resolved.requiredResourceIDs.contains($0.key) }, ticket.dependencyIDs)
                            })
                    }
                    sourceBunkerMaterialTasks[ticket] = task
                }
                do {
                    let material = try await task.value
                    sourceBunkerMaterialTasks[ticket] = nil
                    // Resource retirement invalidates the ticket before canceling
                    // the task. An obsolete completion cannot publish or remove a
                    // newer generation even when every logical ID is reused.
                    guard sourceBunkerPreparation.isCurrent(ticket) else { continue }
                    guard sourceBunkerPreparation.publish(ticket, residentIDs: sourceBunkerResidentIDs) else {
                        retireSourceBunkerPreparation(dependingOn: modelID)
                        continue
                    }
                    sourceBunkerMaterials[identity] = (ticket, material)
                } catch {
                    sourceBunkerMaterialTasks[ticket] = nil
                    guard sourceBunkerPreparation.isCurrent(ticket) else { continue }
                    retireSourceBunkerPreparation(dependingOn: modelID)
                    throw error
                }
            }
        }
    }

    private func sourceBunkerReadinessIdentity(bindings: [String: String], modelResourceID: String) -> String {
        bindings.values.sorted().compactMap { id -> String? in
            guard let resolved = preparedSourceBunkerBindings[id] else { return nil }
            guard let identity = try? resolved.preparationIdentity(modelResourceID: modelResourceID),
                  let entry = sourceBunkerMaterials[identity], sourceBunkerPreparation.isReady(entry.ticket),
                  entry.ticket.dependencyIDs.isSubset(of: sourceBunkerResidentIDs) else { return ":bunker-pending=\(id)" }
            return ":bunker-ready=\(identity):\(entry.ticket.generation)"
        }.joined()
    }

    private func sourceBunkerMaterialsAreReady(bindings: [String: String], modelResourceID: String) -> Bool {
        for id in bindings.values {
            guard sourceBunkerDeclaredMaterialIDs.contains(id) else { continue }
            guard let resolved = preparedSourceBunkerBindings[id], let identity = try? resolved.preparationIdentity(modelResourceID: modelResourceID),
                  let entry = sourceBunkerMaterials[identity], sourceBunkerPreparation.isReady(entry.ticket),
                  entry.ticket.dependencyIDs.isSubset(of: sourceBunkerResidentIDs) else { return false }
        }
        return true
    }

    private func registerTextureLoadWaiter(_ token: UInt64?,
                                           key: RangeTextureContentKey) {
        guard let token else { return }
        textureDecodeLifecycle.registerWaiter(token, for: key)
    }

    /// Removes one request's waiter token and retires the key generation only
    /// when no continuation can still acquire its completed result. A stale
    /// completion cannot clear a newer generation because the generation is
    /// cleared together with the exact task identity here.
    private func removeTextureLoadWaiter(_ token: UInt64) {
        guard let retirement = textureDecodeLifecycle.retireWaiter(token),
              retirement.lastWaiter else { return }
        retireCompletedTextureLoadGeneration(for: retirement.key)
    }

    /// Called after the final waiter retires, whether by successful lease
    /// cleanup, cancellation, or failure. The decoded handle remains in
    /// `decodedTexturesByKey` while its physical lease is live, but a task
    /// with no waiter no longer needs to remain a join point for new requests.
    private func retireCompletedTextureLoadGeneration(for key: RangeTextureContentKey) {
        guard let generation = textureDecodeLifecycle.generation(for: key) else { return }
        textureLoadTasks[key]?.cancel()
        textureLoadTasks[key] = nil
        _ = textureDecodeLifecycle.retireGeneration(generation, for: key)
    }

    private func ensureTextureLoadIsCurrent(resourceID: String,
                                             token: UInt64?) throws {
        guard let token else { return }
        guard !Task.isCancelled,
              textureLoadRequestTokens[resourceID]?.contains(token) == true else {
            throw CancellationError()
        }
    }

    func entity(for resourceID: String) -> Entity? {
        guard grassTeeAuthorityIsAdmissibleBeforeCache(resourceID: resourceID),
              grassTeeNativeImportCorrespondenceIsValidBeforeCache(resourceID: resourceID) else { return nil }
        return models[resourceID]
    }

    /// Switch the one authoritative child-selection policy used by material
    /// rebinding and scene assembly. Enabling remains transactional so a
    /// failed optimized transition leaves the prior policy intact. Disabling
    /// is a safety retirement: even if the conservative rebind also fails,
    /// the child gate stays false and stale optimized variants cannot be
    /// selected by a later request.
    func setVerifiedChildPartitionSelection(_ enabled: Bool) throws {
        guard verifiedChildPartitionSelection != enabled else { return }
        let previous = verifiedChildPartitionSelection
        verifiedChildPartitionSelection = enabled
        do {
            try rebindPortableMaterials()
        } catch {
            if enabled {
                verifiedChildPartitionSelection = previous
                try? rebindPortableMaterials()
            } else {
                // The false state is authoritative even when rebuilding the
                // conservative variants throws. The caller will restore the
                // committed physical transaction and replan from Source.
                verifiedChildPartitionSelection = false
                try? rebindPortableMaterials()
            }
            throw error
        }
    }

    /// Read-only admission probe used by the twin-sun lifecycle.  A resource
    /// ID in the residency snapshot is not sufficient by itself: the field
    /// consumer must have completed its decoded/atlas binding in this loader.
    func isMaterialized(resourceID: String) -> Bool { loadedIDs.contains(resourceID) }

    /// Public proof hook for the optimized role transaction. `load` already
    /// verifies the resource SHA, but this method repeats the byte digest at
    /// the transaction boundary and decodes the exact catalog projection so a
    /// mutable manifest attribute cannot stand in for Source evidence.
    func verifySourceRoleQualificationCatalog(
        resourceID: String,
        expectedSHA256: String,
        expectedGraphFingerprint: String,
        expectedSourceHash: String,
        expectedPolicyIdentity: String
    ) async throws -> RangeSourceRoleQualificationCatalog {
        guard let resource = resources[resourceID],
              resource.kind == .sourceRoleQualificationCatalog,
              resource.sha256.caseInsensitiveCompare(expectedSHA256) == .orderedSame else {
            throw RangeResidencyCoordinatorError.loadFailed("source-role-qualification-resource:\(resourceID)")
        }
        let catalog: RangeSourceRoleQualificationCatalog
        if let cached = sourceRoleQualificationCatalogs[resourceID],
           let cachedSHA = sourceRoleQualificationCatalogVerifiedSHA256[resourceID],
           cachedSHA.caseInsensitiveCompare(expectedSHA256) == .orderedSame {
            // `load(resourceID:)` has already verified these immutable bytes
            // against the manifest SHA for the current lease. Reuse the
            // decoded projection instead of hashing the catalog on every
            // camera/residency update.
            catalog = cached
        } else {
            let url = root.appendingPathComponent(resource.path)
            guard url.path.hasPrefix(root.path + "/"), FileManager.default.fileExists(atPath: url.path) else {
                throw RangeResidencyCoordinatorError.loadFailed("missing:\(resource.path)")
            }
            let data = try readSourceRoleQualificationCatalogData(
                resource: resource,
                url: url,
                expectedSHA256: expectedSHA256)
            catalog = try JSONDecoder().decode(RangeSourceRoleQualificationCatalog.self, from: data)
            guard (catalog.schemaID == RangeSourceRoleQualificationCatalog.schema ||
                   catalog.schemaID == RangeSourceRoleQualificationCatalog.compactSchema),
                  catalog.isStructurallyValid else {
                throw RangeResidencyCoordinatorError.loadFailed("source-role-qualification-catalog:\(resourceID)")
            }
            // Cache only after the authenticated buffer decoded and passed
            // the complete structural contract.
            sourceRoleQualificationCatalogs[resourceID] = catalog
            sourceRoleQualificationCatalogVerifiedSHA256[resourceID] = expectedSHA256
        }
        guard (catalog.schemaID == RangeSourceRoleQualificationCatalog.schema ||
               catalog.schemaID == RangeSourceRoleQualificationCatalog.compactSchema),
              catalog.isStructurallyValid,
              catalog.sourceHash.caseInsensitiveCompare(expectedSourceHash) == .orderedSame,
              catalog.graphFingerprint.caseInsensitiveCompare(expectedGraphFingerprint) == .orderedSame,
              catalog.policyIdentity == expectedPolicyIdentity else {
            throw RangeResidencyCoordinatorError.loadFailed("source-role-qualification-binding:\(resourceID)")
        }
        sourceRoleQualificationCatalogs[resourceID] = catalog
        return catalog
    }

    func isForestShadowConsumerBound(resourceIDs: [String]) -> Bool {
        let required = Set(resourceIDs)
        return !required.isEmpty &&
            required.isSubset(of: boundForestShadowResourceIDs) &&
            !expectedForestShadowVariantKeys.isEmpty &&
            expectedForestShadowVariantKeys == boundForestShadowVariantKeys &&
            expectedForestShadowVariantKeys.allSatisfy { key in
                let proofKey = "\(key)|enabled=\(forestShadowConsumerEnabled)"
                guard let proof = forestShadowVariantProof[proofKey] else { return false }
                guard let slotProof = forestShadowVariantSlotProof[proofKey], !slotProof.isEmpty else { return false }
                return proof == required &&
                    proof.isSubset(of: boundForestShadowResourceIDs) &&
                    slotProof.values.allSatisfy { $0 == required } &&
                    Set(slotProof.values.flatMap { $0 }) == proof
            }
    }

    /// Exact per-model/per-binding proof used by role classification.  The
    /// aggregate consumer check above is useful for the transaction gate, but
    /// it must never let one successfully rebound model stand in for another
    /// visible used-slot variant.  A variant is admissible only when its
    /// immutable material binding signature has a matching enabled proof and
    /// the exact field handles it consumes are still bound.
    func isForestShadowVariantBound(resourceID: String,
                                    materialBindingSignature: String,
                                    resourceIDs: Set<String>) -> Bool {
        guard forestShadowConsumerEnabled,
              !resourceIDs.isEmpty,
              modelVariants[resourceID]?[materialBindingSignature] != nil else {
            return false
        }
        let variantKey = "\(resourceID)|\(materialBindingSignature)"
        guard expectedForestShadowVariantKeys.contains(variantKey),
              boundForestShadowVariantKeys.contains(variantKey),
              let proof = forestShadowVariantProof["\(variantKey)|enabled=true"] else {
            return false
        }
        guard let slotProof = forestShadowVariantSlotProof["\(variantKey)|enabled=true"],
              !slotProof.isEmpty,
              slotProof.values.allSatisfy({ !$0.isEmpty }) else { return false }
        return proof == resourceIDs &&
            slotProof.values.allSatisfy { $0 == resourceIDs } &&
            proof.isSubset(of: boundForestShadowResourceIDs)
    }

    /// Stable diagnostic identity for the exact enabled variants that proved
    /// their packed-field handles.  This is stored with a render token so a
    /// later profile/lease cannot be mistaken for the presented policy.
    func forestShadowBindingProofSignature() -> String {
        let variants = RangeCanonicalWire.utf8Sorted(Array(expectedForestShadowVariantKeys)).joined(separator: ",")
        let resources = RangeCanonicalWire.utf8Sorted(Array(boundForestShadowResourceIDs)).joined(separator: ",")
        let proofs = forestShadowVariantProof
            .filter { $0.key.hasSuffix("|enabled=true") }
            .sorted { RangeCanonicalWire.utf8OrdinalLess($0.key, $1.key) }
            .map { "\($0.key)=\(RangeCanonicalWire.utf8Sorted(Array($0.value)).joined(separator: ","))" }
            .joined(separator: ";")
        let slots = forestShadowVariantSlotProof
            .filter { $0.key.hasSuffix("|enabled=true") }
            .sorted { RangeCanonicalWire.utf8OrdinalLess($0.key, $1.key) }
            .map { key, value in
                let encoded = RangeCanonicalWire.utf8Sorted(Array(value.keys)).map { slot in
                    "\(slot):\(RangeCanonicalWire.utf8Sorted(Array(value[slot]!)).joined(separator: ","))"
                }.joined(separator: ";")
                return "\(key)=\(encoded)"
            }
            .joined(separator: "|")
        return "variants=\(variants)|resources=\(resources)|proofs=\(proofs)|slots=\(slots)"
    }

    /// Stable cache identity for GPU/clone templates.  It includes the
    /// effective profile and packed handle as well as the enabled proof, so a
    /// profile/lease transition cannot reuse a detached template with the
    /// wrong receiver policy.
    func forestShadowTemplateIdentity() -> String {
        let profile = forestShadowProfileID ?? "none"
        let packed = forestShadowProfileBinding?.packedResourceID ?? "none"
        let qualified = forestShadowProfileBinding.map { RangeCanonicalWire.utf8Sorted(Array($0.materialIDs)).joined(separator: ",") } ?? "none"
        let proof = forestShadowConsumerEnabled ? forestShadowBindingProofSignature() : "disabled"
        return "enabled=\(forestShadowConsumerEnabled)|profile=\(profile)|packed=\(packed)|qualified=\(qualified)|proof=\(proof)"
    }

    /// Atomically rebuild loaded material variants for the committed field
    /// decision.  A failed enable/retire restores the previous material table
    /// and leaves the caller fail-closed; no half-rebound variant is published.
    func setForestShadowConsumerEnabled(_ enabled: Bool) throws {
        guard forestShadowConsumerEnabled != enabled else { return }
        let previous = forestShadowConsumerEnabled
        forestShadowConsumerEnabled = enabled
        do {
            try rebindPortableMaterials()
        } catch {
            forestShadowConsumerEnabled = previous
            try? rebindPortableMaterials()
            throw error
        }
    }

    /// Returns the materialized template for one effective slot binding.  A
    /// missing variant is fail-closed: callers must retain the old rendered
    /// transaction rather than silently falling back to the native material.
    private func grassTeeAuthorityIsAdmissibleBeforeCache(resourceID: String) -> Bool {
        // The full source/owner/resource contract was evaluated once when
        // this loader was constructed. Keep this pre-cache fence O(1); the
        // material constructor still validates the exact record before any
        // detached variant is created.
        grassTeeAuthorityContext.admits(resourceID: resourceID)
    }

    /// Validates the exact native RealityKit import witness before a detached
    /// Tee variant can be restored from cache. This is deliberately scoped to
    /// the authenticated selected model; other imported models retain their
    /// existing material path.
    private func grassTeeNativeImportCorrespondenceIsValid(
        sourceEntity: Entity,
        resourceID: String,
        bindings: [String: String]
    ) -> Bool {
        guard resourceID == RangeGrassTeeLiveAuthority.modelResourceID,
              bindings.values.contains(RangeGrassTeeLiveAuthority.materialID) else { return true }
        let importedModels = modelEntities(in: sourceEntity)
        guard importedModels.count == 1,
              let importedModel = importedModels.first,
              importedModel.name == RangeGrassTeeLiveAuthority.nativeImportedEntityName,
              let component = importedModel.model,
              component.materials.count == RangeGrassTeeLiveAuthority.nativeImportedMaterialNames.count,
              #available(iOS 18.0, *) else { return false }
        for (index, material) in component.materials.enumerated() {
            guard material.name == RangeGrassTeeLiveAuthority.nativeImportedMaterialNames[index] else { return false }
        }
        let meshModels = Array(component.mesh.contents.models)
        guard meshModels.count == 1 else { return false }
        let parts = Array(meshModels[0].parts)
        guard parts.count == RangeGrassTeeLiveAuthority.nativeImportedPartIDs.count else { return false }
        for (index, part) in parts.enumerated() {
            guard part.id == RangeGrassTeeLiveAuthority.nativeImportedPartIDs[index],
                  part.materialIndex == index,
                  let triangleIndices = part.triangleIndices,
                  triangleIndices.count % 3 == 0,
                  triangleIndices.count / 3 == RangeGrassTeeLiveAuthority.nativeImportedPartTriangleCounts[index] else {
                return false
            }
        }
        return true
    }

    private func grassTeeNativeImportCorrespondenceIsValidBeforeCache(resourceID: String) -> Bool {
        guard grassTeeAuthorityContext.isCanonicalModelResource(resourceID: resourceID) else { return true }
        guard grassTeeAuthorityContext.hasTeeConsumer(resourceID: resourceID) else { return true }
        guard let sourceEntity = rawModels[resourceID] else { return false }
        let generation = grassTeeRawModelGenerations[resourceID, default: 0]
        let key = RangeGrassTeeNativeImportMemoKey(
            resourceID: resourceID,
            rawEntityIdentity: UInt64(bitPattern: Int64(ObjectIdentifier(sourceEntity).hashValue)),
            generation: generation)
        if let cached = grassTeeNativeImportCache.value(for: key) { return cached }
        let result = grassTeeAuthorityContext.teeBindings(resourceID: resourceID).allSatisfy {
            grassTeeNativeImportCorrespondenceIsValid(
                sourceEntity: sourceEntity,
                resourceID: resourceID,
                bindings: $0)
        }
        grassTeeNativeImportCache.insert(result, for: key)
        return result
    }

    func entity(for resourceID: String, materialBindingSignature: String?) -> Entity? {
        guard grassTeeAuthorityIsAdmissibleBeforeCache(resourceID: resourceID),
              grassTeeNativeImportCorrespondenceIsValidBeforeCache(resourceID: resourceID) else { return nil }
        guard let materialBindingSignature else { return models[resourceID] }
        return modelVariants[resourceID]?[materialBindingSignature]
    }

#if DEBUG && targetEnvironment(simulator)
    /// Read-only metadata for the one appearance-diagnosis owner. This method
    /// deliberately does not call a material factory or mutate any cache; it
    /// only observes the exact loaded raw/variant tables and public
    /// ModelComponent values already committed by the loader.
    func native29LandformWitness(resourceID: String,
                                  materialBindingSignatures: [String]) -> [String: Any] {
        func boundedString(_ value: String, maxBytes: Int = 32) -> String {
            String(decoding: value.utf8.prefix(maxBytes), as: UTF8.self)
        }
        func opaqueDigest(_ value: String) -> [String: Any] {
            [
                "sha256": SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined(),
                "byteLength": value.utf8.count
            ]
        }
        let prototype = manifest.prototypes.first { prototype in
            prototype.lods.contains { $0.resourceID == resourceID }
        }
        let lod = prototype?.lods.first { $0.resourceID == resourceID }
        let authoredBindings = lod.flatMap { prototype?.lodMaterialBindings[$0.id] } ?? prototype?.materialBindings ?? [:]
        let effectiveBindings = effectiveMaterialBindings(resourceID: resourceID, bindings: authoredBindings)
        let materialsByID = Dictionary(uniqueKeysWithValues: manifest.materials.map { ($0.id, $0) })
        let dependencyIDs = materialDependencyIDs(effectiveBindings, materialsByID: materialsByID)
        let sortedDependencyIDs = RangeCanonicalWire.utf8Sorted(Array(dependencyIDs))
        let residentDependencyIDs = sortedDependencyIDs.filter {
            decodedResourceIsResident($0) && loadedIDs.contains($0)
        }
        let missingDependencyIDs = sortedDependencyIDs.filter { !residentDependencyIDs.contains($0) }

        let variantTable = modelVariants[resourceID] ?? [:]
        let requestedSignatures = RangeCanonicalWire.utf8Sorted(
            Array(Set(materialBindingSignatures.filter { !$0.isEmpty })))
        let variantObservations: [[String: Any]] = requestedSignatures.prefix(2).map { signature in
            let cached = variantTable[signature]
            let retrieved = entity(for: resourceID, materialBindingSignature: signature)
            let observedEntity = retrieved ?? cached
            let observedModels = observedEntity.map { modelEntities(in: $0) } ?? []
            return [
                "signatureDigest": opaqueDigest(signature),
                "variantCacheContains": cached != nil,
                "entityForRetrieved": retrieved != nil,
                "modelEntityCount": observedModels.count,
                "entityHasModelComponent": observedModels.contains { $0.model != nil }
            ]
        }
        let raw = rawModels[resourceID]
        let defaultEntity = models[resourceID]
        let usedSlotIDs = RangeCanonicalWire.utf8Sorted(Array(Self.actualGeometryMaterialSlotCrosswalk[resourceID] ?? []))
        let effectiveSlotIDs = RangeCanonicalWire.utf8Sorted(Array(effectiveBindings.keys))
        let effectiveMaterialIDs = effectiveSlotIDs.map { effectiveBindings[$0] ?? "" }
        let defaultProofEligible = sourceDefaultDiagnosticAuthority?.proofs.contains {
            $0.resourceID == resourceID && effectiveBindings.isEmpty
        } == true

        return [
            "status": "observed",
            "resourceID": boundedString(resourceID),
            "prototypeID": boundedString(prototype?.id ?? "missing"),
            "lodID": boundedString(lod?.id ?? "missing"),
            "declaredSlotCount": authoredBindings.count,
            "effectiveBindingsEmpty": effectiveBindings.isEmpty,
            "effectiveSlotIDs": effectiveSlotIDs.map { boundedString($0) },
            "effectiveMaterialIDs": effectiveMaterialIDs.map { boundedString($0) },
            "qualifiedUsedSlotIDs": usedSlotIDs.map { boundedString($0) },
            "sourceDefaultProofEligible": defaultProofEligible,
            "requiredDependencyCount": sortedDependencyIDs.count,
            "requiredDependencyResidentCount": residentDependencyIDs.count,
            "requiredDependencyAllResident": missingDependencyIDs.isEmpty,
            "requiredDependencyResidentIDs": Array(residentDependencyIDs.prefix(6)).map { boundedString($0, maxBytes: 64) },
            "requiredDependencyMissingIDs": Array(missingDependencyIDs.prefix(4)).map { boundedString($0, maxBytes: 64) },
            "requiredDependencyIDsTruncated": sortedDependencyIDs.count > 6,
            "requiredDependencyResidentIDsTruncated": residentDependencyIDs.count > 6,
            "requiredDependencyMissingIDsTruncated": missingDependencyIDs.count > 4,
            "rawModelPresent": raw != nil,
            "defaultModelPresent": defaultEntity != nil,
            "variantCacheCount": variantTable.count,
            "variantCacheKeyDigests": Array(RangeCanonicalWire.utf8Sorted(Array(variantTable.keys)).prefix(2)).map { opaqueDigest($0) },
            "requestedVariantObservations": variantObservations
        ]
    }
#endif

    /// Builds/returns the actual geometry-preserving material variant used by
    /// one proved opaque shadow-only owner. This is intentionally separate from
    /// `rebindPortableMaterials`: a shadow-only owner may omit its authored
    /// image map, so constructing the ordinary variant would fail the complete
    /// dependency guard. The clone replaces every imported slot, preventing a
    /// cached USD material from retaining an external image handle.
    func shadowOnlyCasterEntity(resourceID: String,
                                ownerID: String,
                                prototypeID: String,
                                materialBindingSignature: String?,
                                bindings: [String: String]) -> Entity? {
        let sourceHash = "d81499809097b81f1a5435363219fb413defd136f0c68c619debbbc3f85800a4"
        let materialID = "mat-material-0-0049"
        let graphFingerprint = "2d6b06c8e1728ec23874b77d228e97d4c9084de3ca462faf294eb4392a30894a"
        guard ownerID == "obj-zsolnayfountain-mesh-0-4922",
              prototypeID == "prototype-6adf78ddf09020bd",
              resourceID == "model-prototype-6adf78ddf09020bd",
              manifest.source.blendSHA256.caseInsensitiveCompare(sourceHash) == .orderedSame,
              bindings.values.allSatisfy({ $0 == materialID }),
              Set(bindings.values) == Set([materialID]),
              let material = manifest.materials.first(where: { $0.id == materialID }),
              material.mode == .pbr,
              material.opacityMode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "opaque",
              Set(material.mapResourceIDs.keys) == ["baseColorResourceID"],
              let baseColorID = material.mapResourceIDs["baseColorResourceID"],
              resources[baseColorID]?.kind == .texture,
              material.scalarParameters["Alpha"].map({ $0.isFinite && abs($0 - 1) <= 1.0e-9 }) == true,
              material.scalarParameters["Base Color.a"].map({ $0.isFinite && abs($0 - 1) <= 1.0e-9 }) == true,
              material.shaderProvenance == "Native29:Material_0;sourceSocketCatalog;source-image-copied",
              let sourceEntity = rawModels[resourceID] else {
            return nil
        }
        let materialsByID = Dictionary(uniqueKeysWithValues: manifest.materials.map { ($0.id, $0) })
        let resourcesByID = resources
        let expectedSignature = resolvedMaterialBindingSignature(
            bindings: bindings,
            modelResourceID: resourceID)
        guard materialBindingSignature == nil || materialBindingSignature == expectedSignature else {
            return nil
        }
        let proof = RangeTextureOpaqueSourceProof(
            sourceHash: sourceHash,
            ownerID: ownerID,
            prototypeID: prototypeID,
            materialID: materialID,
            graphFingerprint: graphFingerprint,
            alphaInputLinked: false,
            alphaDefault: 1,
            transmissionInputLinked: false,
            transmissionDefault: 0,
            displacementInputLinked: false,
            otherOpacityRoute: false,
            recognizedSurfaceGraph: true,
            materialOpacityMode: material.opacityMode ?? "")
        guard RangeTextureRoleLeaseDecision.admit(
            proof: proof,
            role: .shadowOnly,
            expectedSourceHash: sourceHash,
            expectedOwnerID: ownerID,
            expectedPrototypeID: prototypeID,
            expectedMaterialID: materialID,
            expectedGraphFingerprint: graphFingerprint,
            fullClosure: Set([baseColorID])) == .minimalOpaqueCasterClosure else {
            return nil
        }
        let cacheKey = "\(resourceID)|owner=\(ownerID)|prototype=\(prototypeID)|signature=\(expectedSignature)|material=\(materialID)|graph=\(graphFingerprint)|alpha=1|transmission=0|displacement=none|role=shadowOnly"
        if let cached = shadowOnlyCasterVariants[cacheKey] {
            return cached
        }
        let clone = sourceEntity.clone(recursive: true)
        var sawModel = false
        for modelEntity in modelEntities(in: clone) {
            guard var component = modelEntity.model else { continue }
            sawModel = true
            var resolved = component.materials
            for index in resolved.indices {
                let sourceKey: String
                if #available(iOS 18.0, *), let importedName = resolved[index].name, !importedName.isEmpty {
                    sourceKey = importedName
                } else {
                    sourceKey = "slot\(index)"
                }
                if sourceMaterialSlotIsUsed(resourceID: resourceID, index: index, sourceKey: sourceKey) {
                    guard canonicalMaterialID(index: index, sourceKey: sourceKey, bindings: bindings) == materialID else {
                        return nil
                    }
                }
                var caster = PhysicallyBasedMaterial()
                caster.baseColor = .init(tint: linearColor(1, 1, 1, 1))
                caster.metallic = .init(floatLiteral: 0)
                caster.roughness = .init(floatLiteral: 1)
                caster.opacityThreshold = nil
                caster.blending = .opaque
                if material.doubleSided == true {
                    caster.faceCulling = .none
                }
                resolved[index] = caster
            }
            component.materials = resolved
            modelEntity.model = component
        }
        guard sawModel else { return nil }
        shadowOnlyCasterVariants[cacheKey] = clone
        return clone
    }

    /// Warm template lookup carries only the immutable prototype/resource and
    /// binding signature in its batch. Resolve that signature back to the
    /// exact authored slot table before asking the owner-scoped caster factory
    /// to build a minimal material. Ambiguous signatures fail closed.
    func shadowOnlyCasterEntity(resourceID: String,
                                ownerID: String,
                                prototypeID: String,
                                materialBindingSignature: String?) -> Entity? {
        guard let materialBindingSignature,
              let prototype = manifest.prototypes.first(where: { $0.id == prototypeID }) else {
            return nil
        }
        let materialsByID = Dictionary(uniqueKeysWithValues: manifest.materials.map { ($0.id, $0) })
        let resourcesByID = resources
        let candidates = prototype.lods.compactMap { lod -> [String: String]? in
            guard lod.resourceID == resourceID else { return nil }
            let bindings = prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings
            let signature = resolvedMaterialBindingSignature(
                bindings: bindings,
                modelResourceID: resourceID)
            return signature == materialBindingSignature ? bindings : nil
        }
        guard let bindings = candidates.first,
              candidates.allSatisfy({ $0 == bindings }) else { return nil }
        return shadowOnlyCasterEntity(
            resourceID: resourceID,
            ownerID: ownerID,
            prototypeID: prototypeID,
            materialBindingSignature: materialBindingSignature,
            bindings: bindings)
    }

    func environment(for resourceID: String) -> EnvironmentResource? { environments[resourceID] }
#if DEBUG && targetEnvironment(simulator)
    func native29SourceWorldWitness(resourceID: String) -> [String: Any] {
        guard let lighting = manifest.lighting,
              lighting.environmentResourceID == resourceID,
              lighting.sourceWorldIlluminationProgram != nil else {
            return ["status": "incomplete", "failure": "typed-world-program-absent"]
        }
        guard environments[resourceID] != nil else {
            return ["status": "incomplete", "failure": "environment-not-resident"]
        }
        return native29SourceWorldEvidence[resourceID] ?? [
            "status": "incomplete",
            "failure": "typed-world-constructor-evidence-missing"
        ]
    }

    func native29FloorPrelightWitness(resourceID: String,
                                      bindings: [String: String]) -> [String: Any] {
        let usedBindings = effectiveMaterialBindings(resourceID: resourceID, bindings: bindings)
        let selection = Native29FloorPrelightWitnessPolicy.selection(
            mode: native29FloorPrelightWitnessMode,
            resourceID: resourceID,
            usedSlotBindings: usedBindings,
            permit: native29DiagnosticPermit)
        let materialsByID = Dictionary(uniqueKeysWithValues: manifest.materials.map { ($0.id, $0) })
        let forestRequested = usedBindings.values.contains { materialID in
            guard let material = materialsByID[materialID] else { return false }
            return material.floorField?.forestShadowFieldResourceID != nil ||
                material.floorField?.forestShadowMaskResourceID != nil ||
                material.floorField?.forestShadowPackedResourceID != nil ||
                material.floorLive?.forestShadowFieldResourceID != nil ||
                material.floorLive?.forestShadowMaskResourceID != nil ||
                material.floorLive?.forestShadowPackedResourceID != nil ||
                forestShadowProfileBinding?.materialIDs.contains(materialID) == true
        }
        let forestResourceIDs = forestShadowResourceIDs(usedBindings, materialsByID: materialsByID)
        let signature = resolvedMaterialBindingSignature(
            bindings: bindings,
            modelResourceID: resourceID)
        let forestReady = forestRequested && forestShadowConsumerEnabled &&
            forestResourceIDs.allSatisfy { textures[$0] != nil }
        let forestEffective = forestReady &&
            isForestShadowVariantBound(
                resourceID: resourceID,
                materialBindingSignature: signature,
                resourceIDs: forestResourceIDs)
        let cpuWorldPaletteExpectation: [String: Any]? = {
            guard selection.mode == .worldPalette ||
                    selection.mode == .worldPaletteClassification ||
                    selection.mode == .worldPaletteLegacy else { return nil }
            let slots: [[String: Any]] = usedBindings
                .sorted { $0.key < $1.key }
                .compactMap { slot, materialID in
                    guard let binding = materialsByID[materialID]?.floorLive,
                          let prepared = try? RangeLiveFloorMaterialPreparation(binding: binding),
                          case .turf(let turf) = prepared.family else { return nil }
                    return [
                        "slot": slot,
                        "materialID": materialID,
                        "rgb": [turf.worldPalette.x, turf.worldPalette.y, turf.worldPalette.z]
                    ]
                }
            guard !slots.isEmpty else { return nil }
            return [
                "source": "constructed-floorLive-binding",
                "label": "CPU preparation expectation (not measured GPU bytes)",
                "slots": slots
            ]
        }()
        var observation: [String: Any] = [
            "requested": native29FloorPrelightWitnessMode != nil,
            "eligible": selection.isSelected,
            // These fields describe only the authenticated policy intent.
            // Actual dispatch is reported separately from the committed GPU
            // groups after ACK; intent must never be presented as proof that
            // the constructed Entity used the witness shader.
            "intendedShader": selection.shaderIdentity ?? "normal",
            "requestedMode": native29FloorPrelightWitnessMode?.rawValue ?? "normal",
            "intentMode": selection.mode.map { mode in
                switch mode {
                case .prelightColor: return "prelight-color"
                case .coverageMarker: return "coverage-marker"
                case .worldPalette: return "world-palette"
                case .worldPaletteClassification: return "world-palette-classification"
                case .worldPaletteLegacy: return "world-palette-legacy"
                case .prelightConstants: return "prelight-constants"
                case .litConstants: return "lit-constants"
                case .litConstantsNeutralNormal: return "lit-constants-neutral-normal"
                }
            } ?? "normal",
            "forestRequested": forestRequested,
            "forestReady": forestReady,
            "forestEffective": forestEffective,
            "usedSlotCount": usedBindings.count,
            "bindingSignatureDigest": SHA256.hash(data: Data(signature.utf8)).map { String(format: "%02x", $0) }.joined()
        ]
        if let cpuWorldPaletteExpectation {
            observation["cpuWorldPaletteExpectation"] = cpuWorldPaletteExpectation
        }
        return observation
    }
#endif
    func scalarField(for resourceID: String) -> RangeGrassScalarField? { scalarFields[resourceID] }
    @available(iOS 26.0, *)
    func makeTreeLeafMaterial(materialID: String, sourceRandom: Float) throws -> CustomMaterial {
        guard let factory = treeLeafMaterialFactories[materialID] else {
            throw RangeResidencyCoordinatorError.loadFailed("leaf-live-color-factory-missing:\(materialID)")
        }
        guard let variant = try? RangeTreeLeafMaterialVariant(sourceRandom: Double(sourceRandom)) else {
            throw RangeResidencyCoordinatorError.loadFailed("leaf-live-color-variant-random:\(materialID)")
        }
        let generation = treeLeafFactoryGenerations[materialID] ?? 0
        let cacheKey = "factory=\(materialID):generation=\(generation):recipe=\(RangeBakedTreeLeafRecipe.liveColorV1):bucket=\(variant.bucket)"
        if let cached = treeLeafVariantCache[cacheKey] {
            return cached
        }
        do {
            let material = try factory.make(sourceRandom: Float(variant.sourceRandom))
            treeLeafVariantCache[cacheKey] = material
            return material
        } catch {
            throw RangeResidencyCoordinatorError.loadFailed("leaf-live-color-variant:\(materialID):\(error)")
        }
    }

    /// Re-check the manifest recipe/contract at the instance boundary.  The
    /// slot identity is authenticated during rebind, but this guard keeps a
    /// later cache/template caller from treating an arbitrary CustomMaterial
    /// as a live-leaf or fixed-fan variant.
    func isQualifiedTreeLeafVariantMaterial(materialID: String) -> Bool {
        guard let record = manifest.materials.first(where: { $0.id == materialID }),
              record.mode == .pbr else { return false }
        let live = record.shaderRecipeID == RangeBakedTreeLeafRecipe.liveColorV1 &&
            record.shaderContractID == RangeBakedTreeLeafRecipe.liveColorContractV1
        let fixedFan = record.shaderRecipeID == RangeBakedTreeLeafRecipe.fixedFanRadianceV1 &&
            record.shaderContractID == RangeBakedTreeLeafRecipe.fixedFanRadianceContractV1
        return live || fixedFan
    }

    func isFixedFanTreeLeafVariantMaterial(materialID: String) -> Bool {
        guard let record = manifest.materials.first(where: { $0.id == materialID }) else { return false }
        return record.mode == .pbr &&
            record.shaderRecipeID == RangeBakedTreeLeafRecipe.fixedFanRadianceV1 &&
            record.shaderContractID == RangeBakedTreeLeafRecipe.fixedFanRadianceContractV1
    }

    func turfSpatialDescriptor(for resourceID: String) -> RangeBakedTurfSpatialStreamDescriptor? { resources[resourceID]?.turfSpatial }
    func turfBlockIndices(for resourceID: String, bounds: RangeTurfBounds, extraEnvelopeMeters: Double) async throws -> [Int] {
        guard let cache = turfBlockCaches[resourceID] else { throw RangeTurfSpatialStreamError.invalidSchema }
        return try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try cache.selectedBlockIndices(in: bounds, extraEnvelopeMeters: extraEnvelopeMeters)
        }.value
    }
    func turfBlockBounds(for resourceID: String, blockIndices: [Int]) async throws -> [Int: RangeTurfBounds] {
        guard let cache = turfBlockCaches[resourceID] else { throw RangeTurfSpatialStreamError.invalidSchema }
        return try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let wanted = Set(blockIndices)
            return Dictionary(uniqueKeysWithValues: cache.stream.index.blocks
                .filter { wanted.contains($0.blockIndex) }
                .map { ($0.blockIndex, $0.boundsRK) })
        }.value
    }
    func turfBlockEstimatedReadBytes(for resourceID: String, blockIndex: Int) async throws -> Int64 {
        guard let cache = turfBlockCaches[resourceID] else { throw RangeTurfSpatialStreamError.invalidSchema }
        return try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try cache.estimatedReadBytes(blockIndex: blockIndex)
        }.value
    }
    func turfBlock(for resourceID: String, blockIndex: Int, bounds: RangeTurfBounds, extraEnvelopeMeters: Double) async throws -> RangeTurfResidentBlock? {
        guard let cache = turfBlockCaches[resourceID] else { throw RangeTurfSpatialStreamError.invalidSchema }
        return try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try cache.block(in: bounds, blockIndex: blockIndex, extraEnvelopeMeters: extraEnvelopeMeters)
        }.value
    }
    func turfOperationRecords(for resourceID: String, start: Int, count: Int) async throws -> [RangeTurfOperationRecord] {
        guard let operation = turfOperationStreams[resourceID] else { throw RangeTurfSpatialStreamError.invalidOperation }
        return try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try operation.readRecords(start: start, count: count)
        }.value
    }
    func turfCacheStats(for resourceID: String) -> RangeTurfSpatialCacheStats? { turfBlockCaches[resourceID]?.stats }
    func evaluateGrassField(materialID: String, pointRK: Vector3D, height: Double, tone: Double, leafNormal: Vector3D) throws -> RangeGrassFieldSample? {
        guard let material = manifest.materials.first(where: { $0.id == materialID }),
              let binding = material.grassField,
              let field = scalarFields[binding.fieldResourceID] else { return nil }
        return try field.evaluate(pointRK: pointRK, height: height, tone: tone, leafNormal: leafNormal, binding: binding)
    }
    var loadedResourceIDs: Set<String> { loadedIDs }

    func stagedURL(for resourceID: String) -> URL? {
        guard let resource = resources[resourceID] else { return nil }
        let url = root.appendingPathComponent(resource.path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private func waterUV1EligibleResource(_ resourceID: String) -> Bool {
        guard let resource = resources[resourceID],
              resource.kind == .model,
              resource.uvNames?.contains("UV1") == true else { return false }
        let materialIDs = manifest.prototypes.flatMap { prototype in
            prototype.lods.filter { $0.resourceID == resourceID }.flatMap { lod in
                Array((prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings).values)
            }
        }
        let materialContracts = materialIDs.compactMap { materialID -> RangeExplicitUV1MaterialContract? in
            guard let material = manifest.materials.first(where: { $0.id == materialID }) else { return nil }
            return RangeExplicitUV1MaterialContract(shaderRecipeID: material.shaderRecipeID,
                                                     shaderContractID: material.shaderContractID)
        }
        return RangeExplicitUV1CarrierPolicy.accepts(
            resourceKind: resource.kind,
            uvNames: resource.uvNames,
            attributeContract: resource.attributeContract,
            materialContracts: materialContracts)
    }

    private func waterUV1PreparationKey(for resourceID: String) -> String? {
        guard let resource = resources[resourceID], waterUV1EligibleResource(resourceID) else { return nil }
        return "\(resourceID)|sha256=\(resource.sha256.lowercased())"
    }

    private func waterUV1CancellationKey(_ token: UInt64) -> String {
        "water-uv1-load-\(token)"
    }

    private func ensureWaterUV1LoadIsCurrent(resourceID: String, token: UInt64) throws {
        try Task.checkCancellation()
        guard let record = waterUV1LoadRecords[token],
              record.resourceID == resourceID,
              record.state != .canceled,
              waterUV1Preparation.isCurrent(record.ticket) else {
            throw CancellationError()
        }
    }

    private func markWaterUV1LoadAcquired(_ token: UInt64) {
        guard var record = waterUV1LoadRecords[token], record.state == .preparing else { return }
        record.state = .acquired
        waterUV1LoadRecords[token] = record
    }

    private func finishWaterUV1Load(token: UInt64, completed: Bool) {
        guard let record = waterUV1LoadRecords.removeValue(forKey: token) else { return }
        cancelRequests[waterUV1CancellationKey(token)] = nil
        if record.state == .acquired && !completed {
            release(resourceID: record.resourceID)
        }
        if waterUV1Preparation.releaseWaiter(for: record.ticket, waiter: record.waiterID) {
            waterUV1PreparationTasks[record.ticket]?.cancel()
            waterUV1PreparationTasks[record.ticket] = nil
            waterUV1PreparedMeshes[record.ticket] = nil
        }
    }

    private func cancelWaterUV1Load(_ token: UInt64) {
        guard let record = waterUV1LoadRecords[token] else { return }
        waterUV1LoadRecords[token]?.state = .canceled
        cancelRequests[waterUV1CancellationKey(token)]?()
        cancelRequests[waterUV1CancellationKey(token)] = nil
        if record.state == .acquired {
            release(resourceID: record.resourceID)
        }
        waterUV1LoadRecords[token] = nil
        if waterUV1Preparation.releaseWaiter(for: record.ticket, waiter: record.waiterID) {
            waterUV1PreparationTasks[record.ticket]?.cancel()
            waterUV1PreparationTasks[record.ticket] = nil
            waterUV1PreparedMeshes[record.ticket] = nil
        }
    }

    @available(iOS 18.0, macOS 15.0, *)
    private func prepareWaterUV1Mesh(
        resourceID: String,
        sourceEntity: Entity,
        ticket: RangeWaterUV1Preparation.Ticket,
        waiterID: UInt64,
        loadToken: UInt64
    ) async throws {
        try ensureWaterUV1LoadIsCurrent(resourceID: resourceID, token: loadToken)
        guard waterUV1LoadRecords[loadToken]?.waiterID == waiterID else {
            throw CancellationError()
        }
        guard waterUV1Preparation.isCurrent(ticket),
              waterUV1Preparation.hasWaiters(ticket) else {
            throw CancellationError()
        }
        if waterUV1Preparation.isReady(ticket),
           waterUV1PreparedMeshes[ticket] is RangeWaterUV1PreparedMesh {
            return
        }
        let sourceModels = modelEntities(in: sourceEntity)
        guard sourceModels.count == 1,
              let sourceModel = sourceModels.first,
              let sourceComponent = sourceModel.model else {
            throw RangeResidencyCoordinatorError.loadFailed("water-uv1-model-shape:\(resourceID)")
        }
        let task: Task<AnyObject, Error>
        if let existing = waterUV1PreparationTasks[ticket] {
            task = existing
        } else {
            let sourceMesh = sourceComponent.mesh
            let created: Task<AnyObject, Error> = Task { @MainActor in
                try Task.checkCancellation()
                return try await RangeWaterUV1MeshRuntime.prepare(sourceMesh: sourceMesh) as AnyObject
            }
            waterUV1PreparationTasks[ticket] = created
            task = created
        }
        let prepared = try await withTaskCancellationHandler(operation: {
            try await task.value
        }, onCancel: { [weak self] in
            // The loader is MainActor-isolated, while the cancellation hook
            // may run on the task's executor. Schedule the exact waiter
            // retirement on the actor; a sibling waiter keeps the shared task
            // alive, while the last waiter cancels it immediately.
            Task { @MainActor [weak self] in
                self?.cancelWaterUV1Load(loadToken)
            }
        })
        try ensureWaterUV1LoadIsCurrent(resourceID: resourceID, token: loadToken)
        try Task.checkCancellation()
        guard waterUV1Preparation.isCurrent(ticket),
              waterUV1Preparation.hasWaiters(ticket),
              let prepared = prepared as? RangeWaterUV1PreparedMesh else {
            throw CancellationError()
        }
        guard waterUV1Preparation.publish(ticket) else { throw CancellationError() }
        waterUV1PreparedMeshes[ticket] = prepared
        waterUV1PreparationTasks[ticket] = nil
    }

    @available(iOS 18.0, macOS 15.0, *)
    private func applyPreparedWaterUV1Mesh(resourceID: String, to entity: Entity) throws {
        guard let identity = waterUV1PreparationKey(for: resourceID),
              let ticket = waterUV1Preparation.begin(identity: identity, resourceID: resourceID),
              waterUV1Preparation.isReady(ticket),
              let prepared = waterUV1PreparedMeshes[ticket] as? RangeWaterUV1PreparedMesh else {
            throw RangeResidencyCoordinatorError.loadFailed("water-uv1-prepared-mesh-missing:\(resourceID)")
        }
        let models = modelEntities(in: entity)
        guard models.count == 1, let model = models.first, var component = model.model else {
            throw RangeResidencyCoordinatorError.loadFailed("water-uv1-variant-shape:\(resourceID)")
        }
        component.mesh = prepared.mesh
        model.model = component
    }

    private func retireWaterUV1Preparation(resourceID: String) {
        let retired = waterUV1Preparation.retire(dependingOn: resourceID)
        for ticket in retired {
            waterUV1PreparationTasks[ticket]?.cancel()
            waterUV1PreparationTasks[ticket] = nil
            waterUV1PreparedMeshes[ticket] = nil
        }
    }

    private func loadEntity(resourceID: String, url: URL, cancellationKey: String? = nil) async throws -> Entity {
#if DEBUG
        let modelLoadTrace = native29LoadingTrace.begin(phase: "model-load", resourceID: resourceID)
        defer { native29LoadingTrace.end(modelLoadTrace) }
#endif
        let state = CombineLoadState<Entity>()
        let key = cancellationKey ?? resourceID
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                state.installContinuation(continuation)
                let request = Entity.loadAsync(contentsOf: url)
                let cancellable = request.sink(receiveCompletion: { [weak self] completion in
                    self?.cancelRequests[key] = nil
                    if case .failure(let error) = completion { state.resolve(.failure(error)) }
                }, receiveValue: { [weak self] entity in
                    self?.cancelRequests[key] = nil
                    state.resolve(.success(entity))
                })
                state.installCancellable(cancellable)
                cancelRequests[key] = { state.cancel() }
            }
        }, onCancel: {
            state.cancel()
        })
    }

    private func loadTextureShared(resource: RangeBakedResource,
                                   url: URL,
                                   key: RangeTextureContentKey,
                                   verifiedRampData: Data? = nil,
                                   verifiedEXRTextureData: Data? = nil,
                                   transportPolicy: RangeOpenEXRTextureTransportPolicy = .semanticImportV1) async throws -> TextureResource {
        if let decoded = decodedTexturesByKey[key] {
            return decoded
        }
        if let existing = textureLoadTasks[key],
           let existingGeneration = textureDecodeLifecycle.generation(for: key) {
            let decoded = try await existing.value
            guard textureDecodeLifecycle.isCurrent(existingGeneration, for: key) else {
                throw CancellationError()
            }
            return decoded
        }
        let taskGeneration = textureDecodeLifecycle.beginGeneration(for: key)
        let task: Task<TextureResource, Error> = Task { @MainActor [weak self] in
            guard let self else {
                throw RangeResidencyCoordinatorError.loadFailed("loader-deallocated")
            }
            return try await self.loadTexture(resource: resource, url: url,
                                              verifiedRampData: verifiedRampData,
                                              verifiedEXRTextureData: verifiedEXRTextureData,
                                              transportPolicy: transportPolicy)
        }
        textureLoadTasks[key] = task
        do {
            let decoded = try await task.value
            guard textureDecodeLifecycle.isCurrent(taskGeneration, for: key) else {
                // A last-waiter cancellation retired this task. Its result is
                // intentionally not cacheable and no new task may be cleared
                // by this stale completion.
                throw CancellationError()
            }
            return decoded
        } catch {
            if textureDecodeLifecycle.isCurrent(taskGeneration, for: key) {
                textureLoadTasks[key] = nil
                _ = textureDecodeLifecycle.retireGeneration(taskGeneration, for: key)
            }
            throw error
        }
    }

    private func textureContentKey(
        for resource: RangeBakedResource,
        transportPolicy: RangeOpenEXRTextureTransportPolicy = .semanticImportV1
    ) throws -> RangeTextureContentKey {
        var imageOverride: String?
        var suffix = ""
        if resource.path.lowercased().hasSuffix(".exr") {
            suffix += ";exrDecoder=\(RangeOpenEXRRuntime.decoderPolicyVersion);storage=\(transportPolicy.nativeStorageIdentity);sourceRows=topDown;compression=none;exrTransport=\(transportPolicy.identity)"
        }
#if DEBUG
        if sourceBaselineTexturePilotData != nil, resource.id == Native29SourceBaselineTexturePilot.sourceID {
            imageOverride = Native29SourceBaselineTexturePilot.derivativeSHA256
            suffix = ";pilotContext=\(Native29SourceBaselineTexturePilot.contextSHA256);compression=none;storage=rgba16Float"
        }
#endif
        return try RangeTextureDecodeContract.contentKey(for: resource,
            imageSHA256Override: imageOverride, compiledDecodeSuffix: suffix)
    }

    private func loadTexture(resource: RangeBakedResource,
                             url: URL,
                             verifiedRampData: Data? = nil,
                             verifiedEXRTextureData: Data? = nil,
                             transportPolicy: RangeOpenEXRTextureTransportPolicy = .semanticImportV1) async throws -> TextureResource {
#if DEBUG
        let textureLoadTrace = native29LoadingTrace.begin(phase: "texture-load", resourceID: resource.id)
        defer { native29LoadingTrace.end(textureLoadTrace) }
#endif
        if resource.sourceRampWeightMips != nil {
            guard #available(iOS 18.0, *), let data = verifiedRampData else { throw RangeSourceRampWeightError.invalid("ramp-validated-buffer-required") }
            guard try sourceRampWeightBinding.get()?.resources.contains(resource) == true else { throw RangeSourceRampWeightError.missingAuthority }
            return try await RangeSourceRampWeightTextureRuntime.makeTexture(resource: resource, validatedData: data)
        }
        if resource.suppliedTextureMips != nil {
            guard #available(iOS 18.0, *) else { throw RangeSuppliedTextureError.unsupportedPlatform(requiredIOS: 18) }
            return try await RangeSuppliedTextureRuntime.load(resource: resource, url: url)
        }
        try RangeTextureDecodeContract.validateExplicitPolicy(resource)
        if url.pathExtension.caseInsensitiveCompare("exr") == .orderedSame {
            guard #available(iOS 18.0, *), let data = verifiedEXRTextureData else {
                throw RangeResidencyCoordinatorError.loadFailed("exr-authenticated-buffer-required:\(resource.id)")
            }
            do {
                let semantic = self.textureSemantic(for: resource)
                let makeTexture: @Sendable () async throws -> TextureResource = {
                    try await RangeOpenEXRTextureFactory.makeTexture(
                        resource: resource,
                        semantic: semantic,
                        transportPolicy: transportPolicy,
                        verifiedData: data)
                }
                if self.native29DiagnosticPermit != nil {
                    return try await self.native29TextureCreationPermit.withPermit(makeTexture)
                }
                return try await makeTexture()
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw RangeResidencyCoordinatorError.loadFailed("exr-native:\(error)")
            }
        }
        if resource.textureDecode != nil {
            guard #available(iOS 18.0, *) else {
                throw RangeResidencyCoordinatorError.loadFailed("explicit-texture-decode-requires-iOS18")
            }
        }
#if DEBUG
        if let data = sourceBaselineTexturePilotData, resource.id == Native29SourceBaselineTexturePilot.sourceID {
            guard #available(iOS 18.0, *) else {
                throw RangeResidencyCoordinatorError.loadFailed("source-baseline-pilot-requires-iOS18")
            }
            return try await loadSourceBaselineTexturePilot(data: data)
        }
#endif
        // Forest receiver overlays are packed RGBA16Float numerical payloads,
        // not image files. Decode them through the explicit raw format so
        // RealityKit cannot apply EXR/image color semantics or synthesize
        // mips that would alter the validity-weighted boundary contract.
        if #available(iOS 18.0, *),
           resource.semantic?.lowercased() == "forest-shadow-packed-rgba16float" {
            guard let width = resource.width, let height = resource.height,
                  width > 0, height > 0 else {
                throw RangeResidencyCoordinatorError.loadFailed("packed-forest-dimensions:\(resource.id)")
            }
            let data = try Data(contentsOf: url, options: [.mappedIfSafe])
            let expectedBytes: Int = {
                let (pixels, pixelOverflow) = width.multipliedReportingOverflow(by: height)
                let (channels, channelOverflow) = pixels.multipliedReportingOverflow(by: 4)
                let (bytes, byteOverflow) = channels.multipliedReportingOverflow(by: MemoryLayout<UInt16>.size)
                return pixelOverflow || channelOverflow || byteOverflow ? -1 : bytes
            }()
            guard expectedBytes > 0, data.count == expectedBytes else {
                throw RangeResidencyCoordinatorError.loadFailed("packed-forest-byte-count:\(resource.id)")
            }
            let (rowChannels, rowOverflow) = width.multipliedReportingOverflow(by: 4)
            let (bytesPerRow, rowByteOverflow) = rowChannels.multipliedReportingOverflow(by: MemoryLayout<UInt16>.size)
            guard !rowOverflow, !rowByteOverflow, bytesPerRow > 0 else {
                throw RangeResidencyCoordinatorError.loadFailed("packed-forest-row-stride:\(resource.id)")
            }
            let mip = TextureResource.Contents.MipmapLevel.mip(data: data, bytesPerRow: bytesPerRow)
            let contents = TextureResource.Contents(mipmapLevels: [mip])
            return try await TextureResource(
                dimensions: .dimensions(width: width, height: height),
                format: .raw(pixelFormat: .rgba16Float), contents: contents)
        }
        let explicitOptions: TextureResource.CreateOptions?
        if #available(iOS 18.0, *), resource.textureDecode != nil {
            explicitOptions = try RangeExplicitTextureDecodeRuntime.options(for: resource)
        } else { explicitOptions = nil }
        let state = CombineLoadState<TextureResource>()
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                state.installContinuation(continuation)
            let receive: (Subscribers.Completion<Error>) -> Void = { [weak self] completion in
                self?.cancelRequests[resource.id] = nil
                if case .failure(let error) = completion { state.resolve(.failure(error)) }
            }
            let value: (TextureResource) -> Void = { [weak self] texture in
                self?.cancelRequests[resource.id] = nil
                do {
                    if #available(iOS 18.0, *), resource.textureDecode != nil {
                        try RangeExplicitTextureDecodeRuntime.validate(texture, for: resource)
                    }
                    state.resolve(.success(texture))
                } catch { state.resolve(.failure(error)) }
            }
            let request: AnyPublisher<TextureResource, Error>
            if #available(iOS 18.0, *) {
                // The manifest declares the sampling contract. Tiled floor
                // maps advertise their full generated chain and need it for
                // the linear/anisotropic micro sampler; the folded RGBA32F
                // macro atlas advertises one level because Metal reads it
                // manually and must not allocate an unused mip chain.
                let mipmapsMode: TextureResource.MipmapsMode = (resource.mipLevels ?? 1) > 1
                    ? .allocateAndGenerateAll
                    : .none
                let options = explicitOptions ?? TextureResource.CreateOptions(
                    semantic: textureSemantic(for: resource), mipmapsMode: mipmapsMode)
                request = TextureResource.loadAsync(contentsOf: url, withName: resource.id, options: options).eraseToAnyPublisher()
            } else {
                request = TextureResource.loadAsync(contentsOf: url, withName: resource.id).eraseToAnyPublisher()
            }
            let cancellable = request.sink(receiveCompletion: receive, receiveValue: value)
            state.installCancellable(cancellable)
            cancelRequests[resource.id] = { state.cancel() }
            }
        }, onCancel: {
            state.cancel()
        })
    }

#if DEBUG
    private func recordOriginalBaselineTextureStage(_ stage: String) {
        guard var evidence = sourceBaselineOriginalTextureEvidence else { return }
        evidence["stage"] = stage
        if stage == "originalTextureImported" {
            evidence["importedRepresentationSHA256"] = Native29SourceBaselineTexturePilot.sourceSHA256
        }
        sourceBaselineOriginalTextureEvidence = evidence
        onSourceBaselineTexturePilotEvidence?(evidence)
    }

    @available(iOS 18.0, *)
    private func loadSourceBaselineTexturePilot(data: Data) async throws -> TextureResource {
        typealias Pilot = Native29SourceBaselineTexturePilot
        var evidence: [String: Any] = [
            "contextSHA256": Pilot.contextSHA256, "originalResourceID": Pilot.sourceID,
            "originalSHA256": Pilot.sourceSHA256, "originalBytes": 2_462_999,
            "importedMember": Pilot.derivativeMember, "importedSHA256": Pilot.derivativeSHA256,
            "importedBytes": data.count, "materialID": "mat-tree-small-02-trunk-0192",
            "slot": 0, "uvIndex": 0, "tangentUVIndex": 0, "normalScale": 1,
            "semantic": "normal", "colorSpace": "linear-non-color", "compression": "none",
            "gpuAllocationBytes": NSNull(), "manifestRGBA8EstimateIsObservedStorage": false
        ]
        do {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldAllowFloat: true] as CFDictionary),
                  image.width == 1024, image.height == 1024, image.bitsPerComponent == 16,
                  image.bitsPerPixel == 64, image.bytesPerRow == 8192,
                  image.bitmapInfo.rawValue == 4357,
                  image.colorSpace?.name == CGColorSpace.extendedLinearSRGB,
                  let raw = image.dataProvider?.data else {
                throw RangeResidencyCoordinatorError.loadFailed("source-baseline-pilot-imageio-layout")
            }
            let imageData = raw as Data
            guard imageData.count == 8_388_608 else {
                throw RangeResidencyCoordinatorError.loadFailed("source-baseline-pilot-imageio-byte-count")
            }
            var channelHashes: [String] = []
            for channel in 0..<3 {
                var channelData = Data(count: 2_097_152)
                channelData.withUnsafeMutableBytes { destination in
                    imageData.withUnsafeBytes { source in
                        let input = source.bindMemory(to: UInt8.self)
                        let output = destination.bindMemory(to: UInt8.self)
                        for pixel in 0..<1_048_576 {
                            output[pixel * 2] = input[pixel * 8 + channel * 2]
                            output[pixel * 2 + 1] = input[pixel * 8 + channel * 2 + 1]
                        }
                    }
                }
                channelHashes.append(Pilot.digest(channelData))
            }
            guard channelHashes == Pilot.channelSHA256 else {
                throw RangeResidencyCoordinatorError.loadFailed("source-baseline-pilot-channel-orientation-identity")
            }
            evidence["imageIO"] = ["bitsPerComponent": image.bitsPerComponent, "bitsPerPixel": image.bitsPerPixel,
                                   "bitmapInfo": image.bitmapInfo.rawValue, "bytesPerRow": image.bytesPerRow,
                                   "colorSpace": "extendedLinearSRGB", "RGBHALFChannelSHA256": channelHashes,
                                   "matchesSourceCoordinatesAndChannelBits": true] as [String: Any]
            onSourceBaselineTexturePilotEvidence?(evidence)
            try Task.checkCancellation()
            let texture = try await TextureResource(image: image, withName: Pilot.derivativeSHA256,
                options: .init(semantic: .normal, compression: .none, mipmapsMode: .allocateAndGenerateAll))
            evidence["observedTexture"] = ["width": texture.width, "height": texture.height,
                "pixelFormatRawValue": texture.pixelFormat.rawValue, "mipLevels": texture.mipmapLevelCount,
                "semantic": String(describing: texture.semantic)]
            guard texture.width == 1024, texture.height == 1024, texture.pixelFormat == .rgba16Float,
                  texture.semantic == .normal, texture.mipmapLevelCount == 11,
                  let device = MTLCreateSystemDefaultDevice() else {
                throw RangeResidencyCoordinatorError.loadFailed("source-baseline-pilot-texture-format")
            }
            // Diagnostic-only copy measures mip zero instead of inferring
            // precision from pixelFormat. Default compression altered HALF
            // values on Mac even while reporting rgba16Float.
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: 1024, height: 1024, mipmapped: true)
            descriptor.storageMode = .shared
            descriptor.usage = [.shaderRead, .shaderWrite]
            guard let copy = device.makeTexture(descriptor: descriptor) else {
                throw RangeResidencyCoordinatorError.loadFailed("source-baseline-pilot-readback-allocation")
            }
            try await texture.copy(to: copy)
            try Task.checkCancellation()
            var readback = Data(count: imageData.count)
            readback.withUnsafeMutableBytes { pointer in
                copy.getBytes(pointer.baseAddress!, bytesPerRow: 8192, from: MTLRegionMake2D(0, 0, 1024, 1024), mipmapLevel: 0)
            }
            evidence["mip0ReadbackSHA256"] = Pilot.digest(readback)
            evidence["imageIORGBAHALFSHA256"] = Pilot.digest(imageData)
            evidence["mip0ReadbackMatchesImageIOBitsAndOrientation"] = readback == imageData
            evidence["computedUncompressedMipPayloadBytes"] = 11_184_808
            evidence["observedBaseLevelReadbackBytes"] = readback.count
            evidence["sourceRGBHALFPayloadBytes"] = 6_291_456
            guard readback == imageData else {
                throw RangeResidencyCoordinatorError.loadFailed("source-baseline-pilot-readback-mismatch")
            }
            evidence["stage"] = "textureImportedAndReadBack"
            onSourceBaselineTexturePilotEvidence?(evidence)
            return texture
        } catch {
            evidence["failure"] = String(describing: error)
            onSourceBaselineTexturePilotEvidence?(evidence)
            throw error
        }
    }
#endif

    @available(iOS 18.0, *)
    private func textureSemantic(for resource: RangeBakedResource) -> TextureResource.Semantic? {
        switch (resource.semantic ?? "").lowercased() {
        case "color", "basecolor", "base_color": return .color
        case "fixedfanradiance":
            // Fixed-fan atlases are associated scene-linear PNG payloads. The
            // shader performs exactly one RGB/alpha divide after sampling;
            // asking RealityKit for a color semantic would apply an sRGB
            // transfer before that decode.
            return .raw
        case "fixedfanrandomendpointradiance":
            // Endpoint shelves use the same associated scene-linear/raw
            // decoder as the combined fan atlas.  The distinct semantic is
            // retained for endpoint-role validation and cache identity.
            return .raw
        case "fixedfanmetadata":
            // Basis/rect/physical-size floats are an opaque nearest-read
            // table. It deliberately has no mip chain and must not receive
            // color transfer or associated-alpha processing.
            return .raw
        case "forest-shadow-ratio-field":
            // The receiver field is an unclipped scene-linear RGB ratio with
            // an opaque numerical alpha channel. Keep it raw; the shader
            // applies the field/mask contract rather than an sRGB transfer.
            return .raw
        case "forest-shadow-validity-mask":
            return .scalar
        case "forest-shadow-packed-rgba16float":
            return .raw
        case "emission":
            // The destination slot is emissive for the foliage translucent
            // mask, but its decode follows the source payload. Non-Color
            // masks must retain scalar/raw transfer instead of being treated
            // as sRGB just because the slot is named emissive.
            return resource.colorSpace?.lowercased() == "non-color" ? .scalar : .color
        case "normal": return .normal
        case "scalar", "roughness", "metallic", "opacity", "ambientocclusion", "height": return .scalar
        case "hdr", "environment": return .hdrColor
        case "raw": return .raw
        default: return nil
        }
    }

    private func loadEnvironment(resourceID: String,
                                 url: URL,
                                 verifiedEXRData: Data? = nil) async throws -> EnvironmentResource {
        guard #available(iOS 18.0, *) else {
            throw RangeResidencyCoordinatorError.loadFailed("environment-requires-iOS18:\(resourceID)")
        }
        let resource = manifest.resources.first(where: { $0.id == resourceID })
        let authenticatedEXRImage: CGImage?
        if let verifiedEXRData {
            guard let resource else {
                throw RangeResidencyCoordinatorError.loadFailed("environment-resource:\(resourceID)")
            }
            do {
                try Task.checkCancellation()
                let metadata = try RangeOpenEXRRuntime.inspectMetadata(data: verifiedEXRData)
                let decoded = try await RangeOpenEXRRuntime.decodeOffMain(data: verifiedEXRData)
                try Task.checkCancellation()
                guard metadata.width == decoded.width,
                      metadata.height == decoded.height,
                      metadata.pixelBytes == decoded.pixelBytes,
                      metadata.channelKind == decoded.channelKind,
                      decoded.channelKind == RangeOpenEXRRuntime.rgbChannelKind ||
                      decoded.channelKind == RangeOpenEXRRuntime.rgbaChannelKind,
                      decoded.width == resource.width,
                      decoded.height == resource.height else {
                    throw RangeOpenEXRRuntimeError.unsupportedOrInvalid("environment-layout")
                }
                let sourceColorSpace = try RangeEnvironmentColorInteropResolver.sourceColorSpace(
                    resource: resource,
                    metadata: metadata,
                    decoded: decoded,
                    lighting: manifest.lighting,
                    packageRoot: root,
                    rawCameraSkyBinding: rawCameraSkyBinding,
                    diagnosticPermit: native29DiagnosticPermit)
                authenticatedEXRImage = try RangeOpenEXRRuntime.makeFloatImage(
                    from: decoded, sourceColorSpace: sourceColorSpace)
                try Task.checkCancellation()
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw RangeResidencyCoordinatorError.loadFailed("environment-exr:\(resourceID):\(error)")
            }
        } else {
            authenticatedEXRImage = nil
        }
        if let lighting = manifest.lighting,
           lighting.cameraSkyResourceID == resourceID,
           let program = lighting.sourceCameraSkyProgram {
            guard let resource else {
                throw RangeResidencyCoordinatorError.loadFailed("source-camera-sky-resource:\(resourceID)")
            }
            do {
                try lighting.validateSourceCameraSkyProgram(resource: resource)
                // Decode and resample off the main actor. Only the final
                // RealityKit resource creation remains on its required actor.
                let decodeTask = Task.detached(priority: .userInitiated) {
                    try Task.checkCancellation()
                    if let authenticatedEXRImage {
                        return try RangeSourceCameraSkyCubeFactory.makeSourceImage(from: authenticatedEXRImage)
                    }
                    return try RangeSourceCameraSkyCubeFactory.makeSourceImage(contentsOf: url)
                }
                let sourceImage = try await withTaskCancellationHandler(operation: {
                    try await decodeTask.value
                }, onCancel: {
                    decodeTask.cancel()
                })
                try Task.checkCancellation()
                guard sourceImage.width == program.width,
                      sourceImage.height == program.height else {
                    throw RangeSourceCameraSkyError.invalid("source-image-program-dimensions")
                }
                let memoryEstimate = try RangeSourceCameraSkyCubeFactory.memoryEstimate(
                    faceSize: sourceImage.height)
                guard Int64(memoryEstimate.minimumGeneratedBytes) <= resource.estimatedDecodedBytes else {
                    throw RangeSourceCameraSkyError.invalid("source-camera-sky-residency-estimate")
                }
                let resampleTask = Task.detached(priority: .userInitiated) {
                    try Task.checkCancellation()
                    return try RangeSourceCameraSkyCubeFactory.makeCubeFaces(from: sourceImage,
                                                                               program: program)
                }
                let faces = try await withTaskCancellationHandler(operation: {
                    try await resampleTask.value
                }, onCancel: {
                    resampleTask.cancel()
                })
                try Task.checkCancellation()
                let imageTask = Task.detached(priority: .userInitiated) {
                    try RangeSourceCameraSkyCubeFactory.makeCGImages(from: faces)
                }
                let images = try await withTaskCancellationHandler(operation: {
                    try await imageTask.value
                }, onCancel: {
                    imageTask.cancel()
                })
                try Task.checkCancellation()
                let textureOptions = TextureResource.CreateOptions(
                    semantic: .hdrColor,
                    mipmapsMode: .allocateAndGenerateAll)
                let cubeTexture = try await TextureResource.cube(
                    slices: images,
                    named: "\(resourceID).camera-sky.cube",
                    options: textureOptions)
                try Task.checkCancellation()
                let environmentOptions = EnvironmentResource.CreateOptions(
                    samplingQuality: .normal,
                    specularCubeDimension: sourceImage.height,
                    compression: .none)
                let environment = try await EnvironmentResource(cube: cubeTexture,
                                                                  options: environmentOptions)
                try Task.checkCancellation()
                return environment
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw RangeResidencyCoordinatorError.loadFailed("source-camera-sky:\(error)")
            }
        }

        // RealityKit does not treat an arbitrary HDR file as a compiled
        // EnvironmentResource. Decode the image first, then use the legacy
        // equirectangular initializer. The camera-sky program above is the
        // only path that constructs a rotated cube and is never inferred from
        // a resource name or the decoded pixels.
        let image: CGImage
        if let authenticatedEXRImage {
            image = authenticatedEXRImage
        } else {
            let options = [kCGImageSourceShouldAllowFloat: true] as CFDictionary
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let decodedImage = CGImageSourceCreateImageAtIndex(source, 0, options) else {
                throw RangeResidencyCoordinatorError.loadFailed("environment-decode:\(resourceID)")
            }
            image = decodedImage
        }
        if let lighting = manifest.lighting,
           lighting.environmentResourceID == resourceID,
           let program = lighting.sourceWorldIlluminationProgram {
            do {
                try lighting.validateSourceWorldProgram(
                    environmentResourceSHA256: manifest.resources.first(where: { $0.id == resourceID })?.sha256 ?? "")
                let image = try RangeSourceWorldConstantImageFactory.makeLinearRGBA32FloatImage(program: program)
                let environment = try await EnvironmentResource(equirectangular: image, withName: "\(resourceID).\(program.schemaID)")
#if DEBUG && targetEnvironment(simulator)
                let radiance = try program.finalRadianceFloat32()
                native29SourceWorldEvidence[resourceID] = [
                    "status": "observed",
                    "schema": program.schemaID,
                    "programFingerprint": (try? program.fingerprint()) ?? "invalid",
                    "radianceFloat32Words": [radiance.x.bitPattern, radiance.y.bitPattern, radiance.z.bitPattern],
                    "environmentResourceID": resourceID,
                    "environmentResourceSHA256": manifest.resources.first(where: { $0.id == resourceID })?.sha256 ?? "missing",
                    "constructorCompleted": true
                ]
#endif
                return environment
            } catch {
                throw RangeResidencyCoordinatorError.loadFailed("source-world-program:\(error)")
            }
        }
        return try await EnvironmentResource(equirectangular: image, withName: resourceID)
    }

    /// Reads and authenticates one EXR handle. The returned immutable buffer
    /// is the only input passed to the OpenEXR decoder, preventing a
    /// hash-then-reopen race while retaining the existing manifest SHA gate.
    private func readVerifiedEXRData(resource: RangeBakedResource, url: URL) async throws -> Data {
        guard resource.kind == .texture || resource.kind == .environment,
              url.pathExtension.caseInsensitiveCompare("exr") == .orderedSame,
              resource.sha256.count == 64 else {
            throw RangeResidencyCoordinatorError.loadFailed("exr-auth-contract:\(resource.id)")
        }
#if DEBUG
        // The diagnostic raw camera-sky source was authenticated once while
        // loading its sibling context. Reuse that immutable buffer here so
        // cost preparation and the actual decoder consume the same bytes;
        // never hash the sibling URL and reopen it at a second boundary.
        if resource.id == RangeBakedSourceCameraSkyProgram.expectedRawResourceID,
           let binding = rawCameraSkyBinding,
           url.standardizedFileURL == binding.sourceURL.standardizedFileURL {
            do {
                try binding.validate(resource: resource,
                                     lighting: manifest.lighting,
                                     packageRoot: root,
                                     diagnosticPermit: native29DiagnosticPermit)
                return binding.sourceData
            } catch {
                throw RangeResidencyCoordinatorError.loadFailed(
                    "raw-camera-sky-context-binding-invalid:\(error)")
            }
        }
#endif
        do {
            return try await RangeOpenEXRRuntime.readAuthenticatedData(
                at: url, expectedSHA256: resource.sha256)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw RangeResidencyCoordinatorError.loadFailed("sha256:\(resource.id)")
        }
    }

    private func verify(resource: RangeBakedResource, url: URL) async throws {
        let expected = resource.sha256.lowercased()
        let path = url.path
        let digest = try await Task.detached(priority: .userInitiated) {
            try Self.sha256File(at: URL(fileURLWithPath: path))
        }.value
        guard digest == expected else {
            throw RangeResidencyCoordinatorError.loadFailed("sha256:\(resource.id)")
        }

        let ext = url.pathExtension.lowercased()
        let supported: Set<String>
        switch resource.kind {
        case .model:
            if resource.format == RangeSourceFloorFrame.format {
                guard preparedSourceFloorFamily?.variants.contains(where: { $0.modelResource == resource }) == true else { throw RangeSourceFloorDiagnosticError.missingAuthority }
                supported = ["floorframe"]
            } else if resource.format == RangeSourceBunkerFrame.format {
                guard try sourceBunkerBindings.get().values.contains(where: { $0.modelResourceIDs.contains(resource.id) }) else { throw RangeSourceBunkerError.missingAuthority }
                supported = ["bunkerframe"]
            } else { supported = ["usdz", "reality"] }
        case .texture: supported = ["png", "jpg", "jpeg", "heic", "tif", "tiff", "exr", "hdr", "raw"]
        case .environment: supported = ["hdr", "exr", "png", "jpg", "jpeg", "heic", "tif", "tiff"]
        case .scalarField: supported = ["p29nf"]
        case .turfSpatialStream: supported = ["json"]
        case .turfOperationFields: supported = ["json"]
        case .sourceRoleQualificationCatalog: supported = ["json"]
        }
        guard supported.contains(ext) else {
            throw RangeResidencyCoordinatorError.loadFailed("format:\(resource.id):\(ext)")
        }
        // Model and environment resources do not need a texture decode
        // semantic.  Only texture bytes participate in semantic validation;
        // requiring an optional semantic on every resource rejected valid
        // model/environment records before their format/hash checks ran.
        if resource.kind == .texture {
            guard let semantic = resource.semantic?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  !semantic.isEmpty else {
                throw RangeResidencyCoordinatorError.loadFailed("semantic:\(resource.id)")
            }
            guard RangeTextureDecodeContract.isAccepted(semantic) else {
                throw RangeResidencyCoordinatorError.loadFailed("semantic:\(resource.id):\(semantic)")
            }
        }
        if let expectedWidth = resource.width, let expectedHeight = resource.height,
           let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = properties[kCGImagePropertyPixelWidth] as? Int,
           let height = properties[kCGImagePropertyPixelHeight] as? Int {
            guard width == expectedWidth && height == expectedHeight else {
                throw RangeResidencyCoordinatorError.loadFailed("dimensions:\(resource.id)")
            }
        }
    }

    /// Reads one bounded catalog buffer and authenticates that exact buffer.
    /// The decoded estimate is a producer declaration, so a catalog whose
    /// estimate is smaller than its actual bytes is rejected before decoding.
    /// This is intentionally separate from the generic file verifier: the
    /// catalog switch must decode these same bytes, with no second read that
    /// could race a bundle mutation.
    private func readSourceRoleQualificationCatalogData(
        resource: RangeBakedResource,
        url: URL,
        expectedSHA256: String
    ) throws -> Data {
        guard resource.kind == .sourceRoleQualificationCatalog,
              resource.path.lowercased().hasSuffix(".json"),
              resource.estimatedDecodedBytes > 0,
              resource.estimatedDecodedBytes <= 8 * 1024 * 1024,
              resource.sha256.caseInsensitiveCompare(expectedSHA256) == .orderedSame else {
            throw RangeResidencyCoordinatorError.loadFailed("source-role-qualification-resource-contract:\(resource.id)")
        }
        let fileAttributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        guard let rawSize = fileAttributes?[.size] as? NSNumber,
              rawSize.int64Value >= 0,
              rawSize.int64Value <= 8 * 1024 * 1024 else {
            throw RangeResidencyCoordinatorError.loadFailed("source-role-qualification-size:\(resource.id)")
        }
        let byteLimit = 8 * 1024 * 1024
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        // Read through short reads into one bounded buffer. Requesting one
        // byte beyond the limit lets us reject a file that grows after the
        // metadata stat, without ever allocating the unbounded replacement.
        while data.count <= byteLimit {
            let remaining = byteLimit + 1 - data.count
            let chunk = try handle.read(upToCount: min(64 * 1024, remaining)) ?? Data()
            if chunk.isEmpty { break }
            data.append(chunk)
        }
        guard data.count <= byteLimit,
              Int64(data.count) <= resource.estimatedDecodedBytes else {
            throw RangeResidencyCoordinatorError.loadFailed("source-role-qualification-estimate:\(resource.id)")
        }
        let digest = RangeCanonicalWire.sha256Hex(data)
        guard digest.caseInsensitiveCompare(expectedSHA256) == .orderedSame else {
            throw RangeResidencyCoordinatorError.loadFailed("sha256:source-role-qualification:\(resource.id)")
        }
        return data
    }

    nonisolated private static func sha256File(at url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        var hasher = SHA256()
        while true {
            let data = try handle.read(upToCount: 1024 * 1024) ?? Data()
            if data.isEmpty { break }
            hasher.update(data: data)
        }
        try handle.close()
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func decodedResourceIsResident(_ resourceID: String) -> Bool {
        guard let resource = resources[resourceID] else { return false }
        switch resource.kind {
        case .texture:
            return textures[resourceID] != nil
        case .scalarField:
            return scalarFields[resourceID] != nil
        case .environment:
            return environments[resourceID] != nil
        case .model:
            return rawModels[resourceID] != nil
        case .turfSpatialStream:
            return turfStreams[resourceID] != nil
        case .turfOperationFields:
            return turfOperationStreams[resourceID] != nil
        case .sourceRoleQualificationCatalog:
            return sourceRoleQualificationCatalogs[resourceID] != nil
        }
    }

    private func materialDependencyIDs(_ record: RangeBakedMaterial) -> Set<String> {
        rangeConsumedResourceIDs(
            for: record,
            forestShadowPolicy: effectiveForestShadowMaterialPolicy())
    }

    private func recordForestShadowBinding(_ resourceIDs: Set<String>) {
        guard !resourceIDs.isEmpty else { return }
        // Keep the aggregate retirement set proof-derived. During detached
        // construction this callback can also observe an ordinary material;
        // only the post-construction expected receiver proof may authorize a
        // field lease as active.
        activeForestShadowVariantProof?.formUnion(resourceIDs)
        if let slot = activeForestShadowSlotKey,
           activeForestShadowVariantSlotProof != nil {
            activeForestShadowVariantSlotProof![slot, default: []].formUnion(resourceIDs)
        }
    }

    private func forestShadowSlotResourceIDs(_ bindings: [String: String],
                                             materialsByID: [String: RangeBakedMaterial]) -> [String: Set<String>] {
        var result: [String: Set<String>] = [:]
        for (slot, materialID) in bindings {
            guard materialsByID[materialID] != nil else { continue }
            let ids = forestShadowResourceIDs([slot: materialID], materialsByID: materialsByID)
            if !ids.isEmpty { result[slot] = ids }
        }
        return result
    }

    /// The qualified RangeLandform meshbin contains faces only for slot0
    /// Grass_Rough and slot1 Grass_Fairway (33,280 triangles total). Its
    /// manifest keeps the authored twelve-slot table for provenance, but the
    /// ten declared Tee/Fringe/Green/Bunker slots are unused in this resource
    /// and must not participate in residency or field-readiness admission.
    /// Keep this proof tied to the model resource, rather than material names,
    /// so an unused alias cannot accidentally require a map or field handle.
    private static let actualGeometryMaterialSlotCrosswalk: [String: Set<String>] = [
        "model-prototype-23be4ee19d78e7b2": ["slot0", "slot1"]
    ]

    /// Typed receiver coverage for the verified RangeLandform mesh.  The
    /// source mesh declares twelve slots, but its used-face audit proves that
    /// only Rough/Fairway own triangles.  Keep those material identities
    /// independent of optional manifest forest IDs so a missing Rough binding
    /// cannot disappear from the expected proof map and accidentally admit a
    /// Fairway-only field candidate.
    private static let qualifiedFieldGroundMaterialIDsByResourceID: [String: Set<String>] = [
        "model-prototype-23be4ee19d78e7b2": [
            "mat-grass-rough-0045", "mat-grass-fairway-0044"
        ]
    ]

    /// Used-slot evidence is stronger than an optional authored binding.  The
    /// meshbin audit identifies these two material identities by slot, so a
    /// missing sidecar entry still produces an expected (empty) proof and
    /// fails enabled admission instead of disappearing from the readiness set.
    private static let qualifiedFieldGroundMaterialBySlot: [String: [String: String]] = [
        "model-prototype-23be4ee19d78e7b2": [
            "slot0": "mat-grass-rough-0045",
            "slot1": "mat-grass-fairway-0044"
        ]
    ]

    private func effectiveMaterialBindings(resourceID: String,
                                           bindings: [String: String]) -> [String: String] {
        Native29FloorNumericTransportPolicy.usedBindings(
            bindings,
            usedSlots: Self.actualGeometryMaterialSlotCrosswalk[resourceID])
    }

    /// Formats the immutable base through the per-loader memo, then applies
    /// the current DEBUG authority fence. Every dynamic suffix is composed by
    /// the caller after this method returns; a replaced authority therefore
    /// cannot be hidden by a stale memo hit.
    private func cachedMaterialBindingBaseSignature(
        bindings: [String: String],
        modelResourceID: String) -> String {
        if materialBindingSignatureMemo == nil {
            materialBindingSignatureMemo = Native29MaterialBindingSignatureMemo(
                context: Native29MaterialBindingSignatureContext(
                    materialsByID: materialBindingSignatureMaterialsByID,
                    resourcesByID: resources,
                    preparedSourceImageGrade: preparedSourceImageGradeBindings,
                    preparedSourceNormalMap: preparedSourceNormalMapBindings,
                    preparedSourceFourImagePBR: preparedSourceFourImagePBRBindings,
                    preparedMulchLinearDiagnostic: preparedMulchLinearDiagnosticBindings,
                    preparedSourceBunker: preparedSourceBunkerBindings,
                    preparedSourceFloor: preparedSourceFloorBindings))
        }
        let baseSignature = materialBindingSignatureMemo!.baseSignature(
            bindings: bindings,
            modelResourceID: modelResourceID)
        return Native29MaterialBindingSignatureComposition.applyCurrentAuthorityFence(
            baseSignature: baseSignature,
            bindings: bindings,
            preparedAuthorityIdentity: sourceDefaultDiagnosticAuthorityIdentity)
    }

    /// Resolves the complete material-template identity in one place. The
    /// DEBUG-Simulator prelight witness is an authenticated variant of the
    /// exact same binding, so both variant publication and later entity lookup
    /// must consume this resolver rather than independently appending a mode
    /// token.
    func resolvedMaterialBindingSignature(
        bindings: [String: String],
        modelResourceID: String,
        materialsByID: [String: RangeBakedMaterial]? = nil,
        resourcesByID: [String: RangeBakedResource]? = nil
    ) -> String {
        let usesLoaderSignatureContext = materialsByID == nil && resourcesByID == nil
        let resolvedMaterials = materialsByID ?? materialBindingSignatureMaterialsByID
        let resolvedResources = resourcesByID ?? resources
        let baseSignature: String
        if usesLoaderSignatureContext {
            baseSignature = cachedMaterialBindingBaseSignature(
                bindings: bindings,
                modelResourceID: modelResourceID)
        } else {
            // Detached callers may supply a different immutable table. Keep
            // their historical uncached path and all current fence behavior.
            baseSignature = rangeEffectiveMaterialBindingSignature(
                bindings: bindings,
                materialsByID: resolvedMaterials,
                resourcesByID: resolvedResources,
                modelResourceID: modelResourceID,
                preparedSourceImageGrade: preparedSourceImageGradeBindings,
                preparedSourceNormalMap: preparedSourceNormalMapBindings,
                preparedSourceFourImagePBR: preparedSourceFourImagePBRBindings,
                preparedMulchLinearDiagnostic: preparedMulchLinearDiagnosticBindings,
                preparedSourceBunker: preparedSourceBunkerBindings,
                preparedSourceFloor: preparedSourceFloorBindings,
                sourceDefaultAuthorityIdentity: sourceDefaultDiagnosticAuthorityIdentity)
        }
        let profileOverrideMaterialIDs: Set<String>
        if forestShadowConsumerEnabled {
            profileOverrideMaterialIDs = Set(resolvedMaterials.values.compactMap { material in
                selectedForestShadowPackedID(for: material) != nil ? material.id : nil
            })
        } else {
            profileOverrideMaterialIDs = []
        }
        let normalShaderIdentityBySlot = Native29FloorNumericTransportPolicy.shaderIdentities(
            bindings: bindings,
            materialsByID: resolvedMaterials,
            usedSlots: Self.actualGeometryMaterialSlotCrosswalk[modelResourceID],
            forestShadowProfileOverrideMaterialIDs: profileOverrideMaterialIDs)
        let signatureWithNormalShader = Native29FloorNumericTransportPolicy.variantKey(
            baseSignature: baseSignature,
            shaderIdentityBySlot: normalShaderIdentityBySlot)
#if DEBUG && targetEnvironment(simulator)
        let selection = Native29FloorPrelightWitnessPolicy.selection(
            mode: native29FloorPrelightWitnessMode,
            resourceID: modelResourceID,
            usedSlotBindings: effectiveMaterialBindings(resourceID: modelResourceID, bindings: bindings),
            permit: native29DiagnosticPermit)
        return Native29FloorPrelightWitnessPolicy.variantKey(
            baseSignature: signatureWithNormalShader,
            selection: selection)
#else
        return signatureWithNormalShader
#endif
    }

#if DEBUG && targetEnvironment(simulator)
    private func floorPrelightShaderIdentity(resourceID: String,
                                             bindings: [String: String]) -> String? {
        Native29FloorPrelightWitnessPolicy.selection(
            mode: native29FloorPrelightWitnessMode,
            resourceID: resourceID,
            usedSlotBindings: effectiveMaterialBindings(resourceID: resourceID, bindings: bindings),
            permit: native29DiagnosticPermit).shaderIdentity
    }
#endif

    private enum ImportedChildMaterialResolution {
        case used(materialID: String)
        case unused
        case unknown
    }

    /// Resolve an imported child material only through the authenticated
    /// producer key table. A missing/compacted key is deliberately `unknown`,
    /// never an unused authored subset. The caller may preserve an explicitly
    /// known empty slot, but an unknown importer result must fail the child
    /// variant before it enters a cache or a render transaction.
    private func importedChildMaterialResolution(resourceID: String,
                                                 index: Int,
                                                 sourceKey: String?) -> ImportedChildMaterialResolution {
        guard verifiedChildPartitionSelection,
              let child = manifest.prototypes
                .flatMap({ $0.partitionedChildren ?? [] })
                .first(where: { $0.resourceID == resourceID }) else {
            return .unused
        }
        guard let importedBindings = child.materialBindingsByImportedKey,
              !importedBindings.isEmpty else {
            return .unknown
        }
        if let sourceKey, let materialID = importedBindings[sourceKey] {
            return .used(materialID: materialID)
        }
        // Numeric keys are valid only when RealityKit did not expose a name
        // and the runtime supplied its explicit slotN fallback. A named but
        // unmatched importer key is a compacted/renamed result, not slot0 by
        // positional accident.
        let isExplicitSlotKey = sourceKey?.hasPrefix("slot") == true ||
            sourceKey.map { $0 == String(index) } == true
        if isExplicitSlotKey,
           let materialID = importedBindings["slot\(index)"] ?? importedBindings[String(index)] {
            return .used(materialID: materialID)
        }
        // A typed child can positively identify an authored empty subset only
        // through an exact imported-key relation. An unmatched name/index may
        // be a compacted importer slot and therefore remains required.
        return .unknown
    }

    private func sourceMaterialSlotIsUsed(resourceID: String,
                                          index: Int,
                                          sourceKey: String? = nil) -> Bool {
        if verifiedChildPartitionSelection,
           let child = manifest.prototypes
                .flatMap({ $0.partitionedChildren ?? [] })
                .first(where: { $0.resourceID == resourceID }) {
            // Prefer the authenticated imported key. Only fall back to the
            // typed source slot ID when RealityKit did not preserve a name;
            // retain an unknown compacted child as required so completeness
            // can reject it before a variant is cached.
            if child.materialBindingsByImportedKey?.isEmpty == false {
                switch importedChildMaterialResolution(resourceID: resourceID, index: index, sourceKey: sourceKey) {
                case .used, .unknown:
                    // Unknown is retained as required so the proof cannot
                    // silently turn a compacted importer result into unused.
                    return true
                case .unused:
                    return false
                }
            }
            return child.usedSlotIDs?.contains(index) == true
        }
        guard let usedSlots = Self.actualGeometryMaterialSlotCrosswalk[resourceID] else {
            return true
        }
        return usedSlots.contains("slot\(index)")
    }

    private func childImportedMaterialsAreComplete(resourceID: String,
                                                    sourceEntity: Entity) -> Bool {
        guard verifiedChildPartitionSelection,
              let child = manifest.prototypes
                .flatMap({ $0.partitionedChildren ?? [] })
                .first(where: { $0.resourceID == resourceID }) else {
            return true
        }
        guard let importedBindings = child.materialBindingsByImportedKey,
              !importedBindings.isEmpty,
              let usedSlotIDs = child.usedSlotIDs,
              !usedSlotIDs.isEmpty else {
            return false
        }
        let expectedMaterialIDs = Set(importedBindings.values)
        var resolvedMaterialIDs = Set<String>()
        var resolvedUsedSlots = Set<Int>()
        var sawModel = false
        for modelEntity in modelEntities(in: sourceEntity) {
            guard let component = modelEntity.model else { continue }
            sawModel = true
            for index in component.materials.indices {
                let sourceKey: String
                if #available(iOS 18.0, *), let importedName = component.materials[index].name, !importedName.isEmpty {
                    sourceKey = importedName
                } else {
                    sourceKey = "slot\(index)"
                }
                switch importedChildMaterialResolution(resourceID: resourceID,
                                                       index: index,
                                                       sourceKey: sourceKey) {
                case .used(let materialID):
                    resolvedMaterialIDs.insert(materialID)
                    if let slot = Int(String(sourceKey.dropFirst(4))), sourceKey.hasPrefix("slot") {
                        resolvedUsedSlots.insert(slot)
                    } else if let slot = Int(sourceKey), sourceKey == String(slot) {
                        resolvedUsedSlots.insert(slot)
                    }
                case .unused, .unknown:
                    // An unknown imported key/index is not evidence of an
                    // unused child material. Fail before publishing a raw
                    // child variant, including non-field children.
                    return false
                }
            }
        }
        // The map may contain aliases for one material, but every distinct
        // required material and every source-used slot must be represented by
        // an unambiguous imported component.
        let hasNamedImportedBinding = importedBindings.keys.contains { key in
            !key.hasPrefix("slot") && Int(key) == nil
        }
        let sourceSlotsBound = hasNamedImportedBinding ||
            Set(usedSlotIDs).isSubset(of: resolvedUsedSlots)
        return sawModel &&
            resolvedMaterialIDs == expectedMaterialIDs &&
            sourceSlotsBound
    }

    private func actualForestShadowSlotProof(resourceID: String,
                                             sourceEntity: Entity,
                                             bindings: [String: String],
                                             materialsByID: [String: RangeBakedMaterial]) -> [String: Set<String>] {
        var result: [String: Set<String>] = [:]
        for modelEntity in modelEntities(in: sourceEntity) {
            guard let component = modelEntity.model else { continue }
            let sourceMaterials = component.materials
            for index in sourceMaterials.indices {
                let sourceKey: String
                if #available(iOS 18.0, *), let importedName = sourceMaterials[index].name, !importedName.isEmpty {
                    sourceKey = importedName
                } else {
                    sourceKey = "slot\(index)"
                }
                guard sourceMaterialSlotIsUsed(resourceID: resourceID, index: index, sourceKey: sourceKey) else {
                    continue
                }
                let materialID = canonicalMaterialID(index: index, sourceKey: sourceKey, bindings: bindings) ??
                    Self.qualifiedFieldGroundMaterialBySlot[resourceID]?["slot\(index)"]
                // Keep a used covered slot in the expected dictionary even
                // when the candidate binding/material record is absent.  Its
                // empty set is an intentional failed proof, not an omitted
                // receiver.
                guard let materialID else {
                    result[sourceKey] = []
                    continue
                }
                guard let material = materialsByID[materialID] else {
                    result[sourceKey] = []
                    continue
                }
                let hasTypedFieldCoverage = Self.qualifiedFieldGroundMaterialIDsByResourceID[resourceID]?.contains(materialID) == true ||
                    material.floorField?.forestShadowFieldResourceID != nil ||
                    material.floorField?.forestShadowMaskResourceID != nil ||
                    material.floorField?.forestShadowPackedResourceID != nil ||
                    material.floorLive?.forestShadowFieldResourceID != nil ||
                    material.floorLive?.forestShadowMaskResourceID != nil ||
                    material.floorLive?.forestShadowPackedResourceID != nil ||
                    (forestShadowProfileBinding?.materialIDs.contains(materialID) == true &&
                        (material.floorField != nil || material.floorLive != nil))
                guard hasTypedFieldCoverage else { continue }
                // Preserve an empty value as a required slot proof.  The
                // caller compares this map with the successful constructor's
                // map, so a declared receiver with no selected packed handle
                // fails staging instead of being omitted from readiness.
                result[sourceKey] = forestShadowResourceIDs([sourceKey: materialID], materialsByID: materialsByID)
            }
        }
        return result
    }

    private func materialUsesForestShadow(_ record: RangeBakedMaterial) -> Bool {
        if let floor = record.floorField {
            return floor.forestShadowFieldResourceID != nil ||
                floor.forestShadowMaskResourceID != nil ||
                floor.forestShadowPackedResourceID != nil
        }
        if let floor = record.floorLive {
            return floor.forestShadowFieldResourceID != nil ||
                floor.forestShadowMaskResourceID != nil ||
                floor.forestShadowPackedResourceID != nil
        }
        return false
    }

    private func bindingUsesForestShadow(_ bindings: [String: String],
                                         materialsByID: [String: RangeBakedMaterial]) -> Bool {
        bindings.values.contains { materialID in
            guard let material = materialsByID[materialID] else { return false }
            return materialUsesForestShadow(material)
        }
    }

    /// Returns the exact packed (or legacy field/mask) handles that the
    /// enabled material is expected to consume for these effective slots.
    /// The packed handle is authoritative when present; retaining both
    /// contracts here would make a legacy provenance alias look like a live
    /// consumer and would weaken lease retirement.
    private func forestShadowResourceIDs(_ bindings: [String: String],
                                         materialsByID: [String: RangeBakedMaterial]) -> Set<String> {
        var result = Set<String>()
        for materialID in bindings.values {
            guard let material = materialsByID[materialID] else { continue }
            result.formUnion(rangeForestShadowResourceIDs(
                for: material,
                policy: effectiveForestShadowMaterialPolicy()))
        }
        return result
    }

    private func materialDependencyIDs(_ bindings: [String: String],
                                       materialsByID: [String: RangeBakedMaterial]) -> Set<String> {
        var result = Set<String>()
        for materialID in bindings.values {
            guard let material = materialsByID[materialID] else { continue }
            result.formUnion(rangeConsumedResourceIDs(
                for: material,
                forestShadowPolicy: effectiveForestShadowMaterialPolicy()))
        }
        return result
    }

    /// Invalidate only detached material variants that consumed a retired
    /// decoded resource. Raw geometry and unrelated profile aliases remain
    /// usable; already-presented entities keep their handles until the render
    /// transaction retires them.
    private func invalidateMaterialVariants(dependingOn resourceID: String) {
        for modelResourceID in Array(modelVariantDependencies.keys) {
            guard let dependenciesBySignature = modelVariantDependencies[modelResourceID] else { continue }
            let affected = Set(dependenciesBySignature.compactMap { signature, dependencies in
                dependencies.contains(resourceID) ? signature : nil
            })
            guard !affected.isEmpty else { continue }

            if var variants = modelVariants[modelResourceID] {
                for signature in affected {
                    if let entity = variants.removeValue(forKey: signature) {
                        for modelEntity in modelEntities(in: entity) {
                            sourceMaterialKeys[ObjectIdentifier(modelEntity)] = nil
                        }
                    }
                }
                modelVariants[modelResourceID] = variants
            }
            var remainingDependencies = dependenciesBySignature
            for signature in affected { remainingDependencies[signature] = nil }
            modelVariantDependencies[modelResourceID] = remainingDependencies
            for signature in affected {
                let variantKey = "\(modelResourceID)|\(signature)"
                boundForestShadowVariantKeys.remove(variantKey)
                expectedForestShadowVariantKeys.remove(variantKey)
                forestShadowVariantProof = forestShadowVariantProof.filter { !$0.key.hasPrefix("\(variantKey)|") }
                forestShadowVariantSlotProof = forestShadowVariantSlotProof.filter { !$0.key.hasPrefix("\(variantKey)|") }
            }
            boundMaterialSignatures[modelResourceID] = nil
            if let replacement = RangeCanonicalWire.utf8Sorted(Array(remainingDependencies.keys)).first,
               let entity = modelVariants[modelResourceID]?[replacement] {
                models[modelResourceID] = entity
            } else {
                // Do not resurrect a raw/default entity after its enabled
                // variant was retired.  That would silently render stale
                // materials while the exact replacement is still loading.
                // Raw geometry remains retained separately for a later,
                // complete rebind.
                models[modelResourceID] = nil
            }
        }

        for materialID in Array(treeLeafFactoryResourcesByMaterialID.keys) {
            guard treeLeafFactoryResourcesByMaterialID[materialID]?.contains(resourceID) == true else { continue }
            treeLeafMaterialFactories[materialID] = nil
            treeLeafFactoryResourcesByMaterialID[materialID] = nil
            treeLeafFactoryGenerations[materialID, default: 0] &+= 1
            if #available(iOS 26.0, *) {
                treeLeafVariantCache = treeLeafVariantCache.filter { !$0.key.hasPrefix("factory=\(materialID):") }
            }
        }
    }

    private func rebindPortableMaterials() throws {
#if DEBUG
        let rebindTrace = native29LoadingTrace.begin(phase: "portable-rebind")
        defer { native29LoadingTrace.end(rebindTrace) }
#endif
        // Recompute proof for this complete material table. Resource IDs are
        // shared across variants, but admission requires every effective
        // model/signature that consumes the field to have an enabled handle.
        // Unchanged cached variants are re-added below only when they still
        // exist, so stale global proof cannot survive a failed rebind.
        boundForestShadowResourceIDs.removeAll(keepingCapacity: true)
        boundForestShadowVariantKeys.removeAll(keepingCapacity: true)
        expectedForestShadowVariantKeys.removeAll(keepingCapacity: true)
        guard !rawModels.isEmpty else { return }
        let materialsByID = Dictionary(uniqueKeysWithValues: manifest.materials.map { ($0.id, $0) })
        let resourcesByID = resources
        // A resource may be shared by many LODs/prototypes.  Collect every
        // effective binding instead of rejecting the valid profile-alias case;
        // each signature gets its own materialized Entity while the imported
        // geometry remains shared by RealityKit's USD resource cache.
        var resourceBindings: [String: [String: [String: String]]] = [:]
        for prototype in manifest.prototypes {
            for lod in prototype.lods {
                let bindings = prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings
                let signature = resolvedMaterialBindingSignature(
                    bindings: bindings,
                    modelResourceID: lod.resourceID)
                resourceBindings[lod.resourceID, default: [:]][signature] = bindings
                // Partition children share the parent's authored slot map,
                // but each child is a separately loaded ModelComponent.  Add
                // only their validated used-slot binding to the detached
                // variant table. Reusing the complete parent table would
                // make a nonfield child consume the parent's field maps.
                for child in verifiedChildPartitionSelection ? (prototype.partitionedChildren ?? []) : [] {
                    guard let childBindings = rangePartitionedChildBindings(
                        child,
                        prototypeID: prototype.id,
                        manifest: manifest,
                        parentBindings: bindings,
                        verifiedChildPartitionSelection: verifiedChildPartitionSelection) else {
                        // A legacy scene may retain the parent model and use
                        // conservative rendering. An optimized role-scoped
                        // graph, however, must fail before a child variant
                        // can be cached without its Source slot proof.
                        if verifiedChildPartitionSelection {
                            throw RangeResidencyCoordinatorError.loadFailed(
                                "partition-child-proof:\(prototype.id):\(child.resourceID)")
                        }
                        continue
                    }
                    let childSignature = resolvedMaterialBindingSignature(
                        bindings: childBindings,
                        modelResourceID: child.resourceID)
                    resourceBindings[child.resourceID, default: [:]][childSignature] = childBindings
                }
            }
        }
        for (resourceID, sourceEntity) in rawModels {
            guard let variants = resourceBindings[resourceID] else { continue }
            // Validate the complete Tee source/frame/resource closure before
            // restoring or reusing any detached variant for this model. This
            // prevents a cached valid material from crossing into a malformed
            // owner, model SHA, slot map, or source-role record.
            guard grassTeeAuthorityIsAdmissibleBeforeCache(resourceID: resourceID) else {
                throw RangeResidencyCoordinatorError.loadFailed("grass-tee-live-cache-authority:\(resourceID)")
            }
            guard grassTeeNativeImportCorrespondenceIsValidBeforeCache(resourceID: resourceID) else {
                throw RangeResidencyCoordinatorError.loadFailed("grass-tee-live-native-import-correspondence:\(resourceID)")
            }
            let orderedSignatures = RangeCanonicalWire.utf8Sorted(Array(variants.keys))
            let residencySignature = orderedSignatures.map { signature in
                let bindings = variants[signature] ?? [:]
                let effectiveBindings = effectiveMaterialBindings(resourceID: resourceID, bindings: bindings)
                let dependencies = materialDependencyIDs(effectiveBindings, materialsByID: materialsByID)
                    let residency = RangeCanonicalWire.utf8Sorted(Array(dependencies)).map { resourceID in
                    "\(resourceID):\(decodedResourceIsResident(resourceID) ? "resident" : "unresident")"
                }.joined(separator: ",")
                let bunker = sourceBunkerReadinessIdentity(bindings: effectiveBindings, modelResourceID: resourceID)
                let ramp = sourceRampWeightReadinessIdentity(bindings: effectiveBindings, modelResourceID: resourceID)
                let porch = porchReadinessIdentity(bindings: effectiveBindings, modelResourceID: resourceID)
                let floor = sourceFloorReadinessIdentity(bindings: effectiveBindings, modelResourceID: resourceID)
                return "\(signature):\(residency):forestShadowPolicy=\(effectiveForestShadowMaterialPolicy().identity)\(bunker)\(ramp)\(porch)\(floor)"
            }.joined(separator: "||")
            let cacheMatchesResidency = boundMaterialSignatures[resourceID] == residencySignature
            // A changed lease, enabled policy, or dependency closure invalidates
            // every proof for this resource before any new detached variant is
            // built. Unrelated resources retain their successful proofs.
            if !cacheMatchesResidency {
                forestShadowVariantProof = forestShadowVariantProof.filter { !$0.key.hasPrefix("\(resourceID)|") }
                forestShadowVariantSlotProof = forestShadowVariantSlotProof.filter { !$0.key.hasPrefix("\(resourceID)|") }
            }
            for signature in orderedSignatures {
                guard forestShadowConsumerEnabled,
                      let bindings = variants[signature] else { continue }
                let effectiveBindings = effectiveMaterialBindings(resourceID: resourceID, bindings: bindings)
                let fieldIDs = forestShadowResourceIDs(effectiveBindings, materialsByID: materialsByID)
                let variantKey = "\(resourceID)|\(signature)"
                let proofKey = "\(variantKey)|enabled=true"
                let expectedSlotProof = actualForestShadowSlotProof(resourceID: resourceID,
                                                                     sourceEntity: sourceEntity,
                                                                     bindings: effectiveBindings,
                                                                     materialsByID: materialsByID)
                // Expected coverage comes from used receiver slots, not from
                // whichever optional field IDs happened to be declared on
                // the authored material.  A sidecar profile can legitimately
                // supply the packed handle for a Rough/Fairway slot whose
                // source IDs are absent.  Conversely, an enabled variant with
                // a covered used slot but no selected handle must remain in
                // the expected set and fail admission; silently skipping it
                // would permit a partial Q/P mix.
                guard !expectedSlotProof.isEmpty else { continue }
                expectedForestShadowVariantKeys.insert(variantKey)
                // Restore only an exact cache entry whose lease signature is
                // unchanged and whose previous construction proved every
                // handle required by this effective material variant.
                if cacheMatchesResidency,
                   modelVariants[resourceID]?[signature] != nil,
                   let proof = forestShadowVariantProof[proofKey],
                   let slotProof = forestShadowVariantSlotProof[proofKey],
                   !fieldIDs.isEmpty,
                   !slotProof.isEmpty,
                   slotProof.values.allSatisfy({ !$0.isEmpty }),
                   expectedSlotProof == slotProof,
                   fieldIDs.isSubset(of: proof) {
                    boundForestShadowVariantKeys.insert(variantKey)
                    boundForestShadowResourceIDs.formUnion(proof)
                }
            }
            if cacheMatchesResidency {
                continue
            }

            var built: [String: Entity] = [:]
            var dependenciesBySignature: [String: Set<String>] = [:]
            for signature in orderedSignatures {
                guard let bindings = variants[signature] else { continue }
                let effectiveBindings = effectiveMaterialBindings(resourceID: resourceID, bindings: bindings)
                let dependencies = materialDependencyIDs(effectiveBindings, materialsByID: materialsByID)
                // Never construct a white/fallback variant while an ordinary
                // map is still loading.  A missing unselected alias therefore
                // cannot poison an unrelated model load, and completion of its
                // exact maps naturally causes a later rebind.
                guard dependencies.allSatisfy(decodedResourceIsResident) else { continue }
                guard sourceBunkerMaterialsAreReady(bindings: effectiveBindings, modelResourceID: resourceID) else { continue }
                if let family = preparedSourceFloorFamily, !Set(effectiveBindings.values).isDisjoint(with: family.materialIDs) {
                    let variant = try family.variant(modelResourceID: resourceID, bindings: effectiveBindings)
                    guard let batch = sourceFloorMaterials[variant.cohort.identity],
                          sourceFloorPreparation.isReady(batch.ticket),
                          (try? sourceFloorPreparation.requireCurrent(batch.ticket, cohort: variant.cohort, residentIDs: sourceRampWeightResidentIDs)) != nil else { continue }
                    let entity = sourceEntity.clone(recursive: true)
                    guard let model = entity as? ModelEntity, var component = model.model,
                          component.materials.count == variant.cohort.model.sections.count,
                          batch.materials.count == variant.cohort.model.sections.count else { throw RangeSourceFloorDiagnosticError.invalid("floor-native-section-count") }
                    component.materials = batch.materials; model.model = component
                    built[signature] = entity; dependenciesBySignature[signature] = dependencies
                    continue
                }
                if let porch = preparedPorchCohort, !Set(effectiveBindings.values).isDisjoint(with: porch.materialIDs) {
                    let variant = try porch.variant(modelResourceID: resourceID, bindings: effectiveBindings)
                    try variant.requireLeases(sourceRampWeightResidentIDs)
                    guard #available(iOS 18.0, *) else { throw RangePorchDiagnosticError.invalid("porch-native-name-api-requires-ios18") }
                    let entity = sourceEntity.clone(recursive: true)
                    try applyPorchMaterial(to: entity, variant: variant)
                    built[signature] = entity
                    dependenciesBySignature[signature] = dependencies
                    continue
                }
                if !Set(effectiveBindings.values).isDisjoint(with: sourceRampWeightDeclaredMaterialIDs) {
                    guard let cohort = try sourceRampWeightBinding.get() else { throw RangeSourceRampWeightError.missingAuthority }
                    try cohort.requireBindings(effectiveBindings, modelResourceID: resourceID)
                    guard let batch = sourceRampWeightBatch,
                          sourceRampWeightPreparation.isReady(batch.ticket),
                          batch.ticket.identity == cohort.preparationIdentity,
                          batch.ticket.dependencyIDs.isSubset(of: sourceRampWeightResidentIDs) else { continue }
                    guard #available(iOS 18.0, *) else { throw RangeSourceRampWeightError.unsupportedPlatform(requiredIOS: 18) }
                    let entity = sourceEntity.clone(recursive: true)
                    try RangeSourceRampWeightMaterialRuntime.applyBatch(batch.materials, to: entity, resolved: cohort)
                    built[signature] = entity
                    dependenciesBySignature[signature] = dependencies
                    continue
                }

                // A child variant is publishable only after the imported
                // ModelComponents resolve every authenticated material and
                // source-used relation. This check is intentionally before
                // cloning/caching so an unknown or compacted importer key can
                // trigger the conservative parent replan instead of leaving a
                // raw child with an apparently valid signature.
                if verifiedChildPartitionSelection,
                   manifest.prototypes.flatMap({ $0.partitionedChildren ?? [] }).contains(where: { $0.resourceID == resourceID }),
                   !childImportedMaterialsAreComplete(resourceID: resourceID, sourceEntity: sourceEntity) {
                    throw RangeResidencyCoordinatorError.loadFailed("partition-child-material-resolution:\(resourceID):\(signature)")
                }

                // Accumulate proof only from successful enabled material
                // constructors for this exact detached variant. The global
                // resource union is for retirement/diagnostics and cannot
                // manufacture proof for an unrelated model or slot.
                activeForestShadowVariantProof = []
                activeForestShadowVariantSlotProof = [:]
                activeForestShadowSlotKey = nil
                guard grassTeeNativeImportCorrespondenceIsValidBeforeCache(resourceID: resourceID) else {
                    throw RangeResidencyCoordinatorError.loadFailed("grass-tee-live-native-import-correspondence:\(resourceID):\(signature)")
                }
                let entity = sourceEntity.clone(recursive: true)
                if waterUV1EligibleResource(resourceID) {
                    guard #available(iOS 18.0, *) else {
                        throw RangeResidencyCoordinatorError.loadFailed("water-uv1-api-unavailable:\(resourceID)")
                    }
                    try applyPreparedWaterUV1Mesh(resourceID: resourceID, to: entity)
                }
#if DEBUG
                let sourceDefaultProof = sourceDefaultDiagnosticAuthority?.proofs.first {
                    $0.resourceID == resourceID && effectiveBindings.isEmpty
                }
                if let proof = sourceDefaultProof {
                    guard let authority = sourceDefaultDiagnosticAuthority,
                          native29DiagnosticPermit?.diagnosticOnly == true,
                          native29DiagnosticPermit?.productionAdmission == "BLOCKED",
                          native29DiagnosticPermit?.sourceMasterSHA256.caseInsensitiveCompare(Native29RangeSourceContext.geometrySourceSHA256) == .orderedSame,
                          native29DiagnosticPermit?.defaultManifestSHA256.caseInsensitiveCompare(Native29RangeSourceContext.visualManifestSHA256) == .orderedSame,
                          native29DiagnosticPermit?.physicsSHA256.caseInsensitiveCompare(Native29RangeSourceContext.physicsSHA256) == .orderedSame else {
                        throw RangeResidencyCoordinatorError.loadFailed("source-default-permit:\(resourceID):\(signature)")
                    }
                    let importedModels = modelEntities(in: entity)
                    guard importedModels.count == proof.expectedModelEntityCount,
                          let importedModel = importedModels.first,
                          let importedComponent = importedModel.model,
                          #available(iOS 18.0, *),
                          let importedPath = modelEntityPath(in: entity, target: importedModel) else {
                        throw RangeResidencyCoordinatorError.loadFailed("source-default-imported-hierarchy:\(resourceID):\(signature)")
                    }
                    let importedNames = importedComponent.materials.compactMap { material in
                        material.name
                    }
                    let observation = Native29SourceDefaultImportedModelObservation(
                        modelEntityCount: importedModels.count,
                        modelEntityPath: importedPath,
                        modelEntityName: importedModel.name,
                        materialSlotCount: importedComponent.materials.count,
                        materialSlotNames: importedNames,
                        materialSlotIndex: proof.expectedMaterialSlotIndex)
                    guard authority.shouldPreserve(
                        proof: proof,
                        resourceID: resourceID,
                        prototypeID: proof.prototypeID,
                        lodID: proof.lodID,
                        bindings: effectiveBindings,
                        imported: observation) else {
                        throw RangeResidencyCoordinatorError.loadFailed("source-default-imported-shape:\(resourceID):\(signature)")
                    }
                }
#endif
                let expectedUsedForestSlots = actualForestShadowSlotProof(resourceID: resourceID,
                                                                            sourceEntity: sourceEntity,
                                                                            bindings: effectiveBindings,
                                                                            materialsByID: materialsByID)
                for modelEntity in modelEntities(in: entity) {
                    guard var component = modelEntity.model else { continue }
                    let sourceMaterials = component.materials
                    var resolved = sourceMaterials
                    let slotKeys = sourceMaterials.indices.map { index in
                        if #available(iOS 18.0, *), let importedName = sourceMaterials[index].name, !importedName.isEmpty {
                            return importedName
                        }
                        return "slot\(index)"
                    }
                    for index in sourceMaterials.indices {
#if DEBUG
                        // This exact imported slot is intentionally preserved
                        // as-is. No material ID, map or synthetic default is
                        // introduced for the six authenticated source rows.
                        if let proof = sourceDefaultProof,
                           index == proof.expectedMaterialSlotIndex {
                            continue
                        }
#endif
                        // Preserve authored materials for declared slots that
                        // own no triangles in this model. Resolving them would
                        // pull unused field/map dependencies into the
                        // transaction and falsely block readiness.
                        guard sourceMaterialSlotIsUsed(resourceID: resourceID,
                                                       index: index,
                                                       sourceKey: slotKeys[index]) else {
                            continue
                        }
                        guard index < slotKeys.count,
                              let materialID = canonicalMaterialID(index: index, sourceKey: slotKeys[index], bindings: effectiveBindings),
                              let record = materialsByID[materialID] else {
                            throw RangeResidencyCoordinatorError.loadFailed("material-slot:\(resourceID):\(index)")
                        }
                        let slotKey = slotKeys[index]
                        activeForestShadowSlotKey = slotKey
                        do {
                            let selectedFloorShaderIdentity: String?
#if DEBUG && targetEnvironment(simulator)
                            selectedFloorShaderIdentity = floorPrelightShaderIdentity(
                                resourceID: resourceID,
                                bindings: effectiveBindings)
#else
                            selectedFloorShaderIdentity = nil
#endif
                            resolved[index] = try makePortableMaterial(
                                record,
                                modelResourceID: resourceID,
                                selectedFloorShaderIdentity: selectedFloorShaderIdentity)
                        } catch {
                            activeForestShadowSlotKey = nil
                            throw error
                        }
                        activeForestShadowSlotKey = nil
                    }
                    component.materials = resolved
                    modelEntity.model = component
                    var identityUsedSlotIndices = Set<Int>()
                    var identityVariantMaterialIDs = Set<String>()
                    for index in sourceMaterials.indices {
#if DEBUG
                        if sourceDefaultProof != nil { continue }
#endif
                        let sourceKey = slotKeys[index]
                        guard sourceMaterialSlotIsUsed(resourceID: resourceID,
                                                       index: index,
                                                       sourceKey: sourceKey) else {
                            continue
                        }
                        identityUsedSlotIndices.insert(index)
                        guard let materialID = canonicalMaterialID(index: index,
                                                                   sourceKey: sourceKey,
                                                                   bindings: effectiveBindings),
                              let record = materialsByID[materialID] else {
                            continue
                        }
                        let isLiveLeaf = record.shaderRecipeID == RangeBakedTreeLeafRecipe.liveColorV1 &&
                            record.shaderContractID == RangeBakedTreeLeafRecipe.liveColorContractV1
                        let isFixedFan = record.shaderRecipeID == RangeBakedTreeLeafRecipe.fixedFanRadianceV1 &&
                            record.shaderContractID == RangeBakedTreeLeafRecipe.fixedFanRadianceContractV1
                        if isLiveLeaf || isFixedFan {
                            identityVariantMaterialIDs.insert(materialID)
                        }
                    }
                    let slotIdentity = try RangeCanonicalMaterialSlotIdentityTable(
                        resourceID: resourceID,
                        bindingSignature: signature,
                        sourceKeys: slotKeys,
                        bindings: effectiveBindings,
                        usedSlotIndices: identityUsedSlotIndices,
                        variantMaterialIDs: identityVariantMaterialIDs)
                    modelEntity.components.set(
                        RangeCanonicalMaterialSlotIdentityComponent(table: slotIdentity))
                }
                built[signature] = entity
                dependenciesBySignature[signature] = dependencies
                let fieldIDs = forestShadowResourceIDs(effectiveBindings, materialsByID: materialsByID)
                let actualProof = activeForestShadowVariantProof ?? []
                let actualSlotProof = activeForestShadowVariantSlotProof ?? [:]
                activeForestShadowVariantProof = nil
                activeForestShadowVariantSlotProof = nil
                // Ordinary tree/prop variants are still constructed under
                // the same enabled transaction, but they are not field
                // receiver proofs.  An empty proof must never enter the
                // aggregate bound set: doing so makes the aggregate set
                // larger than expectedForestShadowVariantKeys and disables
                // every otherwise-valid field candidate at the transaction
                // gate. Only a qualified used receiver with a nonempty,
                // exact per-slot selected-handle proof can be admitted.
                if forestShadowConsumerEnabled,
                    !expectedUsedForestSlots.isEmpty,
                    !actualSlotProof.isEmpty,
                    !fieldIDs.isEmpty,
                    actualProof == fieldIDs,
                   actualSlotProof == expectedUsedForestSlots,
                   actualSlotProof.values.allSatisfy({ !$0.isEmpty }) {
                    let variantKey = "\(resourceID)|\(signature)"
                    boundForestShadowVariantKeys.insert(variantKey)
                    let proofKey = "\(variantKey)|enabled=true"
                    forestShadowVariantProof[proofKey] = fieldIDs
                    forestShadowVariantSlotProof[proofKey] = actualSlotProof
                    boundForestShadowResourceIDs.formUnion(actualProof)
                } else if forestShadowConsumerEnabled &&
                    (!expectedUsedForestSlots.isEmpty ||
                     !fieldIDs.isEmpty ||
                     !actualProof.isEmpty ||
                     !actualSlotProof.isEmpty) {
                    throw RangeResidencyCoordinatorError.loadFailed(
                        "forest-shadow-binding-proof:\(resourceID):\(signature)")
                }
            }
            modelVariants[resourceID] = built
            modelVariantDependencies[resourceID] = dependenciesBySignature
            // Legacy/static callers without an explicit LOD binding receive a
            // deterministic default variant. Explicit aliases use the exact
            // signature in `entity(for:materialBindingSignature:)` below.
            if let first = orderedSignatures.first, let defaultEntity = built[first] {
                models[resourceID] = defaultEntity
            } else {
                // Never retain an earlier enabled/default entity when this
                // rebind could not reconstruct its exact signature (for
                // example a profile resource is missing or became stale).
                // Raw geometry remains available separately for a later
                // complete rebind.
                models[resourceID] = nil
            }
            boundMaterialSignatures[resourceID] = residencySignature
        }
    }

    private func textureCoordinateContract(for resourceID: String, record: RangeBakedMaterial) -> RangeBakedTextureCoordinateContract? {
        let contracts = record.textureCoordinates ?? [:]
        // Resolve by resource ID so a coordinate contract follows the actual
        // bound image rather than a material-name or slot-order guess.
        for (key, contract) in contracts where record.mapResourceIDs[key] == resourceID {
            return contract
        }
        return nil
    }

    private func textureParameter(for resourceID: String,
                                  record: RangeBakedMaterial) -> MaterialParameters.Texture? {
        guard let texture = textures[resourceID] else { return nil }
        var parameter = MaterialParameters.Texture(texture)
        if let contract = textureCoordinateContract(for: resourceID, record: record) {
            parameter.uvIndex = contract.uvIndex
        }
        return parameter
    }

    private func materialCoordinateBindings(for record: RangeBakedMaterial,
                                            modelResourceID: String) throws -> RangeMaterialCoordinateBindings {
        guard let modelResource = resources[modelResourceID] else {
            throw RangeResidencyCoordinatorError.loadFailed("texture-coordinate-model-missing:\(record.id):\(modelResourceID)")
        }
        do {
            return try RangeMaterialCoordinateResolver.resolve(material: record,
                                                               modelResource: modelResource)
        } catch {
            throw RangeResidencyCoordinatorError.loadFailed(
                "texture-coordinate-contract:\(record.id):\(error)")
        }

    }

    private func textureCoordinateTransforms(for bindings: RangeMaterialCoordinateBindings,
                                             recordID: String) throws -> [Int: MaterialParameterTypes.TextureCoordinateTransform] {
        var result: [Int: MaterialParameterTypes.TextureCoordinateTransform] = [:]
        for binding in bindings.imageBindings {
            let contract = binding.contract
            let transform = MaterialParameterTypes.TextureCoordinateTransform(
                offset: SIMD2<Float>(Float(contract.offset[0]), Float(contract.offset[1])),
                scale: SIMD2<Float>(Float(contract.scale[0]), Float(contract.scale[1])),
                rotation: Float(contract.rotationRadians))
            if let previous = result[contract.uvIndex],
               previous.offset != transform.offset || previous.scale != transform.scale || previous.rotation != transform.rotation {
                throw RangeResidencyCoordinatorError.loadFailed("texture-coordinate-conflict:\(recordID):uv\(contract.uvIndex)")
            }
            result[contract.uvIndex] = transform
        }
        return result
    }

    private func applyTextureCoordinateTransforms(_ transforms: [Int: MaterialParameterTypes.TextureCoordinateTransform],
                                                   to material: inout PhysicallyBasedMaterial) {
        if let primary = transforms[0] { material.textureCoordinateTransform = primary }
        if let secondary = transforms[1] { material.secondaryTextureCoordinateTransform = secondary }
    }

    private func applyTextureCoordinateTransforms(_ transforms: [Int: MaterialParameterTypes.TextureCoordinateTransform],
                                                   to material: inout UnlitMaterial) {
        if #available(iOS 18.0, *) {
            if let primary = transforms[0] { material.textureCoordinateTransform = primary }
            if let secondary = transforms[1] { material.secondaryTextureCoordinateTransform = secondary }
        }
    }

    /// Blender Generated coordinates are object-local Native coordinates. The
    /// imported mesh keeps the Q-encoded local frame, so derive the Native
    /// bounds from the actual prototype corners instead of using a material
    /// union or an independently normalized runtime AABB.
    private func generatedBoundsNative(for modelResourceID: String) throws -> [Double] {
        let matchingPrototypes = manifest.prototypes.filter { prototype in
            prototype.lods.contains(where: { $0.resourceID == modelResourceID })
        }
        guard let prototype = matchingPrototypes.first else {
            throw RangeResidencyCoordinatorError.loadFailed("wood-generated-bounds-missing:\(modelResourceID)")
        }
        func nativeBounds(_ prototype: RangeBakedPrototype) -> [Double] {
            let minimum = prototype.boundsMinimum
            let maximum = prototype.boundsMaximum
            var low = SIMD3<Double>(repeating: .greatestFiniteMagnitude)
            var high = SIMD3<Double>(repeating: -.greatestFiniteMagnitude)
            for x in [minimum.x, maximum.x] {
                for y in [minimum.y, maximum.y] {
                    for z in [minimum.z, maximum.z] {
                        let native = SIMD3<Double>(-z, -x, y)
                        low = SIMD3<Double>(Swift.min(low.x, native.x), Swift.min(low.y, native.y), Swift.min(low.z, native.z))
                        high = SIMD3<Double>(Swift.max(high.x, native.x), Swift.max(high.y, native.y), Swift.max(high.z, native.z))
                    }
                }
            }
            return [low.x, low.y, low.z, high.x, high.y, high.z]
        }
        let bounds = nativeBounds(prototype)
        // Generated is source-object space. A LOD or a second prototype that
        // reuses this model resource must preserve the same source frame;
        // silently taking the first bounds would normalize maps differently
        // after a LOD switch. Reject a conflicting producer contract.
        let tolerance = 1.0e-5
        for other in matchingPrototypes.dropFirst() {
            let candidate = nativeBounds(other)
            guard zip(bounds, candidate).allSatisfy({ abs($0 - $1) <= tolerance }) else {
                throw RangeResidencyCoordinatorError.loadFailed("wood-generated-bounds-conflict:\(modelResourceID)")
            }
        }
        let low = SIMD3<Double>(bounds[0], bounds[1], bounds[2])
        let high = SIMD3<Double>(bounds[3], bounds[4], bounds[5])
        guard [low.x, low.y, low.z].allSatisfy(\.isFinite),
              [high.x, high.y, high.z].allSatisfy(\.isFinite),
              low.x < high.x, low.y < high.y, low.z < high.z else {
            throw RangeResidencyCoordinatorError.loadFailed("wood-generated-bounds-invalid:\(modelResourceID)")
        }
        return bounds
    }

    private func makePortableMaterial(
        _ record: RangeBakedMaterial,
        modelResourceID: String,
        selectedFloorShaderIdentity: String? = nil
    ) throws -> any RealityKit.Material {
        let coordinateBindings = try materialCoordinateBindings(for: record,
                                                                 modelResourceID: modelResourceID)
        let textureCoordinateTransforms = try textureCoordinateTransforms(for: coordinateBindings,
                                                                          recordID: record.id)
        guard record.grassField == nil && record.floorField == nil || record.mode == .pbr else {
            throw RangeResidencyCoordinatorError.loadFailed("source-derived-material-must-be-pbr:\(record.id)")
        }
        if let auxiliary = resources[modelResourceID]?.auxiliaryUV0, !auxiliary.textureLookupAllowed {
            guard RangeAuxiliaryUVTextureLookupPolicy.allows(
                textureLookupAllowed: auxiliary.textureLookupAllowed,
                material: record,
                modelResourceID: modelResourceID,
                manifest: manifest) else {
                throw RangeResidencyCoordinatorError.loadFailed("auxiliary-uv0-texture-lookup-forbidden:\(record.id):\(modelResourceID)")
            }
        }
        if let roofFrame = resources[modelResourceID]?.roofFrame, !roofFrame.textureLookupAllowed {
            let imageSlots = [
                "baseColor", "baseColorResourceID", "normal", "normalResourceID",
                "metallic", "metallicResourceID", "Metallic", "roughness",
                "roughnessResourceID", "opacity", "opacityResourceID", "emission",
                "emissive", "emissionResourceID", "specular", "specularResourceID"
            ]
            guard imageSlots.allSatisfy({ record.mapResourceIDs[$0] == nil }) else {
                throw RangeResidencyCoordinatorError.loadFailed("roof-frame-texture-lookup-forbidden:\(record.id):\(modelResourceID)")
            }
        }
        // Grass_Tee is source-qualified by the selected canonical consumer
        // closure, not by its material ID alone. Noncanonical declarations
        // stay fail-closed at the authority gate. Dispatch before every
        // sibling typed recipe so a malformed record cannot combine the Tee
        // ID with another recipe and reach a shared material cache first.
        if record.id == RangeGrassTeeLiveAuthority.materialID {
            guard grassTeeAuthorityContext.admits(
                material: record,
                modelResourceID: modelResourceID) else {
                throw RangeResidencyCoordinatorError.loadFailed("grass-tee-live-source-authority:\(record.id):\(modelResourceID)")
            }
            guard let teeJoinSemantics = RangeGrassTeeLiveAuthority.approvedTeeJoinSemantics else {
                // A malformed build or future authority regression must not
                // let a Blender/API default activate this live route.
                throw RangeResidencyCoordinatorError.loadFailed("grass-tee-live-join-semantics-pending:\(record.id)")
            }
            let expected = RangeGrassTeeLiveAuthority.expectedImageMap
            guard let colorID = expected["floorMicroColor"],
                  let aoID = expected["floorMicroAO"],
                  let roughnessID = expected["roughnessResourceID"],
                  let heightID = expected["floorHeight"],
                  let color = textures[colorID],
                  let ao = textures[aoID],
                  let roughness = textures[roughnessID],
                  let height = textures[heightID] else {
                throw RangeResidencyCoordinatorError.loadFailed("grass-tee-live-not-resident:\(record.id)")
            }
            var teeBase = PhysicallyBasedMaterial()
            if record.doubleSided == true { teeBase.faceCulling = .none }
            do {
                guard #available(iOS 18.0, *) else {
                    throw RangeResidencyCoordinatorError.loadFailed("grass-tee-live-requires-ios18")
                }
                return try RangeFloorMaterialRuntime.makeGrassTeeLive3DMaterial(
                    from: teeBase,
                    baseColor: color,
                    height: height,
                    roughness: roughness,
                    ambientOcclusion: ao,
                    teeJoinSemantics: teeJoinSemantics)
            } catch {
                throw RangeResidencyCoordinatorError.loadFailed("grass-tee-live-material:\(record.id):\(error)")
            }
        }
        if record.shaderRecipeID == RangeSourceFloorMaterialContract.recipeID || record.sourceFloor != nil {
            // Explicit generated parts publish atomically above; this generic
            // imported-slot constructor cannot synthesize a section fallback.
            throw RangeSourceFloorDiagnosticError.invalid("floor-atomic-sections-required")
        }
        if record.shaderRecipeID == RangeSourceGeneratedConstantBumpContract.recipeID || record.sourceGeneratedConstantBump != nil {
            guard #available(iOS 26.0, macOS 26.0, *) else {
                throw RangeSourceGeneratedConstantBumpMaterialRuntimeError.unsupportedOS
            }
            let resolved = try RangeSourceGeneratedConstantBumpResolver.resolve(
                material: record, resourcesByID: resources)
            do {
                return try RangeSourceGeneratedConstantBumpMaterialRuntime.makeMaterial(
                    from: PhysicallyBasedMaterial(), resolved: resolved,
                    modelResourceID: modelResourceID)
            } catch {
                throw RangeResidencyCoordinatorError.loadFailed(
                    "source-generated-constant-bump:\(record.id):\(error)")
            }
        }
        if record.shaderRecipeID == RangeSourceRampWeightMaterialContract.recipeID || record.sourceRampWeight != nil {
            // Never feed a new sibling to the generic per-ModelComponent
            // index/slot fallback. Only the complete cohort path may bind it.
            throw RangeSourceRampWeightError.invalid("ramp-atomic-three-slot-binding-required")
        }
        if record.shaderRecipeID == RangeSourceBunkerContract.recipeID || record.sourceBunker != nil {
            guard let resolved = try sourceBunkerBindings.get()[record.id], resolved.material == record else { throw RangeSourceBunkerError.missingAuthority }
            guard #available(iOS 18.0, *) else { throw RangeSuppliedTextureError.unsupportedPlatform(requiredIOS: 18) }
            let identity = try resolved.preparationIdentity(modelResourceID: modelResourceID)
            guard let cached = sourceBunkerMaterials[identity], sourceBunkerPreparation.isReady(cached.ticket),
                  cached.ticket.dependencyIDs.isSubset(of: sourceBunkerResidentIDs) else { throw RangeSourceBunkerError.invalid("material-not-prepared") }
            return cached.material
        }
        if record.shaderRecipeID == RangeMulchLinearDiagnosticContract.recipeID || record.mulchLinearDiagnostic != nil {
            guard let resolved = try mulchLinearDiagnosticBindings.get()[record.id], resolved.material == record else {
                throw RangeMulchLinearDiagnosticError.missingAuthority
            }
            guard #available(iOS 18.0, *) else { throw RangeSuppliedTextureError.unsupportedPlatform(requiredIOS: 18) }
            return try RangeMulchLinearDiagnosticMaterialRuntime.makeMaterial(resolved: resolved, modelResourceID: modelResourceID,
                textures: textures, leasedResourceIDs: Set(leases.filter { $0.value > 0 }.keys))
        }
        if record.shaderRecipeID == RangeSourceFourImagePBRContract.recipeID || record.sourceFourImagePBR != nil {
            guard let resolved = try sourceFourImagePBRBindings.get()[record.id], resolved.material == record else {
                throw RangeSourceFourImageError.missingAuthority
            }
            guard #available(iOS 18.0, *) else { throw RangeSuppliedTextureError.unsupportedPlatform(requiredIOS: 18) }
            return try RangeSourceFourImageMaterialRuntime.makeMaterial(resolved: resolved, modelResourceID: modelResourceID,
                textures: textures, leasedResourceIDs: Set(leases.filter { $0.value > 0 }.keys))
        }
        func scalar(_ names: [String], _ fallback: Double) -> Double {
            for name in names {
                if let value = record.scalarParameters[name] { return value }
            }
            return fallback
        }
        func mapID(_ names: String...) -> String? {
            for name in names {
                if let value = record.mapResourceIDs[name] { return value }
            }
            return nil
        }
        let isFixedFanRecipe = record.shaderRecipeID == RangeBakedTreeLeafRecipe.fixedFanRadianceV1
        let baseMap = mapID("baseColor", "baseColorResourceID")
        let grassBase = record.grassField?.baseColorLinear
        let hasBaseColorScalars = grassBase != nil || ["baseColorR", "baseColorG", "baseColorB"].allSatisfy { record.scalarParameters[$0] != nil } || ["Base Color.r", "Base Color.g", "Base Color.b"].allSatisfy { record.scalarParameters[$0] != nil }
        guard isFixedFanRecipe || baseMap != nil || hasBaseColorScalars else {
            throw RangeResidencyCoordinatorError.loadFailed("material-base-color:\(record.id)")
        }
        // A baked base-color texture already contains the authored color;
        // tinting it with 0.5 would darken every portable asset a second time.
        let tintR = isFixedFanRecipe ? 1 : (baseMap == nil ? (grassBase?.x ?? scalar(["baseColorR", "Base Color.r"], 1)) : 1)
        let tintG = isFixedFanRecipe ? 1 : (baseMap == nil ? (grassBase?.y ?? scalar(["baseColorG", "Base Color.g"], 1)) : 1)
        let tintB = isFixedFanRecipe ? 1 : (baseMap == nil ? (grassBase?.z ?? scalar(["baseColorB", "Base Color.b"], 1)) : 1)
        if record.mode == .unlit {
            let alpha = scalar(["opacity", "Alpha"], 1)
            let opacityResourceID = mapID("opacity", "opacityResourceID")
            if let opacityResourceID, textures[opacityResourceID] == nil {
                throw RangeResidencyCoordinatorError.loadFailed("material-opacity-resource:\(record.id):\(opacityResourceID)")
            }
            let opacityTexture = opacityResourceID.flatMap { textures[$0] }
            let opacityParameter = opacityResourceID.flatMap { textureParameter(for: $0, record: record) }
            let opacityPlan: RangeUnlitOpacityPlan
            do {
                opacityPlan = try RangeUnlitOpacityContract.plan(
                    mode: record.opacityMode,
                    alpha: alpha,
                    threshold: scalar(["opacityThreshold"], 0.5),
                    hasOpacityTexture: opacityTexture != nil
                )
            } catch {
                throw RangeResidencyCoordinatorError.loadFailed("material-opacity:\(record.id):\(error)")
            }

            // UnlitMaterial.BaseColor is the documented PBR BaseColor alias.
            // Keep the authored texture and carry scalar Alpha in its tint;
            // RealityKit's blending value then combines it with an optional
            // red-channel opacity texture without inventing a second color
            // factor.
            let tint = linearColor(tintR, tintG, tintB, opacityPlan.alpha)
            var material: UnlitMaterial
            if let resourceID = baseMap, let texture = textures[resourceID] {
                let textureParameter = textureParameter(for: resourceID, record: record) ?? .init(texture)
                // UnlitMaterial's convenience initializer accepts UIColor,
                // while its texture-bearing color property is assigned after
                // construction.  Keeping this two-step form supports the
                // iOS 17 deployment target without dropping the authored map.
                material = UnlitMaterial(color: linearColor(1, 1, 1, opacityPlan.alpha))
                material.color = .init(tint: linearColor(1, 1, 1, opacityPlan.alpha),
                                       texture: textureParameter)
            } else {
                material = UnlitMaterial(color: tint)
            }
            applyTextureCoordinateTransforms(textureCoordinateTransforms, to: &material)
            if record.doubleSided == true {
                // RealityKit defaults to back-face culling for UnlitMaterial too.
                // Preserve the explicit source contract for thin foliage cards.
                if #available(iOS 18.0, *) { material.faceCulling = .none }
            }
            switch opacityPlan.mode {
            case .opaque:
                material.opacityThreshold = nil
                material.blending = .opaque
            case .mask:
                material.opacityThreshold = Float(opacityPlan.threshold)
                if let opacityTexture {
                    material.blending = .transparent(opacity: .init(scale: 1, texture: opacityParameter ?? .init(opacityTexture)))
                } else {
                    material.blending = .transparent(opacity: .init(floatLiteral: 1))
                }
            case .blend:
                material.opacityThreshold = nil
                if let opacityTexture {
                    material.blending = .transparent(opacity: .init(scale: 1, texture: opacityParameter ?? .init(opacityTexture)))
                } else {
                    material.blending = .transparent(opacity: .init(floatLiteral: 1))
                }
            }
            return material
        }
        var material = PhysicallyBasedMaterial()
        // RealityKit's default face culling is back-face culling.  Thin
        // foliage records carry an explicit source contract so their
        // exported cards remain visible from both sides; legacy materials
        // leave the platform default untouched.
        if record.doubleSided == true {
            material.faceCulling = .none
        }
        applyTextureCoordinateTransforms(textureCoordinateTransforms, to: &material)
        let tint = linearColor(tintR, tintG, tintB, scalar(["opacity", "Alpha"], 1))
        if let resourceID = baseMap, let texture = textures[resourceID] {
            material.baseColor = .init(tint: tint, texture: textureParameter(for: resourceID, record: record) ?? .init(texture))
        } else {
            material.baseColor = .init(tint: tint)
        }
        let metallicResourceID = mapID("metallic", "metallicResourceID", "Metallic")
        // A linked metallic map owns the authored value.  The scalar socket
        // default is retained in the manifest as provenance, but must not
        // survive as a second scale in a CustomMaterial surface shader.
        material.metallic = .init(floatLiteral: Float(metallicResourceID == nil ? scalar(["metallic", "Metallic"], 0) : 1))
        if let resourceID = metallicResourceID, let texture = textures[resourceID] {
            material.metallic = .init(texture: textureParameter(for: resourceID, record: record) ?? .init(texture))
        }
        let roughnessResourceID = mapID("roughness", "roughnessResourceID")
        // The same rule applies to roughness.  Floor/grass surface shaders
        // sample the linked scalar map and consult material_constants() for
        // the fallback scale; keeping a linked socket's .5 default there
        // would darken the map a second time.  Unlinked scalar roughness is
        // still carried exactly when no map is bound.
        material.roughness = .init(floatLiteral: Float(roughnessResourceID == nil ? scalar(["roughness", "Roughness"], 0.8) : 1))
        if let resourceID = mapID("normal", "normalResourceID"), let texture = textures[resourceID] {
            material.normal = .init(texture: textureParameter(for: resourceID, record: record) ?? .init(texture))
        }
        if let resourceID = roughnessResourceID, let texture = textures[resourceID] {
            material.roughness = .init(texture: textureParameter(for: resourceID, record: record) ?? .init(texture))
        }
        let opacityResourceID = mapID("opacity", "opacityResourceID")
        let opacityTexture = opacityResourceID.flatMap { textureParameter(for: $0, record: record) }
        switch (record.opacityMode ?? "opaque").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "opaque":
            // Opaque is an explicit depth-writing surface. Do not let a
            // stale opacity map turn this slot into a blended material.
            material.opacityThreshold = nil
            material.blending = .opaque
        case "mask", "masked", "cutout":
            // The scalar texture is loaded with the scalar semantic; RealityKit
            // consumes its red channel for opacity.  Thresholding forces a
            // depth-tested mask instead of accidentally enabling blending.
            material.opacityThreshold = Float(max(0, min(1, scalar(["opacityThreshold"], 0.5))))
            if let opacityTexture { material.blending = .transparent(opacity: .init(scale: 1, texture: opacityTexture)) }
            else { material.blending = .opaque }
        case "blend", "transparent", "translucent":
            material.opacityThreshold = nil
            if let opacityTexture {
                material.blending = .transparent(opacity: .init(scale: 1, texture: opacityTexture))
            } else {
                material.blending = .transparent(opacity: .init(floatLiteral: Float(scalar(["opacity", "Alpha"], 1))))
            }
        default:
            throw RangeResidencyCoordinatorError.loadFailed("opacity-mode:\(record.id):\(record.opacityMode ?? "nil")")
        }
        if let resourceID = mapID("emission", "emissive", "emissionResourceID"), let texture = textures[resourceID] {
            material.emissiveColor = .init(color: .white, texture: textureParameter(for: resourceID, record: record) ?? .init(texture))
        } else {
            let er = scalar(["emissionR", "Emission.r"], 0)
            let eg = scalar(["emissionG", "Emission.g"], 0)
            let eb = scalar(["emissionB", "Emission.b"], 0)
            if er != 0 || eg != 0 || eb != 0 {
                material.emissiveColor = .init(color: linearColor(er, eg, eb, 1), texture: nil)
            }
        }

        if isFixedFanRecipe {
            guard record.shaderContractID == RangeBakedTreeLeafRecipe.fixedFanRadianceContractV1,
                  let logicalAtlasID = record.mapResourceIDs["fixedFanAtlasResourceID"],
                  let metadataID = record.mapResourceIDs["fixedFanMetadataResourceID"],
                  let metadataTexture = textures[metadataID],
                  let minX = record.scalarParameters["fixedFan.rectMinX"],
                  let minY = record.scalarParameters["fixedFan.rectMinY"],
                  let maxX = record.scalarParameters["fixedFan.rectMaxX"],
                  let maxY = record.scalarParameters["fixedFan.rectMaxY"],
                  let decodeScale = record.scalarParameters["fixedFan.decodeScale"],
                  minX.isFinite, minY.isFinite, maxX.isFinite, maxY.isFinite,
                  decodeScale.isFinite, 0...1 ~= minX, 0...1 ~= minY,
                  0...1 ~= maxX, 0...1 ~= maxY, maxX > minX, maxY > minY,
                  decodeScale > 0 else {
                throw RangeResidencyCoordinatorError.loadFailed("fixed-fan-required-input:\(record.id)")
            }
            let sharedShelfEnabled = scalar(["fixedFan.sharedPhysicalShelfEnabled"], 0) > 0.5
            let physicalShelfID = record.mapResourceIDs["fixedFanSharedPhysicalShelfResourceID"]
            let atlasID = sharedShelfEnabled ? physicalShelfID : logicalAtlasID
            guard let atlasID,
                  let atlas = textures[atlasID] else {
                throw RangeResidencyCoordinatorError.loadFailed("fixed-fan-shared-shelf-resource:\(record.id)")
            }
            let sharedShelfWidth = Float(scalar(["fixedFan.sharedPhysicalShelfWidth"], 0))
            let sharedShelfHeight = Float(scalar(["fixedFan.sharedPhysicalShelfHeight"], 0))
            let sharedShelfDimensions = SIMD2<Float>(sharedShelfWidth, sharedShelfHeight)
            if sharedShelfEnabled {
                guard physicalShelfID != nil,
                      sharedShelfWidth > 0, sharedShelfHeight > 0,
                      resources[atlasID]?.semantic?.lowercased() == "fixedfanradiance",
                      resources[atlasID]?.colorSpace?.lowercased() == "non-color",
                      resources[atlasID]?.channels == 4,
                      resources[atlasID]?.width == Int(sharedShelfWidth),
                      resources[atlasID]?.height == Int(sharedShelfHeight),
                      resources[atlasID]?.mipLevels == 1 else {
                    throw RangeResidencyCoordinatorError.loadFailed("fixed-fan-shared-shelf-contract:\(record.id)")
                }
            }
            guard #available(iOS 26.0, *) else {
                throw RangeResidencyCoordinatorError.loadFailed("fixed-fan-api-unavailable:\(record.id)")
            }
            let canonicalRight = SIMD3<Float>(
                Float(scalar(["fixedFan.canonicalRight.x"], 1)),
                Float(scalar(["fixedFan.canonicalRight.y"], 0)),
                Float(scalar(["fixedFan.canonicalRight.z"], 0)))
            let canonicalUp = SIMD3<Float>(
                Float(scalar(["fixedFan.canonicalUp.x"], 0)),
                Float(scalar(["fixedFan.canonicalUp.y"], 1)),
                Float(scalar(["fixedFan.canonicalUp.z"], 0)))
            let canonicalNormal = SIMD3<Float>(
                Float(scalar(["fixedFan.canonicalNormal.x"], 0)),
                Float(scalar(["fixedFan.canonicalNormal.y"], 0)),
                Float(scalar(["fixedFan.canonicalNormal.z"], 1)))
            let pivotCenter = SIMD3<Float>(
                Float(scalar(["fixedFan.pivotCenter.x"], 0)),
                Float(scalar(["fixedFan.pivotCenter.y"], 0)),
                Float(scalar(["fixedFan.pivotCenter.z"], 0)))
            let physicalSize = SIMD4<Float>(
                Float(scalar(["fixedFan.physicalWidth"], 1)),
                Float(scalar(["fixedFan.physicalHeight"], 1)), 0, 0)
            let metadataEnabled = scalar(["fixedFan.metadataEnabled"], 0) > 0.5
            let metadataRow = Float(scalar(["fixedFan.metadataRow"], 0))
            let metadataTexelsPerCard = Float(scalar(["fixedFan.metadataTexelsPerCard"], 0))
            let metadataScale = Float(scalar(["fixedFan.metadataScale"], 1))
            let secondaryCardID = Float(scalar(["fixedFan.secondaryCardID"], -1))
            let selectionThreshold = Float(scalar(["fixedFan.selectionThreshold"], 0.5))
            let gridAzimuthCount = Float(scalar(["fixedFan.gridAzimuthCount"], 0))
            let gridElevationCount = Float(scalar(["fixedFan.gridElevationCount"], 0))
            let gridLightBucketCount = Float(scalar(["fixedFan.gridLightBucketCount"], 0))
            let gridViewCount = Float(scalar(["fixedFan.gridViewCount"], 0))
            let gridElevations = SIMD4<Float>(
                Float(scalar(["fixedFan.grid.elevation0"], 0)),
                Float(scalar(["fixedFan.grid.elevation1"], 0)),
                Float(scalar(["fixedFan.grid.elevation2"], 0)),
                Float(scalar(["fixedFan.grid.elevation3"], 0)))
            let gridRowOffsets = SIMD4<Float>(
                Float(scalar(["fixedFan.grid.rowOffset0"], 0)),
                Float(scalar(["fixedFan.grid.rowOffset1"], 0)),
                Float(scalar(["fixedFan.grid.rowOffset2"], 0)),
                Float(scalar(["fixedFan.grid.rowOffset3"], 0)))
            let gridRowCounts = SIMD4<Float>(
                Float(scalar(["fixedFan.grid.rowCount0"], 0)),
                Float(scalar(["fixedFan.grid.rowCount1"], 0)),
                Float(scalar(["fixedFan.grid.rowCount2"], 0)),
                Float(scalar(["fixedFan.grid.rowCount3"], 0)))
            let gridRowAzimuths = SIMD4<Float>(
                Float(scalar(["fixedFan.grid.rowAzimuth0"], 0)),
                Float(scalar(["fixedFan.grid.rowAzimuth1"], 0)),
                Float(scalar(["fixedFan.grid.rowAzimuth2"], 0)),
                Float(scalar(["fixedFan.grid.rowAzimuth3"], 0)))
            let gridElevationsHi = SIMD4<Float>(
                Float(scalar(["fixedFan.grid.elevation4"], 0)),
                Float(scalar(["fixedFan.grid.elevation5"], 0)),
                Float(scalar(["fixedFan.grid.elevation6"], 0)),
                Float(scalar(["fixedFan.grid.elevation7"], 0)))
            let gridRowOffsetsHi = SIMD4<Float>(
                Float(scalar(["fixedFan.grid.rowOffset4"], 0)),
                Float(scalar(["fixedFan.grid.rowOffset5"], 0)),
                Float(scalar(["fixedFan.grid.rowOffset6"], 0)),
                Float(scalar(["fixedFan.grid.rowOffset7"], 0)))
            let gridRowCountsHi = SIMD4<Float>(
                Float(scalar(["fixedFan.grid.rowCount4"], 0)),
                Float(scalar(["fixedFan.grid.rowCount5"], 0)),
                Float(scalar(["fixedFan.grid.rowCount6"], 0)),
                Float(scalar(["fixedFan.grid.rowCount7"], 0)))
            let gridRowAzimuthsHi = SIMD4<Float>(
                Float(scalar(["fixedFan.grid.rowAzimuth4"], 0)),
                Float(scalar(["fixedFan.grid.rowAzimuth5"], 0)),
                Float(scalar(["fixedFan.grid.rowAzimuth6"], 0)),
                Float(scalar(["fixedFan.grid.rowAzimuth7"], 0)))
            // 0 = relative-authored-sun (the current candidate contract),
            // 1 = absolute-instance-yaw (only after a fixed-world capture
            // proves that light frame). Keep the mode in the typed material
            // identity so the shader cannot silently reinterpret a tile.
            let gridLightBucketMode = Float(scalar(["fixedFan.lightBucketMode"], 0))
            let poleCoverageMaxAngularErrorDegrees = Float(scalar(["fixedFan.poleCoverageMaxAngularErrorDegrees"], 0))
            let sourceRandom = Float(scalar(["fixedFan.sourceRandom"], 0.5))
            let sourceRandomEndpointEnabled = scalar(["fixedFan.sourceRandomEndpoint"], 0) > 0.5
            let endpointShelfScale = sharedShelfEnabled ? 1 : Float(scalar(["fixedFan.endpointShelfScale"], 0.5))
            let atlasDimensions = SIMD2<Float>(
                Float(resources[atlasID]?.width ?? 0),
                Float(resources[atlasID]?.height ?? 0))
            // The original prototype bounds midpoint is part of the typed
            // fixed-fan material identity.  Do not silently default a missing
            // center to zero: that would make the recovered frame select
            // cards about the imported mesh pivot instead of the source
            // bounds center. Manifest validation also checks these values
            // against the prototype midpoint before this loader is reached.
            guard let boundsCenterX = record.scalarParameters["fixedFan.boundsCenter.x"],
                  let boundsCenterY = record.scalarParameters["fixedFan.boundsCenter.y"],
                  let boundsCenterZ = record.scalarParameters["fixedFan.boundsCenter.z"],
                  boundsCenterX.isFinite, boundsCenterY.isFinite, boundsCenterZ.isFinite else {
                throw RangeResidencyCoordinatorError.loadFailed("fixed-fan-bounds-center-missing:\(record.id)")
            }
            let boundsCenter = SIMD3<Float>(
                Float(boundsCenterX), Float(boundsCenterY), Float(boundsCenterZ))
            return try RangeGrassMaterialRuntime.makeFixedFanMaterial(
                from: material,
                materialID: record.id,
                radiance: atlas,
                metadata: metadataTexture,
                atlasRect: SIMD4<Float>(Float(minX), Float(minY), Float(maxX), Float(maxY)),
                decodeScale: Float(decodeScale),
                canonicalRight: canonicalRight,
                canonicalUp: canonicalUp,
                canonicalNormal: canonicalNormal,
                physicalSize: physicalSize,
                pivotCenter: pivotCenter,
                selectedCardID: Float(scalar(["fixedFan.selectedCardID"], -1)),
                secondaryCardID: secondaryCardID,
                selectionThreshold: selectionThreshold,
                metadataRow: metadataRow,
                metadataTexelsPerCard: metadataTexelsPerCard,
                metadataScale: metadataScale,
                metadataEnabled: metadataEnabled,
                gridAzimuthCount: gridAzimuthCount,
                gridElevationCount: gridElevationCount,
                gridLightBucketCount: gridLightBucketCount,
                gridViewCount: gridViewCount,
                gridElevations: gridElevations,
                gridRowOffsets: gridRowOffsets,
                gridRowCounts: gridRowCounts,
                gridRowAzimuths: gridRowAzimuths,
                gridElevationsHi: gridElevationsHi,
                gridRowOffsetsHi: gridRowOffsetsHi,
                gridRowCountsHi: gridRowCountsHi,
                gridRowAzimuthsHi: gridRowAzimuthsHi,
                gridLightBucketIndex: Float(scalar(["fixedFan.gridLightBucketIndex"], 0)),
                gridLightBucketMode: gridLightBucketMode,
                poleCoverageMaxAngularErrorDegrees: poleCoverageMaxAngularErrorDegrees,
                gridEnabled: scalar(["fixedFan.gridEnabled"], 0) > 0.5,
                sourceRandom: sourceRandom,
                sourceRandomEndpointEnabled: sourceRandomEndpointEnabled,
                endpointShelfScale: endpointShelfScale,
                sharedPhysicalShelfEnabled: sharedShelfEnabled,
                sharedPhysicalShelfDimensions: sharedShelfDimensions,
                 boundsCenter: boundsCenter,
                 atlasDimensions: atlasDimensions)
        }

        if let recipe = record.shaderRecipeID,
           recipe == RangeBakedTreeLeafRecipe.coastalWaterV1 {
            guard record.shaderContractID == RangeBakedTreeLeafRecipe.coastalWaterContractV1,
                  record.mode == .pbr,
                  record.opacityMode?.lowercased() == "opaque",
                  record.mapResourceIDs.isEmpty,
                  resources[modelResourceID]?.uvNames?.contains("UV1") == true,
                  resources[modelResourceID]?.attributeContract == "water-depth-uv1-x-v1",
                  #available(iOS 26.0, *) else {
                throw RangeResidencyCoordinatorError.loadFailed("coastal-water-contract:\(record.id)")
            }
            func waterScalar(_ key: String) throws -> Float {
                guard let value = record.scalarParameters[key], value.isFinite else {
                    throw RangeResidencyCoordinatorError.loadFailed("coastal-water-scalar:\(record.id):\(key)")
                }
                return Float(value)
            }
            material.baseColor = .init(tint: .white)
            material.roughness = .init(floatLiteral: try waterScalar("water.roughness"))
            material.metallic = .init(floatLiteral: 0)
            material.blending = .opaque
            do {
                return try RangeGrassMaterialRuntime.makeLiveWaterMaterial(
                    from: material,
                    materialID: record.id,
                    depth0: SIMD3<Float>(try waterScalar("water.depth0R"), try waterScalar("water.depth0G"), try waterScalar("water.depth0B")),
                    depth1: SIMD3<Float>(try waterScalar("water.depth1R"), try waterScalar("water.depth1G"), try waterScalar("water.depth1B")),
                    depth2: SIMD3<Float>(try waterScalar("water.depth2R"), try waterScalar("water.depth2G"), try waterScalar("water.depth2B")),
                    noise: SIMD4<Float>(try waterScalar("water.noiseScale"), try waterScalar("water.noiseDetail"), try waterScalar("water.noiseRoughness"), try waterScalar("water.noiseLacunarity")),
                    bump: SIMD3<Float>(try waterScalar("water.bumpDistance"), try waterScalar("water.bumpFilterWidth"), try waterScalar("water.bumpStrength")),
                    distortion: try waterScalar("water.bumpDistortion"),
                    roughness: try waterScalar("water.roughness"),
                    ior: try waterScalar("water.ior"),
                    transmission: try waterScalar("water.transmission"),
                    depthUVIndex: Int(try waterScalar("water.depthUVIndex")))
            } catch {
                throw RangeResidencyCoordinatorError.loadFailed("coastal-water-material:\(record.id):\(error)")
            }
        }

        if record.shaderRecipeID == RangeSourceNormalMapContract.recipeID {
            guard let resolved = try sourceNormalMapBindings.get()[record.id], resolved.material == record else {
                throw RangeSourceNormalMapError.missingAuthority
            }
            guard #available(iOS 18.0, *) else {
                throw RangeResidencyCoordinatorError.loadFailed("source-normal-map-api-unavailable:\(record.id)")
            }
            return try RangeSourceNormalMapMaterialRuntime.makeMaterial(from: material,
                resolved: resolved, modelResourceID: modelResourceID, textures: textures,
                leasedResourceIDs: Set(leases.filter { $0.value > 0 }.keys))
        }

        if record.shaderRecipeID == RangeSourceImageGradeContract.recipeID {
            guard let resolved = try sourceImageGradeBindings.get()[record.id] else {
                throw RangeSourceImageGradeError.missingAuthority
            }
            try resolved.requireLeases(Set(textures.keys).intersection(Set(leases.filter { $0.value > 0 }.keys)))
            guard #available(iOS 26.0, *) else {
                throw RangeResidencyCoordinatorError.loadFailed("source-image-grade-api-unavailable:\(record.id)")
            }
            return try RangeSourceImageGradeMaterialRuntime.makeMaterial(from: material,
                resolved: resolved, modelResourceID: modelResourceID, textures: textures,
                leasedResourceIDs: Set(leases.filter { $0.value > 0 }.keys))
        }

        if let recipe = record.shaderRecipeID,
           recipe == RangeBakedTreeLeafRecipe.woodGeneratedGradeV1 {
            guard record.shaderContractID == RangeBakedTreeLeafRecipe.woodGeneratedGradeContractV1,
                  let baseID = record.mapResourceIDs["baseColorResourceID"],
                  let roughnessID = record.mapResourceIDs["roughnessResourceID"],
                  let normalID = record.mapResourceIDs["normalResourceID"],
                  let ambientOcclusionID = record.mapResourceIDs["ambientOcclusionResourceID"],
                  textures[baseID] != nil,
                  textures[roughnessID] != nil,
                  textures[normalID] != nil,
                  let ambientOcclusionTexture = textures[ambientOcclusionID] else {
                throw RangeResidencyCoordinatorError.loadFailed("wood-generated-required-input:\(record.id)")
            }
            guard #available(iOS 26.0, *) else {
                throw RangeResidencyCoordinatorError.loadFailed("wood-generated-api-unavailable:\(record.id)")
            }
            material.ambientOcclusion = .init(texture: textureParameter(for: ambientOcclusionID, record: record) ?? .init(ambientOcclusionTexture))
            func woodScalar(_ key: String) throws -> Float {
                guard let value = record.scalarParameters[key], value.isFinite else {
                    throw RangeResidencyCoordinatorError.loadFailed("wood-generated-scalar:\(record.id):\(key)")
                }
                return Float(value)
            }
            let bounds = try generatedBoundsNative(for: modelResourceID)
            return try RangeGrassMaterialRuntime.makeLiveWoodMaterial(
                from: material,
                materialID: record.id,
                generatedBoundsNative: bounds,
                mappingScale: SIMD2<Float>(try woodScalar("wood.mappingScaleX"), try woodScalar("wood.mappingScaleY")),
                normalStrength: try woodScalar("wood.normalStrength"),
                warmFactor: try woodScalar("wood.warmFactor"),
                warmColor: SIMD3<Float>(try woodScalar("wood.warmR"), try woodScalar("wood.warmG"), try woodScalar("wood.warmB")),
                hue: try woodScalar("wood.hue"),
                saturation: try woodScalar("wood.saturation"),
                value: try woodScalar("wood.value"),
                aoFactor: try woodScalar("wood.aoFactor"),
                gradeFactor: try woodScalar("wood.gradeFactor"),
                gradeColor: SIMD3<Float>(try woodScalar("wood.gradeR"), try woodScalar("wood.gradeG"), try woodScalar("wood.gradeB")))
        }

        if let recipe = record.shaderRecipeID,
           recipe == RangeBakedTreeLeafRecipe.coastalRockGradeV1 {
            let connectedSourcePosition = record.shaderContractID == RangeBakedTreeLeafRecipe.coastalConnectedRockContractV1
            let weatheredContact = record.shaderContractID == RangeBakedTreeLeafRecipe.coastalWeatheredRockContactContractV1
            guard record.shaderContractID == RangeBakedTreeLeafRecipe.coastalRockGradeContractV1 || connectedSourcePosition || weatheredContact,
                  record.mode == .pbr,
                  let baseID = record.mapResourceIDs["baseColorResourceID"],
                  let roughnessID = record.mapResourceIDs["roughnessResourceID"],
                  let normalID = record.mapResourceIDs["normalResourceID"],
                  let baseTexture = textures[baseID],
                  textures[roughnessID] != nil,
                  textures[normalID] != nil else {
                throw RangeResidencyCoordinatorError.loadFailed("coastal-rock-required-input:\(record.id)")
            }
            guard #available(iOS 26.0, *) else {
                throw RangeResidencyCoordinatorError.loadFailed("coastal-rock-api-unavailable:\(record.id)")
            }
            func rockScalar(_ key: String) throws -> Float {
                guard let value = record.scalarParameters[key], value.isFinite else {
                    throw RangeResidencyCoordinatorError.loadFailed("coastal-rock-scalar:\(record.id):\(key)")
                }
                return Float(value)
            }
            let connectedBumpDistance = connectedSourcePosition ? try rockScalar("rock.bumpDistance") : 0.22
            let connectedBumpFilterWidth = connectedSourcePosition ? try rockScalar("rock.bumpFilterWidth") : 0.1
            let connectedBumpStrength = connectedSourcePosition ? try rockScalar("rock.bumpStrength") : 0.35
            let contactDistance = weatheredContact ? try rockScalar("rock.contactDistance") : 0.65
            let contactGamma = weatheredContact ? try rockScalar("rock.contactGamma") : 1.08
            let contactToMin = weatheredContact ? try rockScalar("rock.contactToMin") : 0.72
            let contactToMax = weatheredContact ? try rockScalar("rock.contactToMax") : 1.0
            material.baseColor = .init(tint: .white,
                                       texture: textureParameter(for: baseID, record: record) ?? .init(baseTexture))
            if let aoID = record.mapResourceIDs["ambientOcclusionResourceID"],
               let aoTexture = textures[aoID] {
                material.ambientOcclusion = .init(texture: textureParameter(for: aoID, record: record) ?? .init(aoTexture))
            }
            do {
                return try RangeGrassMaterialRuntime.makeLiveRockMaterial(
                    from: material,
                    materialID: record.id,
                    hueShift: try rockScalar("rock.hueShift"),
                    saturation: try rockScalar("rock.saturation"),
                    value: try rockScalar("rock.value"),
                    normalStrength: try rockScalar("rock.normalStrength"),
                    neutralMix: try rockScalar("rock.neutralMix"),
                    wetMinZ: try rockScalar("rock.wetMinZ"),
                    wetMaxZ: try rockScalar("rock.wetMaxZ"),
                    wetToMin: try rockScalar("rock.wetToMin"),
                    wetToMax: try rockScalar("rock.wetToMax"),
                    sourceObjectPositionClosure: connectedSourcePosition,
                    sourceBumpDistance: connectedBumpDistance,
                    sourceBumpFilterWidth: connectedBumpFilterWidth,
                    sourceBumpStrength: connectedBumpStrength,
                    sourceContactClosure: weatheredContact,
                    sourceContactDistance: contactDistance,
                    sourceContactGamma: contactGamma,
                    sourceContactToMin: contactToMin,
                    sourceContactToMax: contactToMax)
            } catch {
                throw RangeResidencyCoordinatorError.loadFailed("coastal-rock-material:\(record.id):\(error)")
            }
        }

        if let recipe = record.shaderRecipeID,
           recipe == RangeBakedTreeLeafRecipe.coastalSeabedV1 {
            guard record.shaderContractID == RangeBakedTreeLeafRecipe.coastalSeabedContractV1,
                  record.mode == .pbr,
                  record.mapResourceIDs.isEmpty,
                  record.opacityMode == "opaque",
                  #available(iOS 26.0, *) else {
                throw RangeResidencyCoordinatorError.loadFailed("coastal-seabed-required-input:\(record.id)")
            }
            func seabedScalar(_ key: String) throws -> Float {
                guard let value = record.scalarParameters[key], value.isFinite else {
                    throw RangeResidencyCoordinatorError.loadFailed("coastal-seabed-scalar:\(record.id):\(key)")
                }
                return Float(value)
            }
            let seabedBounds = try generatedBoundsNative(for: modelResourceID)
            do {
                guard let frame = resources[modelResourceID]?.auxiliaryUV0,
                      frame.schemaVersion == "pass29.auxiliary-uv0.v1",
                      frame.layer == "UV0",
                      frame.semantic == "runtime-tangent-frame-only",
                      frame.sourceUV0Present == false,
                      frame.textureLookupAllowed == false,
                      frame.geometryChanged == false,
                      frame.triangleVertexIndicesPreserved,
                      frame.triangleMaterialIndicesPreserved,
                      frame.sourceCornerNormalsCopied,
                      frame.invalidTBNLoopCount == 0 else {
                    throw RangeResidencyCoordinatorError.loadFailed("coastal-seabed-tbn-frame:\(record.id):\(modelResourceID)")
                }
                return try RangeGrassMaterialRuntime.makeLiveSeabedMaterial(
                    from: material,
                    materialID: record.id,
                    baseColor: SIMD3<Float>(try seabedScalar("seabed.baseR"), try seabedScalar("seabed.baseG"), try seabedScalar("seabed.baseB")),
                    roughness: try seabedScalar("seabed.roughness"),
                    noiseScale: try seabedScalar("seabed.noiseScale"),
                    noiseDetail: try seabedScalar("seabed.noiseDetail"),
                    noiseRoughness: try seabedScalar("seabed.noiseRoughness"),
                    noiseLacunarity: try seabedScalar("seabed.noiseLacunarity"),
                    bumpDistance: try seabedScalar("seabed.bumpDistance"),
                    bumpFilterWidth: try seabedScalar("seabed.bumpFilterWidth"),
                    bumpStrength: try seabedScalar("seabed.bumpStrength"),
                    generatedBoundsNative: seabedBounds)
            } catch {
                throw RangeResidencyCoordinatorError.loadFailed("coastal-seabed-material:\(record.id):\(error)")
            }
        }

        if let recipe = record.shaderRecipeID,
           recipe == RangeBakedTreeLeafRecipe.coastalSurfV1 {
            guard record.shaderContractID == RangeBakedTreeLeafRecipe.coastalSurfContractV1,
                  record.mode == .pbr,
                  record.mapResourceIDs.isEmpty,
                  record.opacityMode == "masked",
                  record.textureCoordinates != nil,
                  coordinateBindings.hasCoastalSurfMask,
                  resources[modelResourceID]?.uvNames?.contains("UV1") == true,
                  resources[modelResourceID]?.attributeContract == "surf-mask-uv1-y-v1",
                  #available(iOS 26.0, *) else {
                throw RangeResidencyCoordinatorError.loadFailed("coastal-surf-required-input-or-uv1-proof:\(record.id):\(modelResourceID)")
            }
            // Blender's Transparent->Principled Mix Shader is a continuous
            // opacity field.  The manifest keeps `masked` as the authored
            // source mode for provenance, but a RealityKit opacity threshold
            // would quantize the lace into a cutout before the custom shader
            // can apply its ramp.  Override the generic material plan here so
            // the surface opacity remains continuous and depth semantics are
            // explicit for this recipe.
            material.opacityThreshold = nil
            material.blending = .transparent(opacity: .init(floatLiteral: 1))
            func surfScalar(_ key: String) throws -> Float {
                guard let value = record.scalarParameters[key], value.isFinite else {
                    throw RangeResidencyCoordinatorError.loadFailed("coastal-surf-scalar:\(record.id):\(key)")
                }
                return Float(value)
            }
            do {
                return try RangeGrassMaterialRuntime.makeLiveSurfMaterial(
                    from: material,
                    materialID: record.id,
                    baseColor: SIMD3<Float>(try surfScalar("surf.baseR"), try surfScalar("surf.baseG"), try surfScalar("surf.baseB")),
                    roughness: try surfScalar("surf.roughness"),
                    noiseScale: try surfScalar("surf.noiseScale"),
                    noiseDetail: try surfScalar("surf.noiseDetail"),
                    noiseRoughness: try surfScalar("surf.noiseRoughness"),
                    noiseLacunarity: try surfScalar("surf.noiseLacunarity"),
                    distortion: try surfScalar("surf.distortion"),
                    rampLow: try surfScalar("surf.rampLow"),
                    rampHigh: try surfScalar("surf.rampHigh"))
            } catch {
                throw RangeResidencyCoordinatorError.loadFailed("coastal-surf-material:\(record.id):\(error)")
            }
        }

        if let recipe = record.shaderRecipeID,
           recipe == RangeBakedTreeLeafRecipe.nestedFoliageV1 {
            guard record.shaderContractID == RangeBakedTreeLeafRecipe.nestedFoliageContractV1,
                  record.mode == .pbr,
                  record.opacityMode?.lowercased() == "blend",
                  record.doubleSided == true,
                  #available(iOS 26.0, *) else {
                throw RangeResidencyCoordinatorError.loadFailed("nested-foliage-required-input:\(record.id)")
            }
            func foliageScalar(_ key: String) throws -> Float {
                guard let value = record.scalarParameters[key], value.isFinite else {
                    throw RangeResidencyCoordinatorError.loadFailed("nested-foliage-scalar:\(record.id):\(key)")
                }
                return Float(value)
            }
            let opacityID = record.mapResourceIDs["opacityResourceID"]
            let opacityUsesSRGB = try foliageScalar("foliage.opacityUsesSRGB") > 0.5
            guard let opacityID,
                  resources[opacityID]?.kind == .texture,
                  record.mapResourceIDs["emissionResourceID"].map({ resources[$0]?.semantic?.lowercased() == "emission" }) ?? true,
                  (opacityUsesSRGB
                    ? (resources[opacityID]?.semantic?.lowercased() == "color" && resources[opacityID]?.colorSpace?.lowercased() == "srgb")
                    : (resources[opacityID]?.semantic?.lowercased() == "opacity" && resources[opacityID]?.colorSpace?.lowercased() == "non-color")) else {
                throw RangeResidencyCoordinatorError.loadFailed("nested-foliage-opacity-role:\(record.id)")
            }
            let hasNormal = record.mapResourceIDs["normalResourceID"].flatMap { textures[$0] } != nil
            let hasRoughness = record.mapResourceIDs["roughnessResourceID"].flatMap { textures[$0] } != nil
            let hasTranslucency = record.mapResourceIDs["emissionResourceID"].flatMap { textures[$0] } != nil
            let variantMode = try foliageScalar("foliage.variantMode")
            guard variantMode == 0 || variantMode == 1 || variantMode == 2 || variantMode == 3 || variantMode == 4 else {
                throw RangeResidencyCoordinatorError.loadFailed("nested-foliage-variant:\(record.id)")
            }
            let variant = SIMD4<Float>(
                variantMode,
                variantMode == 1 ? try foliageScalar("foliage.randomGain") : try foliageScalar("foliage.backfaceGrade"),
                variantMode == 1 ? try foliageScalar("foliage.randomBias") : try foliageScalar("foliage.backfaceTarget"),
                variantMode == 2 ? try foliageScalar("foliage.translucencyHue") : 0)
            let variantWithTranslucencySaturation = SIMD4<Float>(
                variant.x, variant.y, variant.z,
                variantMode == 2 ? try foliageScalar("foliage.translucencySaturation") : 0)
            do {
                return try RangeGrassMaterialRuntime.makeLiveFoliageMaterial(
                    from: material,
                    materialID: record.id,
                    hueShift: try foliageScalar("foliage.hueShift"),
                    saturation: try foliageScalar("foliage.saturation"),
                    value: try foliageScalar("foliage.value"),
                    translucency: try foliageScalar("foliage.translucency"),
                    opacityChannel: try foliageScalar("foliage.opacityChannel"),
                    opacityScale: try foliageScalar("foliage.opacityScale"),
                    opacityThreshold: try foliageScalar("foliage.opacityThreshold"),
                    opacityUsesSRGB: opacityUsesSRGB,
                    hasNormalTexture: hasNormal,
                    hasRoughnessTexture: hasRoughness,
                    hasTranslucencyTexture: hasTranslucency,
                    variant: variantWithTranslucencySaturation)
            } catch {
                throw RangeResidencyCoordinatorError.loadFailed("nested-foliage-material:\(record.id):\(error)")
            }
        }

        if let recipe = record.shaderRecipeID,
           recipe == RangeBakedTreeLeafRecipe.roofGeneratedBumpV1 {
            guard record.shaderContractID == RangeBakedTreeLeafRecipe.roofGeneratedBumpContractV1,
                  record.mode == .pbr,
                  record.opacityMode?.lowercased() == "opaque",
                  #available(iOS 26.0, *) else {
                throw RangeResidencyCoordinatorError.loadFailed("roof-generated-required-input:\(record.id)")
            }
            func roofScalar(_ key: String) throws -> Float {
                guard let value = record.scalarParameters[key], value.isFinite else {
                    throw RangeResidencyCoordinatorError.loadFailed("roof-generated-scalar:\(record.id):\(key)")
                }
                return Float(value)
            }
            let generatedBounds = try generatedBoundsNative(for: modelResourceID)
            let hasBaseTexture = record.mapResourceIDs["baseColorResourceID"].flatMap { textures[$0] } != nil
            // A named UV0 alone is insufficient: authored UV0 charts can be
            // texture lookup coordinates with no source-qualified tangent
            // proof.  Roof derivatives bind the common frame-only contract;
            // anything else stays on the neutral-normal path.
            let roofResource = resources[modelResourceID]
            let hasImportedFrame = roofResource?.uvNames?.contains("UV0") == true &&
                roofResource?.roofFrame?.layer == "UV0" &&
                roofResource?.roofFrame?.semantic == "runtime-tangent-frame-only" &&
                roofResource?.roofFrame?.sourceUV0Present == false &&
                roofResource?.roofFrame?.textureLookupAllowed == false &&
                roofResource?.roofFrame?.geometryChanged == false
            do {
                return try RangeGrassMaterialRuntime.makeLiveRoofMaterial(
                    from: material,
                    materialID: record.id,
                    baseColor: SIMD3<Float>(try roofScalar("roof.baseR"), try roofScalar("roof.baseG"), try roofScalar("roof.baseB")),
                    generatedBoundsNative: generatedBounds,
                    noiseScale: try roofScalar("roof.noiseScale"),
                    noiseDetail: try roofScalar("roof.noiseDetail"),
                    noiseRoughness: try roofScalar("roof.noiseRoughness"),
                    noiseLacunarity: try roofScalar("roof.noiseLacunarity"),
                    bumpDistance: try roofScalar("roof.bumpDistance"),
                    bumpFilterWidth: try roofScalar("roof.bumpFilterWidth"),
                    bumpStrength: try roofScalar("roof.bumpStrength"),
                    hasBaseTexture: hasBaseTexture,
                    hasImportedFrame: hasImportedFrame)
            } catch {
                throw RangeResidencyCoordinatorError.loadFailed("roof-generated-material:\(record.id):\(error)")
            }
        }

        if let recipe = record.shaderRecipeID,
           recipe == RangeBakedTreeLeafRecipe.sourceGeneratedPBRV1 {
            guard record.shaderContractID == RangeBakedTreeLeafRecipe.sourceGeneratedPBRContractV1,
                  record.mode == .pbr,
                  record.opacityMode?.lowercased() == "opaque",
                  record.sourceCoordinateContract == "source-generated-object-local-v1",
                  record.textureCoordinates == nil,
                  let baseID = record.mapResourceIDs["baseColorResourceID"],
                  let baseTexture = textures[baseID],
                  let metallic = record.scalarParameters["Metallic"],
                  let roughness = record.scalarParameters["Roughness"],
                  metallic.isFinite, roughness.isFinite,
                  (0...1).contains(metallic), (0...1).contains(roughness),
                  #available(iOS 26.0, *) else {
                throw RangeResidencyCoordinatorError.loadFailed("source-generated-pbr-required-input:\(record.id)")
            }
            let generatedBounds = try generatedBoundsNative(for: modelResourceID)
            material.baseColor = .init(tint: .white, texture: textureParameter(for: baseID, record: record) ?? .init(baseTexture))
            material.metallic = .init(floatLiteral: Float(metallic))
            material.roughness = .init(floatLiteral: Float(roughness))
            do {
                return try RangeGrassMaterialRuntime.makeLiveSourceGeneratedPBRMaterial(
                    from: material,
                    materialID: record.id,
                    generatedBoundsNative: generatedBounds,
                    metallic: Float(metallic),
                    roughness: Float(roughness))
            } catch {
                throw RangeResidencyCoordinatorError.loadFailed("source-generated-pbr-material:\(record.id):\(error)")
            }
        }

        // Keep the rejection after every recognized typed family branch.  A
        // recipe-specific branch above may be valid even when it has no
        // texture fallback (for example Seabed and Surf), so rejecting here
        // prevents those branches from being shadowed by the legacy rock-only
        // dispatch guard.
        if record.shaderContractID != nil &&
           record.shaderRecipeID != RangeBakedTreeLeafRecipe.liveColorV1 &&
           record.shaderRecipeID != RangeBakedTreeLeafRecipe.woodGeneratedGradeV1 &&
           record.shaderRecipeID != RangeBakedTreeLeafRecipe.coastalRockGradeV1 &&
           record.shaderRecipeID != RangeBakedTreeLeafRecipe.coastalSeabedV1 &&
           record.shaderRecipeID != RangeBakedTreeLeafRecipe.coastalSurfV1 &&
           record.shaderRecipeID != RangeBakedTreeLeafRecipe.nestedFoliageV1 &&
           record.shaderRecipeID != RangeBakedTreeLeafRecipe.roofGeneratedBumpV1 &&
           record.shaderRecipeID != RangeBakedTreeLeafRecipe.sourceGeneratedPBRV1 {
            throw RangeResidencyCoordinatorError.loadFailed("unsupported-shader-contract:\(record.id)")
        }

        // A typed recipe is the only production entry point for the live leaf
        // closure. Legacy records leave shaderRecipeID nil and retain ordinary
        // PBR behavior; a bound recipe fails closed on every missing input
        // rather than silently falling back to a materially different shader.
        if let recipe = record.shaderRecipeID {
            guard recipe == RangeBakedTreeLeafRecipe.liveColorV1,
                  record.shaderContractID == RangeBakedTreeLeafRecipe.liveColorContractV1,
                  record.mode == .pbr else {
                throw RangeResidencyCoordinatorError.loadFailed("leaf-live-color-unsupported-recipe:\(record.id):\(recipe)")
            }
            guard #available(iOS 26.0, *) else {
                throw RangeResidencyCoordinatorError.loadFailed("leaf-live-color-api-unavailable:\(record.id)")
            }
            guard let sourceRandom = record.scalarParameters["sourceRandom"],
                  sourceRandom.isFinite, (0...1).contains(sourceRandom),
                  let resourceID = record.mapResourceIDs["baseColorResourceID"],
                  let texture = textures[resourceID],
                  let coordinate = textureCoordinateContract(for: resourceID, record: record) else {
                throw RangeResidencyCoordinatorError.loadFailed("leaf-live-color-required-input:\(record.id)")
            }
            func isLeafIdentity(_ value: RangeBakedTextureCoordinateContract) -> Bool {
                value.isValid && value.uvIndex == 0 && value.tangentUVIndex == 0 &&
                value.scale.count == 2 && value.offset.count == 2 &&
                abs(value.scale[0] - 1) <= 1e-6 && abs(value.scale[1] - 1) <= 1e-6 &&
                abs(value.offset[0]) <= 1e-6 && abs(value.offset[1]) <= 1e-6 &&
                abs(value.rotationRadians) <= 1e-6
            }
            guard record.doubleSided == true, isLeafIdentity(coordinate) else {
                throw RangeResidencyCoordinatorError.loadFailed("leaf-live-color-coordinate-contract:\(record.id)")
            }
            let leafMapKeys = ["baseColorResourceID", "normalResourceID", "roughnessResourceID", "metallicResourceID", "opacityResourceID", "emissionResourceID", "emissiveResourceID"]
            for key in leafMapKeys where record.mapResourceIDs[key] != nil {
                guard let mapID = record.mapResourceIDs[key],
                      textures[mapID] != nil,
                      let mapCoordinate = textureCoordinateContract(for: mapID, record: record),
                      isLeafIdentity(mapCoordinate) else {
                    throw RangeResidencyCoordinatorError.loadFailed("leaf-live-color-map-contract:\(record.id):\(key)")
                }
            }
            material.baseColor = .init(tint: .white,
                                       texture: textureParameter(for: resourceID, record: record) ?? .init(texture))
            let factory = RangeTreeLeafMaterialFactory(
                base: material,
                materialID: record.id,
                uvIndex: coordinate.uvIndex,
                uvScale: SIMD2<Float>(Float(coordinate.scale[0]), Float(coordinate.scale[1])),
                uvOffset: SIMD2<Float>(Float(coordinate.offset[0]), Float(coordinate.offset[1])),
                uvRotationRadians: Float(coordinate.rotationRadians),
                hasNormalTexture: record.mapResourceIDs["normalResourceID"].flatMap { textures[$0] } != nil,
                hasRoughnessTexture: record.mapResourceIDs["roughnessResourceID"].flatMap { textures[$0] } != nil,
                hasMetallicTexture: record.mapResourceIDs["metallicResourceID"].flatMap { textures[$0] } != nil,
                hasOpacityTexture: record.mapResourceIDs["opacityResourceID"].flatMap { textures[$0] } != nil,
                hasEmissiveTexture: (record.mapResourceIDs["emissionResourceID"] ?? record.mapResourceIDs["emissiveResourceID"]).flatMap { textures[$0] } != nil)
            if treeLeafMaterialFactories[record.id] == nil {
                treeLeafFactoryGenerations[record.id, default: 0] &+= 1
                treeLeafMaterialFactories[record.id] = factory
            }
            // Keep the exact decoded map closure for targeted retirement.
            // A factory may be shared by many model resources, so this is
            // independent of the model-resource reverse index below.
            treeLeafFactoryResourcesByMaterialID[record.id] = materialDependencyIDs(record)
            treeLeafFactoryMaterialIDsByResource[modelResourceID, default: []].insert(record.id)
            do {
                return try makeTreeLeafMaterial(materialID: record.id, sourceRandom: Float(sourceRandom))
            } catch {
                throw RangeResidencyCoordinatorError.loadFailed("leaf-live-color:\(record.id):\(error)")
            }
        } else if record.shaderContractID != nil {
            throw RangeResidencyCoordinatorError.loadFailed("leaf-live-color-contract-without-recipe:\(record.id)")
        }
        if let binding = record.grassField {
            guard let field = scalarFields[binding.fieldResourceID],
                  let atlas = grassFieldAtlases[binding.fieldResourceID],
                  let layout = grassFieldAtlasLayouts[binding.fieldResourceID] else {
                throw RangeResidencyCoordinatorError.loadFailed("grass-field-not-resident:\(record.id):\(binding.fieldResourceID)")
            }
            guard #available(iOS 18.0, *) else {
                throw RangeResidencyCoordinatorError.loadFailed("grass-material-requires-iOS18:\(record.id)")
            }
            // The field shader owns the authored base color branch. Keep the
            // inherited map, if any, but remove the scalar grass tint so the
            // binding cannot be multiplied twice.
            if let baseMap, let texture = textures[baseMap] {
                material.baseColor = .init(tint: .white, texture: .init(texture))
            } else {
                material.baseColor = .init(tint: .white)
            }
            do {
                return try RangeGrassMaterialRuntime.makeMaterial(
                    from: material,
                    binding: binding,
                    field: field,
                    atlas: atlas,
                    layout: layout,
                    compatibilityAtlas: grassCompatibilityAtlases[compatibilityAtlasKey(fieldResourceID: binding.fieldResourceID, modelResourceID: modelResourceID, materialID: record.id)],
                    hasNormalTexture: mapID("normal", "normalResourceID").flatMap { textures[$0] } != nil,
                    hasMetallicTexture: mapID("metallic", "metallicResourceID", "Metallic").flatMap { textures[$0] } != nil,
                    hasRoughnessTexture: mapID("roughness", "roughnessResourceID").flatMap { textures[$0] } != nil,
                    hasEmissiveTexture: mapID("emission", "emissive", "emissionResourceID").flatMap { textures[$0] } != nil,
                    textureLookupAllowed: resources[modelResourceID]?.auxiliaryUV0?.textureLookupAllowed ?? true
                )
            } catch {
                throw RangeResidencyCoordinatorError.loadFailed("grass-material:\(record.id):\(error)")
            }
        }
        if let binding = record.floorLive,
           let familyKind = binding.program["familyKind"],
           familyKind == "turf" || familyKind == "bunker" || familyKind == "pocketBeach" {
            guard let baseID = binding.imageResourceIDs["baseColor"],
                  let normalID = binding.imageResourceIDs["normal"],
                  let heightID = binding.imageResourceIDs["height"],
                  let roughnessID = binding.imageResourceIDs["roughness"],
                  let ambientOcclusionID = binding.imageResourceIDs["ambientOcclusion"],
                  let baseTexture = textures[baseID],
                  let normalTexture = textures[normalID],
                  let heightTexture = textures[heightID],
                  let roughnessTexture = textures[roughnessID],
                  let ambientOcclusionTexture = textures[ambientOcclusionID] else {
                throw RangeResidencyCoordinatorError.loadFailed("floor-live-not-resident:\(record.id)")
            }
            // Turf transports active FineRelief height through the normal slot.
            // Bunker uses NormalGL in that slot; the live custom surface binds
            // its source Displacement map through the otherwise-unused
            // emissive texture slot and clears emissive after sampling.
            material.baseColor = .init(tint: .white, texture: .init(baseTexture))
            material.normal = .init(texture: .init(familyKind == "bunker" ? normalTexture : heightTexture))
            material.roughness = .init(texture: .init(roughnessTexture))
            material.ambientOcclusion = .init(texture: .init(ambientOcclusionTexture))
            // floorLive owns the source culling contract.  Do not rely on
            // record.doubleSided: Bunker and other opaque floor records can
            // still expose reverse faces/edges in the authored geometry.
            if let useBackfaceCulling = binding.useBackfaceCulling {
                guard !(record.doubleSided == true && useBackfaceCulling) else {
                    throw RangeResidencyCoordinatorError.loadFailed("floor-live-culling-conflict:\(record.id)")
                }
                material.faceCulling = useBackfaceCulling ? .back : .none
            } else if record.doubleSided == true {
                material.faceCulling = .none
            }
            let generatedBounds: [Double]?
            if let captured = binding.generatedBoundsNativeByResourceID?[modelResourceID] {
                generatedBounds = captured
            } else if familyKind == "bunker" || familyKind == "pocketBeach" {
                generatedBounds = try? generatedBoundsNative(for: modelResourceID)
            } else {
                generatedBounds = nil
            }
            // Turf floorLive can carry the shared forest receiver field just
            // like the dedicated floorField consumer. Resolve these optional
            // maps here so the mutable path is admitted only after the actual
            // live material has bound both handles; bunker/pocket-beach keep
            // the fields absent by manifest validation.
            let selectedPackedID = selectedForestShadowPackedID(for: record)
            let forestPacked = (selectedPackedID ?? binding.forestShadowPackedResourceID).flatMap { textures[$0] }
            let forestField = forestPacked == nil ? binding.forestShadowFieldResourceID.flatMap { textures[$0] } : nil
            let forestMask = forestPacked == nil ? binding.forestShadowMaskResourceID.flatMap { textures[$0] } : nil
            let forestRequested = selectedPackedID != nil || binding.forestShadowFieldResourceID != nil ||
                binding.forestShadowMaskResourceID != nil || binding.forestShadowPackedResourceID != nil
            let forestMutableReady = forestShadowConsumerEnabled && forestRequested && {
                if #available(iOS 18.0, *) {
                    return RangeFloorMaterialRuntime.supportsForestShadowField &&
                        (forestPacked != nil || (forestField != nil && forestMask != nil))
                }
                return false
            }()
            do {
                guard #available(iOS 18.0, *) else {
                    throw RangeResidencyCoordinatorError.loadFailed("floor-live-requires-ios18")
                }
                let resolved = try RangeFloorMaterialRuntime.makeLive3DMaterial(
                    from: material,
                    binding: binding,
                    baseColor: baseTexture,
                    height: heightTexture,
                    roughness: roughnessTexture,
                    ambientOcclusion: ambientOcclusionTexture,
                    hasOpacityTexture: mapID("opacity", "opacityResourceID").flatMap { textures[$0] } != nil,
                    normal: normalTexture,
                    generatedBoundsNative: generatedBounds,
                    forestShadowField: forestField,
                    forestShadowMask: forestMask,
                    forestShadowPacked: forestPacked,
                    forestShadowActivation: forestShadowConsumerEnabled,
                    forestShadowProfileOverride: selectedPackedID != nil,
                    forestShadowBoundsOverride: selectedPackedID.flatMap { _ in selectedForestShadowBounds(for: record) },
                    surfaceShaderName: selectedFloorShaderIdentity ?? "opsLaunchRangeFloorLive3D")
                if forestMutableReady {
                    if let packedID = selectedPackedID ?? binding.forestShadowPackedResourceID {
                        recordForestShadowBinding([packedID])
                    } else if let fieldID = binding.forestShadowFieldResourceID,
                              let maskID = binding.forestShadowMaskResourceID {
                        recordForestShadowBinding([fieldID, maskID])
                    }
                }
                return resolved
            } catch {
                throw RangeResidencyCoordinatorError.loadFailed("floor-live-material:\(record.id):\(error)")
            }
        }
        if let binding = record.floorField {
            guard let microColor = textures[binding.microColorResourceID],
                  let microAO = textures[binding.microAOResourceID],
                  let heightTexture = textures[binding.heightResourceID] else {
                throw RangeResidencyCoordinatorError.loadFailed("floor-field-not-resident:\(record.id)")
            }
            // The selected portable consumer does not lease the source
            // WorldPalette/MowingTone fields. Keep them as optional provenance
            // handles for the retained mutable comparison path only.
            let worldPalette = textures[binding.macroWorldPaletteResourceID]
            let mowingTone = textures[binding.macroMowingToneResourceID]
            // The compatibility shader reads the standard slots for live fine
            // color, AO, and the serialized height transport. The mutable
            // path reads the same resources from its table, so binding these
            // slots keeps both consumers equivalent and never reintroduces a
            // precomposed full BaseColor atlas.
            material.baseColor = .init(tint: .white, texture: .init(microColor))
            material.ambientOcclusion = .init(texture: .init(microAO))
            material.normal = .init(texture: .init(heightTexture))
            do {
                let selectedPackedID = selectedForestShadowPackedID(for: record)
                let forestPacked = (selectedPackedID ?? binding.forestShadowPackedResourceID).flatMap { textures[$0] }
                let forestField = forestPacked == nil ? binding.forestShadowFieldResourceID.flatMap { textures[$0] } : nil
                let forestMask = forestPacked == nil ? binding.forestShadowMaskResourceID.flatMap { textures[$0] } : nil
                let forestRequested = selectedPackedID != nil || binding.forestShadowFieldResourceID != nil ||
                    binding.forestShadowMaskResourceID != nil || binding.forestShadowPackedResourceID != nil
                let forestMutableReady = forestShadowConsumerEnabled && forestRequested && {
                    if #available(iOS 18.0, *) {
                        return RangeFloorMaterialRuntime.supportsForestShadowField &&
                            (forestPacked != nil || (forestField != nil && forestMask != nil))
                    }
                    return false
                }()
                let compatibility = forestMutableReady
                    ? nil
                    : binding.compatibilityTextureResourceID.flatMap { textures[$0] }
                guard #available(iOS 18.0, *) else {
                    throw RangeResidencyCoordinatorError.loadFailed("floor-field-requires-ios18")
                }
                let resolved = try RangeFloorMaterialRuntime.makeMaterial(
                    from: material,
                    binding: binding,
                    microColor: microColor,
                    microAO: microAO,
                    heightTexture: heightTexture,
                    worldPalette: worldPalette,
                    mowingTone: mowingTone,
                    hasHeightTexture: true,
                    hasMetallicTexture: mapID("metallic", "metallicResourceID", "Metallic").flatMap { textures[$0] } != nil,
                    hasRoughnessTexture: mapID("roughness", "roughnessResourceID").flatMap { textures[$0] } != nil,
                    hasOpacityTexture: mapID("opacity", "opacityResourceID").flatMap { textures[$0] } != nil,
                    normalStrength: Float(binding.normalStrength),
                    hasEmission: mapID("emission", "emissive", "emissionResourceID").flatMap { textures[$0] } != nil,
                    hasAmbientOcclusion: mapID("ambientOcclusion", "ambientOcclusionResourceID").flatMap { textures[$0] } != nil,
                    compatibilityTexture: compatibility,
                    forestShadowField: forestField,
                    forestShadowMask: forestMask,
                    forestShadowPacked: forestPacked,
                    forestShadowActivation: forestShadowConsumerEnabled,
                    forestShadowProfileOverride: selectedPackedID != nil,
                    forestShadowBoundsOverride: selectedPackedID.flatMap { _ in selectedForestShadowBounds(for: record) })
                if forestMutableReady {
                    if let packedID = selectedPackedID ?? binding.forestShadowPackedResourceID {
                        recordForestShadowBinding([packedID])
                    } else if let fieldID = binding.forestShadowFieldResourceID,
                              let maskID = binding.forestShadowMaskResourceID {
                        recordForestShadowBinding([fieldID, maskID])
                    }
                }
                return resolved
            } catch {
                throw RangeResidencyCoordinatorError.loadFailed("floor-material:\(record.id):\(error)")
            }
        }
        return material
    }

    private func canonicalMaterialID(index: Int, sourceKey: String, bindings: [String: String]) -> String? {
        // Producers may encode the same authored slot as its USD material
        // name, numeric index, or the explicit `slotN` key. Resolve only
        // these canonical identities; never pair a texture/material by array
        // order when the manifest names more than one slot.
        bindings[sourceKey] ?? bindings[String(index)] ?? bindings["slot\(index)"]
    }

    private func compatibilityAtlasKey(fieldResourceID: String, modelResourceID: String, materialID: String) -> String {
        "\(fieldResourceID):\(modelResourceID):\(materialID)"
    }

    /// Compatibility trailers are material-instance data, so an auxiliary
    /// frame-only UV0 model must not share a trailer with a model that has
    /// authored UV0 texture coordinates. Keep the pair keyed by model,
    /// material, and field; no producer-wide texture lookup assumption is made.
    private func grassCompatibilityUsages(fieldResourceID: String) -> [(modelResourceID: String, materialID: String, textureLookupAllowed: Bool)] {
        var result: [(String, String, Bool)] = []
        var seen = Set<String>()
        for prototype in manifest.prototypes {
            for lod in prototype.lods {
                let bindings = prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings
                let effectiveBindings = effectiveMaterialBindings(resourceID: lod.resourceID, bindings: bindings)
                for materialID in Set(effectiveBindings.values) {
                    guard let binding = manifest.materials.first(where: { $0.id == materialID })?.grassField,
                          binding.fieldResourceID == fieldResourceID else { continue }
                    let allowed = resources[lod.resourceID]?.auxiliaryUV0?.textureLookupAllowed ?? true
                    let key = compatibilityAtlasKey(fieldResourceID: fieldResourceID, modelResourceID: lod.resourceID, materialID: materialID)
                    if seen.insert(key).inserted {
                        result.append((lod.resourceID, materialID, allowed))
                    }
                }
            }
        }
        if result.isEmpty {
            // Keep a deterministic diagnostic key for a field that is not yet
            // attached to a prototype. Such a material cannot be rendered,
            // but the field loader remains able to validate its binding.
            for material in manifest.materials {
                guard material.grassField?.fieldResourceID == fieldResourceID else { continue }
                let key = compatibilityAtlasKey(fieldResourceID: fieldResourceID, modelResourceID: "unbound", materialID: material.id)
                if seen.insert(key).inserted { result.append(("unbound", material.id, true)) }
            }
        }
        return result
    }

    private func linearColor(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double) -> UIColor {
        let colorSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let values: [CGFloat] = [CGFloat(red), CGFloat(green), CGFloat(blue), CGFloat(alpha)]
        return UIColor(cgColor: CGColor(colorSpace: colorSpace, components: values)!)
    }

    private func modelEntities(in root: Entity) -> [ModelEntity] {
        var result: [ModelEntity] = []
        root.visit { entity in
            if let model = entity as? ModelEntity { result.append(model) }
        }
        return result
    }

#if DEBUG
    private func modelEntityPath(in root: Entity, target: ModelEntity) -> String? {
        func search(_ entity: Entity, _ path: String) -> String? {
            if entity === target { return path }
            for (index, child) in entity.children.enumerated() {
                let childPath = "\(path)/\(index):\(child.name)"
                if let match = search(child, childPath) { return match }
            }
            return nil
        }
        return search(root, "")
    }
#endif
}

private extension Entity {
    func visit(_ body: (Entity) -> Void) {
        body(self)
        for child in children { child.visit(body) }
    }
}

private extension Array {
    subscript(safe index: Index) -> Element? { indices.contains(index) ? self[index] : nil }
}

private struct RangePendingPresentation {
    let sample: RangeCameraSample
    let cameraID: String
    let targetID: String
    let viewport: RangeViewport
    /// The movement lease that was resident when this root was prepared.
    /// While UIKit is acknowledging a replacement, the last committed lease
    /// remains usable; the pending lease must not become visible early.
    let admittedThroughTimeSeconds: Double
}

#if DEBUG && targetEnvironment(simulator)
private struct Native29CameraAckWitnessTransaction {
    let token: RangeRenderHandoffToken
    let attempt: UInt64
    let cameraID: String
}
#endif

@MainActor
final class RangeMobileSceneModel: ObservableObject {
    private struct QualifiedCatalogBindingCacheKey: Hashable, Sendable {
        let manifestGeneration: UInt64
        let descriptorRuntimeIdentity: String
        let catalogResourceID: String
        let catalogSHA256: String
        let expectedSourceHash: String
        let expectedGraphFingerprint: String
        let matchingBasePolicyIdentity: String
    }

    /// Source-qualified receiver/caster crosswalk from the verified field
    /// preparation receipt (source SHA d8149980…f85800a4, ten GN/static
    /// pairs).  Material recipe alone is insufficient here: TreeSmall02 is
    /// an imported trunk+branch+leaf mesh and its leaf material intentionally
    /// has no grass-field binding.  All twenty source-qualified GN/static
    /// prototypes in the receipt are admitted as matched close casters;
    /// every other forest owner remains unbaked.
    ///
    /// Keep this explicit and source-qualified.  It prevents a name/slot or
    /// live-leaf-recipe heuristic from suppressing a caster that the field
    /// producer actually compared.
    private static let matchedCloseForestPrototypeCrosswalk: [String: Set<String>] = [
        "gn-prototype-234f12cdf0ad0fee": [
            "mat-tree-small-02-trunk-0192",
            "mat-tree-small-02-branches-0190",
            "mat-tree-small-02-leaves-0191",
        ],
        "prototype-d077e84b211c8f97": [
            "mat-tree-small-02-trunk-0192",
            "mat-tree-small-02-branches-0190",
            "mat-tree-small-02-leaves-0191",
        ],
        "gn-prototype-380445cb949dcc8a": [
            "mat-pine-tree-01-trunk-a-0177", "mat-pine-tree-01-twig-0180",
            "mat-pine-tree-01-bark-0171", "mat-pine-tree-01-dead-branches-0174",
        ],
        "prototype-c4046104e2f9e1c0": [
            "mat-pine-tree-01-trunk-a-0177", "mat-pine-tree-01-twig-0180",
            "mat-pine-tree-01-bark-0171", "mat-pine-tree-01-dead-branches-0174",
        ],
        "gn-prototype-4c176b411a2f0310": [
            "mat-island-tree-03-leaves-0152", "mat-island-tree-03-0150",
            "mat-island-tree-03-branches-0151",
        ],
        "prototype-95b5db01e331ddab": [
            "mat-island-tree-03-leaves-0152", "mat-island-tree-03-0150",
            "mat-island-tree-03-branches-0151",
        ],
        "gn-prototype-5d98bd2f47865ecb": ["mat-shrub-04-0189"],
        "prototype-b152f68abd0d3af6": ["mat-shrub-04-0189"],
        "gn-prototype-7ddf6f20ec17d50c": [
            "mat-pine-sapling-small-twig-001-0169", "mat-pine-sapling-small-bark-001-0166",
        ],
        "prototype-d26a0a89d45663ac": [
            "mat-pine-sapling-small-twig-001-0169", "mat-pine-sapling-small-bark-001-0166",
        ],
        "gn-prototype-83853fbdad8665aa": [
            "mat-pine-tree-01-trunk-b-0178", "mat-pine-tree-01-twig-001-0181",
            "mat-pine-tree-01-bark-001-0172", "mat-pine-tree-01-dead-branches-001-0175",
        ],
        "prototype-096c2eddc8f49972": [
            "mat-pine-tree-01-trunk-b-0178", "mat-pine-tree-01-twig-001-0181",
            "mat-pine-tree-01-bark-001-0172", "mat-pine-tree-01-dead-branches-001-0175",
        ],
        "gn-prototype-9075257512ce2952": ["mat-shrub-02-0188"],
        "prototype-cac0532ecab64f99": ["mat-shrub-02-0188"],
        "gn-prototype-a31780d419212cc7": [
            "mat-pine-tree-01-trunk-c-0179", "mat-pine-tree-01-twig-002-0182",
            "mat-pine-tree-01-bark-002-0173", "mat-pine-tree-01-dead-branches-002-0176",
        ],
        "prototype-48f0ce2c8183f92b": [
            "mat-pine-tree-01-trunk-c-0179", "mat-pine-tree-01-twig-002-0182",
            "mat-pine-tree-01-bark-002-0173", "mat-pine-tree-01-dead-branches-002-0176",
        ],
        "gn-prototype-b0812879ce9f6b76": [
            "mat-pine-sapling-small-twig-002-0170", "mat-pine-sapling-small-bark-002-0167",
        ],
        "prototype-382f2922256fb3b4": [
            "mat-pine-sapling-small-twig-002-0170", "mat-pine-sapling-small-bark-002-0167",
        ],
        "gn-prototype-c2a420858ef863f4": [
            "mat-pine-sapling-small-twig-0168", "mat-pine-sapling-small-bark-0165",
        ],
        "prototype-cad526075bb04eaf": [
            "mat-pine-sapling-small-twig-0168", "mat-pine-sapling-small-bark-0165",
        ],
    ]

    /// RangeLandform_VISUAL retains twelve declared material slots, but its
    /// qualified meshbin face crosswalk contains only slot0 Grass_Rough and
    /// slot1 Grass_Fairway (12,644/20,636 faces). The unused Tee/Fringe/Green/
    /// Bunker aliases do not own triangles in this resource.
    private static let mixedRangeLandformReceiverCrosswalk: [String: Set<String>] = [
        "prototype-23be4ee19d78e7b2": ["mat-grass-tee-0046"],
    ]

    private static let actualGeometryMaterialSlotCrosswalk: [String: Set<String>] = [
        "prototype-23be4ee19d78e7b2": ["slot0", "slot1"],
    ]

    /// The support manifest can prove that role references point to declared
    /// slots, while this app target owns the source-qualified meshbin audit
    /// for actual used faces. An enabled optimized role graph must bind those
    /// two proofs; a missing or mismatched used-slot receipt falls back to the
    /// complete source path before any field subset can suppress a caster.
    private func roleSelectionMatchesActualUsedSlotProof(
        _ selection: RangeRoleScopedShadowSelection?,
        manifest: RangeBakedAssetManifest
    ) -> Bool {
        guard let selection, let roleProof = selection.roleProof else { return false }
        for (prototypeID, usedSlots) in Self.actualGeometryMaterialSlotCrosswalk
            where manifest.prototypes.contains(where: { $0.id == prototypeID }) {
            let expected = Set(usedSlots.compactMap { key -> Int? in
                guard key.hasPrefix("slot") else { return nil }
                return Int(String(key.dropFirst(4)))
            })
            guard let authored = roleProof.usedSlotIDsByPrototype[prototypeID],
                  Set(authored) == expected else { return false }
        }
        return true
    }

    private func matchedCloseForestPrototypeCrosswalk(_ prototypeID: String,
                                                       bindings: [String: String]) -> Bool {
        guard let qualifiedMaterials = Self.matchedCloseForestPrototypeCrosswalk[prototypeID] else { return false }
        let boundMaterials = Set(bindings.values)
        return !qualifiedMaterials.isDisjoint(with: boundMaterials)
    }

    private func mixedRangeLandformReceiverCrosswalk(_ prototypeID: String,
                                                      bindings: [String: String]) -> Bool {
        guard let fieldMaterials = Self.mixedRangeLandformReceiverCrosswalk[prototypeID] else { return false }
        let boundMaterials = Set(bindings.values)
        return !fieldMaterials.isDisjoint(with: boundMaterials) &&
            fieldMaterials.count < boundMaterials.count
    }

    /// Classifies the effective receiver closure from the same policy used by
    /// planner/loader residency. Optional authored forest IDs are absent on
    /// sidecar-only bindings, so a qualified profile plus a floor material is
    /// sufficient only after the exact loader variant proof is checked by the
    /// caller.
    private func isFieldGroundMaterial(
        _ material: RangeBakedMaterial,
        policy: RangeEffectiveForestShadowMaterialPolicy
    ) -> Bool {
        guard material.floorField != nil || material.floorLive != nil else { return false }
        if policy.enabled, policy.qualifies(materialID: material.id) {
            return true
        }
        return !rangeForestShadowResourceIDs(for: material, policy: policy).isEmpty
    }

    enum Panel: String, CaseIterable, Identifiable {
        case none, overhead, sideFlight
        var id: String { rawValue }
        var title: String {
            switch self { case .none: return "3D"; case .overhead: return "Overhead / Dispersion"; case .sideFlight: return "Side Flight" }
        }
    }

    @Published var target: RangeTarget
    @Published var cameraID = "camera.tee"
    @Published private(set) var renderedCameraID = "camera.tee"
    @Published var qualityID = "quality"
    @Published var panel: Panel = .none
    @Published private(set) var playback: TrajectoryPlayback?
    @Published private(set) var acceptedShot: ShotRecord?
    /// Fresh height-aware projection for the selected target. This is derived
    /// from the immutable accepted evidence and club snapshot; it never uses
    /// or mutates the stored legacy trajectory projection.
    @Published private(set) var native29Analysis: TrajectoryAnalysis?
    @Published private(set) var usingDemoPlayback = false
    @Published private(set) var bakedSceneRoot: Entity?
    @Published private(set) var bakedSceneGeneration: UInt64 = 0
    @Published private(set) var bakedEnvironment: EnvironmentResource?
    /// The authored camera background is a separate environment resource from
    /// the IBL used by `bakedEnvironment`. Keep it optional for legacy
    /// manifests and for packages whose camera branch is intentionally absent.
    @Published private(set) var bakedCameraSky: EnvironmentResource?
    @Published private(set) var bakedLighting: RangeBakedLightingContract?
    /// Apple6 twin-sun activation is fail-closed until the field texture,
    /// material consumer, and the current residency transaction are all
    /// ready. This is separate from manifest validity: a declared field must
    /// never suppress the source caster before its consumer is actually bound.
    @Published private(set) var forestShadowFieldConsumerReady = false
    @Published private(set) var cameraSample: RangeCameraSample?
    @Published private(set) var instanceBatches: [RangeBakedInstanceBatch] = []
    /// A residency transaction is not rendered until the UIKit representable
    /// has attached the root and applied its camera.  SwiftUI can publish a
    /// state change reentrantly, so this token is acknowledged asynchronously
    /// by `RangeBakedRealityView` on the next main-actor turn.
    @Published private(set) var pendingRenderedCommit: RangeRenderedCommit?
    /// The representable applies the destination camera from the same staged
    /// presentation that belongs to the pending token. Until UIKit promotes
    /// that token, the published `cameraSample`/`renderedCameraID` remain the
    /// last committed values for outward model state and status witnesses.
    var renderCameraSample: RangeCameraSample? {
        guard pendingRenderedCommit != nil else { return cameraSample }
        return pendingPresentation?.sample ?? cameraSample
    }

    var renderCameraID: String {
        guard pendingRenderedCommit != nil else { return renderedCameraID }
        return pendingPresentation?.cameraID ?? renderedCameraID
    }

    var renderTarget: RangeTarget {
        guard pendingRenderedCommit != nil,
              let targetID = pendingPresentation?.targetID,
              let stagedTarget = sceneManifest.targets.first(where: { $0.id == targetID }) else {
            return target
        }
        return stagedTarget
    }

    /// Increments for every ready render attempt, including same-content
    /// retries that reuse the staged root. UIKit failure callbacks carry this
    /// serial so an older retry cannot clear a newer pending token.
    @Published private(set) var renderAttemptSerial: UInt64 = 0
    @Published private(set) var elapsedSeconds = 0.0
    @Published private(set) var assetStatus = "Loading staged Native29 package…"
    @Published private(set) var residencyStatus = "Residency idle"
    /// Typed startup state for the Native29 surface.  The source-success
    /// string remains useful provenance, but terminal planner/resource errors
    /// must not leave the validation view looking like an active spinner.
    @Published private(set) var startupState: Native29RangeStartupState = .sourceVerified
    /// One off-main decoded visual/physics pair.  Target selection, Native29
    /// analysis and the baked renderer all receive this exact identity.
    /// The decoded source pair is intentionally not `@Published`: publishing
    /// it makes SwiftUI compare the synthesized Equatable implementation,
    /// which traverses the complete visual/physics manifests. The paired
    /// identity is the authenticated invalidation token for the view boundary.
    private(set) var pairedContext: Native29RangeSourceContext?
    @Published private(set) var pairedContextIdentity: Native29RangeContextIdentity?
#if DEBUG && targetEnvironment(simulator)
    let native29CameraAckWitnessEnabled = ProcessInfo.processInfo.environment["OPSLAUNCH_NATIVE29_CAMERA_ACK_WITNESS"] == "1"
    @Published private(set) var native29CameraAckWitnessValue = "none; transaction-pending"
    private var pendingNative29CameraAckWitness: Native29CameraAckWitnessTransaction?

    /// Carries the same permit-authenticated classifier selection that was
    /// used while resolving the live floor binding. The UIKit diagnostic view
    /// receives this value; it never reconstructs authority from the opt-in
    /// flag or shader name alone.
    var native29FloorOrdinaryDrawClassifierSelection: Native29FloorPrelightWitnessPolicy.Selection {
        Native29FloorPrelightWitnessPolicy.selection(
            mode: native29FloorPrelightWitnessMode,
            resourceID: Native29FloorOrdinaryDrawPolicy.resourceID,
            usedSlotBindings: [
                "slot0": Native29FloorPrelightWitnessPolicy.roughMaterialID,
                "slot1": Native29FloorPrelightWitnessPolicy.fairwayMaterialID
            ],
            permit: diagnosticContext?.permit)
    }
#else
    var native29FloorOrdinaryDrawClassifierSelection: Native29FloorPrelightWitnessPolicy.Selection {
        Native29FloorPrelightWitnessPolicy.selection(
            mode: nil,
            resourceID: Native29FloorOrdinaryDrawPolicy.resourceID,
            usedSlotBindings: [:],
            permit: nil)
    }
#endif

    private(set) var sceneManifest: RangeSceneManifest = .privateCourseDrivingRange
    private(set) var bakedManifest: RangeBakedAssetManifest?
    private(set) var bundleRoot: URL?
    private var loader: RangeBundleAssetLoader?
#if DEBUG
    private let native29LoadingTrace = Native29LoadingTrace.shared
    private var native29FirstSceneTraceRecorded = false
#endif
    /// Quality-specific packed-field policies are immutable sidecar data.
    /// Selecting one participates in the loader's material lease signature;
    /// the base manifest remains unchanged provenance.
    private var forestShadowProfiles: [String: RangeForestShadowProfileBinding] = [:]
    private var coordinator: RangeResidencyCoordinator?
    /// Candidate turf is opt-in for an assembled source-vs-consumer QA run.
    /// Shipping scene loads stay fail-closed on `.production`; this mode is
    /// selected only by the explicit launch argument and is surfaced in the
    /// status string so a QA capture cannot be mistaken for package admission.
    private var turfAdmissionMode: RangeBakedTurfAdmissionMode = .production
    let presentationMode: Native29RangePresentationMode
    /// Frozen per scene model. Elevated Tee is a DEBUG Simulator diagnostic
    /// intent only; authored behavior remains the default everywhere else.
    private let teeViewpoint: RangeTeeViewpoint
    private var diagnosticContext: Native29DiagnosticContext?
    private var planner: RangeResidencyPlanner?
    private var residentResourceIDs = Set<String>()
    private var currentDecision: RangeResidencyDecision?
    /// A planned decision is provisional until UIKit acknowledges its root.
    /// Keep it separate from the decision driving the visible logical clock so
    /// failed proof/turf/GPU candidates cannot advance Follow or Landing.
    private var pendingResidencyDecision: RangeResidencyDecision?
    private var pendingResidencyDecisionIdentity: String?
    private var committedDecision: RangeResidencyDecision?
    private var committedDecisionIdentity: String?
    /// The decision identity is kept with the resource decision so a stale
    /// snapshot from a previous camera/target/viewport cannot open Landing's
    /// replay gate for the current request.
    private var currentDecisionIdentity: String?
    private var renderedContentSignature: RangeRenderContentSignature?
    private var renderAdmissionState = RangeRenderAdmissionState()
    // Last UIKit-acknowledged presentation. A failed replacement must restore
    // this complete state because bakedSceneRoot may already point at the
    // unattached staged root when SwiftUI invokes the failure callback.
    private var committedSceneRoot: Entity?
    private var committedSceneGeneration: UInt64 = 0
    private var committedResourceIDs = Set<String>()
    private var committedInstanceBatches: [RangeBakedInstanceBatch] = []
    private var committedCameraSample: RangeCameraSample?
    private var committedRenderedCameraID = "camera.tee"
    private var committedRenderedTargetID = ""
    private var committedRenderedViewport: RangeViewport?
    private var committedEnvironment: EnvironmentResource?
    private var committedCameraSky: EnvironmentResource?
    private var committedLighting: RangeBakedLightingContract?
    private var committedContentSignature: RangeRenderContentSignature?
    /// Field enablement is part of the presented transaction, alongside the
    /// root, batches, lighting, and lease. UIKit rejection must restore this
    /// policy too; otherwise a detached candidate can leave the old root with
    /// a new field multiplier or caster split.
    private var committedForestShadowConsumerEnabled = false
    private var committedForestShadowFieldConsumerReady = false
    private var committedForestShadowProfile: RangeForestShadowProfileBinding?
    private var committedForestShadowPolicy: RangeForestShadowRenderPolicy?
    private var pendingForestShadowPolicy: RangeForestShadowRenderPolicy?
    /// Set after an enabled field proof fails. The next complete transaction
    /// must be explicitly replanned with the conservative disabled closure;
    /// an ordinary retry must not immediately select the same optimized graph.
    private var forceConservativeForestShadowUntilCommit = false
    /// Set when a role-scoped batch cannot construct its proved caster
    /// material. The optimized plan omitted that owner's authored maps, so a
    /// resident full template is not a safe fallback; the caller must retain
    /// the last complete frame and explicitly replan the full closure.
    private var roleScopedCasterAdmissionFailed = false
    /// Exact owner of the loader's currently installed candidate mutation.
    /// Enabled/profile equality is insufficient because two requests may
    /// legitimately choose the same values while racing across an await.
    private var forestShadowLoaderOwnerToken: UInt64?
    private var latestAppliedResidencyGeneration: UInt64 = 0
    /// Monotonic UI intent serial, independent of the coordinator's resource
    /// generation. A newer camera/profile request can be loading while an
    /// older snapshot is still awaiting selected turf block I/O; generation
    /// equality alone cannot reject that stale continuation.
    /// The most recent rejected candidate retains its typed assembly boundary
    /// for the scene-preparation HUD. It is reset at the start of each staged
    /// transaction and never changes rollback or admission behavior.
    private var lastSceneAssemblyFailure: RangeSceneAssemblyFailure?
    /// One epoch spans every trajectory replacement or same-shot replay. The
    /// lease state is the production bridge authority; residency callbacks
    /// carry both its epoch and their request serial.
    private var trajectoryLease = Native29TrajectoryLeaseState()
    /// The decoded catalog is immutable for the verified resource identity.
    /// Cache the expensive descriptor/catalog projection comparison across
    /// staging passes, while the descriptor token and catalog SHA prevent a
    /// copied claim set or changed resource from inheriting a prior result.
    private var qualifiedCatalogBindingCache: [QualifiedCatalogBindingCacheKey: Bool] = [:]
    /// Fresh process-local generation for each immutable manifest/graph load.
    /// It is intentionally outside the wire and prevents a decoded catalog
    /// verdict from surviving a replacement graph that happens to reuse every
    /// claimed descriptor ID and digest.
    private var manifestGeneration: UInt64 = 0
    private var contentStaticResourceIDsByCellID: [String: [String]] = [:]
    private var contentInstanceIDsByCellID: [String: [String]] = [:]
    private var contentInstanceBaseSignatures: [String: String] = [:]
    private var contentInstancePrototypeIDs: [String: String] = [:]
    private var contentInstanceDefaultLODs: [String: String] = [:]
    private var contentInstanceResourcesByLOD: [String: [String: String]] = [:]
    private var contentInstanceMaterialsByLOD: [String: [String: String]] = [:]
    /// Canonical material digests are computed once per manifest load. Keep
    /// large source provenance out of every instance/batch signature; the
    /// digest still invalidates a binding when that provenance changes.
    private var contentMaterialSignatures: [String: String] = [:]
    private var contentResourceSignatures: [String: String] = [:]
    private var contentResourceDependencyIDs: [String: [String]] = [:]
    /// Detached templates are immutable after construction. Cache keys include
    /// resource lease, canonical binding/signature and leaf bucket so SwiftUI
    /// body/tick calls never reclone or mutate the visible root.
    private var loadedTemplateCache: [String: Entity] = [:]
    private var loadedTemplateCacheLoaderID: ObjectIdentifier?
    private var loadedTemplateCacheLease: Set<String> = []
    private var replayClock = RangeReplayClock()
    /// RangeView owns shot lifecycle (latest-only queue, replay, and the
    /// original shot aim). The renderer model accepts that immutable world
    /// playback here so its camera/residency path and RealityKit ball consume
    /// the same frames instead of rebuilding a second trajectory.
    private var externalPlayback: TrajectoryPlayback?
    private var externalPlaybackToken: String?
    private var externalPlaybackElapsedSeconds: Double?
    /// Availability/status callbacks can repeat the no-shot clear while the
    /// static Native29 request is still planning. Keep the transition rule at
    /// the model boundary so those callbacks cannot invalidate that request;
    /// a real host playback-to-nil transition still requests one static lease.
    private var playbackClearAuthority = Native29PlaybackClearAuthority()
    /// Host mode is an explicit ownership boundary: when the host has
    /// cleared its playback, frame() may not resurrect the model's old demo
    /// or internally cached trajectory.
    private var hostPlaybackMode = false
    private var nativeUserPaused = false
    private var viewport: RangeViewport?
    // These identities describe the camera that is actually attached to the
    // visible UIKit root. Requested values may change while a residency lease
    // is loading and must not drive interpolation or frustum admission.
    private var renderedTargetID = ""
    private var renderedViewport: RangeViewport?
    private var pendingPresentation: RangePendingPresentation?
    private var cachedCameraSamples: [String: [RangeCameraSample]] = [:]
    /// Last Landing timestamp that was actually admitted to the committed
    /// camera. It is separate from requested elapsed time so a slow loader
    /// cannot stage a fresh Tee pose after the transition began.
    private var lastAdmittedLandingTime: Double? { trajectoryLease.lastAdmittedLandingTime }
    /// Last UIKit-acknowledged Follow timestamp. The planner's bounded
    /// movement lease may extend this monotonically; preload-only resources
    /// never do.
    private var lastAdmittedFollowTime: Double? { trajectoryLease.lastAdmittedFollowTime }
    /// Lease end of the root/camera currently visible on screen. A pending
    /// destination may not advance beyond this timestamp until its matching
    /// UIKit handoff is acknowledged.
    private var committedLandingAdmittedThroughTime: Double? { trajectoryLease.committedLandingThroughTime }
    private var committedFollowAdmittedThroughTime: Double? { trajectoryLease.committedFollowThroughTime }
    private var contextLoadTask: Task<Void, Never>?
    /// Composition and planner construction are isolated from the MainActor,
    /// but still belong to this model's context lifecycle. Retain the handle
    /// so dismissal/reload cancellation reaches the CPU preparation job.
    private var contextPreparationTask: Task<Void, Never>?
    /// Own the residency continuation so presentation dismissal can cancel
    /// suspended resource work instead of relying on model deallocation.
    private var residencyTask: Task<Void, Never>?
    /// Separates request ownership from the Task handle. A stale task may
    /// finish after an explicit replacement, but it must not clear the newer
    /// request's ownership or task handle.
    private var residencyRequestGate = RangeResidencyRequestGate()
    private struct ResidencyHandoffOwnership {
        let ticket: RangeResidencyRequestGate.Ticket
        let generation: UInt64
        let attempt: UInt64
    }
    /// A task remains the active request owner after it stages a root until
    /// this exact handoff receives its full render ACK or matching failure.
    private var pendingResidencyHandoff: ResidencyHandoffOwnership?
    private var contextLoadGeneration: UInt64 = 0
    private var native29InitialAdmissionFailed = false
    /// Typed source-policy admission, independent of the diagnostic status
    /// string. A blocked source never starts residency or exposes a native
    /// root, while a later corrected package can replace this state.
    private var sourceAdmissionBlockedReason: String?

    init(acceptedShot: ShotRecord? = nil,
         presentationMode: Native29RangePresentationMode = .production) {
        self.presentationMode = presentationMode
        #if DEBUG && targetEnvironment(simulator)
        self.teeViewpoint = presentationMode == .diagnosticValidation && native29TeeElevatedViewpointRequested
            ? .elevatedBehindBall
            : .authored
        #else
        self.teeViewpoint = .authored
        #endif
        target = RangeSceneManifest.privateCourseDrivingRange.targets[0]
        renderedTargetID = target.id
        committedRenderedTargetID = target.id
        self.acceptedShot = acceptedShot
        loadBakedManifestOffMain()
        rebuildPlayback()
    }

    var quality: RangeQualityProfile { sceneManifest.qualityProfiles.first(where: { $0.id == qualityID }) ?? .balanced }
    /// A Native29 scene is eligible for the main baked mode only after the
    /// paired manifest/physics load has produced a committed RealityKit root
    /// and the production admission status is fully ready.  Static geometry
    /// with pending source-final turf evidence is deliberately kept out of
    /// this mode; the host can then retain the existing paired procedural
    /// Range surface until a corrected package arrives.
    var native29VisualsAdmitted: Bool {
        guard presentationMode == .production else { return false }
        guard pairedContext != nil, bakedManifest != nil, !native29InitialAdmissionFailed,
              sourceAdmissionBlockedReason == nil else { return false }
        // A transient replacement failure must retain the acknowledged native
        // root/context. Human-readable status is diagnostic text, not the
        // source of truth for whether the current mode is Native29.
        guard #available(iOS 26.0, *) else { return false }
        return committedSceneRoot != nil
    }
    /// A staged root may mount in a hidden preparation handoff while the
    /// paired procedural viewport remains visible. This gives UIKit a chance
    /// to acknowledge the exact root before Native HUD/geometry switch on.
    var native29PreparationReady: Bool {
        guard #available(iOS 26.0, *), pairedContext != nil else { return false }
        if presentationMode == .diagnosticValidation {
            return bakedSceneRoot != nil && !diagnosticRenderReady
        }
        guard sourceAdmissionBlockedReason == nil else { return false }
        return bakedSceneRoot != nil && !native29VisualsAdmitted
    }
    /// A diagnostic root becomes visible only after the same UIKit ACK used by
    /// production. This is separate from `native29VisualsAdmitted`, which must
    /// remain false while the 33 source approvals are pending.
    var diagnosticRenderReady: Bool {
        guard presentationMode == .diagnosticValidation,
              #available(iOS 26.0, *), diagnosticContext != nil,
              pairedContext != nil else { return false }
        return committedSceneRoot != nil
    }
    var isRenderReady: Bool {
        presentationMode == .diagnosticValidation ? diagnosticRenderReady : native29VisualsAdmitted
    }
    var phaseLabel: String { frame()?.phase.rawValue ?? "ready" }
    var landingPosition: Vector3D? { playback?.events.first(where: { $0.kind == .landing })?.positionMeters }
    var analysis: RangeAnalysisData? {
        guard let playback, let canonical = sceneManifest.targets.first(where: { $0.id == target.id }),
              let aim = try? RangeAimSolution(teeOriginMeters: sceneManifest.launchAnchor.sourceLaunchSeatMeters ?? sceneManifest.launchAnchor.groundPositionMeters,
                                               flagPositionMeters: canonical.flagPositionMeters) else { return nil }
        return try? RangeAnalysisData.build(playback: playback,
                                            aim: aim,
                                            lateralDataAvailable: native29Analysis?.lateralYards != nil)
    }

    private func acceptsResidencyRequest(epoch: UInt64, serial: UInt64) -> Bool {
        trajectoryLease.accepts(Native29TrajectoryLeaseToken(epoch: epoch,
                                                              residencySerial: serial))
    }

    private func admitsTurfResource(_ resource: RangeBakedResource) -> Bool {
        guard let descriptor = resource.turfSpatial else { return true }
        if turfAdmissionMode == .diagnosticValidation {
            return diagnosticContext?.permit.admits(resource: resource) == true
        }
        return descriptor.isFinalRuntimeLoadable
    }

    private func admitsTurfRow(_ row: RangeBakedTurfSparseLODResource) -> Bool {
        if turfAdmissionMode == .diagnosticValidation {
            return diagnosticContext?.permit.admits(row: row) == true
        }
        return turfAdmissionMode == .candidateQA || row.isFinalRuntimeLoadable
    }

    /// Reset every trajectory-scoped lease together. The committed static
    /// root may remain visible while the new path is prepared, but no camera
    /// horizon, presentation token, or residency continuation from the old
    /// path can advance it.
    private func invalidateTrajectoryLease() {
        trajectoryLease.invalidateForTrajectory()
        replayClock.reset()
        elapsedSeconds = 0
        externalPlaybackElapsedSeconds = externalPlayback == nil ? nil : 0
        pendingPresentation = nil
        pendingResidencyDecision = nil
        pendingResidencyDecisionIdentity = nil
        currentDecision = nil
        currentDecisionIdentity = nil
        cachedCameraSamples.removeAll()
        if let pending = pendingRenderedCommit {
            _ = renderAdmissionState.reject(pending, attempt: renderAttemptSerial)
        }
        pendingRenderedCommit = nil
        pendingForestShadowPolicy = nil
        renderAttemptSerial &+= 1
    }

    func rebuildPlayback() {
        usingDemoPlayback = false
        // Accepted-shot Native29 analysis is submitted by RangeView through
        // Native29RangeAnalysisSession. Keeping this model rebuild free of
        // synchronous evidence/terrain work prevents a new shot or target
        // from blocking the main actor while a prior request is cancelled.
        native29Analysis = nil
        playback = nil
        playbackClearAuthority = Native29PlaybackClearAuthority()
        invalidateTrajectoryLease()
        requestResidency()
    }

    func setAcceptedShot(_ shot: ShotRecord?) {
        guard acceptedShot?.id != shot?.id else { return }
        acceptedShot = shot
        rebuildPlayback()
    }

    func startLabeledDemo() {
        guard acceptedShot == nil else { return }
        usingDemoPlayback = true
        do {
            playback = try RangeDemoPlaybackBuilder.build(target: target, manifest: sceneManifest)
        } catch {
            playback = nil
            assetStatus = "Labeled demo unavailable · \(error)"
        }
        _ = playbackClearAuthority.updateExternalPlayback(isActive: playback != nil, changed: playback != nil)
        invalidateTrajectoryLease()
        requestResidency()
    }

    func play() {
        if playback == nil, acceptedShot == nil { startLabeledDemo() }
        guard playback != nil else { return }
        replayClock.start(at: Date().timeIntervalSinceReferenceDate)
    }

    func tick(now: Date = Date()) {
        guard playback != nil, replayClock.isRunning else { return }
        let wallSeconds = now.timeIntervalSinceReferenceDate
        let proposedElapsed = replayClock.advance(to: wallSeconds)
        let holdStart = cameraID == "camera.landing" ? landingTransitionStartSeconds() : nil
        if let holdStart {
            if replayClock.isPaused {
                // Probe past the hold while paused. The ordinary gate returns
                // true at the hold itself, which would otherwise make a
                // completed preload invisible to the replay clock. Probe from
                // the current admitted pose so a later transient loss does
                // not rewind the camera to Tee.
                let admitted = RangeLandingResidencyGate.admittedTime(
                    currentTime: proposedElapsed,
                    transitionStart: holdStart,
                    lastAdmittedTime: elapsedSeconds,
                    admittedThroughTime: committedLandingAdmittedThroughTime ?? .infinity,
                    movementLeaseReady: committedLandingAdmittedThroughTime != nil)
                if landingAdvanceAllowed(to: admitted + 1e-6) {
                    if !nativeUserPaused { replayClock.resume() }
                } else {
                    replayClock.pause(at: admitted)
                }
            }
            if proposedElapsed > holdStart + 1e-9 && !landingAdvanceAllowed(to: proposedElapsed) {
                // Keep the logical replay at the last admitted sample while
                // the destination/contact cells are loading. On the initial
                // handoff that is the authored Tee boundary; after movement
                // has begun it is the current pose, so a transient residency
                // loss never rewinds the user back to Tee.
                let safeElapsed = RangeLandingResidencyGate.admittedTime(
                    currentTime: proposedElapsed,
                    transitionStart: holdStart,
                    lastAdmittedTime: elapsedSeconds,
                    admittedThroughTime: committedLandingAdmittedThroughTime ?? .infinity,
                    movementLeaseReady: committedLandingAdmittedThroughTime != nil)
                replayClock.pause(at: safeElapsed)
            }
            elapsedSeconds = min(playback!.durationSeconds, replayClock.logicalSeconds)
        } else if cameraID == "camera.follow" {
            let residencyReady = followAdvanceAllowed(to: proposedElapsed)
            let decision: RangeResidencyDecision?
            if let viewport,
               currentDecisionIdentity == cacheKey(cameraID: "camera.follow", targetID: target.id, viewport: viewport) {
                decision = currentDecision
            } else {
                decision = nil
            }
            let safeElapsed: Double
            if let decision {
                let leaseThrough = pendingPresentation?.cameraID == "camera.follow"
                    ? min(decision.admittedThroughTimeSeconds, committedFollowAdmittedThroughTime ?? decision.admittedThroughTimeSeconds)
                    : decision.admittedThroughTimeSeconds
                safeElapsed = RangeFollowResidencyGate.admittedTime(
                    currentTime: proposedElapsed,
                    admittedThroughTime: leaseThrough,
                    movementLeaseReady: residencyReady && decision.movementLeaseReady,
                    lastAdmittedTime: lastAdmittedFollowTime)
            } else {
                // During a camera/viewport/quality transition the old
                // visible clock is the only valid fallback. Zero is reserved
                // for the explicit new-shot reset in rebuildPlayback.
                safeElapsed = lastAdmittedFollowTime ?? elapsedSeconds
            }
            if !residencyReady || safeElapsed + 1e-9 < proposedElapsed {
                // Retain the last logical Follow timestamp while the staged
                // trajectory cells load. The committed camera/root remains
                // visible and requestResidency continues on wall cadence; no
                // restart to Tee and no wall-time catch-up are introduced.
                replayClock.pause(at: safeElapsed)
            } else if !nativeUserPaused {
                replayClock.resume()
            }
            elapsedSeconds = min(playback!.durationSeconds, replayClock.logicalSeconds)
        } else {
            if !nativeUserPaused { replayClock.resume() }
            elapsedSeconds = min(playback!.durationSeconds, proposedElapsed)
        }
        if externalPlayback != nil {
            externalPlaybackElapsedSeconds = elapsedSeconds
        }
        updateCameraPresentation()
        if cameraID == "camera.follow" || cameraID == "camera.hole" || cameraID == "camera.landing" || cameraID == "camera.green" {
            // Camera interpolation is a display concern. Residency planning
            // runs at a bounded cadence, while cuts/profile/viewport changes
            // call requestResidency immediately.
            if replayClock.shouldRequest(at: wallSeconds, minimumInterval: 1.0 / 30.0) {
                requestResidency(nowSeconds: wallSeconds, trigger: .periodic)
            }
        }
    }

    func frame() -> TrajectoryPlaybackFrame? {
        let activePlayback = hostPlaybackMode ? externalPlayback : (externalPlayback ?? playback)
        guard let activePlayback, !activePlayback.frames.isEmpty else { return nil }
        let time = min(max(0, externalPlaybackElapsedSeconds ?? elapsedSeconds), activePlayback.durationSeconds)
        if let exact = activePlayback.frames.first(where: { abs($0.timeSeconds - time) < 1e-9 }) {
            return exact
        }
        guard let upperIndex = activePlayback.frames.firstIndex(where: { $0.timeSeconds > time }) else {
            return activePlayback.frames.last
        }
        guard upperIndex > activePlayback.frames.startIndex else { return activePlayback.frames[upperIndex] }
        let lower = activePlayback.frames[upperIndex - 1]
        let upper = activePlayback.frames[upperIndex]
        let span = max(upper.timeSeconds - lower.timeSeconds, 1e-12)
        let fraction = min(max((time - lower.timeSeconds) / span, 0), 1)
        func mix(_ a: Vector3D, _ b: Vector3D) -> Vector3D {
            a * (1 - fraction) + b * fraction
        }
        return TrajectoryPlaybackFrame(
            timeSeconds: time,
            normalizedProgress: lower.normalizedProgress * (1 - fraction) + upper.normalizedProgress * fraction,
            positionMeters: mix(lower.positionMeters, upper.positionMeters),
            velocityMetersPerSecond: mix(lower.velocityMetersPerSecond, upper.velocityMetersPerSecond),
            angularVelocityRadiansPerSecond: lower.angularVelocityRadiansPerSecond.map { lowerAngular in
                upper.angularVelocityRadiansPerSecond.map { mix(lowerAngular, $0) } ?? lowerAngular
            },
            phase: fraction < 0.5 ? lower.phase : upper.phase,
            surfaceKind: fraction < 0.5 ? lower.surfaceKind : upper.surfaceKind,
            terrainRegionID: fraction < 0.5 ? lower.terrainRegionID : upper.terrainRegionID,
            interaction: fraction < 0.5 ? lower.interaction : upper.interaction)
    }

    func setExternalPlayback(_ value: TrajectoryPlayback?,
                             elapsedSeconds: Double,
                             token: String? = nil) {
        let changed = externalPlaybackToken != token ||
            externalPlayback?.durationSeconds != value?.durationSeconds ||
            externalPlayback?.frames.count != value?.frames.count ||
            externalPlayback?.frames.first?.positionMeters != value?.frames.first?.positionMeters ||
            externalPlayback?.frames.last?.positionMeters != value?.frames.last?.positionMeters
        let clearAction = playbackClearAuthority.updateExternalPlayback(
            // A token identifies a path but cannot make a nil playback an
            // active world trajectory. In particular, a stale token may be
            // republished after rebuildPlayback has already started a static
            // residency request; treating it as active would retire that
            // request without scheduling its replacement.
            isActive: value != nil,
            changed: changed)
        let replacesResidency = clearAction != .none
        hostPlaybackMode = true
        externalPlayback = value
        externalPlaybackToken = token
        if replacesResidency {
            nativeUserPaused = false
            // Camera samples, horizons, presentation and residency leases
            // are trajectory-dependent. One epoch reset prevents the prior
            // path from pausing a replacement at its old Follow/Landing
            // timestamp while the new path loads.
            invalidateTrajectoryLease()
        }
        guard value != nil else {
            playback = nil
            native29Analysis = nil
            nativeUserPaused = true
            self.elapsedSeconds = 0
            if replacesResidency {
                requestResidency()
            }
            return
        }
        // The host's world playback is already aim-aligned. Keep it as the
        // model playback used by camera sampling and residency admission.
        playback = value
        if changed { self.elapsedSeconds = 0 }
        if replacesResidency { requestResidency() }
        // Residency is keyed to the immutable playback/camera request. The
        // native clock advances it from explicit lifecycle commands. A host
        // wall-time sample cannot seek this clock or make it catch up.
    }

    func setNativePlaybackCommand(_ command: Native29PlaybackCommand,
                                  wallTime: Double = Date().timeIntervalSinceReferenceDate) {
        switch command {
        case .start, .resume:
            guard playback != nil else { return }
            nativeUserPaused = false
            if replayClock.isRunning {
                replayClock.resume(at: wallTime)
            } else {
                replayClock.start(at: wallTime)
            }
        case .pause:
            guard playback != nil else { nativeUserPaused = true; return }
            nativeUserPaused = true
            let admitted = replayClock.advance(to: wallTime)
            replayClock.pause(at: admitted)
            elapsedSeconds = min(playback?.durationSeconds ?? admitted, admitted)
            externalPlaybackElapsedSeconds = elapsedSeconds
        case .replay:
            guard playback != nil else { return }
            nativeUserPaused = false
            invalidateTrajectoryLease()
            replayClock.start(at: wallTime)
            requestResidency(nowSeconds: wallTime)
        case .reset:
            nativeUserPaused = true
            invalidateTrajectoryLease()
            requestResidency(nowSeconds: wallTime)
        case .clear:
            let clearAction = playbackClearAuthority.clearCommand()
            nativeUserPaused = true
            externalPlayback = nil
            externalPlaybackToken = nil
            externalPlaybackElapsedSeconds = nil
            playback = nil
            if clearAction == .replaceStaticResidency {
                invalidateTrajectoryLease()
                requestResidency()
            }
        }
    }

    func setCamera(_ value: String) {
        // Preserve the currently visible logical time across a mode switch.
        // In particular, Tee -> Follow during a shot must not recreate the
        // Follow lease from zero while the new transaction is loading.
        if value == "camera.follow" {
            trajectoryLease.preserveFollow(time: RangeCameraAdmissionClock.preserveVisibleTime(
                currentTime: elapsedSeconds,
                previousAdmittedTime: trajectoryLease.lastAdmittedFollowTime))
        }
        if value == "camera.landing" {
            trajectoryLease.preserveLanding(time: RangeCameraAdmissionClock.preserveVisibleTime(
                currentTime: elapsedSeconds,
                previousAdmittedTime: trajectoryLease.lastAdmittedLandingTime))
        }
        cameraID = value
        pendingPresentation = nil
        currentDecision = nil
        currentDecisionIdentity = nil
        requestResidency()
    }

    func setTarget(_ value: RangeTarget) {
        guard target.id != value.id else { return }
        pendingPresentation = nil
        target = value
        rebuildPlayback()
    }

    func setQuality(_ value: String) {
        qualityID = value
        // Requested quality is intent only.  The loader's detached variant
        // cache must not rewrite the field policy of the root UIKit is
        // currently presenting; requestResidency creates a new token and
        // commits its profile only after the matching handoff.
        currentDecision = nil
        currentDecisionIdentity = nil
        requestResidency()
    }

    func setViewport(size: CGSize, scale: CGFloat) {
        let width = Double(size.width), height = Double(size.height), displayScale = Double(scale)
        guard width.isFinite, height.isFinite, displayScale.isFinite, width > 1, height > 1, displayScale > 0 else { return }
        guard let next = try? RangeViewport(widthPoints: width, heightPoints: height, scale: displayScale) else { return }
        if viewport != next {
            viewport = next
            pendingPresentation = nil
            currentDecision = nil
            currentDecisionIdentity = nil
            requestResidency()
        }
    }

    private func landingTransitionStartSeconds() -> Double {
        guard let viewport,
              let samples = cachedCameraSamples[cacheKey(cameraID: "camera.landing", targetID: target.id, viewport: viewport)],
              let first = samples.first else { return 0 }
        let firstTime = first.timeSeconds
        guard let changedIndex = samples.dropFirst().firstIndex(where: { sample in
            sample.timeSeconds > firstTime + 1e-9 &&
                (sample.positionRealityKit != first.positionRealityKit ||
                 sample.lookAtRealityKit != first.lookAtRealityKit ||
                 sample.verticalFOVDegrees != first.verticalFOVDegrees)
        }) else {
            return samples.last?.timeSeconds ?? firstTime
        }
        // Hold on the sample immediately before the first changed pose. The
        // builder includes its exact transition-start sample, but retaining
        // the predecessor also keeps this safe if a future path omits that
        // explicit keyframe.
        let safeIndex = samples.distance(from: samples.startIndex, to: changedIndex) - 1
        return samples[max(samples.startIndex, samples.startIndex + safeIndex)].timeSeconds
    }

    private func landingAdvanceAllowed(to elapsed: Double) -> Bool {
        guard cameraID == "camera.landing" else { return true }
        guard let viewport,
              currentDecisionIdentity == cacheKey(cameraID: "camera.landing", targetID: target.id, viewport: viewport),
              let decision = currentDecision else { return false }
        // A pending replacement cannot advance the logical clock beyond the
        // last UIKit-committed Landing lease. The current root remains valid
        // through that timestamp while the matching handoff is delayed.
        if pendingPresentation?.cameraID == "camera.landing" {
            guard let committedThrough = committedLandingAdmittedThroughTime,
                  elapsed <= committedThrough + 1e-9 else { return false }
            return committedResourceIDs.isSubset(of: residentResourceIDs)
        }
        let holdUntil = landingTransitionStartSeconds()
        let withinLease = elapsed <= holdUntil + 1e-9 ||
            (decision.movementLeaseReady && elapsed <= decision.admittedThroughTimeSeconds + 1e-9)
        return RangeLandingResidencyGate.allowsAdvance(
            cameraID: cameraID,
            elapsedSeconds: elapsed,
            teeHoldUntilSeconds: landingTransitionStartSeconds(),
            requiredResourceIDs: decision.requiredResourceIDs,
            preloadResourceIDs: decision.preloadResourceIDs,
            residentResourceIDs: residentResourceIDs,
            admissionResourceIDs: decision.admissionResourceIDs) && withinLease
    }

    private func followAdvanceAllowed(to elapsed: Double) -> Bool {
        guard cameraID == "camera.follow" else { return true }
        guard let viewport,
              currentDecisionIdentity == cacheKey(cameraID: "camera.follow", targetID: target.id, viewport: viewport),
              let decision = currentDecision else { return false }
        // Residency may be complete before the staged root/camera has been
        // acknowledged by UIKit. Keep using the old committed lease while
        // the replacement is pending, but never consume its new horizon.
        if pendingPresentation?.cameraID == "camera.follow" {
            guard let committedThrough = committedFollowAdmittedThroughTime,
                  elapsed <= committedThrough + 1e-9 else { return false }
            return committedResourceIDs.isSubset(of: residentResourceIDs)
        }
        return RangeFollowResidencyGate.allowsAdvance(
            cameraID: cameraID,
            requiredResourceIDs: decision.requiredResourceIDs,
            preloadResourceIDs: decision.preloadResourceIDs,
            residentResourceIDs: residentResourceIDs,
            admissionResourceIDs: decision.admissionResourceIDs) && decision.movementLeaseReady &&
            elapsed <= decision.admittedThroughTimeSeconds + 1e-9
    }

    private func updateCameraPresentation() {
        // Keep the last committed camera alive while a requested destination
        // is waiting on residency or UIKit handoff.  This is the critical
        // transaction boundary: cached destination samples are intentionally
        // not eligible for presentation until recordUIKitHandoff promotes
        // them.
        guard let renderedViewport,
              let samples = cachedCameraSamples[cacheKey(cameraID: renderedCameraID, targetID: renderedTargetID, viewport: renderedViewport)],
              !samples.isEmpty else { return }
        guard let upperIndex = samples.firstIndex(where: { $0.timeSeconds >= elapsedSeconds }) else {
            cameraSample = samples.last
            if renderedCameraID == "camera.landing", let time = cameraSample?.timeSeconds {
                trajectoryLease.recordLandingSample(time: time)
            }
            if renderedCameraID == "camera.follow", let time = cameraSample?.timeSeconds {
                trajectoryLease.recordFollowSample(time: time)
            }
            return
        }
        guard upperIndex > 0 else {
            cameraSample = samples[upperIndex]
            if renderedCameraID == "camera.landing", let time = cameraSample?.timeSeconds {
                trajectoryLease.recordLandingSample(time: time)
            }
            if renderedCameraID == "camera.follow", let time = cameraSample?.timeSeconds {
                trajectoryLease.recordFollowSample(time: time)
            }
            return
        }
        let lower = samples[upperIndex - 1], upper = samples[upperIndex]
        cameraSample = RangeCameraSample.interpolated(lower, upper, timeSeconds: elapsedSeconds)
        if renderedCameraID == "camera.landing", let time = cameraSample?.timeSeconds {
            trajectoryLease.recordLandingSample(time: time)
        }
        if renderedCameraID == "camera.follow", let time = cameraSample?.timeSeconds {
            trajectoryLease.recordFollowSample(time: time)
        }
    }

    private func cacheKey(cameraID: String,
                          targetID: String,
                          viewport: RangeViewport,
                          teeViewpoint: RangeTeeViewpoint? = nil) -> String {
        let context = pairedContext?.identity.composite ?? "no-context"
        let trajectory = externalPlaybackToken ?? (externalPlayback.map { playback in
            "internal:\(playback.frames.count):\(playback.durationSeconds)"
        } ?? "no-playback")
        let viewpointSuffix = cameraID == "camera.tee"
            ? "|tee-viewpoint:\((teeViewpoint ?? self.teeViewpoint).rawValue)"
            : ""
        return "\(context)|epoch:\(trajectoryLease.epoch)|\(trajectory)|\(cameraID)|\(targetID)|\(viewport.widthPoints)|\(viewport.heightPoints)|\(viewport.scale)\(viewpointSuffix)"
    }

    private func restoreFieldTransaction(enabled: Bool,
                                         ready: Bool,
                                         profile: RangeForestShadowProfileBinding? = nil) {
        if let loader {
            if loader.forestShadowProfileID != profile?.profileID {
                try? loader.setForestShadowProfile(profile)
            }
            if loader.forestShadowConsumerEnabled != enabled {
                try? loader.setForestShadowConsumerEnabled(enabled)
            }
        }
        forestShadowFieldConsumerReady = ready
        forestShadowLoaderOwnerToken = nil
    }

    private func restoreFieldTransactionIfOwned(candidateEnabled: Bool,
                                                candidateProfileID: String?,
                                                ownerToken: UInt64,
                                                enabled: Bool,
                                                ready: Bool,
                                                profile: RangeForestShadowProfileBinding?) {
        // A newer residency intent may have already installed its own
        // candidate. Never roll that newer policy back from an older await.
        guard forestShadowLoaderOwnerToken == ownerToken,
              loader?.forestShadowConsumerEnabled == candidateEnabled,
              loader?.forestShadowProfileID == candidateProfileID else { return }
        restoreFieldTransaction(enabled: enabled, ready: ready, profile: profile)
    }

    /// Clear a staged root and its render/policy token as one unit.  A failed
    /// detached build or UIKit preflight must not leave a pending commit from
    /// the failed root paired with the previous root's field policy.
    private func restoreCommittedRenderTransaction() {
        if let pending = pendingRenderedCommit {
            _ = renderAdmissionState.reject(pending, attempt: renderAttemptSerial)
        }
        pendingRenderedCommit = nil
        pendingPresentation = nil
        pendingForestShadowPolicy = nil
        _ = coordinator?.commitPresented(resourceIDs: committedResourceIDs)
        // Root/batch rollback is coupled to the exact field policy that was
        // presented with that root.  A failed detached build can have
        // rebound the shared loader after the previous root was committed;
        // restore the committed profile, enabled bit, and readiness before
        // publishing the old scene so a field-darkened candidate cannot be
        // paired with source-compatible lighting (or vice versa).
        restoreFieldTransaction(enabled: committedForestShadowConsumerEnabled,
                                ready: committedForestShadowFieldConsumerReady,
                                profile: committedForestShadowProfile)
        forestShadowLoaderOwnerToken = committedForestShadowPolicy?.token
        restorePublishedRenderSnapshotToCommitted()
        restoreCommittedDecisionAndClock()
    }

    private func restoreCommittedDecisionAndClock() {
        // The acknowledged root is a static visual transaction. Its
        // trajectory decision/time is restorable only when the shared lease
        // authority says it belongs to the current epoch. A replacement or
        // same-shot Replay therefore keeps the old root available for visual
        // rollback while starting the new world path at zero.
        guard let committedDecision,
              trajectoryLease.canRestoreCommitted(decisionIdentity: committedDecisionIdentity),
              let committedElapsedSeconds = trajectoryLease.committedElapsedSeconds else {
            currentDecision = nil
            currentDecisionIdentity = nil
            pendingResidencyDecision = nil
            pendingResidencyDecisionIdentity = nil
            elapsedSeconds = 0
            replayClock.pause(at: 0)
            return
        }
        currentDecision = committedDecision
        currentDecisionIdentity = committedDecisionIdentity
        pendingResidencyDecision = nil
        pendingResidencyDecisionIdentity = nil
        elapsedSeconds = committedElapsedSeconds
        replayClock.pause(at: committedElapsedSeconds)
    }

    /// A failed optimized proof is followed by an explicit conservative
    /// replan. Restoring the last committed state alone would leave the next
    /// request free to select the same enabled subset again.
    private func replanConservativeAfterForestProofFailure(intentSerial: UInt64,
                                                           message: String,
                                                           forceDisabled: Bool = true) {
        guard trajectoryLease.residencySerial == intentSerial else { return }
        forceConservativeForestShadowUntilCommit = true
        restoreCommittedRenderTransaction()
        residencyStatus = "Native29 visual package unavailable · \(message); replanning conservative source closure"
        requestResidency(forceDisabledForestShadow: forceDisabled)
    }

    /// Restore every published render value to the last UIKit-acknowledged
    /// snapshot. This is separate from loader/policy rollback because a
    /// successor can be awaiting turf while SwiftUI has already published its
    /// unattached root, batches, camera and lighting.
    private func restorePublishedRenderSnapshotToCommitted() {
        if let committedSceneRoot {
            bakedSceneRoot = committedSceneRoot
            bakedSceneGeneration = committedSceneGeneration
            publishInstanceBatches(committedInstanceBatches)
            cameraSample = committedCameraSample
            renderedCameraID = committedRenderedCameraID
            renderedTargetID = committedRenderedTargetID
            renderedViewport = committedRenderedViewport
            bakedEnvironment = committedEnvironment
            bakedCameraSky = committedCameraSky
            bakedLighting = committedLighting
            renderedContentSignature = committedContentSignature
        } else {
            bakedSceneRoot = nil
            bakedSceneGeneration = 0
            publishInstanceBatches([])
            cameraSample = nil
            renderedCameraID = "camera.tee"
            renderedTargetID = ""
            renderedViewport = nil
            bakedEnvironment = nil
            bakedCameraSky = nil
            bakedLighting = nil
            renderedContentSignature = nil
        }
    }

    /// Retire only an unacknowledged root handoff while keeping the loader
    /// candidate owned by the successor intent.  A successor is constructed
    /// from the physically committed root, but its effective material policy
    /// must remain installed while its turf batches are being built.  Calling
    /// restoreCommittedRenderTransaction here would silently put the loader
    /// back on the old Q/P profile and then stage the successor's batches
    /// against the wrong policy.
    private func supersedePendingRenderTransaction() {
        if let pending = pendingRenderedCommit {
            _ = renderAdmissionState.reject(pending, attempt: renderAttemptSerial)
        }
        pendingRenderedCommit = nil
        pendingPresentation = nil
        pendingForestShadowPolicy = nil
        _ = coordinator?.commitPresented(resourceIDs: committedResourceIDs)
        // The shared loader may still hold the superseded candidate's
        // profile/material variants. Rewind that mutable authority to the
        // physically presented token before the successor installs its own
        // policy; otherwise a later async failure would restore stale pending
        // Q/P state instead of the last complete root's policy.
        restoreFieldTransaction(enabled: committedForestShadowConsumerEnabled,
                                ready: committedForestShadowFieldConsumerReady,
                                profile: committedForestShadowProfile)
        forestShadowLoaderOwnerToken = committedForestShadowPolicy?.token
        // The SwiftUI value may already contain the superseded unattached
        // root. Rewind that published surface before the successor reaches
        // its first await, so a nil-commit representable cannot attach it.
        restorePublishedRenderSnapshotToCommitted()
        restoreCommittedDecisionAndClock()
    }

    private func activeForestShadowResourceIDs(manifest: RangeBakedAssetManifest,
                                               profile: RangeForestShadowProfileBinding? = nil,
                                               enabled: Bool? = nil) -> [String] {
        // A disabled candidate must not inherit the previous loader's profile
        // as an implicit dependency.  The loader can retain a decoded alias
        // while a newer transaction is being built, but only an explicit
        // candidate profile (or the already-enabled committed loader policy)
        // is allowed to contribute to this transaction's lease/signature.
        if let enabled, !enabled { return [] }
        if let packed = profile?.packedResourceID {
            return [packed]
        }
        if loader?.forestShadowConsumerEnabled == true,
           let packed = loader?.forestShadowProfileBinding?.packedResourceID {
            return [packed]
        }
        guard loader?.forestShadowConsumerEnabled == true else { return [] }
        return manifest.lighting?.twinSun?.requiredFieldResourceIDs ?? []
    }

    /// Capability is evaluated before the planner receives a profile lease.
    /// Unsupported devices stay on the source-compatible path and therefore
    /// do not load an inactive Q/P field alias merely because the manifest
    /// advertises one.
    private func forestShadowRuntimeCanActivate() -> Bool {
        guard #available(iOS 27.0, *),
              MTLCreateSystemDefaultDevice()?.supportsFamily(.apple6) == true else {
            return false
        }
        return true
    }

    private func requestedForestShadowProfile(_ profileID: String) -> RangeForestShadowProfileBinding? {
        guard forestShadowRuntimeCanActivate() else { return nil }
        guard let profile = forestShadowProfiles[profileID], profile.isValid else { return nil }
        return profile
    }

    private func forestShadowMaterialPolicy(
        enabled: Bool,
        profile: RangeForestShadowProfileBinding?
    ) -> RangeEffectiveForestShadowMaterialPolicy {
        RangeEffectiveForestShadowMaterialPolicy(
            enabled: enabled,
            profileID: profile?.profileID,
            selectedPackedResourceID: profile?.packedResourceID,
            qualifiedMaterialIDs: profile?.materialIDs ?? [])
    }

    private func cachedQualifiedCatalogBinding(
        selection: RangeRoleScopedShadowSelection,
        manifest: RangeBakedAssetManifest,
        catalog: RangeSourceRoleQualificationCatalog,
        expectedSourceHash: String,
        expectedGraphFingerprint: String,
        expectedPolicyIdentity: String,
        sourceProof: RangeRoleScopedShadowSourceQualificationProof
    ) -> Bool {
        let key = QualifiedCatalogBindingCacheKey(
            manifestGeneration: manifestGeneration,
            descriptorRuntimeIdentity: selection.runtimeDescriptorIdentity,
            catalogResourceID: sourceProof.catalogResourceID,
            catalogSHA256: sourceProof.catalogSHA256,
            expectedSourceHash: expectedSourceHash,
            expectedGraphFingerprint: expectedGraphFingerprint,
            matchingBasePolicyIdentity: expectedPolicyIdentity)
        if let cached = qualifiedCatalogBindingCache[key] {
            return cached
        }
        let result = selection.matchesQualifiedCatalog(
            catalog,
            in: manifest,
            expectedSourceHash: expectedSourceHash,
            expectedGraphFingerprint: expectedGraphFingerprint,
            expectedPolicyIdentity: expectedPolicyIdentity)
        // A scene model may load several immutable package generations during
        // QA or a profile switch. Keep this cache bounded; descriptor tokens
        // still ensure a newly decoded graph cannot reuse an old truth value.
        if qualifiedCatalogBindingCache.count >= 16 {
            qualifiedCatalogBindingCache.removeAll(keepingCapacity: true)
        }
        qualifiedCatalogBindingCache[key] = result
        return result
    }
    /// This is the pre-materialization half of the atomic consumer decision.
    /// The loader uses it to rebuild variants with the overlay either enabled
    /// or disabled; `fieldConsumerReady` below then verifies that the enabled
    /// variants actually bound the field handles before the root is committed.
    private func fieldConsumerActivationCandidate(manifest: RangeBakedAssetManifest,
                                                  decision: RangeResidencyDecision,
                                                  snapshot: RangeResidencySnapshot,
                                                  profile: RangeForestShadowProfileBinding?,
                                                  qualificationVerified: Bool = true) -> Bool {
        let activeFieldIDs = Set(activeForestShadowResourceIDs(
            manifest: manifest,
            profile: profile,
            enabled: profile != nil))
        guard #available(iOS 27.0, *),
              MTLCreateSystemDefaultDevice()?.supportsFamily(.apple6) == true,
              snapshot.ready,
              (manifest.lighting?.sunIntensity ?? 0) > 0,
              !activeFieldIDs.isEmpty,
              activeFieldIDs.isSubset(of: snapshot.residentResourceIDs),
              activeFieldIDs.isSubset(of: decision.admittedResourceIDs),
              activeFieldIDs.allSatisfy({ loader?.isMaterialized(resourceID: $0) == true }),
              committedResourceIDs.isSubset(of: snapshot.residentResourceIDs) else {
            return false
        }
        if decision.selectionPolicyIdentity != nil {
            guard qualificationVerified else { return false }
            guard roleSelectionMatchesActualUsedSlotProof(
                manifest.roleScopedShadowSelection,
                manifest: manifest) else { return false }
        }
        if let twinSun = manifest.lighting?.twinSun {
            guard twinSun.isFieldReadyForAppleRuntime else { return false }
        } else {
            guard profile?.isValid == true else { return false }
        }
        return true
    }

    /// The twin-sun split is an atomic consumer decision.  Manifest validity
    /// and Apple6 support are only capability gates; field IDs must be in the
    /// current admitted/resident lease, decoded by the loader, and remain
    /// compatible with the prior committed lease while UIKit is handing off.
    private func fieldConsumerReady(manifest: RangeBakedAssetManifest,
                                   decision: RangeResidencyDecision,
                                   snapshot: RangeResidencySnapshot,
                                   profile: RangeForestShadowProfileBinding?,
                                   qualificationVerified: Bool = true) -> Bool {
        let activeFieldIDs = Set(activeForestShadowResourceIDs(
            manifest: manifest,
            profile: profile,
            enabled: profile != nil))
        guard snapshot.ready,
              (manifest.lighting?.sunIntensity ?? 0) > 0,
              !activeFieldIDs.isEmpty,
              activeFieldIDs.isSubset(of: snapshot.residentResourceIDs),
              activeFieldIDs.isSubset(of: decision.admittedResourceIDs),
              activeFieldIDs.allSatisfy({ loader?.isMaterialized(resourceID: $0) == true }),
              loader?.isForestShadowConsumerBound(resourceIDs: Array(activeFieldIDs)) == true,
              committedResourceIDs.isSubset(of: snapshot.residentResourceIDs) else {
            return false
        }
        if decision.selectionPolicyIdentity != nil {
            guard qualificationVerified else { return false }
            guard roleSelectionMatchesActualUsedSlotProof(
                manifest.roleScopedShadowSelection,
                manifest: manifest) else { return false }
        }
        if let twinSun = manifest.lighting?.twinSun {
            guard twinSun.isFieldReadyForAppleRuntime else { return false }
        } else {
            guard profile?.isValid == true else { return false }
        }
        // The producer must bind the field into an actual material consumer;
        // residency of an unreferenced texture is not a rendering proof.
        let boundFieldIDs = Set(manifest.materials.flatMap { material -> [String] in
            var ids = Array(material.mapResourceIDs.values)
            if let grassFieldID = material.grassField?.fieldResourceID { ids.append(grassFieldID) }
            if let floorField = material.floorField {
                ids.append(contentsOf: [floorField.microColorResourceID,
                                        floorField.microAOResourceID,
                                        floorField.heightResourceID,
                                        floorField.macroWorldPaletteResourceID,
                                        floorField.macroMowingToneResourceID])
                if let forestField = floorField.forestShadowFieldResourceID { ids.append(forestField) }
                if let forestMask = floorField.forestShadowMaskResourceID { ids.append(forestMask) }
                if let forestPacked = floorField.forestShadowPackedResourceID { ids.append(forestPacked) }
            }
            if let floorLive = material.floorLive {
                ids.append(contentsOf: floorLive.imageResourceIDs.values)
                if let forestField = floorLive.forestShadowFieldResourceID { ids.append(forestField) }
                if let forestMask = floorLive.forestShadowMaskResourceID { ids.append(forestMask) }
                if let forestPacked = floorLive.forestShadowPackedResourceID { ids.append(forestPacked) }
            }
            return ids
        })
        if loader?.forestShadowProfileBinding == nil {
            guard activeFieldIDs.isSubset(of: boundFieldIDs) else { return false }
        }
        return true
    }

    private func loadForestShadowProfilePolicies(root: URL) -> [String: RangeForestShadowProfileBinding] {
        let candidates = [
            root.appendingPathComponent("diagnostics/forest_shadow_field_runtime_overlay_v1.json"),
            root.appendingPathComponent("forest_shadow_field_runtime_overlay_v1.json")
        ]
        guard let url = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }),
              let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawBindings = object["profileBindings"] as? [String: [String: Any]],
              let rawCandidates = object["materialBindingCandidatesByProfile"] as? [String: [String: Any]] else {
            return [:]
        }
        var result: [String: RangeForestShadowProfileBinding] = [:]
        for (profileID, raw) in rawBindings {
            guard let packedID = raw["packedResourceID"] as? String,
                  let dimensions = raw["dimensions"] as? [Int], dimensions.count == 2,
                  let candidate = rawCandidates[profileID],
                  let materialIDs = candidate["materialIDs"] as? [String] else { continue }
            let patch = (candidate["floorLivePatch"] as? [String: Any]) ??
                (candidate["floorFieldPatch"] as? [String: Any])
            guard let bounds = patch?["forestShadowBoundsNativeXY"] as? [Double], bounds.count == 4 else { continue }
            let policy = RangeForestShadowProfileBinding(profileID: profileID,
                                                         packedResourceID: packedID,
                                                         boundsNativeXY: bounds,
                                                         dimensions: dimensions,
                                                         materialIDs: Set(materialIDs))
            if policy.isValid { result[profileID] = policy }
        }
        return result
    }

    /// Merge only the immutable packed receiver resources from the runtime
    /// overlay into the decoded manifest.  The overlay is a sidecar because
    /// the original input manifest is immutable provenance; the selected
    /// profile still reaches the value-style planner through an explicit
    /// additional required-resource set.
    private nonisolated static func addingForestShadowResources(to manifest: RangeBakedAssetManifest,
                                                               root: URL) throws -> RangeBakedAssetManifest {
        let candidates = [
            root.appendingPathComponent("diagnostics/forest_shadow_field_runtime_overlay_v1.json"),
            root.appendingPathComponent("forest_shadow_field_runtime_overlay_v1.json")
        ]
        guard let url = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }),
              let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let resourceMap = object["resources"] as? [String: Any] else {
            return manifest
        }
        let existing = Set(manifest.resources.map(\.id))
        var additions: [RangeBakedResource] = []
        for id in ["forest-receiver-shadow-quality-packed", "forest-receiver-shadow-performance-packed"]
            where !existing.contains(id) {
            guard let value = resourceMap[id] as? [String: Any],
                  let path = (value["kitRelativePath"] as? String) ?? (value["path"] as? String),
                  let sha256 = value["sha256"] as? String,
                  let width = value["width"] as? Int,
                  let height = value["height"] as? Int,
                  let channels = value["channels"] as? Int,
                  let bytes = value["estimatedDecodedBytes"] as? Int,
                  let format = value["format"] as? String else { continue }
            additions.append(RangeBakedResource(
                id: id,
                kind: .texture,
                path: path,
                sha256: sha256,
                residencyGroup: (value["residencyGroup"] as? String) ?? "forest-receiver-shadow-fields",
                estimatedDecodedBytes: Int64(bytes),
                width: width,
                height: height,
                mipLevels: (value["mipLevels"] as? Int) ?? 1,
                colorSpace: value["colorSpace"] as? String,
                semantic: value["semantic"] as? String,
                channels: channels,
                format: format))
        }
        guard !additions.isEmpty else { return manifest }
        return try RangeBakedAssetManifest(
            schemaVersion: manifest.schemaVersion,
            sceneID: manifest.sceneID,
            source: manifest.source,
            nativeToOPSCalibration: manifest.nativeToOPSCalibration,
            visualCoordinateSystem: manifest.visualCoordinateSystem,
            metersPerUnit: manifest.metersPerUnit,
            axisTransformApplied: manifest.axisTransformApplied,
            resources: manifest.resources + additions,
            materials: manifest.materials,
            prototypes: manifest.prototypes,
            cells: manifest.cells,
            globalCellIDs: manifest.globalCellIDs,
            profiles: manifest.profiles,
            cameraPresets: manifest.cameraPresets,
            anchorsOPS: manifest.anchorsOPS,
            physicsScenePath: manifest.physicsScenePath,
            attribution: manifest.attribution,
             lighting: manifest.lighting,
             roleScopedShadowSelection: manifest.roleScopedShadowSelection,
             wholeCandidateReconciliationV28: manifest.wholeCandidateReconciliationV28).validated()
    }

    /// Resolve the package URL on the main actor, then perform every manifest,
    /// physics, hash and terrain decode on the detached loader.  The model
    /// publishes only a complete immutable pair back to the main actor.
    private func loadBakedManifestOffMain() {
        manifestGeneration &+= 1
        qualifiedCatalogBindingCache.removeAll(keepingCapacity: true)
        forestShadowFieldConsumerReady = false
        let assetLocation: Native29DiagnosticAssetLocation
        do {
            assetLocation = try resolveNative29DiagnosticAssetLocation()
        } catch {
            assetStatus = Self.native29SourceBlockerStatus
            startupState = .failed(stage: .sourceVerification,
                                   message: "Native29 asset location rejected · \(error)")
            return
        }
#if DEBUG
        native29RangeLogger.debug("Native29 asset location selected \(assetLocation.identity, privacy: .public)")
        native29LoadingTrace.mark(phase: "asset-location-selected:\(assetLocation.mode.rawValue)")
#endif
        let packagePath = presentationMode == .diagnosticValidation
            ? "Native29Diagnostic/package"
            : "Native29/package"
        let root = assetLocation.assetsRoot.appendingPathComponent(packagePath, isDirectory: true)
        let rawCameraSkyRoot = assetLocation.rawCameraSkyRoot
        let generation = contextLoadGeneration &+ 1
        contextLoadGeneration = generation
        contextLoadTask?.cancel()
        contextPreparationTask?.cancel()
        contextLoadTask = Task { [weak self] in
            let result: Result<LoadedNative29Context, Error>
            if self?.presentationMode == .diagnosticValidation {
                #if DEBUG
                let contextLoadTrace = Native29LoadingTrace.shared.begin(phase: "context-load")
                let diagnostic = await Native29DiagnosticContext.loadOffMain(rootPath: root.path) { phase in
                    Native29LoadingTrace.shared.mark(phase: phase)
                }
                Native29LoadingTrace.shared.end(contextLoadTrace)
                #else
                let diagnostic = await Native29DiagnosticContext.loadOffMain(rootPath: root.path)
                #endif
                switch diagnostic {
                case .failure(let error):
                    result = .failure(error)
                case .success(let value):
#if DEBUG
                    let contextURL = rawCameraSkyRoot.appendingPathComponent(RangeSourceCameraSkyRawContext.contextFilename)
                    if FileManager.default.fileExists(atPath: contextURL.path) {
                        let rawCameraSkyTrace = Native29LoadingTrace.shared.begin(phase: "raw-camera-sky-load")
                        let raw = await RangeSourceCameraSkyRawContext.loadAuthenticatedOffMain(rootPath: rawCameraSkyRoot.path)
                        Native29LoadingTrace.shared.end(rawCameraSkyTrace)
                        switch raw {
                        case .success(let rawBinding):
                            result = .success(LoadedNative29Context(source: value.source,
                                                                     diagnostic: value,
                                                                     rawCameraSkyBinding: rawBinding))
                        case .failure(let error):
                            result = .failure(error)
                        }
                    } else {
                        result = .success(LoadedNative29Context(source: value.source,
                                                                 diagnostic: value,
                                                                 rawCameraSkyBinding: nil))
                    }
#else
                    result = .success(LoadedNative29Context(source: value.source,
                                                             diagnostic: value,
                                                             rawCameraSkyBinding: nil))
#endif
                }
            } else {
                let source = await Native29RangeSourceContext.loadOffMain(rootPath: root.path)
                result = source.map { LoadedNative29Context(source: $0, diagnostic: nil, rawCameraSkyBinding: nil) }
            }
            guard !Task.isCancelled, let self, self.contextLoadGeneration == generation else { return }
#if DEBUG
            if self.presentationMode == .diagnosticValidation {
                switch result {
                case .success:
                    native29RangeLogger.debug("diagnostic Native29 context load succeeded")
                case .failure:
                    native29RangeLogger.error("diagnostic Native29 context load failed")
                }
            }
#endif
            self.applyLoadedContext(result, root: root, generation: generation)
        }
    }

    private struct LoadedNative29Context: @unchecked Sendable {
        let source: Native29RangeSourceContext
        let diagnostic: Native29DiagnosticContext?
        let rawCameraSkyBinding: RangeAuthenticatedRawCameraSkyBinding?
    }

    private struct PreparedNative29Manifest: @unchecked Sendable {
        let manifest: RangeBakedAssetManifest
        let planner: RangeResidencyPlanner
        let effectiveResourceCosts: RangeEffectiveResourceCostMap
        let contentSignatures: PreparedContentSignatures
        let sourceAdmissionIssue: String?
        let rawCameraSkyBinding: RangeAuthenticatedRawCameraSkyBinding?
    }

    private func applyLoadedContext(_ result: Result<LoadedNative29Context, Error>, root: URL, generation: UInt64) {
        forestShadowFieldConsumerReady = false
        do {
            let loaded = try result.get()
            let context = loaded.source
            // Context decoding already happened off-main. Composition,
            // revalidation and planner construction are pure value work and
            // must not run inside the MainActor publication path (especially
            // for the 128 MB manifest).
            contextPreparationTask = Task.detached(priority: .userInitiated) { [weak self] in
                do {
                    guard !Task.isCancelled else { return }
                    // Qualify the exact authenticated source manifest before
                    // any DEBUG-only forest/camera overlays add resources.
                    // Those overlays are independently validated below and
                    // must not be mistaken for source-proof input.
                    let qualifiedBaseManifest: RangeBakedAssetManifest
                    let profileQualificationIdentity: String?
                    if let diagnostic = loaded.diagnostic {
#if DEBUG
                        let qualificationResult: (RangeBakedAssetManifest, String?) = try Native29LoadingTrace.shared.withSpan("context-profile-qualification") {
                            let qualification = try Native29DiagnosticProfileQualification.derive(
                                manifest: diagnostic.source.visualManifest,
                                context: diagnostic,
                                rootURL: root)
                            return (try qualification.applying(to: diagnostic.source.visualManifest), qualification.identity)
                        }
                        qualifiedBaseManifest = qualificationResult.0
                        profileQualificationIdentity = qualificationResult.1
#else
                        let qualification = try Native29DiagnosticProfileQualification.derive(
                            manifest: diagnostic.source.visualManifest,
                            context: diagnostic,
                            rootURL: root)
                        qualifiedBaseManifest = try qualification.applying(to: diagnostic.source.visualManifest)
                        profileQualificationIdentity = qualification.identity
#endif
                    } else {
                        qualifiedBaseManifest = context.visualManifest
                        profileQualificationIdentity = nil
                    }
                    let baseManifest: RangeBakedAssetManifest
#if DEBUG
                    baseManifest = try Native29LoadingTrace.shared.withSpan("context-forest-shadow-composition") {
                        try Self.addingForestShadowResources(to: qualifiedBaseManifest, root: root)
                    }
#else
                    baseManifest = try Self.addingForestShadowResources(to: qualifiedBaseManifest, root: root)
#endif
                    let manifest: RangeBakedAssetManifest
#if DEBUG
                    if let rawCameraSky = loaded.rawCameraSkyBinding {
                        manifest = try RangeSourceCameraSkyRawManifest.derivedManifest(
                            from: baseManifest,
                            program: rawCameraSky.context.program,
                            sourcePath: "\(RangeSourceCameraSkyRawContext.namespace)/\(RangeSourceCameraSkyRawContext.sourceFilename)",
                            estimatedDecodedBytes: rawCameraSky.context.estimatedDecodedBytes)
                    } else {
                        manifest = baseManifest
                    }
#else
                    manifest = baseManifest
#endif
                    guard !Task.isCancelled else { return }
                    let composedManifest: RangeBakedAssetManifest
#if DEBUG
                    composedManifest = try Native29LoadingTrace.shared.withSpan("context-camera-composition") {
                        try RangeNativeCameraComposition
                            .applying(native: context.sceneManifest, to: manifest)
                            .validated()
                    }
#else
                    composedManifest = try RangeNativeCameraComposition
                        .applying(native: context.sceneManifest, to: manifest)
                        .validated()
#endif
                    // The diagnostic permit authenticates source bytes and
                    // their material/texture closure, but the sealed legacy
                    // rows intentionally carry no P/B profile IDs. Derive a
                    // source-bound compatibility overlay only after the
                    // original context has passed its strict permit checks.
                    // Production keeps the immutable manifest and all
                    // appearance-admission gates unchanged.
                    let effectiveManifest: RangeBakedAssetManifest
#if DEBUG
                    effectiveManifest = try Native29LoadingTrace.shared.withSpan("context-source-world-composition") {
                        try Native29SourceWorldIlluminationComposition.applying(
                            to: composedManifest,
                            context: loaded.diagnostic)
                    }
#else
                    effectiveManifest = composedManifest
#endif
                    guard !Task.isCancelled else { return }
                    // Derive checked native EXR logical floors from the same
                    // authenticated bytes/header policy used by the loader.
                    // This is sequential header inspection only: no pixel
                    // decompression and no mutation of signed estimates.
                    let effectiveResourceCosts: RangeEffectiveResourceCostMap
#if DEBUG
                    let effectiveCostsTrace = Native29LoadingTrace.shared.begin(phase: "context-effective-costs")
                    do {
                        effectiveResourceCosts = try await RangeEffectiveResourceCostMap.prepare(
                            manifest: effectiveManifest,
                            rootURL: root,
                            rawCameraSkyBinding: loaded.rawCameraSkyBinding,
                            diagnosticPermit: loaded.diagnostic?.permit)
                        Native29LoadingTrace.shared.end(effectiveCostsTrace)
                    } catch {
                        Native29LoadingTrace.shared.end(effectiveCostsTrace)
                        throw error
                    }
#else
                    effectiveResourceCosts = try await RangeEffectiveResourceCostMap.prepare(
                        manifest: effectiveManifest,
                        rootURL: root,
                        rawCameraSkyBinding: loaded.rawCameraSkyBinding,
                        diagnosticPermit: loaded.diagnostic?.permit)
#endif
                    guard !Task.isCancelled else { return }
                    let planner: RangeResidencyPlanner
#if DEBUG
                    planner = try Native29LoadingTrace.shared.withSpan("context-planner-construction") {
                        try RangeResidencyPlanner(
                            assets: effectiveManifest,
                            profileQualificationIdentity: profileQualificationIdentity,
                            permittedResourceIDs: loaded.diagnostic.map { Set($0.permit.runtimeResourceIDs) },
                            effectiveResourceCosts: effectiveResourceCosts)
                    }
#else
                    planner = try RangeResidencyPlanner(
                        assets: effectiveManifest,
                        profileQualificationIdentity: profileQualificationIdentity,
                        permittedResourceIDs: loaded.diagnostic.map { Set($0.permit.runtimeResourceIDs) },
                        effectiveResourceCosts: effectiveResourceCosts)
#endif
                    guard !Task.isCancelled else { return }
                    let contentSignatures = Self.makeContentSignatures(
                        effectiveManifest,
                        verifiedChildPartitionSelection: false)
                    guard !Task.isCancelled else { return }
                    let nonFinalCount: Int
#if DEBUG
                    nonFinalCount = Native29LoadingTrace.shared.withSpan("context-admission-policy") {
                        effectiveManifest.resources.reduce(into: 0) { count, resource in
                            if Task.isCancelled || resource.kind != .turfSpatialStream { return }
                            guard let stream = resource.turfSpatial else { count += 1; return }
                            if !stream.isFinalRuntimeLoadable { count += 1 }
                        }
                    }
#else
                    nonFinalCount = effectiveManifest.resources.reduce(into: 0) { count, resource in
                        if Task.isCancelled || resource.kind != .turfSpatialStream { return }
                        guard let stream = resource.turfSpatial else { count += 1; return }
                        if !stream.isFinalRuntimeLoadable { count += 1 }
                    }
#endif
                    guard !Task.isCancelled else { return }
                    let globalCandidateAdmission = effectiveManifest.wholeCandidateReconciliationV28?.isProductionRuntimeAdmitted == true
                    var admissionIssues: [String] = []
                    if !globalCandidateAdmission {
                        admissionIssues.append("wholeCandidateReconciliationV28.appearanceConformanceAdmitted is not true")
                    }
                    if nonFinalCount > 0 {
                        admissionIssues.append("\(nonFinalCount) turf streams are not final runtime-loadable")
                    }
                    let issue = admissionIssues.isEmpty
                        ? nil
                        : "source admission blocked: \(admissionIssues.joined(separator: "; "))"
                    let prepared = PreparedNative29Manifest(manifest: effectiveManifest,
                                                             planner: planner,
                                                             effectiveResourceCosts: effectiveResourceCosts,
                                                             contentSignatures: contentSignatures,
                                                             sourceAdmissionIssue: issue,
                                                             rawCameraSkyBinding: loaded.rawCameraSkyBinding)
                    guard !Task.isCancelled, let owner = self else { return }
                    await MainActor.run {
                        guard !Task.isCancelled, owner.contextLoadGeneration == generation else { return }
                        owner.contextPreparationTask = nil
                        owner.publishLoadedContext(context: context, diagnostic: loaded.diagnostic, root: root, prepared: prepared)
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    await MainActor.run { [weak self] in
                        guard !Task.isCancelled, let self, self.contextLoadGeneration == generation else { return }
                        self.contextPreparationTask = nil
                        self.failLoadedContext(error)
                    }
                }
            }
        } catch {
            failLoadedContext(error)
        }
    }

    private func publishLoadedContext(context: Native29RangeSourceContext,
                                      diagnostic: Native29DiagnosticContext?,
                                      root: URL,
                                      prepared: PreparedNative29Manifest) {
#if DEBUG
        let contextPublishTrace = native29LoadingTrace.begin(phase: "context-publish")
        defer { native29LoadingTrace.end(contextPublishTrace) }
#endif
        let resolvedTarget: RangeTarget?
        do {
            // Resolve current user intent before publishing the context or
            // making its first residency request. The UI's later readiness
            // callback must not be required to replace a procedural target ID.
            resolvedTarget = try RangeTargetResolution.resolve(prior: target, in: context.sceneManifest.targets)
                ?? context.sceneManifest.targets.first
        } catch {
            failLoadedContext(error)
            return
        }
        if pairedContext?.identity != context.identity {
            // A package replacement is a mode boundary. Do not let a
            // shot/cache/root acknowledged under the old visual/physics
            // pair survive into the new one.
#if DEBUG && targetEnvironment(simulator)
            resetNative29CameraAckWitness()
#endif
            pendingRenderedCommit = nil
            pendingPresentation = nil
            committedSceneRoot = nil
            committedSceneGeneration = 0
            committedResourceIDs = []
            committedInstanceBatches = []
            committedDecision = nil
            committedDecisionIdentity = nil
            bakedSceneRoot = nil
            bakedSceneGeneration = 0
            instanceBatches = []
            residentResourceIDs = []
        }
        native29InitialAdmissionFailed = false
        pairedContext = context
        pairedContextIdentity = context.identity
        diagnosticContext = diagnostic
        bundleRoot = root
        // Candidate-QA is intentionally not a production launch mode. The
        // validation mode is separately typed and can only be installed
        // with the exact off-main diagnostic permit.
        // Keeping the admission mode fixed here prevents a command-line
        // diagnostic switch from clearing the global source gate,
        // requesting normal residency, or promoting Native HUD/geometry.
        turfAdmissionMode = diagnostic != nil ? .diagnosticValidation : .production
        let effectiveManifest = prepared.manifest
        sceneManifest = context.sceneManifest
        if let resolvedTarget { target = resolvedTarget }
        elapsedSeconds = 0
        replayClock.reset()
        bakedManifest = effectiveManifest
        publishContentSignatures(prepared.contentSignatures)
        loader = RangeBundleAssetLoader(
            root: root,
            manifest: effectiveManifest,
            effectiveResourceCosts: prepared.effectiveResourceCosts,
            rawCameraSkyBinding: diagnostic != nil ? prepared.rawCameraSkyBinding : nil)
        loader?.setNative29DiagnosticPermit(diagnostic?.permit)
#if DEBUG
        if let diagnostic,
           let sourceDefaultAuthority = try? Native29SourceDefaultDiagnosticAuthority.prepare(
               manifest: effectiveManifest,
               source: diagnostic.source,
               permit: diagnostic.permit) {
            loader?.setNative29SourceDefaultDiagnosticAuthority(sourceDefaultAuthority)
        }
#endif
        forestShadowProfiles = loadForestShadowProfilePolicies(root: root)
        if forestShadowRuntimeCanActivate(), let profile = forestShadowProfiles[qualityID] {
            try? loader?.setForestShadowProfile(profile)
        }
        invalidateLoadedTemplateCache()
        coordinator = RangeResidencyCoordinator(loader: loader!, admissionMode: turfAdmissionMode)
#if DEBUG
        coordinator?.debugPhaseObserver = { [weak self] phase in
            self?.native29LoadingTrace.mark(phase: phase)
        }
#endif
        planner = prepared.planner
        if let issue = prepared.sourceAdmissionIssue {
            sourceAdmissionBlockedReason = issue
            if diagnostic == nil {
                native29InitialAdmissionFailed = true
                assetStatus = "Native29 visual package unavailable · \(issue)"
                startupState = .failed(stage: .sourceVerification, message: issue)
                return
            }
            assetStatus = "BLENDER VALIDATION · 33 approvals pending · source closure verified"
        }
        if diagnostic == nil {
            sourceAdmissionBlockedReason = nil
            assetStatus = "Native29 package ready · \(effectiveManifest.prototypes.count) prototypes · \(effectiveManifest.cells.count) cells"
        }
        startupState = .sourceVerified
        requestResidency()
    }

    private func failLoadedContext(_ error: Error) {
#if DEBUG
        native29LoadingTrace.mark(phase: "context-load-failure")
        if presentationMode == .diagnosticValidation {
            native29RangeLogger.error("diagnostic Native29 context publication failed")
        }
#endif
        native29InitialAdmissionFailed = true
        sourceAdmissionBlockedReason = Self.sourceContextErrorMessage(error)
        pairedContext = nil
        pairedContextIdentity = nil
        diagnosticContext = nil
        bakedManifest = nil
        bakedSceneRoot = nil
        loader = nil
        coordinator = nil
        planner = nil
        forestShadowProfiles = [:]
        startupState = .failed(stage: .sourceVerification,
                               message: Self.sourceContextErrorMessage(error))
        assetStatus = "Native29 visual package unavailable · \(Self.sourceContextErrorMessage(error))"
    }

    private static func sourceContextErrorMessage(_ error: Error) -> String {
        guard let contextError = error as? Native29RangeSourceContextError else {
            return String(describing: error)
        }
        switch contextError {
        case Native29RangeSourceContextError.missingRoot,
             Native29RangeSourceContextError.missingManifest:
            return native29SourceBlockerStatus
        case let Native29RangeSourceContextError.missingPhysics(path):
            return "corrected source package required · missing physics (\(path))"
        case let Native29RangeSourceContextError.manifestHashMismatch(expected, actual):
            return "paired visual manifest hash mismatch · expected \(expected.prefix(12)) got \(actual.prefix(12))"
        case let Native29RangeSourceContextError.physicsHashMismatch(expected, actual):
            return "paired physics hash mismatch · expected \(expected.prefix(12)) got \(actual.prefix(12))"
        case let Native29RangeSourceContextError.invalidManifest(message):
            return "paired visual manifest rejected · \(message)"
        case let Native29RangeSourceContextError.invalidPhysics(message):
            return "paired Native29 physics rejected · \(message)"
        case let Native29RangeSourceContextError.sourceIdentityMismatch(message):
            return "paired source identity rejected · \(message)"
        }
    }

    /// The current immutable v58 handoff is intentionally not bundled: its
    /// nine source-final point streams are absent and its green-edge sparse
    /// rows are not appearance-conformance admitted. Keep this exact reason
    /// visible when the quarantined package path is absent so the paired
    /// legacy Range fallback is distinguishable from a generic loading error.
    private static let native29SourceBlockerStatus =
        "Native29 visual package unavailable · corrected source package required · 9 declared turf point streams absent (1,682,134,447 B); 32 green-edge sparse rows are not appearance-conformance admitted"

    private func requestResidency(
        nowSeconds: Double? = nil,
        forceDisabledForestShadow: Bool = false,
        trigger: RangeResidencyRequestGate.Trigger = .explicit
    ) {
        guard presentationMode == .diagnosticValidation
            ? diagnosticContext != nil
            : sourceAdmissionBlockedReason == nil else { return }
        // This must remain the first request-policy mutation. In particular,
        // a periodic refresh that is already owned must not advance the clock,
        // trajectory serial, startup state, or task cancellation path.
        guard !residencyRequestGate.shouldCoalesce(trigger) else { return }
        if trigger == .explicit {
            // An explicit camera/target/profile/viewport intent supersedes the
            // old owner immediately, even if synchronous preparation below
            // later rejects the new request.
            residencyTask?.cancel()
            residencyRequestGate.cancel()
            pendingResidencyHandoff = nil
        }
        guard let manifest = bakedManifest, let coordinator, let planner, let viewport else { return }
        let requestWallSeconds = nowSeconds ?? Date().timeIntervalSinceReferenceDate
        // Keep the existing trajectory fence ahead of all failable sample and
        // policy preparation. The new gate ticket is intentionally acquired
        // later, but an old continuation must already fail its serial check if
        // an explicit replacement cannot produce a task.
        if requestWallSeconds.isFinite { replayClock.markRequest(at: requestWallSeconds) }
        trajectoryLease.beginResidencyRequest()
        let intentSerial = trajectoryLease.residencySerial
        let requestEpoch = trajectoryLease.epoch
        let requestedCameraID = cameraID
        let requestedTarget = target
        let requestedTargetID = requestedTarget.id
        let requestedViewport = viewport
        let simulationCamera: RangeSimulationCamera
        switch requestedCameraID {
        case "camera.follow": simulationCamera = .followBall
        case "camera.hole": simulationCamera = .hole
        case "camera.overhead": simulationCamera = .overhead
        case "camera.landing": simulationCamera = .landing
        case "camera.green": simulationCamera = .green
        case "camera.tee": simulationCamera = .tee
        default:
            residencyStatus = "Unknown camera mode: \(requestedCameraID)"
            return
        }
        let sampleCacheKey = cacheKey(cameraID: requestedCameraID,
                                      targetID: requestedTargetID,
                                      viewport: requestedViewport,
                                      teeViewpoint: teeViewpoint)
        let cachedSamples = cachedCameraSamples[sampleCacheKey]
        let preparationRequest = RangeCameraSamplePreparationRequest(
            playback: playback,
            target: requestedTarget,
            scene: sceneManifest,
            assets: manifest,
            camera: simulationCamera,
            viewport: requestedViewport,
            cacheKey: sampleCacheKey,
            contextLoadGeneration: contextLoadGeneration,
            manifestGeneration: manifestGeneration,
            trajectoryEpoch: requestEpoch,
            residencySerial: intentSerial,
            requestElapsedSeconds: elapsedSeconds,
            teeViewpoint: teeViewpoint)
        let profile = manifest.profiles.first(where: { $0.id == qualityID })?.id ?? "balanced"
        let disableForestShadow = forceDisabledForestShadow || self.forceConservativeForestShadowUntilCommit
        let requestedForestShadowProfile = disableForestShadow ? nil : self.requestedForestShadowProfile(profile)
        // A disabled/conservative qualification path must remove the
        // optimized descriptor from the planner entirely. This makes the
        // original Source parent closure authoritative and prevents a
        // failed catalog from reusing child self-claims.
        let requestedRoleScopedSelection = disableForestShadow
            ? nil
            : manifest.roleScopedShadowSelection
        // The captured value is the guarded form of the historical
        // roleScopedShadowSelection: bakedManifest?.roleScopedShadowSelection
        // and roleScopedShadowSelection: manifest.roleScopedShadowSelection
        // callsites; disabled qualification intentionally captures nil.
        let requestedForestShadowPolicy = self.forestShadowMaterialPolicy(
            enabled: requestedForestShadowProfile != nil,
            profile: requestedForestShadowProfile)
        // Candidate fixed-fan admission is part of this residency token.
        // Reconcile and post-load replan must use the same captured mode;
        // otherwise the applied decision can drop the candidate hero that
        // the lease was built to load.
        let allowCandidateFixedFan = turfAdmissionMode == .candidateQA
        let requestedResidentResourceIDs = residentResourceIDs
        let triggerLabel = trigger == .periodic ? "periodic" : "explicit"
        // Acquire the owner before cache-miss preparation. This prevents a
        // periodic refresh from replacing an explicit request while its
        // immutable sample values are being constructed off-main.
        let requestTicket = residencyRequestGate.begin()
        startupState = .planning(profileID: profile, requestSerial: intentSerial)
        residencyStatus = startupState.statusMessage
        residencyTask = Task { [weak self, coordinator] in
                guard let self else { return }
                defer {
                    // A stale task can finish after an explicit replacement;
                    // only the matching ticket may clear the current handle.
                    if self.residencyRequestGate.finish(requestTicket) {
                        self.residencyTask = nil
                    }
                }
                var qualificationResourceID: String?
                do {
                    let samples: [RangeCameraSample]
                    if let cachedSamples {
                        samples = cachedSamples
                    } else {
#if DEBUG
                        let samplePreparationTrace = self.native29LoadingTrace.begin(
                            phase: "camera-sample-preparation:\(requestedCameraID):epoch\(requestEpoch):serial\(intentSerial):\(triggerLabel)")
                        defer { self.native29LoadingTrace.end(samplePreparationTrace) }
#endif
                        let prepared = try await RangeCameraSamplePreparationWorker.prepareOffMain(preparationRequest)
                        guard self.acceptsResidencyRequest(epoch: requestEpoch, serial: intentSerial),
                              self.residencyRequestGate.isCurrent(requestTicket),
                              self.contextLoadGeneration == preparationRequest.contextLoadGeneration,
                              self.manifestGeneration == preparationRequest.manifestGeneration,
                              prepared.identity == preparationRequest.identity else { return }
                        guard self.cacheKey(cameraID: requestedCameraID,
                                            targetID: requestedTargetID,
                                            viewport: requestedViewport) == sampleCacheKey else { return }
                        let currentPreparationIdentity = RangeCameraSamplePreparationIdentity(
                            cacheKey: self.cacheKey(cameraID: requestedCameraID,
                                                    targetID: requestedTargetID,
                                                    viewport: requestedViewport,
                                                    teeViewpoint: teeViewpoint),
                            contextLoadGeneration: self.contextLoadGeneration,
                            manifestGeneration: self.manifestGeneration,
                            trajectoryEpoch: self.trajectoryLease.epoch,
                            residencySerial: self.trajectoryLease.residencySerial,
                            teeViewpoint: teeViewpoint)
                        guard RangeCameraSamplePreparationAdmission.commit(
                            prepared,
                            into: &self.cachedCameraSamples,
                            key: sampleCacheKey,
                            currentIdentity: currentPreparationIdentity,
                            gate: self.residencyRequestGate,
                            ticket: requestTicket) else { return }
                        samples = prepared.samples
                    }
                    guard !samples.isEmpty,
                          self.acceptsResidencyRequest(epoch: requestEpoch, serial: intentSerial),
                          self.residencyRequestGate.isCurrent(requestTicket),
                          self.contextLoadGeneration == preparationRequest.contextLoadGeneration,
                          self.manifestGeneration == preparationRequest.manifestGeneration,
                          self.cacheKey(cameraID: requestedCameraID,
                                        targetID: requestedTargetID,
                                        viewport: requestedViewport) == sampleCacheKey else { return }
                    let currentTime = min(preparationRequest.requestElapsedSeconds, samples.last?.timeSeconds ?? preparationRequest.requestElapsedSeconds)
                    var planningRequest = RangeResidencyPlanningRequest(
                        planner: planner,
                        samples: samples,
                        currentTimeSeconds: currentTime,
                        profileID: profile,
                        residentResourceIDs: requestedResidentResourceIDs,
                        nowSeconds: Date().timeIntervalSince1970,
                        allowCandidateFixedFan: allowCandidateFixedFan,
                        additionalRequiredResourceIDs: requestedForestShadowProfile.map { Set([$0.packedResourceID]) } ?? [],
                        forestShadowPolicy: requestedForestShadowPolicy,
                        roleScopedShadowSelection: requestedRoleScopedSelection,
                        usesVerifiedChildPartitions: false)
#if DEBUG && targetEnvironment(simulator)
                    planningRequest.plannerMemoWitnessEnabled = native29PlannerMemoWitnessEnabled
                    self.native29LoadingTrace.recordPlannerRequestShape(
                        phase: "residency-plan-initial-intent",
                        cameraID: requestedCameraID,
                        requestEpoch: requestEpoch,
                        intentSerial: intentSerial,
                        currentTimeSeconds: planningRequest.currentTimeSeconds,
                        nowSeconds: planningRequest.nowSeconds,
                        sampleCount: planningRequest.samples.count,
                        prefetchSampleCount: nil,
                        residentResourceCount: planningRequest.residentResourceIDs.count,
                        roleDescriptorPresent: planningRequest.roleScopedShadowSelection != nil,
                        roleProofPresent: planningRequest.roleScopedShadowSelection?.roleProof != nil,
                        roleProofVerified: false,
                        usesVerifiedChildPartitions: planningRequest.usesVerifiedChildPartitions,
                        forestShadowEnabled: planningRequest.forestShadowPolicy?.enabled ?? false,
                        qualifiedForestMaterialCount: planningRequest.forestShadowPolicy?.qualifiedMaterialIDs.count ?? 0)
#endif
                    #if DEBUG
                    let planned: RangeResidencyPlanningResult
                    do {
                        let planningTrace = self.native29LoadingTrace.begin(
                            phase: "residency-plan-initial:\(requestedCameraID):epoch\(requestEpoch):serial\(intentSerial):\(triggerLabel)")
                        defer { self.native29LoadingTrace.end(planningTrace) }
                        planned = try await RangeResidencyPlanningWorker.planOffMain(planningRequest)
                    }
                    #else
                    let planned = try await RangeResidencyPlanningWorker.planOffMain(planningRequest)
                    #endif
                    guard self.acceptsResidencyRequest(epoch: requestEpoch, serial: intentSerial),
                          self.residencyRequestGate.isCurrent(requestTicket) else { return }
#if DEBUG && targetEnvironment(simulator)
                    if let plannerMemoWitness = planned.plannerMemoWitness {
                        self.native29LoadingTrace.recordPlannerMemoWitness(
                            phase: "residency-plan-initial",
                            cameraID: requestedCameraID,
                            requestEpoch: requestEpoch,
                            intentSerial: intentSerial,
                            witness: plannerMemoWitness)
                    }
#endif
                    let planner = planned.planner
                    let decision = planned.decision
                    // A coordinator load failure for this immutable catalog is a
                    // qualification failure, not a generic residency outage. Keep
                    // this ID tied to the exact optimized decision so unrelated
                    // model/lighting failures still restore the committed snapshot.
                    qualificationResourceID = decision.selectionPolicyIdentity != nil
                        ? requestedRoleScopedSelection?.sourceQualificationProof?.catalogResourceID
                        : nil
                    self.planner = planner
                    self.pendingResidencyDecision = decision
                    self.pendingResidencyDecisionIdentity = sampleCacheKey
                    // The planner still receives the requested current time so its
                    // lookahead can start loading the destination. The staged camera
                    // sample is admitted only after the current visible lease and
                    // bounded next-step lease are resident; far-ahead preloads remain
                    // opportunistic warm cache.
                    let admittedTime: Double
                    if requestedCameraID == "camera.landing" {
                        let leaseClampedTime = decision.movementLeaseReady
                            ? min(currentTime, decision.admittedThroughTimeSeconds)
                            : currentTime
                        admittedTime = RangeLandingResidencyGate.admittedTime(
                            currentTime: leaseClampedTime,
                            transitionStart: self.landingTransitionStartSeconds(),
                            lastAdmittedTime: self.lastAdmittedLandingTime,
                            admittedThroughTime: decision.admittedThroughTimeSeconds,
                            movementLeaseReady: decision.movementLeaseReady)
                    } else if requestedCameraID == "camera.follow" {
                        // Follow has no Tee destination cut. Keep the staged root at
                        // the last admitted logical timestamp while its bounded path
                        // lease loads; the replay clock freezes at that same pose.
                        admittedTime = RangeFollowResidencyGate.admittedTime(
                            currentTime: currentTime,
                            admittedThroughTime: decision.admittedThroughTimeSeconds,
                            movementLeaseReady: decision.movementLeaseReady,
                            lastAdmittedTime: self.lastAdmittedFollowTime)
                    } else {
                        // Tee/Hole/Overhead/Green keep their ordinary current-time
                        // staging. The protected movement lease is a Follow-only
                        // timestamp clamp; applying it to a static camera cut would
                        // incorrectly pin that camera to Follow's previous zero.
                        admittedTime = currentTime
                    }
                    let renderSample = samples.min { abs($0.timeSeconds - admittedTime) < abs($1.timeSeconds - admittedTime) }
                    self.startupState = .resourceLoading(requestSerial: intentSerial)
                    self.residencyStatus = "\(simulationCamera.rawValue) · \(decision.requiredResourceIDs.count) visible + \(decision.admissionResourceIDs.count) admitted / \(decision.preloadResourceIDs.count) preload"
                    #if DEBUG
                    let initialSnapshot: RangeResidencySnapshot
                    do {
                        let reconcileTrace = self.native29LoadingTrace.begin(phase: "residency-reconcile-initial")
                        defer { self.native29LoadingTrace.end(reconcileTrace) }
                        initialSnapshot = try await coordinator.reconcile(decision)
                    }
                    var snapshot = initialSnapshot
                    #else
                    var snapshot = try await coordinator.reconcile(decision)
                    #endif
                    guard self.acceptsResidencyRequest(epoch: requestEpoch, serial: intentSerial),
                          self.residencyRequestGate.isCurrent(requestTicket) else { return }
                    // The coordinator rejects stale waits, and this second
                    // guard protects the UI if a completed task is delivered
                    // after a newer snapshot has already published its root.
                    guard snapshot.generation >= self.latestAppliedResidencyGeneration else { return }
                    self.latestAppliedResidencyGeneration = snapshot.generation
                    // Do this guard before any loader/material/readiness
                    // mutation. A request can become stale while reconcile
                    // awaits I/O; an old continuation must not briefly
                    // disable or replace the field policy owned by a newer
                    // token.
                    guard self.acceptsResidencyRequest(epoch: requestEpoch, serial: intentSerial),
                          self.residencyRequestGate.isCurrent(requestTicket) else { return }
                    if self.residentResourceIDs != snapshot.residentResourceIDs {
                        self.residentResourceIDs = snapshot.residentResourceIDs
                        // A completed lease may drop a resource that backed a
                        // detached template. Evict those templates before
                        // the next render transaction can reuse them.
                        self.pruneLoadedTemplateCache()
                    }
                    // Re-publish the lease after I/O has completed. The
                    // pre-await decision can only describe the resident set
                    // that existed when the request started; using it for
                    // the tick gate made a stable 60 Hz path wait for every
                    // next 30 Hz request even though its protected window
                    // had already loaded.
                    // Reconciled roleScopedShadowSelection: manifest.roleScopedShadowSelection
                    // remains the geometry descriptor when qualification is active.
                    // Replanning is still expensive after I/O has changed the
                    // resident set, so keep the mutable planner inside the same
                    // detached worker boundary as the initial decision.
                    var appliedPlanningRequest = RangeResidencyPlanningRequest(
                        planner: self.planner ?? planner,
                        samples: samples,
                        currentTimeSeconds: currentTime,
                        profileID: profile,
                        residentResourceIDs: snapshot.residentResourceIDs,
                        nowSeconds: Date().timeIntervalSince1970,
                        allowCandidateFixedFan: allowCandidateFixedFan,
                        additionalRequiredResourceIDs: requestedForestShadowProfile.map { Set([$0.packedResourceID]) } ?? [],
                        forestShadowPolicy: requestedForestShadowPolicy,
                        roleScopedShadowSelection: requestedRoleScopedSelection,
                        usesVerifiedChildPartitions: false)
#if DEBUG && targetEnvironment(simulator)
                    appliedPlanningRequest.plannerMemoWitnessEnabled = native29PlannerMemoWitnessEnabled
                    self.native29LoadingTrace.recordPlannerRequestShape(
                        phase: "residency-plan-applied-intent",
                        cameraID: requestedCameraID,
                        requestEpoch: requestEpoch,
                        intentSerial: intentSerial,
                        currentTimeSeconds: appliedPlanningRequest.currentTimeSeconds,
                        nowSeconds: appliedPlanningRequest.nowSeconds,
                        sampleCount: appliedPlanningRequest.samples.count,
                        prefetchSampleCount: nil,
                        residentResourceCount: appliedPlanningRequest.residentResourceIDs.count,
                        roleDescriptorPresent: appliedPlanningRequest.roleScopedShadowSelection != nil,
                        roleProofPresent: appliedPlanningRequest.roleScopedShadowSelection?.roleProof != nil,
                        roleProofVerified: false,
                        usesVerifiedChildPartitions: appliedPlanningRequest.usesVerifiedChildPartitions,
                        forestShadowEnabled: appliedPlanningRequest.forestShadowPolicy?.enabled ?? false,
                        qualifiedForestMaterialCount: appliedPlanningRequest.forestShadowPolicy?.qualifiedMaterialIDs.count ?? 0)
#endif
                    #if DEBUG
                    let appliedPlanned: RangeResidencyPlanningResult
                    do {
                        let planningTrace = self.native29LoadingTrace.begin(phase: "residency-plan-applied")
                        defer { self.native29LoadingTrace.end(planningTrace) }
                        appliedPlanned = try await RangeResidencyPlanningWorker.planOffMain(appliedPlanningRequest)
                    }
                    #else
                    let appliedPlanned = try await RangeResidencyPlanningWorker.planOffMain(appliedPlanningRequest)
                    #endif
                    guard self.acceptsResidencyRequest(epoch: requestEpoch, serial: intentSerial),
                          self.residencyRequestGate.isCurrent(requestTicket) else { return }
#if DEBUG && targetEnvironment(simulator)
                    if let plannerMemoWitness = appliedPlanned.plannerMemoWitness {
                        self.native29LoadingTrace.recordPlannerMemoWitness(
                            phase: "residency-plan-applied",
                            cameraID: requestedCameraID,
                            requestEpoch: requestEpoch,
                            intentSerial: intentSerial,
                            witness: plannerMemoWitness)
                    }
#endif
                    var appliedPlanner = appliedPlanned.planner
                    var appliedDecision = appliedPlanned.decision
                    // reconciled roleScopedShadowSelection: manifest.roleScopedShadowSelection
                    // The post-reconcile decision is the geometry authority
                    // for assembly. It may admit a different LOD/map closure
                    // after the resident snapshot changes, so require every
                    // applied resource to remain inside BOTH the protected
                    // lease reconciled for this pass and the actual resident
                    // set. If either set changed, perform one bounded fenced
                    // reconcile of the applied closure before touching the
                    // old root/clock/lease. Never skip an unresident selected
                    // object merely to make assembly appear successful.
                    let appliedAdmittedResourceIDs = appliedDecision.admittedResourceIDs
                    let protectedAdmittedResourceIDs = snapshot.requiredResourceIDs
                    let appliedLeaseMatchesSnapshot =
                        appliedAdmittedResourceIDs.isSubset(of: protectedAdmittedResourceIDs) &&
                        appliedAdmittedResourceIDs.isSubset(of: snapshot.residentResourceIDs)
                    if !appliedLeaseMatchesSnapshot {
                        guard self.acceptsResidencyRequest(epoch: requestEpoch, serial: intentSerial),
                              self.residencyRequestGate.isCurrent(requestTicket) else { return }
                        #if DEBUG
                        let repairedSnapshot: RangeResidencySnapshot
                        do {
                            let reconcileTrace = self.native29LoadingTrace.begin(phase: "residency-reconcile-repair")
                            defer { self.native29LoadingTrace.end(reconcileTrace) }
                            repairedSnapshot = try await coordinator.reconcile(appliedDecision)
                        }
                        #else
                        let repairedSnapshot = try await coordinator.reconcile(appliedDecision)
                        #endif
                        guard self.acceptsResidencyRequest(epoch: requestEpoch, serial: intentSerial),
                              self.residencyRequestGate.isCurrent(requestTicket),
                              repairedSnapshot.generation >= self.latestAppliedResidencyGeneration else { return }
                        guard appliedAdmittedResourceIDs.isSubset(of: repairedSnapshot.requiredResourceIDs),
                              appliedAdmittedResourceIDs.isSubset(of: repairedSnapshot.residentResourceIDs) else {
                            self.restoreCommittedRenderTransaction()
                            self.residencyStatus = "Native29 visual package unavailable · applied geometry lease changed; holding committed root"
                            return
                        }
                        snapshot = repairedSnapshot
                        self.latestAppliedResidencyGeneration = repairedSnapshot.generation
                        if self.residentResourceIDs != repairedSnapshot.residentResourceIDs {
                            self.residentResourceIDs = repairedSnapshot.residentResourceIDs
                            self.pruneLoadedTemplateCache()
                        }
                    }
                    self.planner = appliedPlanner
                    self.pendingResidencyDecision = appliedDecision
                    self.pendingResidencyDecisionIdentity = sampleCacheKey
                    let appliedAdmittedTime: Double
                    if requestedCameraID == "camera.follow" {
                        appliedAdmittedTime = RangeFollowResidencyGate.admittedTime(
                            currentTime: currentTime,
                            admittedThroughTime: appliedDecision.admittedThroughTimeSeconds,
                            movementLeaseReady: appliedDecision.movementLeaseReady,
                            lastAdmittedTime: self.lastAdmittedFollowTime)
                    } else if requestedCameraID == "camera.landing" {
                        let clamped = appliedDecision.movementLeaseReady
                            ? min(currentTime, appliedDecision.admittedThroughTimeSeconds)
                            : currentTime
                        appliedAdmittedTime = RangeLandingResidencyGate.admittedTime(
                            currentTime: clamped,
                            transitionStart: self.landingTransitionStartSeconds(),
                            lastAdmittedTime: self.lastAdmittedLandingTime,
                            admittedThroughTime: appliedDecision.admittedThroughTimeSeconds,
                            movementLeaseReady: appliedDecision.movementLeaseReady)
                    } else {
                        appliedAdmittedTime = currentTime
                    }
                    let appliedRenderSample = samples.min { abs($0.timeSeconds - appliedAdmittedTime) < abs($1.timeSeconds - appliedAdmittedTime) }
                    // Retire a detached handoff before changing the shared
                    // loader.  The visible root remains the committed one,
                    // while this intent now owns the effective policy used to
                    // build its turf batches. This also rewinds any stale
                    // superseded loader candidate to the physically committed
                    // policy before this successor begins.
                    self.supersedePendingRenderTransaction()
                    // Supersession restores every published value to the
                    // physically committed snapshot. Keep this candidate's
                    // environment/sky/lighting detached through every await;
                    // they publish only with the matching root/token below.
                    let environmentID = manifest.lighting?.environmentResourceID ?? "source.environment"
                    let candidateEnvironment = self.loader?.environment(for: environmentID)
                    let candidateCameraSky = manifest.lighting?.cameraSkyResourceID.flatMap { self.loader?.environment(for: $0) }
                    let candidateLighting = manifest.lighting
                    let candidateLightingChanged = self.bakedLighting != candidateLighting ||
                        self.bakedLighting?.environmentResourceID != candidateLighting?.environmentResourceID ||
                        self.bakedManifest?.lighting?.cameraSkyResourceID != manifest.lighting?.cameraSkyResourceID
                    // Supersession deliberately clears all provisional
                    // decision state while it restores the physically
                    // committed root. Keep this successor decision local
                    // through the awaited turf/material work; publish it only
                    // beside the matching root and handoff token below.
                    let previousFieldConsumerEnabled = self.committedForestShadowConsumerEnabled
                    let previousFieldConsumerReady = self.committedForestShadowFieldConsumerReady
                    let previousForestShadowProfile = self.committedForestShadowProfile
                    // This profile was capability-gated before planning. Do
                    // not resurrect an inactive Q/P alias from a later loader
                    // mutation while this render token is being staged.
                    let candidateForestShadowProfile = requestedForestShadowProfile
                    // Capture the authority before any fallback rewrite.  A
                    // failed optimized request still owns an optimized lease;
                    // it cannot be converted in place into a parent decision
                    // that was never reconciled against that lease.
                    let optimizedRoleAttempt = !disableForestShadow &&
                        requestedRoleScopedSelection != nil
                    let optimizedRoleAttemptPolicyIdentity = requestedRoleScopedSelection?.policyIdentity
                    let optimizedRoleAttemptProfileID = candidateForestShadowProfile?.profileID
                    let optimizedRoleAttemptManifestGeneration = self.manifestGeneration
                    let optimizedRoleAttemptPolicyText = optimizedRoleAttemptPolicyIdentity ?? "nil"
                    let optimizedRoleAttemptProfileText = optimizedRoleAttemptProfileID ?? "nil"
                    // The role descriptor is only an optimization claim until
                    // the immutable catalog bytes have been hashed and
                    // decoded for this exact staged policy token. Mutable
                    // manifest attributes are deliberately insufficient.
                    var roleQualificationVerified: Bool
                    if !disableForestShadow,
                       let selection = requestedRoleScopedSelection,
                       let sourceProof = selection.sourceQualificationProof {
                        do {
                            guard let loader = self.loader else { throw RangeResidencyCoordinatorError.loadFailed("source-role-qualification-loader") }
                            let catalog = try await loader.verifySourceRoleQualificationCatalog(
                                resourceID: sourceProof.catalogResourceID,
                                expectedSHA256: sourceProof.catalogSHA256,
                                expectedGraphFingerprint: sourceProof.expectedGraphFingerprint,
                                expectedSourceHash: selection.sourceHash,
                                expectedPolicyIdentity: selection.qualificationBasePolicyIdentity ?? "missing")
                            // Catalog I/O is an await boundary. Recheck the
                            // complete request/context authority before the
                            // cache, loader selection, or content signatures
                            // can be mutated by an old continuation.
                            guard !Task.isCancelled,
                                  self.acceptsResidencyRequest(epoch: requestEpoch, serial: intentSerial),
                                  self.residencyRequestGate.isCurrent(requestTicket),
                                  self.manifestGeneration == optimizedRoleAttemptManifestGeneration else { return }
                            let expectedPolicyIdentity = selection.qualificationBasePolicyIdentity ?? "missing"
                            roleQualificationVerified = self.cachedQualifiedCatalogBinding(
                                selection: selection,
                                manifest: manifest,
                                catalog: catalog,
                                expectedSourceHash: selection.sourceHash,
                                expectedGraphFingerprint: sourceProof.expectedGraphFingerprint,
                                expectedPolicyIdentity: expectedPolicyIdentity,
                                sourceProof: sourceProof)
                            self.native29LoadingTrace.recordRoleQualificationOutcome(
                                cameraID: requestedCameraID,
                                requestEpoch: requestEpoch,
                                intentSerial: intentSerial,
                                profilePresent: candidateForestShadowProfile != nil,
                                outcome: roleQualificationVerified ? "verified" : "binding-rejected")
                        } catch {
                            guard !Task.isCancelled,
                                  self.acceptsResidencyRequest(epoch: requestEpoch, serial: intentSerial),
                                  self.residencyRequestGate.isCurrent(requestTicket),
                                  self.manifestGeneration == optimizedRoleAttemptManifestGeneration else { return }
                            roleQualificationVerified = false
                            self.native29LoadingTrace.recordRoleQualificationOutcome(
                                cameraID: requestedCameraID,
                                requestEpoch: requestEpoch,
                                intentSerial: intentSerial,
                                profilePresent: candidateForestShadowProfile != nil,
                                outcome: "catalog-error",
                                detail: String(describing: error))
                        }
                    } else if !disableForestShadow, requestedRoleScopedSelection != nil {
                        roleQualificationVerified = false
                        self.native29LoadingTrace.recordRoleQualificationOutcome(
                            cameraID: requestedCameraID,
                            requestEpoch: requestEpoch,
                            intentSerial: intentSerial,
                            profilePresent: candidateForestShadowProfile != nil,
                            outcome: "missing-proof")
                    } else {
                        roleQualificationVerified = requestedRoleScopedSelection == nil
                        if disableForestShadow, requestedRoleScopedSelection != nil {
                            self.native29LoadingTrace.recordRoleQualificationOutcome(
                                cameraID: requestedCameraID,
                                requestEpoch: requestEpoch,
                                intentSerial: intentSerial,
                                profilePresent: candidateForestShadowProfile != nil,
                                outcome: "skipped-disabled")
                        }
                    }
                    if optimizedRoleAttempt && !roleQualificationVerified {
                        self.restoreCommittedRenderTransaction()
                        self.replanConservativeAfterForestProofFailure(
                            intentSerial: intentSerial,
                            message: "source role qualification proof failed (policy=\(optimizedRoleAttemptPolicyText), profile=\(optimizedRoleAttemptProfileText), generation=\(optimizedRoleAttemptManifestGeneration))",
                            forceDisabled: true)
                        return
                    }
                    var verifiedChildPartitions = requestedRoleScopedSelection != nil &&
                        roleQualificationVerified && !disableForestShadow
                    if let loader = self.loader {
                        do {
                            try loader.setVerifiedChildPartitionSelection(verifiedChildPartitions)
                            // The first call intentionally prepared the
                            // conservative closure. Refresh signatures after
                            // the authenticated child gate opens so lease,
                            // cache, and assembly use the same binding.
                            self.prepareContentSignatures(manifest)
                        } catch {
                            if optimizedRoleAttempt {
                                try? loader.setVerifiedChildPartitionSelection(false)
                                self.prepareContentSignatures(manifest)
                                self.restoreCommittedRenderTransaction()
                                self.replanConservativeAfterForestProofFailure(
                                    intentSerial: intentSerial,
                                    message: "verified child partition rebind failed (policy=\(optimizedRoleAttemptPolicyText), profile=\(optimizedRoleAttemptProfileText), generation=\(optimizedRoleAttemptManifestGeneration))",
                                    forceDisabled: true)
                                return
                            }
                            verifiedChildPartitions = false
                            roleQualificationVerified = false
                            try? loader.setVerifiedChildPartitionSelection(false)
                            self.prepareContentSignatures(manifest)
                        }
                    } else if optimizedRoleAttempt {
                        self.restoreCommittedRenderTransaction()
                        self.replanConservativeAfterForestProofFailure(
                            intentSerial: intentSerial,
                            message: "verified child partition loader unavailable (policy=\(optimizedRoleAttemptPolicyText), profile=\(optimizedRoleAttemptProfileText), generation=\(optimizedRoleAttemptManifestGeneration))",
                            forceDisabled: true)
                        return
                    }
                    // The catalog verdict is now part of the exact geometry
                    // token consumed by assembly. The initial coordinator
                    // lease already seeded all child resources for an
                    // optimized projection; this refresh only carries the
                    // verified-substitution bit forward.
                    var verifiedPlanningRequest = RangeResidencyPlanningRequest(
                        planner: appliedPlanner,
                        samples: samples,
                        currentTimeSeconds: currentTime,
                        profileID: profile,
                        residentResourceIDs: snapshot.residentResourceIDs,
                        nowSeconds: Date().timeIntervalSince1970,
                        allowCandidateFixedFan: allowCandidateFixedFan,
                        additionalRequiredResourceIDs: requestedForestShadowProfile.map { Set([$0.packedResourceID]) } ?? [],
                        forestShadowPolicy: requestedForestShadowPolicy,
                        // A failed qualification is a conservative Source
                        // parent render. Keep the optimized descriptor out of
                        // this post-reconcile decision so a child cannot
                        // self-claim residency after its catalog proof fails.
                        roleScopedShadowSelection: verifiedChildPartitions
                            ? requestedRoleScopedSelection
                            : nil,
                        usesVerifiedChildPartitions: verifiedChildPartitions)
#if DEBUG && targetEnvironment(simulator)
                    verifiedPlanningRequest.plannerMemoWitnessEnabled = native29PlannerMemoWitnessEnabled
                    self.native29LoadingTrace.recordPlannerRequestShape(
                        phase: "residency-plan-verified-intent",
                        cameraID: requestedCameraID,
                        requestEpoch: requestEpoch,
                        intentSerial: intentSerial,
                        currentTimeSeconds: verifiedPlanningRequest.currentTimeSeconds,
                        nowSeconds: verifiedPlanningRequest.nowSeconds,
                        sampleCount: verifiedPlanningRequest.samples.count,
                        prefetchSampleCount: nil,
                        residentResourceCount: verifiedPlanningRequest.residentResourceIDs.count,
                        roleDescriptorPresent: verifiedPlanningRequest.roleScopedShadowSelection != nil,
                        roleProofPresent: verifiedPlanningRequest.roleScopedShadowSelection?.roleProof != nil,
                        roleProofVerified: roleQualificationVerified,
                        usesVerifiedChildPartitions: verifiedPlanningRequest.usesVerifiedChildPartitions,
                        forestShadowEnabled: verifiedPlanningRequest.forestShadowPolicy?.enabled ?? false,
                        qualifiedForestMaterialCount: verifiedPlanningRequest.forestShadowPolicy?.qualifiedMaterialIDs.count ?? 0)
#endif
                    #if DEBUG
                    let verifiedPlanned: RangeResidencyPlanningResult
                    do {
                        let verifiedPlanningTrace = self.native29LoadingTrace.begin(
                            phase: "residency-plan-verified")
                        defer { self.native29LoadingTrace.end(verifiedPlanningTrace) }
                        verifiedPlanned = try await RangeResidencyPlanningWorker.planOffMain(verifiedPlanningRequest)
                    }
                    #else
                    let verifiedPlanned = try await RangeResidencyPlanningWorker.planOffMain(verifiedPlanningRequest)
                    #endif
                    guard self.acceptsResidencyRequest(epoch: requestEpoch, serial: intentSerial),
                          self.residencyRequestGate.isCurrent(requestTicket) else { return }
#if DEBUG && targetEnvironment(simulator)
                    self.native29LoadingTrace.recordPlannerRequestShape(
                        phase: "residency-plan-verified",
                        cameraID: requestedCameraID,
                        requestEpoch: requestEpoch,
                        intentSerial: intentSerial,
                        currentTimeSeconds: verifiedPlanningRequest.currentTimeSeconds,
                        nowSeconds: verifiedPlanningRequest.nowSeconds,
                        sampleCount: verifiedPlanningRequest.samples.count,
                        prefetchSampleCount: verifiedPlanned.plannerMemoWitness?.prefetchSampleCount,
                        residentResourceCount: verifiedPlanningRequest.residentResourceIDs.count,
                        roleDescriptorPresent: verifiedPlanningRequest.roleScopedShadowSelection != nil,
                        roleProofPresent: verifiedPlanningRequest.roleScopedShadowSelection?.roleProof != nil,
                        roleProofVerified: roleQualificationVerified,
                        usesVerifiedChildPartitions: verifiedPlanningRequest.usesVerifiedChildPartitions,
                        forestShadowEnabled: verifiedPlanningRequest.forestShadowPolicy?.enabled ?? false,
                        qualifiedForestMaterialCount: verifiedPlanningRequest.forestShadowPolicy?.qualifiedMaterialIDs.count ?? 0)
                    if let plannerMemoWitness = verifiedPlanned.plannerMemoWitness {
                        self.native29LoadingTrace.recordPlannerMemoWitness(
                            phase: "residency-plan-verified",
                            cameraID: requestedCameraID,
                            requestEpoch: requestEpoch,
                            intentSerial: intentSerial,
                            witness: plannerMemoWitness)
                    }
#endif
                    appliedPlanner = verifiedPlanned.planner
                    appliedDecision = verifiedPlanned.decision
                    // Final authority fence: catalog verification and the
                    // child-selection rebind can change the applied closure
                    // after the first coordinator pass. Fence that final
                    // decision against the actual protected lease and
                    // resident snapshot immediately before assembly. A
                    // bounded restage is allowed once; otherwise retain the
                    // committed root/clock rather than staging a mixed
                    // parent/child surface against stale residency.
                    let finalAppliedAdmittedResourceIDs = appliedDecision.admittedResourceIDs
                    let finalProtectedAdmittedResourceIDs = snapshot.requiredResourceIDs
                    let finalLeaseMatchesSnapshot =
                        finalAppliedAdmittedResourceIDs.isSubset(of: finalProtectedAdmittedResourceIDs) &&
                        finalAppliedAdmittedResourceIDs.isSubset(of: snapshot.residentResourceIDs)
                    if !finalLeaseMatchesSnapshot {
                        guard self.acceptsResidencyRequest(epoch: requestEpoch, serial: intentSerial),
                              self.residencyRequestGate.isCurrent(requestTicket) else { return }
                        let finalFenceGenerationBeforeReconcile = self.latestAppliedResidencyGeneration
                        let finalRepairedSnapshot: RangeResidencySnapshot
                        do {
                            finalRepairedSnapshot = try await coordinator.reconcile(appliedDecision)
                        } catch RangeResidencyCoordinatorError.staleGeneration {
                            return
                        } catch {
                            // Final verified reconcile failure quarantine:
                            // child/material errors can be wrapped by the
                            // coordinator as an unrelated loaded resource ID.
                            // Classify this boundary by captured authority,
                            // never by a catalog-resource string match.
                            guard !Task.isCancelled,
                                  self.acceptsResidencyRequest(epoch: requestEpoch, serial: intentSerial),
                                  self.residencyRequestGate.isCurrent(requestTicket),
                                  self.latestAppliedResidencyGeneration == finalFenceGenerationBeforeReconcile else { return }
                            guard optimizedRoleAttempt && verifiedChildPartitions else { throw error }
                            verifiedChildPartitions = false
                            roleQualificationVerified = false
                            if let loader = self.loader {
                                try? loader.setVerifiedChildPartitionSelection(false)
                                self.prepareContentSignatures(manifest)
                            }
                            self.restoreCommittedRenderTransaction()
                            self.replanConservativeAfterForestProofFailure(
                                intentSerial: intentSerial,
                                message: "verified child reconcile failed",
                                forceDisabled: true)
                            return
                        }
                        guard self.acceptsResidencyRequest(epoch: requestEpoch, serial: intentSerial),
                              self.residencyRequestGate.isCurrent(requestTicket),
                              finalRepairedSnapshot.generation >= self.latestAppliedResidencyGeneration else { return }
                        guard finalAppliedAdmittedResourceIDs.isSubset(of: finalRepairedSnapshot.requiredResourceIDs),
                              finalAppliedAdmittedResourceIDs.isSubset(of: finalRepairedSnapshot.residentResourceIDs) else {
                            self.restoreCommittedRenderTransaction()
                            self.residencyStatus = "Native29 visual package unavailable · final authority closure changed; holding committed root"
                            self.startupState = .failed(stage: .resourceLoading,
                                                        message: "final authority closure changed; retry after the package lease is stable")
                            return
                        }
                        snapshot = finalRepairedSnapshot
                        self.latestAppliedResidencyGeneration = finalRepairedSnapshot.generation
                        if self.residentResourceIDs != finalRepairedSnapshot.residentResourceIDs {
                            self.residentResourceIDs = finalRepairedSnapshot.residentResourceIDs
                            self.pruneLoadedTemplateCache()
                        }
                    }
                    var fieldConsumerActivation = self.fieldConsumerActivationCandidate(
                        manifest: manifest,
                        decision: appliedDecision,
                        snapshot: snapshot,
                        profile: candidateForestShadowProfile,
                        qualificationVerified: roleQualificationVerified)
                    if let loader = self.loader {
                        do {
                            // Install only the detached candidate profile for
                            // this token. setQuality never mutates the
                            // presented frame's loader policy.
                            if loader.forestShadowProfileID != candidateForestShadowProfile?.profileID {
                                try loader.setForestShadowProfile(candidateForestShadowProfile)
                            }
                            try loader.setForestShadowConsumerEnabled(fieldConsumerActivation)
                            self.forestShadowLoaderOwnerToken = intentSerial
                            // The mutable multiplier and the twin-sun role
                            // split are one committed decision. A successful
                            // rebind call is not enough if an effective
                            // variant did not construct an enabled field
                            // consumer; fail closed before staging any root.
                            if fieldConsumerActivation,
                               loader.isForestShadowConsumerBound(resourceIDs: self.activeForestShadowResourceIDs(
                                   manifest: manifest,
                                   profile: candidateForestShadowProfile,
                                   enabled: fieldConsumerActivation)) == false {
                                fieldConsumerActivation = false
                                try loader.setForestShadowConsumerEnabled(false)
                                self.forestShadowLoaderOwnerToken = intentSerial
                            }
                        } catch {
                            // A failed rebind must leave the transaction on
                            // the source-compatible path. Do not let an old
                            // enabled variant survive a failed retirement.
                            fieldConsumerActivation = false
                            try? loader.setForestShadowConsumerEnabled(false)
                            self.forestShadowLoaderOwnerToken = intentSerial
                        }
                    } else {
                        fieldConsumerActivation = false
                    }
                    let candidateFieldConsumerEnabled = self.loader?.forestShadowConsumerEnabled ?? false
                    let candidateFieldConsumerProfileID = self.loader?.forestShadowProfileID
                    // The planner may have produced an optimized role scope
                    // while the field proof was still being materialized. Do
                    // not publish that subset under a disabled/unready field
                    // policy: its lease intentionally omits unrelated source
                    // rows. Retain the last complete transaction and let a
                    // later intent replan the conservative source closure.
                    if optimizedRoleAttempt && appliedDecision.selectionPolicyIdentity != nil && !candidateFieldConsumerEnabled {
                        self.restoreCommittedRenderTransaction()
                        self.replanConservativeAfterForestProofFailure(
                            intentSerial: intentSerial,
                            message: "role-scoped field proof incomplete",
                            forceDisabled: true)
                        return
                    }
                    let candidateEffectiveForestShadowPolicy = self.forestShadowMaterialPolicy(
                        enabled: fieldConsumerActivation,
                        profile: candidateForestShadowProfile)
                    self.startupState = .scenePreparation(requestSerial: intentSerial)
                    let turfBatches: [RangeBakedInstanceBatch]?
#if DEBUG
                    let turfTrace = Native29LoadingTrace.shared.begin(phase: "turf-batch-preparation")
                    turfBatches = await self.makeTurfInstanceBatches(decision: appliedDecision,
                                                                       residentResourceIDs: snapshot.residentResourceIDs,
                                                                       cameraSample: appliedRenderSample,
                                                                       profileID: profile,
                                                                       effectiveForestShadowPolicy: candidateEffectiveForestShadowPolicy,
                                                                       requestTicket: requestTicket)
                    Native29LoadingTrace.shared.end(turfTrace)
#else
                    turfBatches = await self.makeTurfInstanceBatches(decision: appliedDecision,
                                                                       residentResourceIDs: snapshot.residentResourceIDs,
                                                                       cameraSample: appliedRenderSample,
                                                                       profileID: profile,
                                                                       effectiveForestShadowPolicy: candidateEffectiveForestShadowPolicy,
                                                                       requestTicket: requestTicket)
#endif
                    guard let turfBatches else {
                        // Nil turf is an asynchronous result too. Fence its
                        // status/rollback before touching model state so an
                        // older failed request cannot overwrite a newer
                        // request's status or loader candidate.
                        guard self.acceptsResidencyRequest(epoch: requestEpoch, serial: intentSerial),
                              self.residencyRequestGate.isCurrent(requestTicket) else {
                            self.restoreFieldTransactionIfOwned(candidateEnabled: candidateFieldConsumerEnabled,
                                                               candidateProfileID: candidateFieldConsumerProfileID,
                                                               ownerToken: intentSerial,
                                                               enabled: previousFieldConsumerEnabled,
                                                               ready: previousFieldConsumerReady,
                                                               profile: previousForestShadowProfile)
                            return
                        }
                        if #available(iOS 26.0, *) {
                            self.residencyStatus = "Native29 visual package unavailable · turf stream coverage or device GPU path not admitted"
                        } else {
                            self.residencyStatus = "Native29 visual package unavailable · compact turf renderer requires iOS 26; paired procedural Range retained"
                        }
                        self.startupState = .failed(stage: .scenePreparation,
                                                    message: "turf stream coverage or device GPU path not admitted")
                        // Keep the last complete rendered transaction intact
                        // when dynamic turf admission fails after the loader
                        // has already rebound its material variants.
                        if candidateFieldConsumerEnabled {
                            self.replanConservativeAfterForestProofFailure(
                                intentSerial: intentSerial,
                                message: "turf stream field candidate incomplete")
                        } else {
                            self.restoreFieldTransactionIfOwned(candidateEnabled: candidateFieldConsumerEnabled,
                                                               candidateProfileID: candidateFieldConsumerProfileID,
                                                               ownerToken: intentSerial,
                                                               enabled: previousFieldConsumerEnabled,
                                                               ready: previousFieldConsumerReady,
                                                               profile: previousForestShadowProfile)
                        }
                        return
                    }
                    // The async turf read can outlive this intent. Re-check
                    // before computing readiness or changing the candidate
                    // multiplier; stale work must only roll back its own
                    // loader token, never touch the current transaction.
                    guard self.acceptsResidencyRequest(epoch: requestEpoch, serial: intentSerial),
                          self.residencyRequestGate.isCurrent(requestTicket) else {
                        self.restoreFieldTransactionIfOwned(candidateEnabled: candidateFieldConsumerEnabled,
                                                           candidateProfileID: candidateFieldConsumerProfileID,
                                                           ownerToken: intentSerial,
                                                           enabled: previousFieldConsumerEnabled,
                                                           ready: previousFieldConsumerReady,
                                                           profile: previousForestShadowProfile)
                        return
                    }
                    let fieldConsumerReady = fieldConsumerActivation &&
                        self.fieldConsumerReady(manifest: manifest,
                                                decision: appliedDecision,
                                                snapshot: snapshot,
                                                profile: candidateForestShadowProfile,
                                                qualificationVerified: roleQualificationVerified)
                    if fieldConsumerActivation && !fieldConsumerReady {
                        // A candidate can lose a required role/material proof
                        // after detached turf batches are built. Those batches
                        // already carry the enabled field variant, so merely
                        // disabling the loader and continuing would publish a
                        // field-darkened candidate under the legacy caster
                        // policy. Retain the last complete transaction and
                        // rebuild on the next intent instead.
                        self.replanConservativeAfterForestProofFailure(
                            intentSerial: intentSerial,
                            message: "grass field binding proof incomplete")
                        self.startupState = .failed(stage: .scenePreparation,
                                                    message: "grass field binding proof incomplete")
                        return
                    }
                    guard self.acceptsResidencyRequest(epoch: requestEpoch, serial: intentSerial),
                          self.residencyRequestGate.isCurrent(requestTicket) else {
                        // The candidate loader rebind happened before the
                        // awaited turf build. A newer request owns the loader
                        // now; undo this stale candidate before returning.
                        self.restoreFieldTransactionIfOwned(candidateEnabled: candidateFieldConsumerEnabled,
                                                           candidateProfileID: candidateFieldConsumerProfileID,
                                                           ownerToken: intentSerial,
                                                           enabled: previousFieldConsumerEnabled,
                                                           ready: previousFieldConsumerReady,
                                                           profile: previousForestShadowProfile)
                        if self.pendingForestShadowPolicy?.token == intentSerial {
                            self.pendingForestShadowPolicy = nil
                        }
                        return
                    }
                    // Block I/O is asynchronous and may finish after a
                    // newer camera/profile transaction has published its
                    // snapshot. Never let an older selected-block result
                    // replace the newer dynamic batch set.
                    guard snapshot.generation == self.latestAppliedResidencyGeneration else {
                        self.restoreFieldTransactionIfOwned(candidateEnabled: candidateFieldConsumerEnabled,
                                                           candidateProfileID: candidateFieldConsumerProfileID,
                                                           ownerToken: intentSerial,
                                                           enabled: previousFieldConsumerEnabled,
                                                           ready: previousFieldConsumerReady,
                                                           profile: previousForestShadowProfile)
                        if self.pendingForestShadowPolicy?.token == intentSerial {
                            self.pendingForestShadowPolicy = nil
                        }
                        return
                    }
                    let contentSignature = self.sceneContentSignature(decision: appliedDecision,
                                                                       residentResourceIDs: snapshot.residentResourceIDs,
                                                                       forestShadowConsumerEnabled: fieldConsumerReady,
                                                                       forestShadowProfileID: candidateForestShadowProfile?.profileID)
                    let candidateForestShadowPolicy = RangeForestShadowRenderPolicy(
                        token: intentSerial,
                        profileID: candidateForestShadowProfile?.profileID,
                        enabled: fieldConsumerReady,
                        fieldConsumerReady: fieldConsumerReady,
                        packedResourceIDs: RangeCanonicalWire.utf8Sorted(Array(self.activeForestShadowResourceIDs(
                            manifest: manifest,
                            profile: candidateForestShadowProfile,
                            enabled: fieldConsumerReady))),
                        effectiveBindingSignature: contentSignature.components.joined(separator: "|"),
                        proofSignature: self.loader?.forestShadowBindingProofSignature() ?? "none")
                    var stagedCommit: RangeRenderedCommit?
                    var stagedAttempt: UInt64?
                    if self.bakedSceneRoot == nil || self.renderedContentSignature != contentSignature || candidateLightingChanged {
                        // A newer token supersedes an older unacknowledged
                        // root. Retire that pair before staging this one so a
                        // later build failure cannot leave two pending roots
                        // competing for one field policy.
                        // Build the incoming transaction in an unattached root.
                        // The representable owns the visible root and performs
                        // the actual root/camera handoff in one UIKit update.
                        let assembled: Bool
#if DEBUG
                        assembled = Native29LoadingTrace.shared.withSpan("scene-assembly") {
                            self.applyBakedScene(decision: appliedDecision,
                                                 generation: snapshot.generation,
                                                 residentResourceIDs: snapshot.residentResourceIDs,
                                                 contentSignature: contentSignature,
                                                 turfBatches: turfBatches,
                                                 profileID: profile,
                                                 forestShadowFieldConsumerReady: fieldConsumerReady,
                                                 effectiveForestShadowPolicy: self.forestShadowMaterialPolicy(
                                                     enabled: fieldConsumerReady,
                                                     profile: candidateForestShadowProfile))
                        }
#else
                        assembled = self.applyBakedScene(decision: appliedDecision,
                                                         generation: snapshot.generation,
                                                         residentResourceIDs: snapshot.residentResourceIDs,
                                                         contentSignature: contentSignature,
                                                         turfBatches: turfBatches,
                                                         profileID: profile,
                                                         forestShadowFieldConsumerReady: fieldConsumerReady,
                                                         effectiveForestShadowPolicy: self.forestShadowMaterialPolicy(
                                                             enabled: fieldConsumerReady,
                                                             profile: candidateForestShadowProfile))
#endif
                        guard assembled else {
                            let failure = self.lastSceneAssemblyFailure ?? RangeSceneAssemblyFailure(kind: .unknown)
                            self.residencyStatus = "Native29 visual package unavailable · \(failure.diagnosticMessage)"
                            self.startupState = .failed(stage: .scenePreparation,
                                                        message: failure.diagnosticMessage)
                            // applyBakedScene stages an unattached root. On a
                            // failed admission, restore the old complete
                            // field/variant decision together with the old
                            // readiness proof rather than leaving a disabled
                            // root paired with enabled material variants.
                            if self.acceptsResidencyRequest(epoch: requestEpoch, serial: intentSerial),
                               self.residencyRequestGate.isCurrent(requestTicket) {
                                 if self.roleScopedCasterAdmissionFailed {
                                     self.replanConservativeAfterForestProofFailure(
                                         intentSerial: intentSerial,
                                         message: "role-scoped caster material unavailable")
                                 } else if fieldConsumerReady {
                                     self.replanConservativeAfterForestProofFailure(
                                         intentSerial: intentSerial,
                                         message: "visible field coverage incomplete")
                                 } else {
                                     self.restoreCommittedRenderTransaction()
                                 }
                            }
                            return
                        }
                        // Keep the outgoing rendered lease until UIKit confirms
                        // that this root and camera were installed. The
                        // representable will acknowledge this token after its
                        // update pass, never synchronously from SwiftUI state.
                        self.renderAttemptSerial &+= 1
                        let attempt = self.renderAttemptSerial
                        let commit = RangeRenderedCommit(generation: snapshot.generation,
                                                         resourceIDs: appliedDecision.admittedResourceIDs,
                                                         trajectoryEpoch: self.trajectoryLease.epoch)
                        self.pendingRenderedCommit = commit
                        self.renderAdmissionState.prepare(commit, attempt: attempt)
                        stagedCommit = commit
                        stagedAttempt = attempt
                    } else {
                        // Every newer ready generation gets its own token,
                        // even if an older UIKit callback already cleared the
                        // model's pending state while its coordinator commit
                        // was rejected as stale. This closes that interleave
                        // without forcing another scene build.
                        // The compactStreamID is intentionally nil for the
                        // sparse mesh fallback (it is a normal model template
                        // rather than a MeshInstances stream).  It therefore
                        // cannot also be the ownership marker for dynamic
                        // turf. Replace the complete previous dynamic set on
                        // every generation so a moving camera cannot retain
                        // stale sparse chunks or publish duplicate batch keys.
                        self.publishInstanceBatches(RangeDynamicTurfBatchOwnership.replacing(
                            existing: self.instanceBatches,
                            incoming: turfBatches,
                            isDynamic: { $0.isDynamicTurf },
                            key: { $0.batchKey }))
                        self.renderAttemptSerial &+= 1
                        let attempt = self.renderAttemptSerial
                        let commit = RangeRenderedCommit(generation: snapshot.generation,
                                                         resourceIDs: appliedDecision.admittedResourceIDs,
                                                         trajectoryEpoch: self.trajectoryLease.epoch)
                        self.pendingRenderedCommit = commit
                        self.renderAdmissionState.prepare(commit, attempt: attempt)
                        stagedCommit = commit
                        stagedAttempt = attempt
                    }
                    // Candidate environment/sky/light, policy readiness, and
                    // the staged root are published as one model snapshot.
                    // No await follows this fence before pending handoff is
                    // prepared, so a nil-commit callback can only observe the
                    // physically committed snapshot or this exact token.
                    self.bakedEnvironment = candidateEnvironment
                    self.bakedCameraSky = candidateCameraSky
                    self.bakedLighting = candidateLighting
                    self.forestShadowFieldConsumerReady = fieldConsumerReady
                    self.pendingResidencyDecision = appliedDecision
                    self.pendingResidencyDecisionIdentity = sampleCacheKey
                    // The policy is now paired with the exact staged root and
                    // generation. UIKit commits this token later; loader
                    // state alone is never sampled as the presented policy.
                    self.pendingForestShadowPolicy = candidateForestShadowPolicy
                    // A camera cut becomes visible only after the destination
                    // transaction is resident. Until then the previous camera
                    // and attached cells remain on screen.
                    // Stage the destination identity. Presentation remains
                    // on the committed root/camera until UIKit acknowledges
                    // this exact handoff token below.
                    guard let presentationSample = appliedRenderSample ?? renderSample else {
                        self.restoreCommittedRenderTransaction()
                        self.residencyStatus = "Native29 visual package unavailable · camera sample is empty"
                        self.startupState = .failed(stage: .scenePreparation,
                                                    message: "camera sample is empty")
                        return
                    }
                    self.pendingPresentation = RangePendingPresentation(sample: presentationSample,
                                                                         cameraID: requestedCameraID,
                                                                         targetID: requestedTargetID,
                                                                         viewport: requestedViewport,
                                                                         admittedThroughTimeSeconds: appliedDecision.admittedThroughTimeSeconds)
                    guard let stagedCommit,
                          let stagedAttempt,
                          self.residencyRequestGate.markAwaitingPresentation(
                              requestTicket,
                              generation: stagedCommit.generation,
                              attempt: stagedAttempt) else {
                        guard self.acceptsResidencyRequest(epoch: requestEpoch, serial: intentSerial),
                              self.residencyRequestGate.isCurrent(requestTicket) else { return }
                        self.restoreCommittedRenderTransaction()
                        self.residencyStatus = "Native29 visual package unavailable · residency handoff ownership was superseded"
                        self.startupState = .failed(stage: .scenePreparation,
                                                    message: "residency handoff ownership was superseded")
                        return
                    }
                    self.pendingResidencyHandoff = ResidencyHandoffOwnership(
                        ticket: requestTicket,
                        generation: stagedCommit.generation,
                        attempt: stagedAttempt)
                    self.startupState = .awaitingPresentation(requestSerial: intentSerial)
                    self.residencyStatus = snapshot.ready ? "Ready · \(snapshot.residentResourceIDs.count) resources" : "Loading · \(snapshot.loadingResourceIDs.count) resources"
                } catch is CancellationError {
                    // Cancellation is an expected replacement/dismissal path;
                    // never turn it into a terminal user-facing failure.
                } catch RangeResidencyCoordinatorError.staleGeneration {
                    // A newer camera/profile transaction owns the UI. The old
                    // transaction must not surface as a user-visible error.
                } catch {
                    // Keep the last presented transaction intact on any
                    // failed candidate build.  Clearing the root here would
                    // pair a transient loader/material failure with an empty
                    // scene and lose the complete committed policy.  The
                    // restore also retires any provisional field/light token.
                    guard self.acceptsResidencyRequest(epoch: requestEpoch, serial: intentSerial),
                          self.residencyRequestGate.isCurrent(requestTicket),
                          self.contextLoadGeneration == preparationRequest.contextLoadGeneration,
                          self.manifestGeneration == preparationRequest.manifestGeneration,
                          self.cacheKey(cameraID: requestedCameraID,
                                        targetID: requestedTargetID,
                                        viewport: requestedViewport) == sampleCacheKey else { return }
                    let failedQualification = qualificationResourceID.map {
                        String(describing: error).contains($0)
                    } ?? false
                    if failedQualification {
                        self.replanConservativeAfterForestProofFailure(
                            intentSerial: intentSerial,
                            message: "source role qualification load failed")
                    } else {
                        self.restoreCommittedRenderTransaction()
                    }
                    self.residencyStatus = "Residency error: \(error)"
                    self.assetStatus = "Native29 visual package unavailable · \(error)"
                    let stage: Native29RangeStartupStage
                    switch self.startupState {
                    case .planning:
                        stage = .planning
                    case .resourceLoading:
                        stage = .resourceLoading
                    case .scenePreparation, .awaitingPresentation:
                        stage = .scenePreparation
                    default:
                        stage = .resourceLoading
                    }
                    self.startupState = .failed(stage: stage,
                                                message: "profile=\(profile) · \(error)")
                }
            }
    }

    @discardableResult
    private func completeResidencyHandoff(generation: UInt64, attempt: UInt64) -> Bool {
        guard let ownership = pendingResidencyHandoff,
              ownership.generation == generation,
              ownership.attempt == attempt,
              residencyRequestGate.completePresentation(
                  ownership.ticket,
                  generation: generation,
                  attempt: attempt) else { return false }
        pendingResidencyHandoff = nil
        // The task may already have ended while waiting for UIKit. The
        // matching handoff completion owns clearing this retained handle.
        residencyTask = nil
        return true
    }

#if DEBUG && targetEnvironment(simulator)
    private func resetNative29CameraAckWitness() {
        pendingNative29CameraAckWitness = nil
        native29CameraAckWitnessValue = "none; transaction-pending"
    }

    private func markNative29CameraAckWitnessPending(
        token: RangeRenderHandoffToken,
        attempt: UInt64,
        cameraID: String
    ) {
        guard native29CameraAckWitnessEnabled else { return }
        pendingNative29CameraAckWitness = Native29CameraAckWitnessTransaction(
            token: token,
            attempt: attempt,
            cameraID: cameraID)
        native29CameraAckWitnessValue = "\(committedRenderedCameraID); transaction-pending"
    }

    private func publishNative29CameraAckWitnessIfCurrent(
        token: RangeRenderHandoffToken,
        attempt: UInt64
    ) {
        guard native29CameraAckWitnessEnabled,
              let pending = pendingNative29CameraAckWitness,
              pending.token == token,
              pending.attempt == attempt else { return }
        native29CameraAckWitnessValue = "\(pending.cameraID); transaction-complete"
        pendingNative29CameraAckWitness = nil
    }
#endif

    /// Retire this presentation's context, residency leases and UIKit handoff
    /// ledger when the Range surface is dismissed.  This is intentionally a
    /// lifecycle boundary, separate from controls-overlay pause: reopening a
    /// validation surface must never let a suspended load or delayed ACK from
    /// the previous presentation attach its root or resume its clock.
    func cancelForDismissal() {
#if DEBUG && targetEnvironment(simulator)
        resetNative29CameraAckWitness()
#endif
        contextLoadGeneration &+= 1
        contextLoadTask?.cancel()
        contextLoadTask = nil
        contextPreparationTask?.cancel()
        contextPreparationTask = nil
        residencyTask?.cancel()
        residencyTask = nil
        residencyRequestGate.cancel()
        pendingResidencyHandoff = nil
        coordinator?.cancel()
        coordinator = nil

        // The trajectory epoch and render attempt serial fence every pending
        // camera, residency, tracer and UIKit handoff callback. Reset the
        // admission ledger as well so a delayed ACK cannot match an old
        // presented token after this model is retained briefly by SwiftUI.
        invalidateTrajectoryLease()
        renderAdmissionState = RangeRenderAdmissionState()
        pendingRenderedCommit = nil
        pendingPresentation = nil
        committedSceneRoot = nil
        committedSceneGeneration = 0
        committedResourceIDs = []
        committedInstanceBatches = []
        committedCameraSample = nil
        committedRenderedCameraID = "camera.tee"
        committedRenderedTargetID = ""
        committedRenderedViewport = nil
        committedEnvironment = nil
        committedCameraSky = nil
        committedLighting = nil
        committedContentSignature = nil
        committedForestShadowPolicy = nil
        committedForestShadowConsumerEnabled = false
        committedForestShadowFieldConsumerReady = false
        committedForestShadowProfile = nil
        pendingForestShadowPolicy = nil
        forestShadowLoaderOwnerToken = nil
        residentResourceIDs.removeAll(keepingCapacity: false)
        latestAppliedResidencyGeneration = 0
        invalidateLoadedTemplateCache()

        externalPlayback = nil
        externalPlaybackToken = nil
        externalPlaybackElapsedSeconds = nil
        hostPlaybackMode = false
        nativeUserPaused = false
        native29Analysis = nil
        playback = nil
        usingDemoPlayback = false

        pairedContext = nil
        pairedContextIdentity = nil
        diagnosticContext = nil
        bakedManifest = nil
        bakedSceneRoot = nil
        bakedSceneGeneration &+= 1
        bakedEnvironment = nil
        bakedCameraSky = nil
        bakedLighting = nil
        instanceBatches = []
        cameraSample = nil
        renderedCameraID = "camera.tee"
        renderedTargetID = ""
        renderedViewport = nil
        renderedContentSignature = nil
        loader = nil
        planner = nil
        forestShadowProfiles = [:]
        forestShadowFieldConsumerReady = false
        native29InitialAdmissionFailed = true
        sourceAdmissionBlockedReason = "validation presentation dismissed"
        assetStatus = "Native29 validation closed"
        residencyStatus = "Residency canceled"
    }

    func recordUIKitHandoff(token: RangeRenderHandoffToken, attempt: UInt64, root: Entity) {
        guard let pending = pendingRenderedCommit,
              pending == token,
              token.trajectoryEpoch == trajectoryLease.epoch,
              bakedSceneRoot === root,
              renderAdmissionState.isCurrent(pending, attempt: attempt),
              renderAdmissionState.presented != pending ||
                renderAdmissionState.presentedAttempt != attempt else { return }
        // UIKit has already attached the root and applied its camera. Protect
        // the presented resource set before committing model admission so an
        // unavailable lease can be retried without poisoning the presentation
        // ledger.
        // The ready snapshot guarantees these IDs are resident. Keep the
        // guard explicit so a future loader regression cannot silently record
        // a displayed snapshot without a protected resource lease.
        guard coordinator?.protectPresented(resourceIDs: pending.resourceIDs) ?? false else {
            residencyStatus = "Native29 visual package unavailable · presented lease was not resident"
            return
        }
        guard renderAdmissionState.markPresented(pending, attempt: attempt) else { return }
#if DEBUG
        native29LoadingTrace.mark(phase: "ui-kit-handoff")
#endif
        committedSceneRoot = root
        committedSceneGeneration = token.generation
        committedResourceIDs = pending.resourceIDs
        committedInstanceBatches = instanceBatches
        committedDecision = pendingResidencyDecision
        committedDecisionIdentity = pendingResidencyDecisionIdentity
        currentDecision = pendingResidencyDecision
        currentDecisionIdentity = pendingResidencyDecisionIdentity
        pendingResidencyDecision = nil
        pendingResidencyDecisionIdentity = nil
        let acknowledgedSampleTime = pendingPresentation?.sample.timeSeconds
        if let staged = pendingPresentation {
            cameraSample = staged.sample
            renderedCameraID = staged.cameraID
            renderedTargetID = staged.targetID
            renderedViewport = staged.viewport
            pendingPresentation = nil
            if staged.cameraID == "camera.landing" {
                trajectoryLease.admitLanding(time: staged.sample.timeSeconds,
                                             through: staged.admittedThroughTimeSeconds)
            }
            if staged.cameraID == "camera.follow" {
                trajectoryLease.admitFollow(time: staged.sample.timeSeconds,
                                            through: staged.admittedThroughTimeSeconds)
            }
        }
        committedCameraSample = cameraSample
        let acknowledgedElapsedSeconds = acknowledgedSampleTime ?? elapsedSeconds
        trajectoryLease.commitPresented(elapsedSeconds: acknowledgedElapsedSeconds,
                                        decisionIdentity: committedDecisionIdentity)
        elapsedSeconds = acknowledgedElapsedSeconds
        committedRenderedCameraID = renderedCameraID
#if DEBUG && targetEnvironment(simulator)
        markNative29CameraAckWitnessPending(
            token: pending,
            attempt: attempt,
            cameraID: committedRenderedCameraID)
#endif
        committedRenderedTargetID = renderedTargetID
        committedRenderedViewport = renderedViewport
        committedEnvironment = bakedEnvironment
        committedCameraSky = bakedCameraSky
        committedLighting = bakedLighting
        committedContentSignature = renderedContentSignature
        if let admittedPolicy = pendingForestShadowPolicy {
            committedForestShadowPolicy = admittedPolicy
            committedForestShadowConsumerEnabled = admittedPolicy.enabled
            // Commit the exact candidate token that UIKit acknowledged. A
            // newer request may already have rebound the shared loader and
            // changed the model's current readiness/profile before this
            // callback runs; sampling either would pair the old root with a
            // newer field decision.
            committedForestShadowFieldConsumerReady = admittedPolicy.fieldConsumerReady
            committedForestShadowProfile = forestShadowProfiles[admittedPolicy.profileID ?? ""]
            pendingForestShadowPolicy = nil
            forceConservativeForestShadowUntilCommit = false
        } else if committedForestShadowPolicy == nil {
            // Legacy/initial presentation before a field candidate exists is
            // an explicit disabled policy; never sample a newer loader
            // profile into the presented snapshot.
            committedForestShadowConsumerEnabled = false
            committedForestShadowFieldConsumerReady = false
            committedForestShadowProfile = nil
        }
        startupState = .ready
#if DEBUG
        native29LoadingTrace.mark(phase: "native29-ready")
#endif
    }

#if DEBUG && targetEnvironment(simulator)
    /// Captures the exact committed transaction, never the mutable planner
    /// candidate. The witness is intentionally emitted only after the
    /// coordinator/render-admission ACK below has succeeded.
    private func writeNative29LandformWitnessIfNeeded(
        acknowledgedToken: RangeRenderedCommit,
        acknowledgedAttempt: UInt64,
        acknowledgedRoot: Entity,
        actualGPUObservation: [String: Any]
    ) {
        guard presentationMode == .diagnosticValidation else { return }

        func boundedString(_ value: String, maxBytes: Int = 32) -> String {
            String(decoding: value.utf8.prefix(maxBytes), as: UTF8.self)
        }
        func opaqueDigest(_ value: String) -> [String: Any] {
            [
                "sha256": SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined(),
                "byteLength": value.utf8.count
            ]
        }

        func actualFloorPrelightDispatch(
            from observation: [String: Any],
            resourceID: String,
            prototypeID: String,
            expectedBindingSignatureDigest: String
        ) -> [String: Any] {
            func inconclusive(_ failures: [String]) -> [String: Any] {
                [
                    "status": "inconclusive",
                    "selectedShader": "unknown",
                    "mode": "unknown",
                    "variantPresent": false,
                    "failures": Array(failures.prefix(8))
                ]
            }

            guard observation["status"] as? String == "observed",
                  let groups = observation["groups"] as? [[String: Any]],
                  !groups.isEmpty else {
                return inconclusive(["actual-gpu-observation-unavailable"])
            }

            var matchedGroupCount = 0
            var variantPresent = false
            var drawnMaterialIndices = Set<Int>()
            var actualShaderBySlot: [Int: String] = [:]
            var cpuMaterialValues: [[String: Any]] = []
            var observedDrawPaths = Set<String>()
            var failures: [String] = []

            for group in groups {
                guard let batch = group["batch"] as? [String: Any],
                      batch["resourceID"] as? String == resourceID,
                      batch["prototypeID"] as? String == prototypeID else {
                    continue
                }
                matchedGroupCount += 1
                if let digest = (batch["bindingSignatureDigest"] as? [String: Any])?["sha256"] as? String,
                   digest.caseInsensitiveCompare(expectedBindingSignatureDigest) == .orderedSame {
                    variantPresent = true
                } else {
                    failures.append("actual-binding-signature-mismatch")
                }

                guard let actualGroups = group["groups"] as? [[String: Any]],
                      !actualGroups.isEmpty else {
                    failures.append("actual-gpu-group-list-missing")
                    continue
                }
                for actualGroup in actualGroups {
                    let drawPath = actualGroup["drawPath"] as? String ??
                        (actualGroup["modelEntityMesh"] != nil ? "ordinary-model-entity" : "gpu-mesh-instances")
                    observedDrawPaths.insert(drawPath)
                    guard let nativeMesh = (actualGroup["nativeMesh"] as? [String: Any]) ??
                            (actualGroup["modelEntityMesh"] as? [String: Any]) else {
                        failures.append("actual-native-mesh-observation-missing")
                        continue
                    }
                    if nativeMesh["metadataTruncated"] as? Bool == true {
                        failures.append("actual-native-mesh-observation-truncated")
                    }
                    guard let indices = nativeMesh["drawnMaterialIndices"] as? [Int],
                          !indices.isEmpty else {
                        failures.append("actual-drawn-material-indices-missing")
                        continue
                    }
                    drawnMaterialIndices.formUnion(indices)
                    guard let actualMaterials = actualGroup["actualMaterials"] as? [[String: Any]] else {
                        failures.append("actual-material-observation-missing")
                        continue
                    }
                    for material in actualMaterials {
                        guard let slot = material["slot"] as? Int,
                              indices.contains(slot),
                              let shader = material["surfaceShaderName"] as? String else {
                            continue
                        }
                        actualShaderBySlot[slot] = shader
                        if let values = material["cpuMaterialValues"] as? [String: Any] {
                            cpuMaterialValues.append(["slot": slot, "values": values])
                        }
                    }
                }
            }

            guard matchedGroupCount > 0 else {
                return inconclusive(["actual-owner-gpu-group-not-found"])
            }
            guard !drawnMaterialIndices.isEmpty else {
                return inconclusive(failures + ["actual-drawn-material-set-empty"])
            }

            let sortedIndices = Array(drawnMaterialIndices.sorted().prefix(8))
            let missingShaderSlots = sortedIndices.filter { actualShaderBySlot[$0] == nil }
            if !missingShaderSlots.isEmpty {
                failures.append("actual-shader-missing-for-drawn-slot")
            }
            let shaderNames = sortedIndices.compactMap { actualShaderBySlot[$0] }
            var classificationFailures = failures
            if observedDrawPaths.count != 1 {
                classificationFailures.append("actual-draw-path-mixed-or-missing")
            }
            let observedDrawPath = observedDrawPaths.first ?? "unknown"
            let allPrelightShaders = sortedIndices.allSatisfy {
                actualShaderBySlot[$0] == Native29FloorPrelightWitnessPolicy.shaderIdentity
            }
            let allCoverageShaders = sortedIndices.allSatisfy {
                actualShaderBySlot[$0] == Native29FloorPrelightWitnessPolicy.coverageShaderIdentity
            }
            let allWorldPaletteShaders = sortedIndices.allSatisfy {
                actualShaderBySlot[$0] == Native29FloorPrelightWitnessPolicy.worldPaletteShaderIdentity
            }
            let allWorldPaletteClassificationShaders = sortedIndices.allSatisfy {
                actualShaderBySlot[$0] == Native29FloorPrelightWitnessPolicy.worldPaletteClassificationShaderIdentity
            }
            let allWorldPaletteLegacyShaders = sortedIndices.allSatisfy {
                actualShaderBySlot[$0] == Native29FloorPrelightWitnessPolicy.worldPaletteLegacyShaderIdentity
            }
            let allPrelightConstantsShaders = sortedIndices.allSatisfy {
                actualShaderBySlot[$0] == Native29FloorPrelightWitnessPolicy.prelightConstantsShaderIdentity
            }
            let allLitConstantsShaders = sortedIndices.allSatisfy {
                actualShaderBySlot[$0] == Native29FloorPrelightWitnessPolicy.litConstantsShaderIdentity
            }
            let allLitConstantsNeutralNormalShaders = sortedIndices.allSatisfy {
                actualShaderBySlot[$0] == Native29FloorPrelightWitnessPolicy.litConstantsNeutralNormalShaderIdentity
            }
            let allNormalShaders = sortedIndices.allSatisfy {
                actualShaderBySlot[$0] == Native29FloorNumericTransportPolicy.typedShaderIdentity ||
                    actualShaderBySlot[$0] == Native29FloorNumericTransportPolicy.constantsShaderIdentity
            }
            let distinctShaderNames = Set(shaderNames)
            let selectedShader: String
            if allPrelightShaders && missingShaderSlots.isEmpty {
                selectedShader = Native29FloorPrelightWitnessPolicy.shaderIdentity
            } else if allCoverageShaders && missingShaderSlots.isEmpty {
                selectedShader = Native29FloorPrelightWitnessPolicy.coverageShaderIdentity
            } else if allWorldPaletteShaders && missingShaderSlots.isEmpty {
                selectedShader = Native29FloorPrelightWitnessPolicy.worldPaletteShaderIdentity
            } else if allWorldPaletteClassificationShaders && missingShaderSlots.isEmpty {
                selectedShader = Native29FloorPrelightWitnessPolicy.worldPaletteClassificationShaderIdentity
            } else if allWorldPaletteLegacyShaders && missingShaderSlots.isEmpty {
                selectedShader = Native29FloorPrelightWitnessPolicy.worldPaletteLegacyShaderIdentity
            } else if allPrelightConstantsShaders && missingShaderSlots.isEmpty {
                selectedShader = Native29FloorPrelightWitnessPolicy.prelightConstantsShaderIdentity
            } else if allLitConstantsShaders && missingShaderSlots.isEmpty {
                selectedShader = Native29FloorPrelightWitnessPolicy.litConstantsShaderIdentity
            } else if allLitConstantsNeutralNormalShaders && missingShaderSlots.isEmpty {
                selectedShader = Native29FloorPrelightWitnessPolicy.litConstantsNeutralNormalShaderIdentity
            } else if distinctShaderNames.count == 1, let onlyShader = distinctShaderNames.first {
                selectedShader = onlyShader
            } else {
                selectedShader = "unknown"
            }
            let classifiedMode: String?
            if allPrelightShaders && missingShaderSlots.isEmpty {
                classifiedMode = "prelight-color"
            } else if allCoverageShaders && missingShaderSlots.isEmpty {
                classifiedMode = "coverage-marker"
            } else if allWorldPaletteShaders && missingShaderSlots.isEmpty {
                classifiedMode = "world-palette"
            } else if allWorldPaletteClassificationShaders && missingShaderSlots.isEmpty {
                classifiedMode = "world-palette-classification"
            } else if allWorldPaletteLegacyShaders && missingShaderSlots.isEmpty {
                classifiedMode = "world-palette-legacy"
            } else if allPrelightConstantsShaders && missingShaderSlots.isEmpty {
                classifiedMode = "prelight-constants"
            } else if allLitConstantsShaders && missingShaderSlots.isEmpty {
                classifiedMode = "lit-constants"
            } else if allLitConstantsNeutralNormalShaders && missingShaderSlots.isEmpty {
                classifiedMode = "lit-constants-neutral-normal"
            } else if allNormalShaders && missingShaderSlots.isEmpty {
                classifiedMode = "normal"
            } else {
                classifiedMode = nil
            }
            if !variantPresent { classificationFailures.append("actual-binding-variant-missing") }
            if classifiedMode == nil { classificationFailures.append("actual-shader-classification-inconclusive") }
            if native29FloorPrelightWitnessMode == .prelightConstants ||
                native29FloorPrelightWitnessMode == .litConstants ||
                native29FloorPrelightWitnessMode == .litConstantsNeutralNormal {
                let expectedSlots = Set(sortedIndices.prefix(2))
                let observedSlots = Set(cpuMaterialValues.compactMap { $0["slot"] as? Int })
                if !expectedSlots.isSubset(of: observedSlots) {
                    classificationFailures.append("cpu-integrity-token-incomplete")
                }
                if cpuMaterialValues.contains(where: {
                    (($0["values"] as? [String: Any])?["status"] as? String) != "finite" ||
                    (($0["values"] as? [String: Any])?["transport"] as? String) != "CustomMaterial.custom.value"
                }) {
                    classificationFailures.append("cpu-integrity-token-unavailable-or-transport-mismatch")
                }
            } else if native29FloorPrelightWitnessMode == .worldPaletteClassification ||
                native29FloorPrelightWitnessMode == .worldPaletteLegacy {
                let expectedSlots = Set(sortedIndices.prefix(2))
                let observedSlots = Set(cpuMaterialValues.compactMap { $0["slot"] as? Int })
                if !expectedSlots.isSubset(of: observedSlots) {
                    classificationFailures.append("cpu-material-values-incomplete")
                }
                if cpuMaterialValues.contains(where: {
                    (($0["values"] as? [String: Any])?["status"] as? String) == "unavailable"
                }) {
                    classificationFailures.append("cpu-material-values-unavailable")
                }
                if native29FloorPrelightWitnessMode == .worldPaletteLegacy {
                    if cpuMaterialValues.contains(where: {
                        guard let values = $0["values"] as? [String: Any] else { return true }
                        return values["transport"] as? String != "CustomMaterial.custom.value" ||
                            values["status"] as? String != "finite"
                    }) {
                        classificationFailures.append("legacy-cpu-material-value-not-finite-or-transport-mismatch")
                    }
                }
            }
            return [
                "status": classificationFailures.isEmpty ? "observed" : "inconclusive",
                "selectedShader": selectedShader,
                "mode": classifiedMode ?? "unknown",
                "variantPresent": variantPresent,
                "drawPath": observedDrawPath,
                "drawnMaterialIndices": sortedIndices,
                "actualShaders": sortedIndices.map { slot in
                    ["slot": slot, "shader": actualShaderBySlot[slot] ?? "unknown"]
                },
                "cpuMaterialValues": cpuMaterialValues,
                "failures": Array(classificationFailures.prefix(8))
            ]
        }

        let ownerID = "obj-rangelandform-visual-4712"
        let ownerInstance = bakedManifest?.cells.lazy
            .flatMap { $0.instances }
            .first { $0.id == ownerID }
        let prototypeID = ownerInstance?.prototypeID ?? "missing"
        let prototype = bakedManifest?.prototypes.first { $0.id == prototypeID }
        let decision = committedDecision
        let selectedLODID = decision?.selectedLODByInstance[ownerID] ??
            decision?.selectedLODByPrototype[prototypeID] ??
            ownerInstance?.lodID ?? prototype?.lods.first?.id
        let resourceID = prototype?.lods.first { $0.id == selectedLODID }?.resourceID ??
            prototype?.lods.first?.resourceID ?? "missing"
        let ownerBindings = selectedLODID.flatMap { lodID in
            prototype?.lodMaterialBindings[lodID]
        } ?? prototype?.materialBindings ?? [:]
        let ownerBatches = committedInstanceBatches.filter { batch in
            batch.instanceIDs.contains(ownerID) || batch.prototypeID == prototypeID && batch.resourceID == resourceID
        }
        let bindingSignatures = RangeCanonicalWire.utf8Sorted(
            Array(Set(ownerBatches.compactMap(\.materialBindingSignature))))
        let membership: (Set<String>?) -> String = { set in
            guard let set else { return "unspecified" }
            return set.contains(ownerID) ? "true" : "false"
        }

        var failures: [String] = []
        if ownerInstance == nil { failures.append("owner-instance-not-in-committed-manifest") }
        if decision == nil { failures.append("committed-decision-missing") }
        if committedSceneRoot == nil { failures.append("committed-root-missing") }
        if ownerBatches.isEmpty { failures.append("owner-batch-missing") }
        if loader == nil { failures.append("loader-missing") }

        var rootModelEntityCount = 0
        if let committedSceneRoot {
            committedSceneRoot.visit { entity in
                guard let modelEntity = entity as? ModelEntity,
                      modelEntity.model != nil else { return }
                rootModelEntityCount += 1
            }
        }

        let loaderObservation: [String: Any]
        var floorPrelightObservation: [String: Any]
        let worldIlluminationObservation: [String: Any]
        if let loader {
            loaderObservation = loader.native29LandformWitness(
                resourceID: resourceID,
                materialBindingSignatures: bindingSignatures)
            floorPrelightObservation = loader.native29FloorPrelightWitness(
                resourceID: resourceID,
                bindings: ownerBindings)
            worldIlluminationObservation = loader.native29SourceWorldWitness(
                resourceID: RangeBakedSourceWorldIlluminationProgram.expectedEnvironmentResourceID)
        } else {
            loaderObservation = ["status": "unavailable"]
            floorPrelightObservation = ["status": "incomplete", "failure": "loader-missing"]
            worldIlluminationObservation = ["status": "incomplete", "failure": "loader-missing"]
        }

        let expectedFloorBindingDigest =
            floorPrelightObservation["bindingSignatureDigest"] as? String ?? ""
        floorPrelightObservation["actualDispatch"] = actualFloorPrelightDispatch(
            from: actualGPUObservation,
            resourceID: resourceID,
            prototypeID: prototypeID,
            expectedBindingSignatureDigest: expectedFloorBindingDigest)

        let contextIdentity = pairedContext?.identity
        if actualGPUObservation["status"] as? String != "observed" {
            failures.append("actual-gpu-observation-incomplete")
        }
        let status = failures.isEmpty ? "observed" : "incomplete-committed-observation"
        let object: [String: Any] = [
            "schema": "native29-landform-witness.v2",
            "status": status,
            "mode": "diagnosticValidation",
            "ownerInstanceID": ownerID,
            "contextIdentity": [
                "visualManifestSHA256": boundedString(contextIdentity?.visualManifestSHA256 ?? "missing", maxBytes: 64),
                "physicsSHA256": boundedString(contextIdentity?.physicsSHA256 ?? "missing", maxBytes: 64),
                "geometrySourceSHA256": boundedString(contextIdentity?.geometrySourceSHA256 ?? "missing", maxBytes: 64),
                "cameraSourceSHA256": boundedString(contextIdentity?.cameraSourceSHA256 ?? "missing", maxBytes: 64),
                "visualSceneID": boundedString(contextIdentity?.visualSceneID ?? "missing", maxBytes: 64),
                "physicsSceneID": boundedString(contextIdentity?.physicsSceneID ?? "missing", maxBytes: 64)
            ],
            "committedTransaction": [
                "acknowledgedGeneration": acknowledgedToken.generation,
                "acknowledgedResourceCount": acknowledgedToken.resourceIDs.count,
                "acknowledgedTrajectoryEpoch": acknowledgedToken.trajectoryEpoch,
                "acknowledgedAttempt": acknowledgedAttempt,
                "acknowledgedRootObject": String(describing: ObjectIdentifier(acknowledgedRoot)),
                "generation": committedSceneGeneration,
                "trajectoryEpoch": trajectoryLease.epoch,
                "decisionIdentityDigest": committedDecisionIdentity.map(opaqueDigest) ?? opaqueDigest("missing"),
                "rootChildCount": committedSceneRoot.map { Array($0.children).count } ?? 0,
                "rootModelEntityCount": rootModelEntityCount,
                "ownerBatchPresent": !ownerBatches.isEmpty,
            ],
            "decision": [
                "visible": membership(decision?.visibleInstanceIDs),
                "selected": membership(decision?.selectedInstanceIDs),
                "assembly": membership(decision?.assemblyInstanceIDs),
                "selectionPolicyIdentityDigest": decision?.selectionPolicyIdentity.map(opaqueDigest) ?? opaqueDigest("none"),
                "profileQualificationIdentityDigest": decision?.profileQualificationIdentity.map(opaqueDigest) ?? opaqueDigest("none"),
                "visibleCellCount": decision?.visibleCellIDs.count ?? 0,
                "requiredResourceCount": decision?.requiredResourceIDs.count ?? 0,
                "residentResourceCount": committedResourceIDs.count
            ],
            "owner": [
                "prototypeID": boundedString(prototypeID),
                "lodID": boundedString(selectedLODID ?? "missing"),
                "resourceID": boundedString(resourceID),
                "batchCount": ownerBatches.count,
                "bindingSignatureDigests": bindingSignatures.prefix(2).map(opaqueDigest),
                "batchKeyDigests": ownerBatches.prefix(2).map { opaqueDigest($0.batchKey) },
                "materialRoles": ownerBatches.prefix(2).map { boundedString($0.materialRole.rawValue, maxBytes: 64) },
                "twinSunRoles": ownerBatches.prefix(2).map {
                    boundedString(String($0.twinSunRole.rawValue), maxBytes: 32)
                }
            ],
            "loader": loaderObservation,
            "floorPrelight": floorPrelightObservation,
            "worldIllumination": worldIlluminationObservation,
            "actualGPU": actualGPUObservation,
            "failures": failures
        ]
        _ = Native29LandformWitnessStore.shared.write(object)
    }
#endif

    /// Rejects a stale UIViewRepresentable value before it can attach a root,
    /// allocate GPU groups, or apply a camera. SwiftUI may deliver an older
    /// value after a newer staged transaction has already become authoritative.
    func preflightUIKitHandoff(root: Entity,
                               rootGeneration: UInt64,
                               attempt: UInt64,
                               offeredCommit: RangeRenderedCommit?) -> Bool {
        guard bakedSceneRoot === root else { return false }
        if let offeredCommit {
            guard pendingRenderedCommit == offeredCommit,
                  offeredCommit.trajectoryEpoch == trajectoryLease.epoch,
                  attempt == renderAttemptSerial,
                  renderAdmissionState.isCurrent(offeredCommit, attempt: attempt) else { return false }
            // Acquire the lease before the root becomes visible. The
            // synchronous recordUIKitHandoff call repeats this protection
            // after camera application and records the displayed snapshot.
            return coordinator?.protectPresented(resourceIDs: offeredCommit.resourceIDs) ?? false
        }
        // A nil commit is only valid for the actual UIKit-acknowledged root.
        // In particular, a superseded candidate must not pass merely because
        // supersession cleared its pending token while leaving its published
        // generation in a SwiftUI value.
        guard pendingRenderedCommit == nil,
              let committedSceneRoot,
              root === committedSceneRoot,
              rootGeneration == committedSceneGeneration,
              // A nil commit is an update for the physically committed root,
              // so its environment/sky/light must also be the committed
              // snapshot. A mutable successor lighting value can never pass
              // this preflight while its root awaits a token.
              bakedLighting == committedLighting else { return false }
        return true
    }

    func acknowledgeRenderedCommit(token: RangeRenderHandoffToken,
                                   attempt: UInt64,
                                   root: Entity,
                                   actualGPUObservationProvider: (() -> [String: Any])? = nil) {
        guard token.trajectoryEpoch == trajectoryLease.epoch else { return }
        let isCurrentPending: Bool
        if let pending = pendingRenderedCommit,
           pending == token,
           bakedSceneRoot === root,
           renderAdmissionState.isCurrent(pending, attempt: attempt) {
            isCurrentPending = true
        } else {
            isCurrentPending = false
        }
        let isPresentedLease = renderAdmissionState.presented == token &&
            renderAdmissionState.presentedAttempt == attempt &&
            pendingRenderedCommit == nil &&
            committedSceneRoot === root &&
            committedSceneGeneration == token.generation &&
            committedResourceIDs == token.resourceIDs
        guard isCurrentPending || isPresentedLease else { return }
        guard let coordinator else { return }
        let leaseCommitted: Bool
        if isCurrentPending {
            leaseCommitted = coordinator.commitRendered(generation: token.generation, resourceIDs: token.resourceIDs) ||
                (isPresentedLease && coordinator.commitPresented(resourceIDs: token.resourceIDs))
        } else {
            leaseCommitted = isPresentedLease && coordinator.commitPresented(resourceIDs: token.resourceIDs)
        }
        guard leaseCommitted else { return }
        if isCurrentPending, let pending = pendingRenderedCommit {
            guard renderAdmissionState.acknowledge(pending, attempt: attempt) else { return }
            pendingRenderedCommit = nil
            _ = completeResidencyHandoff(generation: pending.generation, attempt: attempt)
#if DEBUG && targetEnvironment(simulator)
            publishNative29CameraAckWitnessIfCurrent(token: pending, attempt: attempt)
#endif
#if DEBUG
            native29LoadingTrace.mark(phase: "render-ack")
#if DEBUG && targetEnvironment(simulator)
            writeNative29LandformWitnessIfNeeded(
                acknowledgedToken: pending,
                acknowledgedAttempt: attempt,
                acknowledgedRoot: root,
                actualGPUObservation: actualGPUObservationProvider?() ?? [
                    "status": "unavailable",
                    "reason": "ack-callback-not-bound"
                ])
#endif
#endif
        }
    }

    func acknowledgeGPUAdmissionFailure(_ message: String, generation: UInt64, attempt: UInt64, failedRoot: Entity) {
        // A delayed failure from an older asynchronous install must not clear
        // a newer staged transaction. The root identity, generation, attempt,
        // and still-pending token must all describe the current transaction.
        guard bakedSceneGeneration == generation,
              bakedSceneRoot === failedRoot,
              let pending = pendingRenderedCommit,
              renderAdmissionState.isCurrent(pending, attempt: attempt),
              renderAttemptSerial == attempt else { return }
#if DEBUG
        native29LoadingTrace.mark(phase: "render-failure")
#endif
#if DEBUG
        if presentationMode == .diagnosticValidation {
            native29RangeLogger.error("diagnostic Native29 renderer readiness failed: \(message, privacy: .public)")
        }
#endif
        let roleScopedFailure = roleScopedCasterAdmissionFailed
        // The pending root token can outlive the loader await that created it.
        // If a newer intent has already rebound the loader while building its
        // turf batches, an old UIKit callback must not restore the committed
        // Q/P policy over that successor.  The policy token is the ownership
        // fence; equal values are allowed only for the same pending root.
        if let pendingPolicy = pendingForestShadowPolicy,
           forestShadowLoaderOwnerToken != pendingPolicy.token {
            return
        }
        guard renderAdmissionState.reject(pending, attempt: attempt) else { return }
        _ = completeResidencyHandoff(generation: pending.generation, attempt: attempt)
        pendingRenderedCommit = nil
        pendingPresentation = nil
        // Preflight protects incoming IDs before UIKit mutates the view. A
        // failed GPU admission must drop that provisional protection and keep
        // only the last physically presented lease.
        _ = coordinator?.commitPresented(resourceIDs: committedResourceIDs)
        // Restore the coupled field/material policy before publishing the old
        // root. The root and its light layers must never be paired with a
        // candidate field decision after UIKit rejected the handoff.
        restoreFieldTransaction(enabled: committedForestShadowConsumerEnabled,
                                ready: committedForestShadowFieldConsumerReady,
                                profile: committedForestShadowProfile)
        forestShadowLoaderOwnerToken = committedForestShadowPolicy?.token
        if let committedSceneRoot {
            // updateUIView already rolled back the UIKit attachment. Restore
            // the model-side snapshot too, otherwise SwiftUI keeps publishing
            // the detached failed root and retries it on every state update.
            bakedSceneRoot = committedSceneRoot
            bakedSceneGeneration = committedSceneGeneration
            publishInstanceBatches(committedInstanceBatches)
            cameraSample = committedCameraSample
            renderedCameraID = committedRenderedCameraID
            renderedTargetID = committedRenderedTargetID
            renderedViewport = committedRenderedViewport
            bakedEnvironment = committedEnvironment
            bakedCameraSky = committedCameraSky
            bakedLighting = committedLighting
            renderedContentSignature = committedContentSignature
        } else {
            // There is no displayed transaction to retain on initial creation.
            bakedSceneRoot = nil
            bakedSceneGeneration = 0
            publishInstanceBatches([])
        }
        residencyStatus = "Native29 visual package unavailable · \(message)"
        assetStatus = "Native29 visual package unavailable · GPU admission failed"
        startupState = .failed(stage: .scenePreparation, message: message)
        roleScopedCasterAdmissionFailed = false
        if roleScopedFailure {
            replanConservativeAfterForestProofFailure(
                intentSerial: trajectoryLease.residencySerial,
                message: "role-scoped caster material unavailable")
        }
    }

    private struct PreparedContentSignatures: @unchecked Sendable {
        let staticResourceIDsByCellID: [String: [String]]
        let instanceIDsByCellID: [String: [String]]
        let instanceBaseSignatures: [String: String]
        let instancePrototypeIDs: [String: String]
        let instanceDefaultLODs: [String: String]
        let instanceResourcesByLOD: [String: [String: String]]
        let instanceMaterialsByLOD: [String: [String: String]]
        let materialSignatures: [String: String]
        let resourceSignatures: [String: String]
        let resourceDependencyIDs: [String: [String]]
    }

    private func publishContentSignatures(_ prepared: PreparedContentSignatures) {
        contentStaticResourceIDsByCellID = prepared.staticResourceIDsByCellID
        contentInstanceIDsByCellID = prepared.instanceIDsByCellID
        contentInstanceBaseSignatures = prepared.instanceBaseSignatures
        contentInstancePrototypeIDs = prepared.instancePrototypeIDs
        contentInstanceDefaultLODs = prepared.instanceDefaultLODs
        contentInstanceResourcesByLOD = prepared.instanceResourcesByLOD
        contentInstanceMaterialsByLOD = prepared.instanceMaterialsByLOD
        contentMaterialSignatures = prepared.materialSignatures
        contentResourceSignatures = prepared.resourceSignatures
        contentResourceDependencyIDs = prepared.resourceDependencyIDs
    }

    /// The authenticated child-partition toggle can change the pure binding
    /// inputs after initial publication. This compatibility refresh is only
    /// reached by a residency transaction after the detached initial build;
    /// the initial 128 MB manifest signature work stays off-main.
    private func prepareContentSignatures(_ manifest: RangeBakedAssetManifest) {
        publishContentSignatures(Self.makeContentSignatures(
            manifest,
            verifiedChildPartitionSelection: loader?.verifiedChildPartitionSelection == true))
    }

    private nonisolated static func makeContentSignatures(_ manifest: RangeBakedAssetManifest,
                                                           verifiedChildPartitionSelection: Bool) -> PreparedContentSignatures {

        var staticResourceIDsByCellID: [String: [String]] = [:]
        var instanceIDsByCellID: [String: [String]] = [:]
        var instanceBaseSignatures: [String: String] = [:]
        var instancePrototypeIDs: [String: String] = [:]
        var instanceDefaultLODs: [String: String] = [:]
        var instanceResourcesByLOD: [String: [String: String]] = [:]
        var instanceMaterialsByLOD: [String: [String: String]] = [:]
        let resourceIdentityTokens = Dictionary(uniqueKeysWithValues: manifest.resources.map {
            ($0.id, resourceIdentityToken($0))
        })
        let resourcesByID = Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })
        let materialSignatures = Dictionary(uniqueKeysWithValues: manifest.materials.map {
            ($0.id, immutableMaterialSignature($0, resourceIdentityTokens: resourceIdentityTokens, resourcesByID: resourcesByID))
        })
        var preparedResourceSignatures: [String: String] = [:]
        var preparedResourceDependencies: [String: [String]] = [:]
        for resource in manifest.resources {
            var value = "\(resourceIdentityTokens[resource.id] ?? resourceIdentityToken(resource))"
            // A typed Source World program changes the bytes/semantics of the
            // environment receiver even when the EXR resource ID and SHA are
            // unchanged. Keep the legacy nil-program token byte-compatible,
            // but never let an unscaled receiver satisfy a typed lease.
            if resource.kind == .environment,
               manifest.lighting?.environmentResourceID == resource.id,
               let program = manifest.lighting?.sourceWorldIlluminationProgram {
                value += ":sourceWorldProgram=\((try? program.fingerprint()) ?? "invalid")"
            }
            var bindingsBySlot: [String: String] = [:]
            for prototype in manifest.prototypes {
                for lod in prototype.lods {
                    let bindings = prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings
                    if lod.resourceID == resource.id {
                        for binding in bindings {
                            bindingsBySlot["\(prototype.id)/\(lod.id)/\(binding.key)"] = binding.value
                        }
                    }
                    for child in (verifiedChildPartitionSelection ? (prototype.partitionedChildren ?? []) : []) where child.resourceID == resource.id {
                        guard let childBindings = rangePartitionedChildBindings(
                            child,
                            prototypeID: prototype.id,
                            manifest: manifest,
                            parentBindings: bindings,
                            verifiedChildPartitionSelection: verifiedChildPartitionSelection) else {
                            // Keep an explicit invalid proof token in the
                            // resource signature. This preserves cache
                            // invalidation while ensuring the child is never
                            // admitted by silently omitting its dependency
                            // closure; applyBakedScene fails closed on the
                            // same missing typed proof before assembly.
                            bindingsBySlot["child/\(prototype.id)/\(lod.id)/invalid-child-proof"] = "missing-child-proof"
                            continue
                        }
                        for binding in childBindings {
                            bindingsBySlot["child/\(prototype.id)/\(lod.id)/\(binding.key)"] = binding.value
                        }
                    }
                }
            }
            if let stream = resource.turfSpatial {
                let mapped = Set(stream.variantPrototypeIDs.values).compactMap { prototypeID in manifest.prototypes.first(where: { $0.id == prototypeID }) }
                for prototype in mapped {
                    for lod in prototype.lods {
                        let bindings = prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings
                        for binding in bindings {
                            bindingsBySlot["stream/\(prototype.id)/\(lod.id)/\(binding.key)"] = binding.value
                        }
                    }
                }
                let operation = stream.operation.map { admission in
                    ":operation:\(admission.stage):\(admission.status):\(admission.operationResourceID ?? ""):\(admission.operationVersion ?? ""):admitted=\(admission.admitted)"
                } ?? ":operation:basic-authored-affine-v1"
                value += ":stream:\(stream.streamSHA256):\(stream.sourceHash):fields=\(RangeCanonicalWire.utf8Sorted(stream.fieldResourceIDs).joined(separator: ","))\(operation)"
                if let sparseRows = stream.sparseLODResources, !sparseRows.isEmpty {
                    let sparse = sparseRows.sorted {
                        $0.resourceID == $1.resourceID ? $0.tier < $1.tier : RangeCanonicalWire.utf8OrdinalLess($0.resourceID, $1.resourceID)
                    }.map {
                        "\($0.resourceID):\($0.tier):\($0.chunkCell):\($0.triangleCount):\($0.vertexCount):\($0.boundsRK.map { String($0) }.joined(separator: ",")):\($0.heightToneUV1)"
                    }.joined(separator: "|")
                    value += ":sparseRows:\(sparse)"
                }
            }
            // RangeLandform retains a twelve-slot authored table, while the
            // qualified meshbin has faces only in slot0/slot1. Keep the full
            // binding table in the content signature for provenance, but do
            // not pull unused declared aliases into the lease dependency
            // closure or make their field handles a readiness requirement.
            let materialIDs = Set(bindingsBySlot.compactMap { key, materialID in
                guard resource.id == "model-prototype-23be4ee19d78e7b2" else { return materialID }
                return (key.hasSuffix("/slot0") || key.hasSuffix("/slot1")) ? materialID : nil
            })
            let bindings = bindingsBySlot.sorted { RangeCanonicalWire.utf8OrdinalLess($0.key, $1.key) }.map { binding in
                "\(binding.key)=\(binding.value):\(materialSignatures[binding.value] ?? "missing")"
            }.joined(separator: "|")
            value += ":bindings=\(bindings)"
            let materialDependencies = materialIDs.flatMap { materialID -> [String] in
                guard let material = manifest.materials.first(where: { $0.id == materialID }) else {
                    return []
                }
                return Array(material.mapResourceIDs.values)
            }
            let dependencyIDs = Set(resource.dependencies)
                .union(materialDependencies)
                .union(resource.turfSpatial?.fieldResourceIDs ?? [])
            let dependencyTokens = RangeCanonicalWire.utf8Sorted(Array(dependencyIDs)).map { dependencyID in
                "\(dependencyID)=\(resourceIdentityTokens[dependencyID] ?? "missing")"
            }.joined(separator: ",")
            value += ":dependencies=\(dependencyTokens)"
            preparedResourceDependencies[resource.id] = RangeCanonicalWire.utf8Sorted(Array(dependencyIDs))
            preparedResourceSignatures[resource.id] = value
        }
        let resourceDependencyIDs = preparedResourceDependencies
        let resourceSignatures = preparedResourceSignatures
        let materials = materialSignatures
        let prototypes = Dictionary(uniqueKeysWithValues: manifest.prototypes.map { ($0.id, $0) })
        for cell in manifest.cells {
            staticResourceIDsByCellID[cell.id] = RangeCanonicalWire.utf8Sorted(cell.staticResourceIDs)
            let instances = cell.instances.sorted { RangeCanonicalWire.utf8OrdinalLess($0.id, $1.id) }
            instanceIDsByCellID[cell.id] = instances.map(\.id)
            for instance in instances {
                instancePrototypeIDs[instance.id] = instance.prototypeID
                let sourceRandomSignature = instance.sourceRandom.map { String($0) } ?? "missing"
                let visibilityCellSignature = RangeCanonicalWire.utf8Sorted(instance.visibilityCellIDs ?? []).joined(separator: ",")
                let overrideSignature = RangeCanonicalWire.utf8Sorted(Array((instance.lodTransformColumnMajorOverrides ?? [:]).keys)).map { lodID in
                    let values = instance.lodTransformColumnMajorOverrides?[lodID] ?? []
                    return "\(lodID)=\(values.map { String($0) }.joined(separator: ","))"
                }.joined(separator: "|")
                instanceBaseSignatures[instance.id] = "\(instance.id):prototype:\(instance.prototypeID):transform:\(instance.transformColumnMajor.map { String($0) }.joined(separator: ",")):lodOverrides:\(overrideSignature):sourceRandom:\(sourceRandomSignature):visibilityCells:\(visibilityCellSignature)"
                guard let prototype = prototypes[instance.prototypeID] else { continue }
                instanceDefaultLODs[instance.id] = instance.lodID ?? prototype.lods.first?.id ?? "missing-lod"
                var resourcesByLOD: [String: String] = [:]
                var materialsByLOD: [String: String] = [:]
                for lod in prototype.lods {
                    resourcesByLOD[lod.id] = lod.resourceID
                    let bindings = prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings
                    materialsByLOD[lod.id] = bindings.sorted { RangeCanonicalWire.utf8OrdinalLess($0.key, $1.key) }.map { binding in
                        "\(binding.key)=\(binding.value):\(materials[binding.value] ?? "missing")"
                    }.joined(separator: "|")
                }
                instanceResourcesByLOD[instance.id] = resourcesByLOD
                instanceMaterialsByLOD[instance.id] = materialsByLOD
            }
        }
        return PreparedContentSignatures(
            staticResourceIDsByCellID: staticResourceIDsByCellID,
            instanceIDsByCellID: instanceIDsByCellID,
            instanceBaseSignatures: instanceBaseSignatures,
            instancePrototypeIDs: instancePrototypeIDs,
            instanceDefaultLODs: instanceDefaultLODs,
            instanceResourcesByLOD: instanceResourcesByLOD,
            instanceMaterialsByLOD: instanceMaterialsByLOD,
            materialSignatures: materialSignatures,
            resourceSignatures: resourceSignatures,
            resourceDependencyIDs: resourceDependencyIDs)
    }

    private nonisolated static func stableDigest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated static func resourceIdentityToken(_ resource: RangeBakedResource) -> String {
        let uvNames = resource.uvNames.map { RangeCanonicalWire.utf8Sorted($0).joined(separator: ",") } ?? "nil"
        let attributeContract = resource.attributeContract ?? "nil"
        let auxiliary = resource.auxiliaryUV0.map {
            "\($0.schemaVersion):\($0.sourceMeshbinSHA256):lookup=\($0.textureLookupAllowed):invalid=\($0.invalidTBNLoopCount ?? 0)"
        } ?? "nil"
        let roofFrame = resource.roofFrame.map {
            "\($0.schemaVersion):\($0.candidateSHA256):lookup=\($0.textureLookupAllowed):invalid=\($0.invalidTBNLoopCount ?? 0)"
        } ?? "nil"
        let policy = resource.textureDecode == nil ? "" : ":textureDecode=\((try? RangeTextureDecodeContract.contentKey(for: resource).canonicalDigest) ?? "invalid")"
        return "resource=\(resource.id):kind=\(resource.kind.rawValue):sha=\(resource.sha256):semantic=\(resource.semantic ?? ""):format=\(resource.format ?? ""):colorSpace=\(resource.colorSpace ?? ""):dims=\(resource.width ?? 0)x\(resource.height ?? 0):mips=\(resource.mipLevels ?? 0):channels=\(resource.channels ?? 0):decoded=\(resource.estimatedDecodedBytes):uv=\(uvNames):attribute=\(attributeContract):aux=\(auxiliary):roof=\(roofFrame)\(policy)"
    }

    private nonisolated static func immutableMaterialSignature(_ material: RangeBakedMaterial,
                                                               resourceIdentityTokens: [String: String] = [:], resourcesByID: [String: RangeBakedResource]) -> String {
        let coordinates = (material.textureCoordinates ?? [:]).sorted { RangeCanonicalWire.utf8OrdinalLess($0.key, $1.key) }.map { entry in
            let c = entry.value
            return "\(entry.key)=uv\(c.uvIndex):\(c.uvName ?? ""):\(c.scale.map { String($0) }.joined(separator: ",")):\(c.offset.map { String($0) }.joined(separator: ",")):\(c.rotationRadians):tangent=\(c.tangentUVIndex.map { String($0) } ?? "nil")"
        }.joined(separator: ",")
        let maps = material.mapResourceIDs.sorted { RangeCanonicalWire.utf8OrdinalLess($0.key, $1.key) }.map {
            "\($0.key)=\($0.value):\(resourceIdentityTokens[$0.value] ?? "missing")"
        }.joined(separator: ",")
        let scalars = material.scalarParameters.sorted { RangeCanonicalWire.utf8OrdinalLess($0.key, $1.key) }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
        let slots = material.slotBindings.sorted { RangeCanonicalWire.utf8OrdinalLess($0.key, $1.key) }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
        let grass = material.grassField.map { binding in
            let broad = binding.broadTone.map { "\($0.position):\($0.colorLinear.r),\($0.colorLinear.g),\($0.colorLinear.b),\($0.colorLinear.a)" }.joined(separator: ";")
            let root = binding.rootToCut.map { "\($0.position):\($0.colorLinear.r),\($0.colorLinear.g),\($0.colorLinear.b),\($0.colorLinear.a)" }.joined(separator: ";")
            return "\(binding.fieldResourceID):\(binding.sourceMaterialName):\(binding.baseColorLinear.x),\(binding.baseColorLinear.y),\(binding.baseColorLinear.z):\(broad):\(root):\(binding.daylightReflectanceLinear.x),\(binding.daylightReflectanceLinear.y),\(binding.daylightReflectanceLinear.z):\(binding.leafNormalWeight),\(binding.rootNormalWeight):\(binding.sourceRootNormal.x),\(binding.sourceRootNormal.y),\(binding.sourceRootNormal.z):\(binding.sourceNormalSpace):\(binding.sourceAttributeEncoding ?? "missing"):\(binding.roughness),\(binding.specularIORLevel),\(binding.translucentMix)"
        } ?? ""
        let floor = material.floorField.map { binding in
            let compatibility = binding.compatibilityTextureResourceID ?? "nil"
            return "\(binding.schemaVersion):\(binding.sourceMaterialName):\(binding.microColorResourceID),\(binding.microAOResourceID),\(binding.heightResourceID),\(binding.macroWorldPaletteResourceID),\(binding.macroMowingToneResourceID),\(compatibility):\(binding.sourceCoordinateEncoding):\(binding.microMappingScale.x),\(binding.microMappingScale.y),\(binding.microRotationRadians),\(binding.fineScanScale):\(binding.macroMinimumSourceXY.x),\(binding.macroMinimumSourceXY.y),\(binding.macroMaximumSourceXY.x),\(binding.macroMaximumSourceXY.y):\(binding.scanFromMinimum),\(binding.scanFromMaximum),\(binding.scanToMinimum),\(binding.scanToMaximum):\(binding.heightFromMinimum),\(binding.heightFromMaximum),\(binding.heightToMinimum),\(binding.heightToMaximum),\(binding.bumpDistanceMeters),\(binding.bumpFilterWidth ?? 0.1):\(binding.mowingStrength),\(binding.ambientOcclusionStrength),\(binding.normalStrength),\(binding.sourceZCoverageMeters):\(binding.formula)"
        } ?? ""
        let live = material.floorLive.map { binding in
            let bounds = binding.sourceBoundsNative.sorted { RangeCanonicalWire.utf8OrdinalLess($0.key, $1.key) }
                .map { "\($0.key)=\($0.value.map { String($0) }.joined(separator: ","))" }
                .joined(separator: ";")
            let images = binding.imageResourceIDs.sorted { RangeCanonicalWire.utf8OrdinalLess($0.key, $1.key) }
                .map { "\($0.key)=\($0.value)" }.joined(separator: ",")
            let program = binding.program.sorted { RangeCanonicalWire.utf8OrdinalLess($0.key, $1.key) }
                .map { "\($0.key)=\($0.value)" }.joined(separator: ",")
            let parameters = binding.parameters.sorted { RangeCanonicalWire.utf8OrdinalLess($0.key, $1.key) }
                .map { "\($0.key)=\($0.value)" }.joined(separator: ",")
            let ramps = binding.ramps.sorted { RangeCanonicalWire.utf8OrdinalLess($0.key, $1.key) }.map { entry in
                let values = entry.value.map { "\($0.position):\($0.colorLinear.r),\($0.colorLinear.g),\($0.colorLinear.b),\($0.colorLinear.a)" }.joined(separator: ";")
                return "\(entry.key)=\(values)"
            }.joined(separator: "|")
            let uv = binding.uvContract.sorted { RangeCanonicalWire.utf8OrdinalLess($0.key, $1.key) }
                .map { "\($0.key)=\($0.value)" }.joined(separator: ",")
            let generated = binding.generatedBoundsNativeByResourceID?.sorted { RangeCanonicalWire.utf8OrdinalLess($0.key, $1.key) }
                .map { "\($0.key)=\($0.value.map { String($0) }.joined(separator: ","))" }
                .joined(separator: ";") ?? "nil"
            return "\(binding.schemaVersion):\(binding.sourceHash):\(binding.sourceMaterialName):\(binding.recipeID):\(binding.status):\(binding.sourceCoordinateEncoding):owners=\(binding.ownerCount):\(binding.ownerNames.joined(separator: ",")):\(bounds):generated=\(generated):images=\(images):program=\(program):parameters=\(parameters):ramps=\(ramps):render=\(binding.renderMethod ?? ""):\(binding.blendMethod ?? ""):backface=\(binding.useBackfaceCulling.map(String.init) ?? "nil"):\(uv)"
        } ?? ""
        let opacityMode = material.opacityMode ?? ""
        let recipe = material.shaderRecipeID ?? ""
        let contract = material.shaderContractID ?? ""
        let provenanceDigest = material.shaderProvenance.map(Self.stableDigest) ?? "nil"
        let randomInvariant = material.sourceMaterialRandomInvariant.map { ":sourceMaterialRandomInvariant=\($0.identity)" } ?? ""
        let typed = (material.sourceImageGrade == nil ? "" : ":sourceImageGrade=\(material.sourceMaterialClosureDigest(resourcesByID: resourcesByID))") +
            (material.sourceNormalMap == nil ? "" : ":sourceNormalMap=\(material.sourceMaterialClosureDigest(resourcesByID: resourcesByID))")
        let payload = "\(material.id):\(material.mode.rawValue):\(opacityMode):doubleSided=\(material.doubleSided == true):recipe=\(recipe):\(contract):coords=\(coordinates):maps=\(maps):scalars=\(scalars):slots=\(slots):grass=\(grass):floor=\(floor):live=\(live)\(randomInvariant):provenance=\(provenanceDigest)\(typed)"
        return "sha256:\(Self.stableDigest(payload))"
    }

    private func sceneContentSignature(decision: RangeResidencyDecision,
                                       residentResourceIDs: Set<String>,
                                       forestShadowConsumerEnabled: Bool = false,
                                       forestShadowProfileID: String? = nil) -> RangeRenderContentSignature {
        guard bakedManifest != nil else { return RangeRenderContentSignature([]) }
        var components: [String] = [
            "visible:\(RangeCanonicalWire.utf8Sorted(Array(decision.visibleCellIDs)).joined(separator: ","))",
            "assemblyCells:\(RangeCanonicalWire.utf8Sorted(Array(decision.assemblyCellIDs ?? decision.visibleCellIDs)).joined(separator: ","))",
            "assemblyInstances:\(decision.assemblyInstanceIDs.map { RangeCanonicalWire.utf8Sorted(Array($0)).joined(separator: ",") } ?? "legacy")",
            "required:\(RangeCanonicalWire.utf8Sorted(Array(decision.requiredResourceIDs)).joined(separator: ","))",
            "fixedFanViews:\(decision.selectedFixedFanViewByPrototype.sorted { RangeCanonicalWire.utf8OrdinalLess($0.key, $1.key) }.map { "\($0.key)=\($0.value)" }.joined(separator: ","))",
            "fixedFanSecondaryViews:\(decision.selectedFixedFanSecondaryViewByPrototype.sorted { RangeCanonicalWire.utf8OrdinalLess($0.key, $1.key) }.map { "\($0.key)=\($0.value)" }.joined(separator: ","))",
            "fixedFanInstanceViews:\(decision.selectedFixedFanViewByInstance.sorted { RangeCanonicalWire.utf8OrdinalLess($0.key, $1.key) }.map { "\($0.key)=\($0.value)" }.joined(separator: ","))",
            "fixedFanSecondaryInstanceViews:\(decision.selectedFixedFanSecondaryViewByInstance.sorted { RangeCanonicalWire.utf8OrdinalLess($0.key, $1.key) }.map { "\($0.key)=\($0.value)" }.joined(separator: ","))",
            "forestShadowConsumerEnabled:\(forestShadowConsumerEnabled)",
            "forestShadowProfile:\(forestShadowProfileID ?? (forestShadowConsumerEnabled ? loader?.forestShadowProfileID : nil) ?? "base")",
            "roleScopedSelection:\(decision.selectionPolicyIdentity ?? "legacy")",
            "profileQualification:\(decision.profileQualificationIdentity ?? "sealed")",
            "verifiedChildPartitions:\(decision.usesVerifiedChildPartitions ? "verified" : "conservative")",
            "roleScopedSelectedInstances:\(decision.selectedInstanceIDs.map { RangeCanonicalWire.utf8Sorted(Array($0)).joined(separator: ",") } ?? "legacy")",
            "roleScopedSelectedStatic:\(decision.selectedStaticResourceIDs.map { RangeCanonicalWire.utf8Sorted(Array($0)).joined(separator: ",") } ?? "legacy")",
            "roleScopedSunA:\(RangeCanonicalWire.utf8Sorted(Array(decision.selectedSunAInstanceIDs)).joined(separator: ","))|\(RangeCanonicalWire.utf8Sorted(Array(decision.selectedSunAStaticResourceIDs)).joined(separator: ","))",
            "roleScopedSunB:\(RangeCanonicalWire.utf8Sorted(Array(decision.selectedSunBInstanceIDs)).joined(separator: ","))|\(RangeCanonicalWire.utf8Sorted(Array(decision.selectedSunBStaticResourceIDs)).joined(separator: ","))"
        ]
        // Preserve the legacy scene identity byte-for-byte when no
        // authenticated invariant was selected.  Empty optional maps are
        // metadata absence, not meaningful identity components.
        if !decision.selectedFixedFanInvariantIdentityByPrototype.isEmpty {
            components.append("fixedFanInvariantByPrototype:\(decision.selectedFixedFanInvariantIdentityByPrototype.sorted { RangeCanonicalWire.utf8OrdinalLess($0.key, $1.key) }.map { "\($0.key)=\($0.value)" }.joined(separator: ","))")
        }
        if !decision.selectedFixedFanInvariantIdentityByInstance.isEmpty {
            components.append("fixedFanInvariantByInstance:\(decision.selectedFixedFanInvariantIdentityByInstance.sorted { RangeCanonicalWire.utf8OrdinalLess($0.key, $1.key) }.map { "\($0.key)=\($0.value)" }.joined(separator: ","))")
        }
        for resourceID in RangeCanonicalWire.utf8Sorted(Array(decision.requiredResourceIDs)) {
            guard let resourceSignature = contentResourceSignatures[resourceID] else {
                components.append("resource:\(resourceID):missing-manifest")
                continue
            }
            components.append("resource:\(resourceID):\(resourceSignature):resident:\(residentResourceIDs.contains(resourceID))")
        }
        for cellID in RangeCanonicalWire.utf8Sorted(Array(decision.assemblyCellIDs ?? decision.visibleCellIDs)) {
            guard let staticResourceIDs = contentStaticResourceIDsByCellID[cellID],
                  let instanceIDs = contentInstanceIDsByCellID[cellID] else {
                components.append("cell:\(cellID):missing-manifest")
                continue
            }
            for resourceID in staticResourceIDs {
                if let selected = decision.selectedStaticResourceIDs, !selected.contains(resourceID) { continue }
                components.append("static:\(cellID):\(resourceID):\(residentResourceIDs.contains(resourceID))")
            }
            for instanceID in instanceIDs {
                if let assemblyInstances = decision.assemblyInstanceIDs,
                   !assemblyInstances.contains(instanceID) { continue }
                if let selected = decision.selectedInstanceIDs, !selected.contains(instanceID) { continue }
                guard let base = contentInstanceBaseSignatures[instanceID],
                      let prototypeID = contentInstancePrototypeIDs[instanceID] else {
                    components.append("instance:\(instanceID):missing-prototype")
                    continue
                }
                let lodID = decision.selectedLODByInstance[instanceID]
                    ?? decision.selectedLODByPrototype[prototypeID]
                    ?? contentInstanceDefaultLODs[instanceID]
                    ?? "missing-lod"
                let resourceID = contentInstanceResourcesByLOD[instanceID]?[lodID] ?? "missing-resource"
                let materials = contentInstanceMaterialsByLOD[instanceID]?[lodID] ?? "missing-material"
                components.append("instance:\(base):lod:\(lodID):resource:\(resourceID):resident:\(residentResourceIDs.contains(resourceID)):materials:\(materials)")
            }
        }
        return RangeRenderContentSignature(sortedComponents: components)
    }

    /// Reads only the visible stream blocks and turns them into shared
    /// prototype draw batches.  This path intentionally does not add one
    /// RealityKit Entity per point: each output batch is consumed by
    /// `MeshInstancesComponent` on iOS 26+, while the byte-range cache keeps
    /// decoded CPU/GPU costs inside the producer-declared budget.
    private func makeTurfInstanceBatches(decision: RangeResidencyDecision,
                                         residentResourceIDs: Set<String>,
                                         cameraSample: RangeCameraSample?,
                                         profileID: String,
                                         effectiveForestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy?,
                                         requestTicket: RangeResidencyRequestGate.Ticket) async -> [RangeBakedInstanceBatch]? {
        func shouldContinueWork() -> Bool {
            self.residencyRequestGate.shouldContinueWork(
                requestTicket,
                taskIsCancelled: Task.isCancelled)
        }
        guard shouldContinueWork() else { return nil }
        guard let manifest = bakedManifest, let loader else { return [] }
        let cellsByID = Dictionary(uniqueKeysWithValues: manifest.cells.map { ($0.id, $0) })
        let resourcesByID = Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })
        let assemblyCellIDs = decision.assemblyCellIDs ?? decision.visibleCellIDs
        let turfResourceIDs = Set(manifest.resources.filter { $0.kind == .turfSpatialStream }.map(\.id))
        let streamIDs = Set(assemblyCellIDs.flatMap { cellID in
            cellsByID[cellID]?.staticResourceIDs ?? []
        }.filter { turfResourceIDs.contains($0) &&
            (resourcesByID[$0].map(admitsTurfResource) ?? false) &&
            (decision.selectedStaticResourceIDs == nil || decision.selectedStaticResourceIDs!.contains($0)) })
        guard !streamIDs.isEmpty else { return [] }
        // The compact path is the supported Native29 distribution renderer.
        // Older deployment targets retain the package's ordinary USDZ path,
        // but never silently expand millions of stream records into clones.
        guard #available(iOS 26.0, *) else { return nil }
        let prototypes = Dictionary(uniqueKeysWithValues: manifest.prototypes.map { ($0.id, $0) })
        let materials = Dictionary(uniqueKeysWithValues: manifest.materials.map { ($0.id, $0) })
        guard let profile = manifest.profiles.first(where: { $0.id == profileID }) ?? manifest.profiles.first(where: { $0.id == "balanced" }) else { return nil }
        let activeReceiverBounds = decision.activeReceiverScopeBounds
        let conservativeCasterBounds = decision.conservativeCasterBounds
        let conservativeCasterStreamIDs = Set(decision.conservativeCasterCellIDs.flatMap { cellID in
            cellsByID[cellID]?.staticResourceIDs ?? []
        }.filter { turfResourceIDs.contains($0) })
        let sunDirection = manifest.lighting?.sunDirectionRealityKit
        let sunAngularDiameterDegrees = manifest.lighting?.sunAngularDiameterDegrees
        func verifiedTurfStream(_ streamID: String) -> Bool {
            guard let resource = resourcesByID[streamID],
                  resource.kind == .turfSpatialStream,
                  let descriptor = resource.turfSpatial else { return false }
            if descriptor.meshOnlySparse == true {
                guard let rows = descriptor.sparseLODResources, !rows.isEmpty else { return false }
                return rows.allSatisfy {
                    prototypes[$0.prototypeID] != nil && resourcesByID[$0.resourceID]?.kind == .model
                }
            }
            return !descriptor.variantPrototypeIDs.isEmpty && descriptor.variantPrototypeIDs.values.allSatisfy {
                prototypes[$0] != nil && !(prototypes[$0]?.lods.isEmpty ?? true)
            }
        }
        let parentSunAByStream = Dictionary(uniqueKeysWithValues: streamIDs.map {
            ($0, decision.selectedSunAStaticResourceIDs.contains($0))
        })
        let parentSunBByStream = Dictionary(uniqueKeysWithValues: streamIDs.map {
            ($0, decision.selectedSunBStaticResourceIDs.contains($0))
        })
        for streamID in streamIDs where (parentSunAByStream[streamID] == true || parentSunBByStream[streamID] == true) {
            guard verifiedTurfStream(streamID) else { return nil }
        }
        func canAffectActiveReceiver(_ bounds: RangeTurfBounds, streamID: String) -> Bool {
            guard !activeReceiverBounds.isEmpty,
                  parentSunAByStream[streamID] == true || parentSunBByStream[streamID] == true else { return false }
            return RangeTurfShadowCone.canAffect(source: bounds,
                                                 receivers: activeReceiverBounds,
                                                 sunDirection: sunDirection,
                                                 sunAngularDiameterDegrees: sunAngularDiameterDegrees)
        }
        func canAffectConservativeFallback(_ bounds: RangeTurfBounds, streamID: String) -> Bool {
            guard conservativeCasterStreamIDs.contains(streamID) else { return false }
            return conservativeCasterBounds.contains { $0.intersects(bounds) }
        }
        let forestShadowPolicy = effectiveForestShadowPolicy ??
            RangeEffectiveForestShadowMaterialPolicy(enabled: false)
        /// Dynamic turf carries the same typed field-ground role as its
        /// source material binding. The proof is checked after the candidate
        /// enabled variant was constructed; texture availability alone is
        /// never sufficient to authorize this role.
        func dynamicTurfRole(prototypeID: String,
                             resourceID: String,
                             bindings: [String: String],
                             materialBindingSignature: String) -> RangeTwinSunRoleComponent.Role {
            let effective = Self.actualGeometryMaterialSlotCrosswalk[prototypeID].map { usedSlots in
                bindings.filter { usedSlots.contains($0.key) }
            } ?? bindings
            guard !effective.isEmpty else { return .unbakedCaster }
            let fieldIDs = Set(self.activeForestShadowResourceIDs(
                manifest: manifest,
                profile: forestShadowPolicy.profileID.flatMap { self.forestShadowProfiles[$0] },
                enabled: forestShadowPolicy.enabled))
            let enabledProof = loader.isForestShadowVariantBound(
                resourceID: resourceID,
                materialBindingSignature: materialBindingSignature,
                resourceIDs: fieldIDs)
            guard enabledProof,
                  effective.values.allSatisfy({ materialID in
                      guard let material = materials[materialID] else { return false }
                      return self.isFieldGroundMaterial(material, policy: forestShadowPolicy)
                  }) else { return .unbakedCaster }
            return .fieldGroundReceiverWithUnbakedCaster
        }
        var output: [RangeBakedInstanceBatch] = []
        var outputIndexByBatchKey: [String: Int] = [:]
        func appendDynamicBatch(_ batch: RangeBakedInstanceBatch) {
            guard batch.isDynamicTurf else {
                output.append(batch)
                return
            }
            if let index = outputIndexByBatchKey[batch.batchKey] {
                let previous = output[index]
                output[index] = RangeBakedInstanceBatch(
                    batchKey: previous.batchKey,
                    resourceID: previous.resourceID,
                    instanceIDs: previous.instanceIDs + batch.instanceIDs,
                    transforms: previous.transforms + batch.transforms,
                    contentSignature: previous.contentSignature,
                    compactStreamID: previous.compactStreamID,
                    estimatedGPUBytes: previous.estimatedGPUBytes + batch.estimatedGPUBytes,
                    materialVariant: previous.materialVariant,
                    materialBindingSignature: previous.materialBindingSignature,
                    forestShadowTemplateIdentity: previous.forestShadowTemplateIdentity,
                    leafMaterialIDs: previous.leafMaterialIDs,
                    twinSunRole: previous.twinSunRole == batch.twinSunRole ? previous.twinSunRole : .unbakedCaster,
                    isDynamicTurf: true)
            } else {
                outputIndexByBatchKey[batch.batchKey] = output.count
                output.append(batch)
            }
        }
        var queryReadBytes: Int64 = 0
        var committedInstances = 0
        var committedTriangles: Int64 = 0
        var committedDrawGroups = Set<String>()
        // Consume visually important turf first so the camera-wide budget is
        // shared intentionally when a near tee/green and distant rough are
        // visible in one query. Stable ties keep frame-to-frame selection
        // deterministic and preserve repeatable source-point thinning.
        // Allocate against the current camera footprint as well as the
        // authored family importance.  A fixed Tee-first order can consume
        // the whole camera budget before a nearby Green/Fringe row gets a
        // chance; projected occupancy keeps the global budget tied to what
        // is actually visible while the stable family score breaks ties.
        // Camera occupancy is the primary score.  Fold the source-authored
        // density envelope into that score only as a tie-break weight so a
        // sparse, low-density family cannot consume the same share as a
        // visibly dense family with equal projected bounds.  The actual
        // per-record envelope is still evaluated below before any transform
        // is retained; this score never replaces source selection.
        let streamWeights = Dictionary(uniqueKeysWithValues: streamIDs.map { streamID in
            let occupancy = turfStreamCameraImportance(streamID,
                                                       cells: manifest.cells,
                                                       visibleCellIDs: assemblyCellIDs,
                                                       sample: cameraSample)
            let density: Double
            if let authoredDensity = loader.turfSpatialDescriptor(for: streamID)?.authoredDensity {
                density = max(0.05, authoredDensity.viewportDensity)
            } else {
                density = 1.0
            }
            return (streamID, occupancy * density)
        })
        let orderedStreamIDs = streamIDs.sorted { lhs, rhs in
            let left = streamWeights[lhs] ?? 0
            let right = streamWeights[rhs] ?? 0
            return left == right ? lhs < rhs : left > right
        }
        // The profile limits are camera-wide, but a fixed stream order would
        // let a large Tee prefix consume every byte/triangle before Green,
        // Fringe, and Rough receive a chance to contribute.  Reserve weighted
        // shares from the source importance contract, then still enforce the
        // global counters below.  This is a bounded allocation policy, not a
        // performance claim; the selected records remain camera/frustum and
        // authored-density filtered.
        let totalImportance = max(1.0, orderedStreamIDs.reduce(0.0) { $0 + max(0.25, streamWeights[$1] ?? 0.25) })
        var remainingImportance = totalImportance
        var remainingReadBudget = max(Int64(0), profile.turfReadBudgetBytes)
        // The first pass gives each visible stream a camera-weighted share.
        // A stream can still have eligible records left when a later stream
        // has no resident blocks or only rows that do not fit the remaining
        // budget.  A bounded reclaim pass lets that unused share return to
        // earlier demand without changing the stable point-ID predicate or
        // issuing an unbounded retry loop.
        var admittedPointKeys = Set<RangeTurfPointAdmissionKey>()
        var admittedSparseKeys = Set<String>()
        var loadedPointBlocks = Set<String>()
        // The reclaim pass is a bounded water-fill.  A stream that cannot
        // spend its equal share (empty coverage, a nonresident block, or a
        // row that fails its conservative bounds test) gives that capacity
        // to the streams still in the queue.  This is deliberately separate
        // from the authored-importance pass so a high-importance family
        // cannot strand unused bytes in a camera-wide ticket.
        for allocationPass in 0...1 {
            guard shouldContinueWork() else { return nil }
            let reclaiming = allocationPass == 1
            if reclaiming {
                guard committedInstances < profile.maxTurfInstances,
                      committedTriangles < profile.maxTurfTriangles else { break }
                remainingImportance = totalImportance
                remainingReadBudget = max(0, profile.turfReadBudgetBytes - queryReadBytes)
            }
            for streamID in orderedStreamIDs {
            guard shouldContinueWork() else { return nil }
            if committedInstances >= profile.maxTurfInstances || committedTriangles >= profile.maxTurfTriangles {
                break
            }
            let importance = max(0.25, streamWeights[streamID] ?? 0.25)
            // Shares are recomputed from the remaining global budget. If a
            // stream has no eligible rows, its unused share is naturally
            // available to later streams instead of being stranded behind a
            // fixed family quota.
            let availableImportance = max(importance, remainingImportance)
            let availableInstances = max(1, profile.maxTurfInstances - committedInstances)
            let availableTriangles = max(Int64(1), profile.maxTurfTriangles - committedTriangles)
            let streamInstanceQuota = reclaiming
                // The first weighted pass has already given every visible
                // stream a fair chance.  Reclaim is a priority spill pass:
                // an empty/oversized tail must return its entire remaining
                // capacity to the next stream instead of dividing that
                // capacity again and stranding the remainder.
                ? availableInstances
                : max(1, Int(Double(availableInstances) * importance / availableImportance))
            let streamTriangleQuota = reclaiming
                ? availableTriangles
                : max(Int64(1), Int64(Double(availableTriangles) * importance / availableImportance))
            var streamReadBytes: Int64 = 0
            var streamInstances = 0
            var streamTriangles: Int64 = 0
            defer {
                if !reclaiming {
                    remainingImportance = max(0, remainingImportance - importance)
                }
                remainingReadBudget = max(0, remainingReadBudget - streamReadBytes)
            }
            // A stream that is not resident yet is simply deferred to the
            // next residency transaction. Do not turn one missing family into
            // an all-turf failure: the camera-wide allocator must let the
            // remaining visible streams use their unused share.
            guard residentResourceIDs.contains(streamID) else { continue }
            let scopedParentCaster = (parentSunAByStream[streamID] == true || parentSunBByStream[streamID] == true) &&
                !activeReceiverBounds.isEmpty
            let conservativeParentCaster = conservativeCasterStreamIDs.contains(streamID)
            guard let descriptor = loader.turfSpatialDescriptor(for: streamID),
                  let bounds = unionBounds(for: streamID,
                                           cells: manifest.cells,
                                           visibleCellIDs: assemblyCellIDs,
                                           sample: cameraSample,
                                           clipToFrustum: !(scopedParentCaster || conservativeParentCaster)) else { return nil }
            // A mesh-only sparse row is already a coarse spatial unit. Its
            // first visible USDZ may be larger than the weighted stream share
            // even though it fits the camera-wide budget. Raise only that
            // stream's floor to its smallest selected row; the global query
            // counter remains authoritative and still prevents overrun.
            var streamReadQuota = reclaiming
                ? max(Int64(1), remainingReadBudget)
                : max(Int64(1), Int64(Double(max(Int64(1), remainingReadBudget)) * importance / availableImportance))
            if let sparseRows = descriptor.sparseLODResources, !sparseRows.isEmpty {
                let preferredTier = profileID.lowercased() == "quality" ? "quality" : "performance"
                let sparseMinimum = sparseRows
                    .filter(admitsTurfRow)
                    .filter { $0.tier == preferredTier }
                    .compactMap { row in
                        row.estimatedReadBytes ?? resourcesByID[row.resourceID]?.estimatedDecodedBytes
                    }
                    .min() ?? 0
                streamReadQuota = max(streamReadQuota, sparseMinimum)
            }
            if let sparseRows = descriptor.sparseLODResources, !sparseRows.isEmpty {
                let preferredTier = profileID.lowercased() == "quality" ? "quality" : "performance"
                let admittedRows = sparseRows.filter(admitsTurfRow)
                let preferredRows = admittedRows.filter { $0.tier == preferredTier }
                let fallbackRows = admittedRows
                func sparseCameraImportance(_ row: RangeBakedTurfSparseLODResource) -> Double {
                    guard let cameraSample, row.boundsRK.count == 6 else { return 0 }
                    let minimum = Vector3D(row.boundsRK[0], row.boundsRK[1], row.boundsRK[2])
                    let maximum = Vector3D(row.boundsRK[3], row.boundsRK[4], row.boundsRK[5])
                    let center = (minimum + maximum) * 0.5
                    let radius = max(1.0e-6, (maximum - minimum).magnitude * 0.5)
                    let forward = (cameraSample.lookAtRealityKit - cameraSample.positionRealityKit).normalized() ?? Vector3D(0, 0, -1)
                    let forwardDepth = (center - cameraSample.positionRealityKit).dot(forward)
                    let depth = forwardDepth > cameraSample.nearMeters
                        ? forwardDepth
                        : max(1.0e-6, (center - cameraSample.positionRealityKit).magnitude - radius)
                    let projected = radius * cameraSample.viewportHeightPixels /
                        (tan(cameraSample.verticalFOVDegrees * .pi / 360) * max(depth, 1.0e-6))
                    // The global budget is charged below.  This score only
                    // decides which admitted chunk gets the first chance at
                    // that finite budget, so a nearby visible sparse island
                    // cannot lose to lexicographic cell order.
                    return projected / max(depth, 1.0e-6)
                }
                let selectedRows = (preferredRows.isEmpty ? fallbackRows : preferredRows).sorted {
                    let left = sparseCameraImportance($0)
                    let right = sparseCameraImportance($1)
                    if left != right { return left > right }
                    if $0.chunkCell == $1.chunkCell { return RangeCanonicalWire.utf8OrdinalLess($0.resourceID, $1.resourceID) }
                    return RangeCanonicalWire.utf8OrdinalLess($0.chunkCell, $1.chunkCell)
                }
                for row in selectedRows {
                    guard shouldContinueWork() else { return nil }
                    guard residentResourceIDs.contains(row.resourceID),
                          row.boundsRK.count == 6,
                          let rowBounds = try? RangeTurfBounds(
                              minimum: Vector3D(row.boundsRK[0], row.boundsRK[1], row.boundsRK[2]),
                              maximum: Vector3D(row.boundsRK[3], row.boundsRK[4], row.boundsRK[5])) else { continue }
                    let rowCastOnlyEligible = canAffectActiveReceiver(rowBounds, streamID: streamID) ||
                        canAffectConservativeFallback(rowBounds, streamID: streamID)
                    guard (rowBounds.intersects(bounds) || rowCastOnlyEligible),
                          conservativeFrustumIntersects(rowBounds, sample: cameraSample) || rowCastOnlyEligible else { continue }
                    // Sparse USDZ rows are ordinary model resources, but
                    // their compressed range bytes still consume the same
                    // camera-wide turf I/O budget as point blocks. Charge the
                    // declared row estimate before publishing a batch so a
                    // visible edge tile cannot silently exceed Quality or
                    // Performance's read cap.
                    let estimatedReadBytes = max(
                        1,
                        row.estimatedReadBytes ??
                            resourcesByID[row.resourceID]?.estimatedDecodedBytes ?? 0)
                    guard RangeTurfReadBudget.canReserve(
                        bytes: estimatedReadBytes,
                        queryBytes: queryReadBytes,
                        streamBytes: streamReadBytes,
                        queryBudget: profile.turfReadBudgetBytes,
                        streamBudget: streamReadQuota) else { continue }
                    let triangles = Int64(max(0, row.triangleCount))
                    // Sparse exception chunks share the same camera-wide
                    // point budget as ordinary compact records.  Charge the
                    // stream quota before publishing a row; otherwise a
                    // single large edge chunk can consume the global
                    // triangle/read budgets and starve every point stream.
                    guard streamInstances + 1 <= streamInstanceQuota,
                          streamTriangles + triangles <= streamTriangleQuota else { continue }
                    let sparseBindings = prototypes[row.prototypeID].map {
                        $0.lodMaterialBindings["sparse"] ?? $0.materialBindings
                    } ?? [:]
                    let sparseBindingSignature = prototypes[row.prototypeID].map { _ in
                        loader.resolvedMaterialBindingSignature(
                            bindings: sparseBindings,
                            modelResourceID: row.resourceID)
                    } ?? ""
                    let sparseRole = dynamicTurfRole(prototypeID: row.prototypeID,
                                                     resourceID: row.resourceID,
                                                     bindings: sparseBindings,
                                                     materialBindingSignature: sparseBindingSignature)
                    let sparseScopedRole = scopedTwinSunRole(
                        sparseRole,
                        selectedA: decision.selectedSunAStaticResourceIDs.contains(row.resourceID) || parentSunAByStream[streamID] == true,
                        selectedB: decision.selectedSunBStaticResourceIDs.contains(row.resourceID) || parentSunBByStream[streamID] == true,
                        explicitSelection: decision.selectionPolicyIdentity != nil)
                    let batchKey = "sparse:\(streamID):\(row.tier):\(row.chunkCell):\(row.resourceID):role=\(sparseScopedRole.rawValue)"
                    guard !admittedSparseKeys.contains(batchKey) else { continue }
                    let newGroup = !committedDrawGroups.contains(batchKey)
                    guard committedTriangles + triangles <= profile.maxTurfTriangles,
                          committedDrawGroups.count < profile.maxTurfDrawGroups || !newGroup else { continue }
                    let resourceSignature = contentResourceSignatures[row.resourceID] ?? "missing-resource"
                    let dependencySignature = RangeCanonicalWire.utf8Sorted(contentResourceDependencyIDs[row.resourceID] ?? [])
                        .map { dependencyID in
                            let dependencyResourceSignature = contentResourceSignatures[dependencyID] ?? "missing"
                            return "\(dependencyID)=\(dependencyResourceSignature)"
                        }
                        .joined(separator: "|")
                    let materialSignature: String
                    if let prototype = prototypes[row.prototypeID] {
                        let bindings = (prototype.lodMaterialBindings["sparse"] ?? prototype.materialBindings)
                            .sorted { RangeCanonicalWire.utf8OrdinalLess($0.key, $1.key) }
                        materialSignature = bindings.map { slot, materialID in
                            let materialSignature = contentMaterialSignatures[materialID] ?? "missing"
                            return "\(slot)=\(materialID):\(materialSignature)"
                        }.joined(separator: "|")
                    } else {
                        materialSignature = "missing-prototype"
                    }
                    let batch = RangeBakedInstanceBatch(
                        batchKey: batchKey,
                        resourceID: row.resourceID,
                        instanceIDs: ["sparse:\(row.resourceID)"],
                        transforms: [matrix_identity_float4x4],
                        contentSignature: "\(streamID):sparse:\(row.tier):\(row.chunkCell):\(resourceSignature):dependencies=\(dependencySignature):materials=\(materialSignature)",
                        compactStreamID: nil,
                        estimatedGPUBytes: resourcesByID[row.resourceID]?.estimatedDecodedBytes ?? 0,
                        materialBindingSignature: sparseBindingSignature,
                        forestShadowTemplateIdentity: "\(loader.forestShadowTemplateIdentity())|roleScope=\(decision.selectionPolicyIdentity ?? "legacy")",
                        twinSunRole: sparseScopedRole,
                        isDynamicTurf: true)
                    appendDynamicBatch(batch)
                    admittedSparseKeys.insert(batchKey)
                    queryReadBytes += estimatedReadBytes
                    streamReadBytes += estimatedReadBytes
                    committedInstances += 1
                    streamInstances += 1
                    committedTriangles += triangles
                    streamTriangles += triangles
                    committedDrawGroups.insert(batchKey)
                }
                if descriptor.meshOnlySparse == true {
                    continue
                }
            }
            guard descriptor.operation?.isSourceOperationStage == true else { return nil }
            let operationID: String?
            if let operation = descriptor.operation, operation.isSourceOperationStage {
                // A final-instance stream already contains the post-GN
                // transform/reference tuple. It is intentionally admitted
                // without a point-operation sidecar. Older admitted
                // diagnostic operations still require their resident field
                // resource and follow the apply-to-record path below.
                if operation.stage == "final-instance-stream-v1" {
                    guard operation.operationResourceID == nil else { return nil }
                    operationID = nil
                } else {
                    guard let id = operation.operationResourceID,
                          residentResourceIDs.contains(id) else { return nil }
                    operationID = id
                }
            } else {
                operationID = nil
            }
            let blockIndices: [Int]
            do {
                guard shouldContinueWork() else { return nil }
                let candidates = try await loader.turfBlockIndices(for: streamID, bounds: bounds, extraEnvelopeMeters: 0)
                guard shouldContinueWork() else { return nil }
                guard let cameraSample else {
                    blockIndices = candidates
                    continue
                }
                guard shouldContinueWork() else { return nil }
                let metadata = try await loader.turfBlockBounds(for: streamID, blockIndices: candidates)
                guard shouldContinueWork() else { return nil }
                let cameraPosition = cameraSample.positionRealityKit
                let outerFar = descriptor.authoredDensity?.outerFarMeters ?? 0
                func boundsDistanceToCamera(_ block: RangeTurfBounds) -> Double {
                    let dx = cameraPosition.x < block.minimum.x ? block.minimum.x - cameraPosition.x : cameraPosition.x > block.maximum.x ? cameraPosition.x - block.maximum.x : 0
                    let dy = cameraPosition.y < block.minimum.y ? block.minimum.y - cameraPosition.y : cameraPosition.y > block.maximum.y ? cameraPosition.y - block.maximum.y : 0
                    let dz = cameraPosition.z < block.minimum.z ? block.minimum.z - cameraPosition.z : cameraPosition.z > block.maximum.z ? cameraPosition.z - block.maximum.z : 0
                    return (dx * dx + dy * dy + dz * dz).squareRoot()
                }
                let forward = (cameraSample.lookAtRealityKit - cameraSample.positionRealityKit).normalized() ?? Vector3D(0, 0, -1)
                let right = forward.cross(cameraSample.upRealityKit).normalized() ?? Vector3D(1, 0, 0)
                let correctedUp = right.cross(forward).normalized() ?? Vector3D(0, 1, 0)
                let halfHeight = tan(cameraSample.verticalFOVDegrees * .pi / 360)
                func relevance(_ block: RangeTurfBounds) -> Double {
                    let cameraVisible = conservativeFrustumIntersects(block, sample: cameraSample)
                    let castOnlyEligible = canAffectActiveReceiver(block, streamID: streamID) ||
                        canAffectConservativeFallback(block, streamID: streamID)
                    guard cameraVisible || castOnlyEligible else { return 0 }
                    // Cast-only blocks stay in the same bounded allocator;
                    // they receive a stable minimum priority but never skip
                    // read/triangle/draw accounting below.
                    if !cameraVisible { return 0.5 }
                    let center = (block.minimum + block.maximum) * 0.5
                    let radius = max(1.0e-6, (block.maximum - block.minimum).magnitude * 0.5)
                    let rawDepth = (center - cameraSample.positionRealityKit).dot(forward)
                    guard rawDepth > cameraSample.nearMeters else { return 0 }
                    let offset = center - cameraSample.positionRealityKit
                    let verticalTan = tan(cameraSample.verticalFOVDegrees * .pi / 360)
                    let horizontalTan = verticalTan * cameraSample.aspect
                    guard abs(offset.dot(correctedUp)) <= rawDepth * verticalTan,
                          abs(offset.dot(right)) <= rawDepth * horizontalTan else { return 0 }
                    let depth = rawDepth
                    let projected = radius * cameraSample.viewportHeightPixels /
                        (halfHeight * max(depth, 1.0e-6))
                    // Preserve every conservative candidate; this score only
                    // determines which complete byte range receives the next
                    // fair ticket when the camera-wide cap is tight.
                    return projected / max(depth, 1.0e-6)
                }
                let densityCandidates = candidates.filter { index in
                    guard let block = metadata[index] else { return false }
                    let cameraVisible = conservativeFrustumIntersects(block, sample: cameraSample)
                    let castOnlyEligible = canAffectActiveReceiver(block, streamID: streamID) ||
                        canAffectConservativeFallback(block, streamID: streamID)
                    guard cameraVisible || castOnlyEligible else { return false }
                    // `outerFar` is the source camera's authored visibility
                    // envelope. A cast-only block is qualified by the active
                    // receiver cone instead, while each admitted record still
                    // runs the authored density predicate and every read/
                    // instance/triangle/draw budget below remains active.
                    return !cameraVisible || !(outerFar.isFinite && outerFar > 0) || boundsDistanceToCamera(block) <= outerFar
                }
                blockIndices = densityCandidates.sorted {
                    guard let left = metadata[$0], let right = metadata[$1] else { return $0 < $1 }
                    let leftScore = relevance(left), rightScore = relevance(right)
                    return leftScore == rightScore ? $0 < $1 : leftScore > rightScore
                }
            } catch {
                return nil
            }
            struct PendingBatch {
                var resourceID: String
                var ids: [String] = []
                var transforms: [simd_float4x4] = []
                var contentSignature: String
                var materialBindingSignature: String
                var twinSunRole: RangeTwinSunRoleComponent.Role
                var triangleCount: Int64 = 0
            }
            var pending: [String: PendingBatch] = [:]
            var pendingInstances = 0
            var pendingTriangles: Int64 = 0
            for blockIndex in blockIndices {
                guard shouldContinueWork() else { return nil }
                if committedInstances + pendingInstances >= profile.maxTurfInstances ||
                    committedTriangles + pendingTriangles >= profile.maxTurfTriangles {
                    break
                }
                // Gate the byte-range before decoding.  `residentBytes` is a
                // decoded working-set estimate and can be much larger than
                // the range request; charging it after the await allowed one
                // or more blocks to overrun the camera-wide I/O cap.
                let blockKey = "\(streamID):\(blockIndex)"
                let needsReadCharge = !loadedPointBlocks.contains(blockKey)
                let estimatedReadBytes: Int64
                if needsReadCharge {
                    do {
                        guard shouldContinueWork() else { return nil }
                        estimatedReadBytes = try await loader.turfBlockEstimatedReadBytes(
                            for: streamID, blockIndex: blockIndex)
                        guard shouldContinueWork() else { return nil }
                    } catch {
                        return nil
                    }
                    guard RangeTurfReadBudget.canReserve(
                        bytes: estimatedReadBytes,
                        queryBytes: queryReadBytes,
                        streamBytes: streamReadBytes,
                        queryBudget: profile.turfReadBudgetBytes,
                        streamBudget: streamReadQuota) else {
                        // Keep already admitted batches and stop this stream's
                        // progressive prefix. A later reclaim pass can still
                        // consume blocks already decoded by this transaction;
                        // their range bytes are charged only once.
                        break
                    }
                } else {
                    estimatedReadBytes = 0
                }
                let block: RangeTurfResidentBlock?
                do {
                    guard shouldContinueWork() else { return nil }
                    block = try await loader.turfBlock(for: streamID, blockIndex: blockIndex, bounds: bounds, extraEnvelopeMeters: 0)
                    guard shouldContinueWork() else { return nil }
                } catch {
                    return nil
                }
                guard let block else {
                    loadedPointBlocks.insert(blockKey)
                    queryReadBytes += estimatedReadBytes
                    streamReadBytes += estimatedReadBytes
                    continue
                }
                loadedPointBlocks.insert(blockKey)
                // Charge the actual declared range bytes, not decoded CPU/GPU
                // residency. The preflight above guarantees this increment
                // cannot exceed the profile cap; a reclaim pass does not
                // charge a decoded block a second time.
                queryReadBytes += estimatedReadBytes
                streamReadBytes += estimatedReadBytes
                var operationByPointID: [Int64: RangeTurfOperationRecord] = [:]
                if let operationID, let first = block.records.map(\.sourcePointID).min(), let last = block.records.map(\.sourcePointID).max() {
                    let operationRecords: [RangeTurfOperationRecord]
                    do {
                        guard shouldContinueWork() else { return nil }
                        operationRecords = try await loader.turfOperationRecords(for: operationID, start: Int(first), count: Int(last - first + 1))
                        guard shouldContinueWork() else { return nil }
                    } catch {
                        return nil
                    }
                    operationByPointID = Dictionary(uniqueKeysWithValues: operationRecords.map { ($0.sourcePointID, $0) })
                }
                for sourceRecord in block.records {
                    guard shouldContinueWork() else { return nil }
                    let record: RangeTurfRecord
                    if operationID != nil {
                        guard let operation = operationByPointID[sourceRecord.sourcePointID] else { return nil }
                        let applied: RangeTurfRecord?
                        do {
                            applied = try operation.apply(to: sourceRecord)
                        } catch {
                            return nil
                        }
                        guard let applied else { continue }
                        record = applied
                    } else {
                        record = sourceRecord
                    }
                let pointKey = RangeTurfPointAdmissionKey(streamID: streamID, record: record)
                guard !admittedPointKeys.contains(pointKey) else { continue }
                guard let prototypeID = descriptor.variantPrototypeIDs[String(record.prototypeVariant)],
                      let prototype = prototypes[prototypeID] else { return nil }
                let instanceBounds: RangeTurfBounds
                do { instanceBounds = try RangeTurfTransformMath.transformedBounds(try RangeTurfBounds(minimum: prototype.boundsMinimum, maximum: prototype.boundsMaximum), record: record) }
                catch { return nil }
                let cameraVisible = conservativeFrustumIntersects(instanceBounds, sample: cameraSample)
                let castOnlyEligible = canAffectActiveReceiver(instanceBounds, streamID: streamID) ||
                    canAffectConservativeFallback(instanceBounds, streamID: streamID)
                guard instanceBounds.intersects(bounds), cameraVisible || castOnlyEligible else { continue }
                if let density = descriptor.authoredDensity, let cameraSample {
                    // The source envelope is evaluated against the original
                    // active-camera distance.  RK uses the composed camera as
                    // the runtime proxy until the source/C camera holdout is
                    // admitted; deterministic point-ID thinning keeps this
                    // approximation stable without claiming Blender's exact
                    // per-triangle random order.
                    let distance = (record.positionRK - cameraSample.positionRealityKit).magnitude
                    guard RangeTurfDensitySelection.keeps(sourcePointID: record.sourcePointID,
                                                           distance: distance,
                                                           envelope: density) else { continue }
                }
                guard prototype.lods.contains(where: { residentResourceIDs.contains($0.resourceID) }) else { return nil }
                let lod = chooseTurfLOD(prototype: prototype, record: record, sample: cameraSample, profile: profile,
                                        residentResourceIDs: residentResourceIDs)
                guard residentResourceIDs.contains(lod.resourceID) else { return nil }
                let bindings = prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings
                let effectiveBindings = Self.actualGeometryMaterialSlotCrosswalk[prototype.id].map { usedSlots in
                    bindings.filter { usedSlots.contains($0.key) }
                } ?? bindings
                let materialBindingSignature = loader.resolvedMaterialBindingSignature(
                    bindings: bindings,
                    modelResourceID: lod.resourceID)
                let materialBindingID = bindings.sorted { RangeCanonicalWire.utf8OrdinalLess($0.key, $1.key) }.map { binding in
                    "\(binding.key)=\(binding.value):\(contentMaterialSignatures[binding.value] ?? "missing")"
                }.joined(separator: "|")
                guard !materialBindingID.isEmpty else { return nil }
                // Grass field coverage is a hard admission condition: shader
                // domain discard cannot be used as an implicit culler for a
                // partially covered transformed prototype.
                for materialID in effectiveBindings.values {
                    guard let material = materials[materialID] else { return nil }
                    if let fieldID = material.grassField?.fieldResourceID {
                        guard let field = loader.scalarField(for: fieldID),
                              field.containsGeometryBounds(minimumRK: instanceBounds.minimum, maximumRK: instanceBounds.maximum) else { return nil }
                    }
                }
                // A clump's projected footprint is a poor proxy for a blade
                // at distance. Use the actual prototype vertical extent (and
                // authored scale) for the deliberate sub-pixel thinning
                // approximation before any transform is retained.
                if let cameraSample, cameraVisible {
                    let bladeHeight = max(0.0001, prototype.boundsMaximum.y - prototype.boundsMinimum.y) *
                        max(abs(record.scaleNative.x), max(abs(record.scaleNative.y), abs(record.scaleNative.z)))
                    let forward = (cameraSample.lookAtRealityKit - cameraSample.positionRealityKit).normalized() ?? Vector3D(0, 0, -1)
                    let center = (instanceBounds.minimum + instanceBounds.maximum) * 0.5
                    let radius = max(1.0e-6, (instanceBounds.maximum - instanceBounds.minimum).magnitude * 0.5)
                    let forwardDepth = (center - cameraSample.positionRealityKit).dot(forward)
                    let depth = forwardDepth > cameraSample.nearMeters
                        ? forwardDepth
                        : max(1.0e-6, (center - cameraSample.positionRealityKit).magnitude - radius)
                    let projectedHeight = bladeHeight * cameraSample.viewportHeightPixels /
                        (2 * tan(cameraSample.verticalFOVDegrees * .pi / 360) * max(depth, 1e-6))
                    if projectedHeight < 1 {
                        let keepFraction = min(1, max(0.03, projectedHeight))
                        guard RangeTurfDensitySelection.stableFraction(sourcePointID: record.sourcePointID) < keepFraction else { continue }
                    }
                }
                let dynamicRole = dynamicTurfRole(prototypeID: prototypeID,
                                                  resourceID: lod.resourceID,
                                                  bindings: bindings,
                                                  materialBindingSignature: materialBindingSignature)
                let scopedDynamicRole = scopedTwinSunRole(
                    dynamicRole,
                    selectedA: decision.selectedSunAStaticResourceIDs.contains(lod.resourceID) || parentSunAByStream[streamID] == true,
                    selectedB: decision.selectedSunBStaticResourceIDs.contains(lod.resourceID) || parentSunBByStream[streamID] == true,
                    explicitSelection: decision.selectionPolicyIdentity != nil)
                let key = "\(streamID):\(record.prototypeVariant):\(lod.id):\(materialBindingID):role=\(scopedDynamicRole.rawValue)"
                // Reclaim candidates join the canonical first-pass group;
                // adding a pass prefix would consume another draw-group slot
                // for the same stream/variant/LOD/material contract.
                let groupKey = key
                let triangleCount = Int64(max(0, lod.triangleCount))
                let newGroup = pending[groupKey] == nil && !committedDrawGroups.contains(groupKey)
                guard committedInstances + pendingInstances < profile.maxTurfInstances,
                      committedTriangles + pendingTriangles + triangleCount <= profile.maxTurfTriangles,
                      streamInstances + pendingInstances < streamInstanceQuota,
                      streamTriangles + pendingTriangles + triangleCount <= streamTriangleQuota,
                      !newGroup || committedDrawGroups.count + pending.count < profile.maxTurfDrawGroups else { continue }
                let operationSignature = descriptor.operation.map { "\($0.stage):\($0.operationResourceID ?? ""):\($0.operationVersion ?? ""):\($0.admitted)" } ?? "basic-authored-affine-v1"
                let resourceSignature = contentResourceSignatures[lod.resourceID] ?? "missing-resource"
                let dependencySignature = RangeCanonicalWire.utf8Sorted(contentResourceDependencyIDs[lod.resourceID] ?? []).map { dependencyID in
                    "\(dependencyID)=\(contentResourceSignatures[dependencyID] ?? "missing")"
                }.joined(separator: "|")
                let batchSignature = "\(streamID):\(descriptor.sourceHash):\(operationSignature):\(lod.resourceID):resource=\(resourceSignature):dependencies=\(dependencySignature):materials=\(materialBindingID)"
                var batch = pending[groupKey] ?? PendingBatch(resourceID: lod.resourceID,
                                                          contentSignature: batchSignature,
                                                           materialBindingSignature: materialBindingSignature,
                                                           twinSunRole: scopedDynamicRole)
                // Compact GPU batches do not need clone-removal names. Keeping
                // one String per source point would defeat the bounded stream
                // representation and is never used by the admitted path.
                guard let matrix = matrix(for: RangeTurfTransformMath.columnMajorMatrix(record: record)) else { return nil }
                batch.transforms.append(matrix)
                batch.triangleCount += triangleCount
                pending[groupKey] = batch
                admittedPointKeys.insert(pointKey)
                pendingInstances += 1
                pendingTriangles += triangleCount
                }
            }
            for key in RangeCanonicalWire.utf8Sorted(Array(pending.keys)) {
                guard shouldContinueWork() else { return nil }
                // Compact stream batches intentionally carry no per-point
                // String IDs. Coalescing by stream/variant/LOD/material lets
                // adjacent I/O blocks share one draw group.
                guard let batch = pending[key],
                      RangeCompactBatchAdmission.hasRenderableTransforms(batch.transforms) else { continue }
                committedInstances += batch.transforms.count
                committedTriangles += batch.triangleCount
                streamInstances += batch.transforms.count
                streamTriangles += batch.triangleCount
                committedDrawGroups.insert(key)
                appendDynamicBatch(RangeBakedInstanceBatch(batchKey: "stream:\(key)",
                                                            resourceID: batch.resourceID,
                                                            instanceIDs: batch.ids,
                                                            transforms: batch.transforms,
                                                            contentSignature: batch.contentSignature,
                                                            compactStreamID: streamID,
                                                            estimatedGPUBytes: Int64(batch.transforms.count) * descriptor.gpuBytesPerInstance,
                                                            materialBindingSignature: batch.materialBindingSignature,
                                                            forestShadowTemplateIdentity: "\(loader.forestShadowTemplateIdentity())|roleScope=\(decision.selectionPolicyIdentity ?? "legacy")",
                                                             twinSunRole: batch.twinSunRole,
                                                            isDynamicTurf: true))
            }
            }
        }
        guard shouldContinueWork() else { return nil }
        return output
    }

    private func turfStreamCameraImportance(_ streamID: String,
                                            cells: [RangeBakedCell],
                                            visibleCellIDs: Set<String>,
                                            sample: RangeCameraSample?) -> Double {
        guard let sample,
              let forward = (sample.lookAtRealityKit - sample.positionRealityKit).normalized() else {
            // Without a camera sample this is only a deterministic tie-break;
            // family names must not decide a camera-budget allocation.
            return 1.0
        }
        let matching = cells.filter {
            visibleCellIDs.contains($0.id) && $0.staticResourceIDs.contains(streamID)
        }
        guard !matching.isEmpty else { return 0.25 }
        let verticalTan = tan(sample.verticalFOVDegrees * .pi / 360)
        var score = 0.0
        for cell in matching {
            let center = (cell.boundsMinimum + cell.boundsMaximum) * 0.5
            let radius = max(1.0e-6, (cell.boundsMaximum - cell.boundsMinimum).magnitude * 0.5)
            let forwardDepth = (center - sample.positionRealityKit).dot(forward)
            let depth = forwardDepth > sample.nearMeters
                ? forwardDepth
                : max(1.0e-6, (center - sample.positionRealityKit).magnitude - radius)
            let projected = radius * sample.viewportHeightPixels /
                (2 * verticalTan * max(depth, 1.0e-6))
            // Score each occupied cell by projected footprint and depth. This
            // avoids letting a single broad stream hull dominate unrelated
            // nearby families and lets unused shares flow to cells that are
            // actually visible. The value is a priority only; hard instance,
            // triangle, read-byte, and draw-group limits remain authoritative.
            let occupancy = min(16.0, max(0.125, projected / 24.0))
            let depthWeight = 1.0 / sqrt(max(1.0, depth))
            score += occupancy * depthWeight
        }
        return max(0.25, score)
    }

    private func unionBounds(for streamID: String,
                             cells: [RangeBakedCell],
                             visibleCellIDs: Set<String>,
                             sample: RangeCameraSample?,
                             clipToFrustum: Bool = true) -> RangeTurfBounds? {
        let matching = cells.filter { visibleCellIDs.contains($0.id) && $0.staticResourceIDs.contains(streamID) }
        guard let first = matching.first else { return nil }
        var minimum = first.boundsMinimum
        var maximum = first.boundsMaximum
        for cell in matching.dropFirst() {
            minimum = Vector3D(min(minimum.x, cell.boundsMinimum.x), min(minimum.y, cell.boundsMinimum.y), min(minimum.z, cell.boundsMinimum.z))
            maximum = Vector3D(max(maximum.x, cell.boundsMaximum.x), max(maximum.y, cell.boundsMaximum.y), max(maximum.z, cell.boundsMaximum.z))
        }
        guard let cellBounds = try? RangeTurfBounds(minimum: minimum, maximum: maximum) else { return nil }
        guard clipToFrustum, let sample, let frustum = frustumQueryBounds(sample: sample) else { return cellBounds }
        let clippedMinimum = Vector3D(max(cellBounds.minimum.x, frustum.minimum.x), max(cellBounds.minimum.y, frustum.minimum.y), max(cellBounds.minimum.z, frustum.minimum.z))
        let clippedMaximum = Vector3D(min(cellBounds.maximum.x, frustum.maximum.x), min(cellBounds.maximum.y, frustum.maximum.y), min(cellBounds.maximum.z, frustum.maximum.z))
        guard clippedMinimum.x <= clippedMaximum.x, clippedMinimum.y <= clippedMaximum.y, clippedMinimum.z <= clippedMaximum.z else { return nil }
        return try? RangeTurfBounds(minimum: clippedMinimum, maximum: clippedMaximum)
    }

    private func frustumQueryBounds(sample: RangeCameraSample) -> RangeTurfBounds? {
        guard let forward = (sample.lookAtRealityKit - sample.positionRealityKit).normalized(),
              let up = sample.upRealityKit.normalized(),
              let right = forward.cross(up).normalized(),
              let correctedUp = right.cross(forward).normalized(),
              sample.nearMeters > 0, sample.farMeters > sample.nearMeters else { return nil }
        let verticalTan = tan(sample.verticalFOVDegrees * .pi / 360)
        let horizontalTan = verticalTan * sample.aspect
        var minimum = Vector3D(.greatestFiniteMagnitude, .greatestFiniteMagnitude, .greatestFiniteMagnitude)
        var maximum = Vector3D(-.greatestFiniteMagnitude, -.greatestFiniteMagnitude, -.greatestFiniteMagnitude)
        for depth in [sample.nearMeters, sample.farMeters] {
            let center = sample.positionRealityKit + forward * depth
            let halfVertical = depth * verticalTan
            let halfHorizontal = depth * horizontalTan
            for horizontal in [-halfHorizontal, halfHorizontal] {
                for vertical in [-halfVertical, halfVertical] {
                    let point = center + right * horizontal + correctedUp * vertical
                    minimum = Vector3D(min(minimum.x, point.x), min(minimum.y, point.y), min(minimum.z, point.z))
                    maximum = Vector3D(max(maximum.x, point.x), max(maximum.y, point.y), max(maximum.z, point.z))
                }
            }
        }
        return try? RangeTurfBounds(minimum: minimum, maximum: maximum)
    }

    private func chooseTurfLOD(prototype: RangeBakedPrototype, record: RangeTurfRecord,
                               sample: RangeCameraSample?, profile: RangeBakedQualityProfile?,
                               residentResourceIDs: Set<String>) -> RangeBakedLODVariant {
        let compatible = prototype.lods.filter {
            let profileCompatible: Bool
            if let profileIDs = $0.profileIDs, !profileIDs.isEmpty {
                profileCompatible = profile.map { profileIDs.contains($0.id) } ?? false
            } else {
                profileCompatible = $0.textureTier == nil || $0.textureTier == profile?.textureTier
            }
            return profileCompatible && residentResourceIDs.contains($0.resourceID)
        }
        let resident = compatible.isEmpty ? prototype.lods.filter { residentResourceIDs.contains($0.resourceID) } : compatible
        let sorted = (resident.isEmpty ? prototype.lods : resident).sorted { $0.minProjectedPixels > $1.minProjectedPixels }
        guard let sample, let bounds = try? RangeTurfBounds(minimum: prototype.boundsMinimum, maximum: prototype.boundsMaximum),
              let transformed = try? RangeTurfTransformMath.transformedBounds(bounds, record: record) else {
            return sorted.last ?? prototype.lods[0]
        }
        let center = (transformed.minimum + transformed.maximum) * 0.5
        let forward = (sample.lookAtRealityKit - sample.positionRealityKit).normalized() ?? Vector3D(0, 0, -1)
        let radius = max(1.0e-6, (transformed.maximum - transformed.minimum).magnitude * 0.5)
        let forwardDepth = (center - sample.positionRealityKit).dot(forward)
        let depth = forwardDepth > sample.nearMeters
            ? forwardDepth
            : max(1.0e-6, (center - sample.positionRealityKit).magnitude - radius)
        let diameter = max(1e-6, (transformed.maximum - transformed.minimum).magnitude)
        let projected = diameter * sample.viewportHeightPixels / (2 * tan(sample.verticalFOVDegrees * .pi / 360) * max(depth, 1e-6))
        let index = sorted.firstIndex { projected >= $0.minProjectedPixels && ($0.maxProjectedPixels == nil || projected <= $0.maxProjectedPixels!) }
            ?? (projected < (sorted.last?.minProjectedPixels ?? 0) ? sorted.count - 1 : 0)
        return sorted[min(sorted.count - 1, max(0, index + (profile?.lodBias ?? 0)))]
    }

    private func conservativeFrustumIntersects(_ bounds: RangeTurfBounds, sample: RangeCameraSample?) -> Bool {
        guard let sample,
              let forward = (sample.lookAtRealityKit - sample.positionRealityKit).normalized(),
              let up = sample.upRealityKit.normalized(),
              let right = forward.cross(up).normalized(),
              let correctedUp = right.cross(forward).normalized() else { return true }
        let center = (bounds.minimum + bounds.maximum) * 0.5
        let radius = (bounds.maximum - bounds.minimum).magnitude * 0.5
        let offset = center - sample.positionRealityKit
        let depth = offset.dot(forward)
        guard depth + radius >= sample.nearMeters, depth - radius <= sample.farMeters else { return false }
        let verticalTan = tan(sample.verticalFOVDegrees * .pi / 360)
        let horizontalTan = verticalTan * sample.aspect
        let verticalMargin = radius * sqrt(1 + verticalTan * verticalTan)
        let horizontalMargin = radius * sqrt(1 + horizontalTan * horizontalTan)
        return abs(offset.dot(correctedUp)) - depth * verticalTan <= verticalMargin &&
            abs(offset.dot(right)) - depth * horizontalTan <= horizontalMargin
    }

    @discardableResult
    private func applyBakedScene(decision: RangeResidencyDecision,
                                 generation: UInt64,
                                 residentResourceIDs: Set<String>,
                                 contentSignature: RangeRenderContentSignature,
                                 turfBatches: [RangeBakedInstanceBatch],
                                 profileID: String,
                                 forestShadowFieldConsumerReady: Bool,
                                 effectiveForestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy?) -> Bool {
        lastSceneAssemblyFailure = nil
        guard let manifest = bakedManifest, let loader else {
            lastSceneAssemblyFailure = RangeSceneAssemblyFailure(kind: .manifestUnavailable)
            return false
        }
        func reject(_ kind: RangeSceneAssemblyFailure.Kind,
                    cellID: String? = nil,
                    instanceID: String? = nil,
                    prototypeID: String? = nil,
                    resourceID: String? = nil,
                    detail: String? = nil) -> Bool {
            lastSceneAssemblyFailure = RangeSceneAssemblyFailure(
                kind: kind,
                cellID: cellID,
                instanceID: instanceID,
                prototypeID: prototypeID,
                resourceID: resourceID,
                detail: detail)
            return false
        }
#if DEBUG
        var firstSceneTrace: Native29LoadingTrace.Token?
        if !native29FirstSceneTraceRecorded {
            native29FirstSceneTraceRecorded = true
            firstSceneTrace = native29LoadingTrace.begin(phase: "first-scene-apply")
        }
        defer {
            if let firstSceneTrace {
                native29LoadingTrace.end(firstSceneTrace)
            }
        }
#endif
        roleScopedCasterAdmissionFailed = false
        // Never mutate the currently displayed root here. The old root may
        // still be the only valid frame while SwiftUI is scheduling the
        // representable update. All ownership maps are transaction-local.
        let root = Entity()
        root.name = "range.native29.baked.g\(generation)"
        let prototypes = Dictionary(uniqueKeysWithValues: manifest.prototypes.map { ($0.id, $0) })
        let materials = Dictionary(uniqueKeysWithValues: manifest.materials.map { ($0.id, $0) })
        let resourcesByID = Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })
        // Mesh-only sparse rows are authored in cells alongside their parent
        // turf stream, but the planner intentionally removes every pending
        // candidate row from the ordinary static residency closure. Mirror
        // that global manifest-derived set here so the generic model path
        // does not reject a candidate row that belongs to compact turf.
        var candidateOnlySparseResourceIDs = Set<String>()
        for resource in manifest.resources where resource.kind == .turfSpatialStream {
            for row in resource.turfSpatial?.sparseLODResources ?? [] where row.candidateOnly == true {
                candidateOnlySparseResourceIDs.insert(row.resourceID)
            }
        }
        let activeProfile = manifest.profiles.first(where: { $0.id == profileID })
        func staticLODIsCompatible(_ lod: RangeBakedLODVariant) -> Bool {
            if let profileIDs = lod.profileIDs, !profileIDs.isEmpty {
                return profileIDs.contains(profileID)
            }
            return lod.textureTier == nil || lod.textureTier == activeProfile?.textureTier
        }
        var claimedInstances = Set<String>()
        // One validated template per unique batch/partition identity.  On
        // iOS 26+ this candidate is only a preflight witness; placement
        // entities are created by the GPU path or, if needed, its explicit
        // noncompact fallback.  Older SDKs clone this prepared template per
        // placement below.
        var preparedInstanceTemplates: [String: Entity] = [:]
        var batchTransforms: [String: [(String, simd_float4x4)]] = [:]
        var batchResources: [String: String] = [:]
        var batchBindingSignatures: [String: String] = [:]
        var batchVariants: [String: RangeTreeLeafMaterialVariant?] = [:]
        var batchLeafMaterialIDs: [String: Set<String>] = [:]
        var batchTwinSunRoles: [String: RangeTwinSunRoleComponent.Role] = [:]
        var batchMaterialRoles: [String: RangeTextureOwnerRole] = [:]
        var batchPrototypeIDs: [String: String] = [:]
        var activeGrassFieldIDs = Set<String>()
        var grassGeometryBounds: [String: (minimum: Vector3D, maximum: Vector3D)] = [:]
        let assemblyCellIDs = decision.assemblyCellIDs ?? decision.visibleCellIDs
        for cell in manifest.cells where assemblyCellIDs.contains(cell.id) {
            var assembledStaticPrototypeIDs = Set<String>()
            for resourceID in cell.staticResourceIDs {
                if let selectedStatic = decision.selectedStaticResourceIDs,
                   !selectedStatic.contains(resourceID) { continue }
                // Spatial turf is handled by makeTurfInstanceBatches under
                // its existing selection, admission, and coverage checks; it
                // has no static model template.
                if resourcesByID[resourceID]?.kind == .turfSpatialStream {
                    continue
                }
                if turfAdmissionMode != .candidateQA,
                   candidateOnlySparseResourceIDs.contains(resourceID) {
                    continue
                }
                let sourceResourceID: String = {
                    guard !decision.usesVerifiedChildPartitions else { return resourceID }
                    for prototype in manifest.prototypes {
                        guard (prototype.partitionedChildren ?? []).contains(where: { $0.resourceID == resourceID }) else { continue }
                        return prototype.lods.first(where: staticLODIsCompatible)?.resourceID ??
                            prototype.lods.first?.resourceID ?? resourceID
                    }
                    return resourceID
                }()
                let owningPrototype = manifest.prototypes.first(where: { prototype in
                    prototype.lods.contains(where: { $0.resourceID == sourceResourceID }) ||
                        (prototype.partitionedChildren ?? []).contains(where: { $0.resourceID == sourceResourceID })
                })
                let owningLOD = owningPrototype?.lods.first(where: { $0.resourceID == sourceResourceID }) ??
                    owningPrototype?.lods.first(where: staticLODIsCompatible) ??
                    owningPrototype?.lods.first
                let owningBindings = owningLOD.flatMap { owningPrototype?.lodMaterialBindings[$0.id] } ?? owningPrototype?.materialBindings ?? [:]
                let owningBindingSignature = owningPrototype.map { _ in
                    loader.resolvedMaterialBindingSignature(
                        bindings: owningBindings,
                        modelResourceID: sourceResourceID)
                }
                let partitionedChildren = decision.usesVerifiedChildPartitions
                    ? (owningPrototype?.partitionedChildren ?? [])
                    : []
                if let owningPrototype,
                   !(owningPrototype.partitionedChildren ?? []).isEmpty {
                    guard assembledStaticPrototypeIDs.insert(owningPrototype.id).inserted else { continue }
                }
                var childBindingSignatures: [String: String] = [:]
                if !partitionedChildren.isEmpty {
                    guard let owningPrototype else {
                        return reject(.staticPartitionBinding,
                                      cellID: cell.id,
                                      resourceID: sourceResourceID,
                                      detail: "missing owning prototype")
                    }
                    for child in partitionedChildren {
                        guard let childBindings = rangePartitionedChildBindings(
                            child,
                            prototypeID: owningPrototype.id,
                            manifest: manifest,
                            parentBindings: owningBindings,
                            verifiedChildPartitionSelection: decision.usesVerifiedChildPartitions) else {
                            return reject(.childPartitionBinding,
                                          cellID: cell.id,
                                          prototypeID: owningPrototype.id,
                                          resourceID: child.resourceID)
                        }
                        childBindingSignatures[child.resourceID] = loader.resolvedMaterialBindingSignature(
                            bindings: childBindings,
                            modelResourceID: child.resourceID)
                    }
                }
                let staticSpecs: [(resourceID: String, role: RangeTwinSunRoleComponent.Role, token: String, bindingSignature: String?)] = {
                    guard !partitionedChildren.isEmpty else {
                        let inferred = twinSunRole(forStaticResource: sourceResourceID,
                                                   manifest: manifest,
                                                   fieldConsumerReady: forestShadowFieldConsumerReady,
                                                   forestShadowPolicy: effectiveForestShadowPolicy)
                        let scoped = scopedTwinSunRole(
                            inferred,
                             selectedA: decision.selectedSunAStaticResourceIDs.contains(sourceResourceID),
                             selectedB: decision.selectedSunBStaticResourceIDs.contains(sourceResourceID),
                            explicitSelection: decision.selectionPolicyIdentity != nil)
                        return [(sourceResourceID, scoped, "base", owningBindingSignature)]
                    }
                    return partitionedChildren.map { child in
                        let inferred: RangeTwinSunRoleComponent.Role = child.role == "field-ground-receiver"
                            ? .fieldGroundReceiverWithUnbakedCaster
                            : .unbakedCaster
                        let scoped = scopedTwinSunRole(
                            inferred,
                            selectedA: decision.selectedSunAStaticResourceIDs.contains(child.resourceID) || decision.selectedSunAStaticResourceIDs.contains(resourceID),
                            selectedB: decision.selectedSunBStaticResourceIDs.contains(child.resourceID) || decision.selectedSunBStaticResourceIDs.contains(resourceID),
                            explicitSelection: decision.selectionPolicyIdentity != nil)
                        return (child.resourceID, scoped, child.role, childBindingSignatures[child.resourceID])
                    }
                }()
                // A partitioned static source is one geometry transaction: all
                // expected children must have the exact filtered variant before
                // any child is staged. This prevents a partial mixed surface
                // from replacing the last complete frame.
                for spec in staticSpecs {
                    guard residentResourceIDs.contains(spec.resourceID) else {
                        return reject(.staticResourceUnavailable,
                                      cellID: cell.id,
                                      resourceID: spec.resourceID)
                    }
                    guard loader.entity(for: spec.resourceID,
                                        materialBindingSignature: spec.bindingSignature) != nil else {
                        return reject(.staticTemplateUnavailable,
                                      cellID: cell.id,
                                      resourceID: spec.resourceID,
                                      detail: "binding variant unavailable")
                    }
                }
                for spec in staticSpecs {
                    guard let template = loader.entity(for: spec.resourceID,
                                                       materialBindingSignature: spec.bindingSignature) else {
                        return reject(.staticTemplateUnavailable,
                                      cellID: cell.id,
                                      resourceID: spec.resourceID,
                                      detail: "binding variant disappeared")
                    }
                    let copy = template.clone(recursive: true)
                    copy.name = "native29.static.\(cell.id).\(spec.resourceID).\(spec.token)"
                    markTwinSunRole(copy, spec.role)
                    root.addChild(copy)
                }
            }
            for instance in cell.instances {
                if let assemblyInstanceIDs = decision.assemblyInstanceIDs,
                   !assemblyInstanceIDs.contains(instance.id) { continue }
                if let selectedInstances = decision.selectedInstanceIDs,
                   !selectedInstances.contains(instance.id) { continue }
                if !Native29StaticInstancePolicy.includeInStaticAssembly(instanceID: instance.id) {
                    continue
                }
                guard claimedInstances.insert(instance.id).inserted else { continue }
                // A selected/eligible instance with no authored prototype is a
                // transaction failure, not a camera-culling opportunity. The
                // conservative parent fallback below must be the only legal
                // way to omit a verified child closure.
                guard let prototype = prototypes[instance.prototypeID] else {
                    return reject(.prototypeUnavailable,
                                  cellID: cell.id,
                                  instanceID: instance.id,
                                  prototypeID: instance.prototypeID)
                }
                let lodID = decision.selectedLODByInstance[instance.id] ?? decision.selectedLODByPrototype[instance.prototypeID] ?? instance.lodID ?? prototype.lods.first?.id
                guard let lod = prototype.lods.first(where: { $0.id == lodID }) else {
                    return reject(.lodUnavailable,
                                  cellID: cell.id,
                                  instanceID: instance.id,
                                  prototypeID: prototype.id,
                                  detail: "lod=\(lodID ?? "nil")")
                }
                // LOD choice and source bounds remain owned by the original
                // SourceHero transform.  Once the selected LOD is known,
                // placement must consume the complete effective override (if
                // authored) through the support-level helper.  Invalid
                // selected overrides fail the transaction closed rather than
                // silently falling back to the hero placement.
                let effectiveTransform: [Double]
                do {
                    effectiveTransform = try instance.effectiveTransformColumnMajor(forSelectedLODID: lod.id)
                } catch {
                    return reject(.transformInvalid,
                                  cellID: cell.id,
                                  instanceID: instance.id,
                                  prototypeID: prototype.id,
                                  resourceID: lod.resourceID,
                                  detail: String(describing: error))
                }
                guard let effectiveMatrix = matrix(for: effectiveTransform) else {
                    return reject(.transformInvalid,
                                  cellID: cell.id,
                                  instanceID: instance.id,
                                  prototypeID: prototype.id,
                                  resourceID: lod.resourceID,
                                  detail: "non-finite matrix")
                }
                let matrix = effectiveMatrix
                var transformedMinimum = Vector3D(.greatestFiniteMagnitude, .greatestFiniteMagnitude, .greatestFiniteMagnitude)
                var transformedMaximum = Vector3D(-.greatestFiniteMagnitude, -.greatestFiniteMagnitude, -.greatestFiniteMagnitude)
                for x in [prototype.boundsMinimum.x, prototype.boundsMaximum.x] {
                    for y in [prototype.boundsMinimum.y, prototype.boundsMaximum.y] {
                        for z in [prototype.boundsMinimum.z, prototype.boundsMaximum.z] {
                            let point = matrix * SIMD4<Float>(Float(x), Float(y), Float(z), 1)
                            let world = Vector3D(Double(point.x), Double(point.y), Double(point.z))
                            transformedMinimum = Vector3D(min(transformedMinimum.x, world.x), min(transformedMinimum.y, world.y), min(transformedMinimum.z, world.z))
                            transformedMaximum = Vector3D(max(transformedMaximum.x, world.x), max(transformedMaximum.y, world.y), max(transformedMaximum.z, world.z))
                        }
                    }
                }
                let bindings = prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings
                let materialBindingSignature = loader.resolvedMaterialBindingSignature(
                    bindings: bindings,
                    modelResourceID: lod.resourceID)
                // The role-scoped planner may omit the fountain's authored
                // base-color map only for this exact proved owner. Keep the
                // visible role on the ordinary full-material path, including
                // when the same prototype is used by another instance.
                let shadowOnlyOwner = decision.selectionPolicyIdentity != nil &&
                    instance.id == "obj-zsolnayfountain-mesh-0-4922" &&
                    prototype.id == "prototype-6adf78ddf09020bd" &&
                    lod.resourceID == "model-prototype-6adf78ddf09020bd" &&
                    decision.selectedInstanceIDs?.contains(instance.id) == true &&
                    decision.visibleInstanceIDs?.contains(instance.id) == false &&
                    (decision.selectedSunAInstanceIDs.contains(instance.id) ||
                     decision.selectedSunBInstanceIDs.contains(instance.id))
                // A mixed source mesh may publish identity-transform child
                // ModelComponents.  Every child is a separate residency
                // resource and must be admitted before this transaction can
                // display the instance; otherwise one role would disappear
                // while the other remained visible.
                let partitionedChildren = decision.usesVerifiedChildPartitions
                    ? (prototype.partitionedChildren ?? [])
                    : []
                var childBindingsByResource: [String: [String: String]] = [:]
                var childBindingSignatures: [String: String] = [:]
                if !partitionedChildren.isEmpty {
                    for child in partitionedChildren {
                        guard let childBindings = rangePartitionedChildBindings(
                            child,
                            prototypeID: prototype.id,
                            manifest: manifest,
                            parentBindings: bindings,
                            verifiedChildPartitionSelection: decision.usesVerifiedChildPartitions) else {
                            return reject(.childPartitionBinding,
                                          cellID: cell.id,
                                          instanceID: instance.id,
                                          prototypeID: prototype.id,
                                          resourceID: child.resourceID)
                        }
                        childBindingsByResource[child.resourceID] = childBindings
                        childBindingSignatures[child.resourceID] = loader.resolvedMaterialBindingSignature(
                            bindings: childBindings,
                            modelResourceID: child.resourceID)
                    }
                }
                let instanceResourceIDs = partitionedChildren.isEmpty
                    ? [lod.resourceID]
                    : partitionedChildren.map(\.resourceID)
                func templateEntity(resourceID: String,
                                    bindingSignature: String?) -> Entity? {
                    guard shadowOnlyOwner else {
                        return loader.entity(for: resourceID,
                                             materialBindingSignature: bindingSignature)
                    }
                    // A proved fountain caster is the only admissible
                    // representation after the planner omits its authored
                    // map. A resident full template would retain the map
                    // after its logical lease was retired, so reject this
                    // candidate and let the caller replan conservatively.
                    guard let caster = loader.shadowOnlyCasterEntity(
                        resourceID: resourceID,
                        ownerID: instance.id,
                        prototypeID: prototype.id,
                        materialBindingSignature: bindingSignature,
                        bindings: childBindingsByResource[resourceID] ?? bindings) else {
                        roleScopedCasterAdmissionFailed = true
                        return nil
                    }
                    return caster
                }
                for resourceID in instanceResourceIDs {
                    guard residentResourceIDs.contains(resourceID) else {
                        return reject(.instanceResourceUnavailable,
                                      cellID: cell.id,
                                      instanceID: instance.id,
                                      prototypeID: prototype.id,
                                      resourceID: resourceID)
                    }
                    guard templateEntity(
                        resourceID: resourceID,
                        bindingSignature: childBindingSignatures[resourceID] ?? materialBindingSignature) != nil else {
                        return reject(.instanceTemplateUnavailable,
                                      cellID: cell.id,
                                      instanceID: instance.id,
                                      prototypeID: prototype.id,
                                      resourceID: resourceID,
                                      detail: shadowOnlyOwner ? "shadow caster variant unavailable" : "binding variant unavailable")
                    }
                }
                let liveLeafMaterialIDs = Set(bindings.values.filter { materialID in
                    guard let material = materials[materialID] else { return false }
                    return material.shaderRecipeID == RangeBakedTreeLeafRecipe.liveColorV1 &&
                        material.shaderContractID == RangeBakedTreeLeafRecipe.liveColorContractV1
                })
                let fixedFanMaterialIDs = Set(bindings.values.filter { materialID in
                    guard let material = materials[materialID] else { return false }
                    return material.shaderRecipeID == RangeBakedTreeLeafRecipe.fixedFanRadianceV1 &&
                        material.shaderContractID == RangeBakedTreeLeafRecipe.fixedFanRadianceContractV1
                })
                // The verified source crosswalk is authoritative for matched
                // close forest. Do not require every slot to be a live leaf:
                // the qualified TreeSmall02 mesh intentionally contains
                // trunk/branch PBR slots and only its leaf carries the live
                // recipe. Its leaf material also has no grassField binding;
                // the ground field is a separate receiver contract.
                let hasMatchedForestField = matchedCloseForestPrototypeCrosswalk(
                    prototype.id, bindings: bindings)
                let variantMaterialIDs = liveLeafMaterialIDs.union(fixedFanMaterialIDs)
                let hasVariantRecipe = !variantMaterialIDs.isEmpty
                // A selected fixed-fan card may be admitted for a placement
                // with no instance.sourceRandom only when the planner proved
                // the source hero's material-only invariant. The card uses
                // its canonical captured base atlas; no per-owner uniform is
                // synthesized and no geometry/GN invariant is inferred.
                let sourceMaterialRandomInvariantActive: Bool = {
                    guard instance.sourceRandom.map({ $0.isFinite && (0...1).contains($0) }) ?? true,
                          !fixedFanMaterialIDs.isEmpty,
                          let fixedFan = prototype.fixedFan,
                          lod.resourceID == fixedFan.cardModelResourceID else {
                        return false
                    }
                    let sourceHero = rangeProfileCompatibleSourceHero(
                        prototype: prototype,
                        profileID: profileID,
                        textureTier: activeProfile?.textureTier)
                    guard let sourceHero else { return false }
                    guard rangeSourceHeroContextMatches(fan: fixedFan,
                                                        prototype: prototype,
                                                        profileID: profileID,
                                                        sourceHero: sourceHero,
                                                        materialByID: materials,
                                                        resourceByID: resourcesByID) else { return false }
                    let sourceHeroBindings = prototype.lodMaterialBindings[sourceHero.id] ?? prototype.materialBindings
                    guard !sourceHeroBindings.isEmpty,
                          sourceHeroBindings.values.allSatisfy({ materials[$0] != nil }) else { return false }
                    let sourceHeroMaterials = sourceHeroBindings.values.compactMap { materials[$0] }
                    let captureAtlasIDs = Set(sourceHeroMaterials.flatMap { $0.sourceMaterialRandomInvariant?.captureAtlasResourceIDs ?? [] })
                    let fanAtlasIDs = Set((prototype.fixedFan?.atlasResourceIDs ?? [])).union(prototype.fixedFan?.profileAtlasResourceIDs.map { Set($0.values) } ?? [])
                    let selectedCaptureAtlas = fixedFan.profileAtlasResourceIDs?[profileID] ?? fixedFan.atlasResourceIDs.first
                    return !sourceHeroMaterials.isEmpty &&
                        sourceHeroMaterials.allSatisfy { material in
                            guard let invariant = material.sourceMaterialRandomInvariant else { return false }
                            guard let bankHashes = invariant.captureBankResourceSHA256ByID,
                                  bankHashes.allSatisfy({ entry in
                                      resourcesByID[entry.key]?.sha256.caseInsensitiveCompare(entry.value) == .orderedSame
                                  }) else { return false }
                            return material.shaderRecipeID == RangeBakedTreeLeafRecipe.nestedFoliageV1 &&
                                material.isQualifiedForSourceMaterialRandomInvariant(invariant) &&
                                invariant.materialClosureDigestSHA256.map({ $0.caseInsensitiveCompare(material.sourceMaterialClosureDigest(resourcesByID: resourcesByID)) == .orderedSame }) == true &&
                                invariant.qualifiedMaterialID == material.id &&
                                invariant.qualifiedMaterialClosureDigestSHA256.map({ $0.caseInsensitiveCompare(material.sourceMaterialClosureDigest(resourcesByID: resourcesByID)) == .orderedSame }) == true &&
                                invariant.mode == "source-material-random-invariant-v1" &&
                                invariant.capturePrototypeID == prototype.id &&
                                (invariant.sourceMaterialName == "shrub_02" || invariant.sourceMaterialName == "shrub_04")
                        } && captureAtlasIDs == fanAtlasIDs && selectedCaptureAtlas.map(captureAtlasIDs.contains) == true
                }()
                let candidateFieldProfile = effectiveForestShadowPolicy?.profileID.flatMap {
                    forestShadowProfiles[$0]
                }
                let requiredFieldIDs = Set(activeForestShadowResourceIDs(
                    manifest: manifest,
                    profile: candidateFieldProfile,
                    enabled: forestShadowFieldConsumerReady))
                let forestShadowPolicy = effectiveForestShadowPolicy ??
                    RangeEffectiveForestShadowMaterialPolicy(enabled: false)
                let activeFieldBindingProof = forestShadowFieldConsumerReady &&
                    loader.isForestShadowVariantBound(
                        resourceID: lod.resourceID,
                        materialBindingSignature: materialBindingSignature,
                        resourceIDs: requiredFieldIDs)
                let twinRole: RangeTwinSunRoleComponent.Role = {
                    if !fixedFanMaterialIDs.isEmpty { return .farPrelit }
                    // The owner/prototype field crosswalk is authoritative
                    // independent of the live leaf recipe.  Trunk, branch,
                    // PBR shrub, and other close source slots remain in the
                    // matched self-shadow caster role.
                    if hasMatchedForestField { return .matchedCloseCaster }
                    // A floor receiver is admitted only for a material with a
                    // declared field payload. For mixed tables, reduce that
                    // decision to the actual used face slots from the
                    // qualified meshbin; unused declared bunker/Tee aliases
                    // do not own geometry in this model.
                    let fieldGroundBindings = bindings.values.filter { materialID in
                        guard let material = materials[materialID] else { return false }
                        return self.isFieldGroundMaterial(material, policy: forestShadowPolicy)
                    }
                    if let usedSlots = Self.actualGeometryMaterialSlotCrosswalk[prototype.id] {
                        let usedBindings = bindings.filter { usedSlots.contains($0.key) }.map(\.value)
                        let usedFieldCount = usedBindings.filter { fieldGroundBindings.contains($0) }.count
                        guard usedBindings.count == usedSlots.count,
                              usedFieldCount == usedBindings.count,
                              activeFieldBindingProof else {
                            return .unbakedCaster
                        }
                        return .fieldGroundReceiverWithUnbakedCaster
                    }
                    if mixedRangeLandformReceiverCrosswalk(prototype.id, bindings: bindings) {
                        return .unbakedCaster
                    }
                    if !fieldGroundBindings.isEmpty && fieldGroundBindings.count == bindings.count,
                       activeFieldBindingProof {
                        return .fieldGroundReceiverWithUnbakedCaster
                    }
                    return .unbakedCaster
                }()
                let scopedTwinRole = scopedTwinSunRole(
                    twinRole,
                    selectedA: decision.selectedSunAInstanceIDs.contains(instance.id),
                    selectedB: decision.selectedSunBInstanceIDs.contains(instance.id),
                    explicitSelection: decision.selectionPolicyIdentity != nil)
                // A typed live leaf binding is fail-closed at the instance
                // boundary too.  The material-level sourceRandom is only a
                // construction seed; every placed owner needs its own
                // source-qualified value before the shared resource can be
                // admitted to a render transaction.  Never let a missing
                // value silently use that seed or ordinary PBR fallback.
                let materialVariant: RangeTreeLeafMaterialVariant?
                if hasVariantRecipe {
                    if let sourceRandom = instance.sourceRandom,
                       let variant = try? RangeTreeLeafMaterialVariant(sourceRandom: sourceRandom) {
                        materialVariant = variant
                    } else if sourceMaterialRandomInvariantActive && liveLeafMaterialIDs.isEmpty {
                        // The canonical fixed-fan material already carries
                        // the captured base atlas. Leave the sourceRandom
                        // uniform untouched because no instance value exists.
                        materialVariant = nil
                    } else {
                        return reject(.materialVariantSourceRandom,
                                      cellID: cell.id,
                                      instanceID: instance.id,
                                      prototypeID: prototype.id,
                                      resourceID: lod.resourceID,
                                      detail: "sourceRandom missing or invalid")
                    }
                } else {
                    materialVariant = nil
                }
                // Endpoint fixed-fan aliases share the imported card mesh and
                // one shader surface, but remain distinct immutable material
                // identities for residency, cache retirement, and rollback.
                // Select the alias from the owner bucket and require its full
                // map closure before creating the batch.  The alias is not
                // installed as a second imported material; its sourceRandom
                // value is carried by the private uniform variant below.
                let fixedFanAliasMaterialID: String?
                if !fixedFanMaterialIDs.isEmpty,
                   let coverage = prototype.fixedFan?.sourceRandomCoverage,
                   coverage.mode == "endpoint-radiance-affine-v1" {
                    // The profile belongs to the admitted residency decision,
                    // not to the mutable loader state. A profile-scoped bank
                    // therefore cannot accidentally retain Q aliases while P
                    // is the active card material.
                    guard let materialVariant,
                          let aliasIDs = coverage.variantMaterialIDs(forProfileID: profileID),
                          materialVariant.bucket < aliasIDs.count,
                          let aliasID = aliasIDs[safe: materialVariant.bucket],
                          let alias = materials[aliasID] else {
                        return reject(.fixedFanAliasUnavailable,
                                      cellID: cell.id,
                                      instanceID: instance.id,
                                      prototypeID: prototype.id,
                                      resourceID: lod.resourceID,
                                      detail: "profile alias missing")
                    }
                    let aliasMapIDs = Set(alias.mapResourceIDs.values)
                    let activeBaseMaterials = fixedFanMaterialIDs.compactMap { materials[$0] }
                    let activeBaseMapKeys = Set(activeBaseMaterials.flatMap { $0.mapResourceIDs.keys })
                    let activeBaseResourceIDs = Set(activeBaseMaterials.flatMap { $0.mapResourceIDs.values })
                    let profileScalarKeys = Set(activeBaseMaterials.flatMap { $0.scalarParameters.keys })
                        .union(alias.scalarParameters.keys)
                        .subtracting(["fixedFan.sourceRandom", "fixedFan.sourceRandomBucket"])
                    let metadataMatchesActiveBase = activeBaseMaterials.allSatisfy { base in
                        profileScalarKeys.allSatisfy { key in
                            switch (base.scalarParameters[key], alias.scalarParameters[key]) {
                            case (nil, nil): return true
                            case let (lhs?, rhs?):
                                return lhs.isFinite && rhs.isFinite && abs(lhs - rhs) <= 1.0e-9
                            default: return false
                            }
                        }
                    }
                    // Alias material maps are part of the selected profile's
                    // active closure. Exact equality rejects a Q alias bank
                    // even when old Q leases are still resident, while the
                    // resident check protects the async transaction boundary.
                    guard alias.shaderRecipeID == RangeBakedTreeLeafRecipe.fixedFanRadianceV1,
                          alias.shaderContractID == RangeBakedTreeLeafRecipe.fixedFanRadianceContractV1,
                          alias.scalarParameters["fixedFan.sourceRandomBucket"].map({ value in
                              value.isFinite && abs(value - Double(materialVariant.bucket)) <= 1.0e-6
                          }) == true,
                          alias.scalarParameters["fixedFan.sourceRandom"].map({ value in
                              value.isFinite && abs(value - materialVariant.sourceRandom) <= 1.0e-6
                          }) == true,
                          Set(alias.mapResourceIDs.keys) == activeBaseMapKeys,
                          !activeBaseResourceIDs.isEmpty,
                          aliasMapIDs == activeBaseResourceIDs,
                          metadataMatchesActiveBase,
                          aliasMapIDs.isSubset(of: residentResourceIDs) else {
                        return reject(.fixedFanAliasUnavailable,
                                      cellID: cell.id,
                                      instanceID: instance.id,
                                      prototypeID: prototype.id,
                                      resourceID: lod.resourceID,
                                      detail: "profile alias closure unavailable")
                    }
                    fixedFanAliasMaterialID = aliasID
                } else {
                    fixedFanAliasMaterialID = nil
                }
                let canonicalBindingID = RangeCanonicalWire.utf8Sorted(Array(bindings.keys)).compactMap { key in
                    bindings[key].map { "\(key)=\($0)" }
                }.joined(separator: ",")
                guard !canonicalBindingID.isEmpty else { continue }
                let aliasIdentity = fixedFanAliasMaterialID.map { ":fixedFanProfile=\(profileID):fixedFanAlias=\($0)" } ?? ""
                let invariantIdentity = decision.selectedFixedFanInvariantIdentityByInstance[instance.id] ??
                    (decision.selectedFixedFanInvariantIdentityByPrototype[prototype.id]
                    .map { ":sourceMaterialRandomInvariant=\($0)" } ?? "")
                let effectiveBindings = Self.actualGeometryMaterialSlotCrosswalk[prototype.id].map { usedSlots in
                    bindings.filter { usedSlots.contains($0.key) }
                } ?? bindings
                for materialID in effectiveBindings.values {
                    if let fieldID = materials[materialID]?.grassField?.fieldResourceID {
                        activeGrassFieldIDs.insert(fieldID)
                        if let previous = grassGeometryBounds[fieldID] {
                            grassGeometryBounds[fieldID] = (
                                minimum: Vector3D(min(previous.minimum.x, transformedMinimum.x), min(previous.minimum.y, transformedMinimum.y), min(previous.minimum.z, transformedMinimum.z)),
                                maximum: Vector3D(max(previous.maximum.x, transformedMaximum.x), max(previous.maximum.y, transformedMaximum.y), max(previous.maximum.z, transformedMaximum.z))
                            )
                        } else {
                            grassGeometryBounds[fieldID] = (minimum: transformedMinimum, maximum: transformedMaximum)
                        }
                    }
                }
                let childSpecs: [(resourceID: String, role: RangeTwinSunRoleComponent.Role, token: String, bindingSignature: String?, variantMaterialIDs: Set<String>, canonicalBindingID: String)] = {
                    guard !partitionedChildren.isEmpty else {
                        return [(lod.resourceID, scopedTwinRole, "base", materialBindingSignature, variantMaterialIDs, canonicalBindingID)]
                    }
                    return partitionedChildren.map { child in
                        let inferredRole: RangeTwinSunRoleComponent.Role = child.role == "field-ground-receiver"
                            ? .fieldGroundReceiverWithUnbakedCaster
                            : .unbakedCaster
                        let role = scopedTwinSunRole(
                            inferredRole,
                            // These children are partitions of one INSTANCE;
                            // their resource IDs are geometry handles, not
                            // static caster identities. Inherit the parent's
                            // selected instance caster bits consistently.
                            selectedA: decision.selectedSunAInstanceIDs.contains(instance.id),
                            selectedB: decision.selectedSunBInstanceIDs.contains(instance.id),
                            explicitSelection: decision.selectionPolicyIdentity != nil)
                        let childBindings = childBindingsByResource[child.resourceID] ?? [:]
                        let childVariantMaterialIDs = Set(childBindings.values.filter { materialID in
                            guard let material = materials[materialID] else { return false }
                            return (material.shaderRecipeID == RangeBakedTreeLeafRecipe.liveColorV1 &&
                                    material.shaderContractID == RangeBakedTreeLeafRecipe.liveColorContractV1) ||
                                (material.shaderRecipeID == RangeBakedTreeLeafRecipe.fixedFanRadianceV1 &&
                                 material.shaderContractID == RangeBakedTreeLeafRecipe.fixedFanRadianceContractV1)
                        })
                    let childCanonicalBindingID = RangeCanonicalWire.utf8Sorted(Array(childBindings.keys)).compactMap { key in
                            childBindings[key].map { "\(key)=\($0)" }
                        }.joined(separator: ",")
                        return (child.resourceID,
                                role,
                                child.role,
                                childBindingSignatures[child.resourceID],
                                childVariantMaterialIDs,
                                childCanonicalBindingID)
                    }
                }()
                let roleIdentity = shadowOnlyOwner ? ":role=shadowOnlyCaster" : ":role=authored"
                for child in childSpecs {
                    let childAlias = childSpecs.count > 1 ? ":partition=\(child.token)" : ""
                    let batchID = "\(child.resourceID):bindings=\(child.canonicalBindingID):\(materialVariant?.token ?? "base")\(aliasIdentity)\(invariantIdentity)\(childAlias)\(roleIdentity):twinRole=\(child.role.rawValue)"
                    batchResources[batchID] = child.resourceID
                    batchBindingSignatures[batchID] = child.bindingSignature
                    batchVariants[batchID] = materialVariant
                    batchLeafMaterialIDs[batchID] = child.variantMaterialIDs
                    batchTwinSunRoles[batchID] = child.role
                    batchMaterialRoles[batchID] = shadowOnlyOwner ? .shadowOnly : .visible
                    batchPrototypeIDs[batchID] = prototype.id
                    let preparedTemplate: Entity
                    if let cached = preparedInstanceTemplates[batchID] {
                        preparedTemplate = cached
                    } else {
                        guard let template = templateEntity(
                            resourceID: child.resourceID,
                            bindingSignature: child.bindingSignature) else {
                            return reject(.instanceTemplateUnavailable,
                                          cellID: cell.id,
                                          instanceID: instance.id,
                                          prototypeID: prototype.id,
                                          resourceID: child.resourceID,
                                          detail: shadowOnlyOwner ? "shadow caster variant disappeared" : "binding variant disappeared")
                        }
                        if let materialVariant {
                            let candidate = template.clone(recursive: true)
                            switch installTreeLeafVariantMaterials(
                                materialVariant.sourceRandom,
                                leafMaterialIDs: child.variantMaterialIDs,
                                resourceID: child.resourceID,
                                materialBindingSignature: child.bindingSignature,
                                loader: loader,
                                in: candidate) {
                            case .success:
                                preparedTemplate = candidate
                            case .failure(let failure):
                                return reject(.variantMaterialInstallation,
                                              cellID: cell.id,
                                              instanceID: instance.id,
                                              prototypeID: prototype.id,
                                              resourceID: child.resourceID,
                                              detail: "source-qualified leaf material:\(failure)")
                            }
                        } else {
                            // The loader has already authenticated this
                            // imported template. Keep it shared for GPU
                            // preflight; clone only for the legacy CPU path.
                            preparedTemplate = template
                        }
                        preparedInstanceTemplates[batchID] = preparedTemplate
                    }
                    if #available(iOS 26.0, *) {
                        // GPU admission owns placement allocation on iOS 26+.
                        // Keeping this branch clone-free is important: the
                        // imported root is otherwise duplicated once here and
                        // again as a MeshInstances group.
                    } else {
                        let copy = preparedTemplate.clone(recursive: true)
                        markTwinSunRole(copy, child.role)
                        copy.transform.matrix = matrix
                        let placement = RangeDynamicTurfBatchOwnership.ClonePlacement(
                            batchKey: "static:\(batchID)",
                            instanceID: instance.id)
                        copy.name = placement.diagnosticName
                        root.addChild(copy)
                    }
                    batchTransforms[batchID, default: []].append((instance.id, effectiveMatrix))
                }
            }
        }
        guard RangeDynamicTurfBatchOwnership.hasCompleteTemplateSet(
            requiredBatchKeys: Set(batchTransforms.keys),
            preparedBatchKeys: Set(preparedInstanceTemplates.keys)) else {
            return reject(.instanceTemplateUnavailable,
                          detail: "prepared template set incomplete")
        }
        // The shader deliberately discards samples outside the field domain.
        // Require each placed grass prototype's transformed bounds to be fully
        // covered; an AABB overlap would admit a partially vanished canopy.
        for fieldID in activeGrassFieldIDs {
            guard let bounds = grassGeometryBounds[fieldID] else {
                return reject(.grassFieldCoverage,
                              resourceID: fieldID,
                              detail: "geometry bounds missing")
            }
            guard let field = loader.scalarField(for: fieldID) else {
                return reject(.grassFieldCoverage,
                              resourceID: fieldID,
                              detail: "scalar field unavailable")
            }
            guard field.containsGeometryBounds(minimumRK: bounds.minimum,
                                               maximumRK: bounds.maximum) else {
                return reject(.grassFieldCoverage,
                              resourceID: fieldID,
                              detail: "transformed bounds outside scalar field")
            }
        }
        let newInstanceBatches = batchTransforms.map { batchID, values in
            let resourceID = batchResources[batchID] ?? batchID
            return RangeBakedInstanceBatch(batchKey: "static:\(batchID)",
                                           resourceID: resourceID,
                                           instanceIDs: values.map(\.0),
                                           transforms: values.map(\.1),
                                           contentSignature: resourceContentSignature(resourceID: resourceID,
                                                                                     residentResourceIDs: residentResourceIDs),
                                           materialVariant: batchVariants[batchID] ?? nil,
                                           materialBindingSignature: batchBindingSignatures[batchID],
                                           forestShadowTemplateIdentity: "\(loader.forestShadowTemplateIdentity())|roleScope=\(decision.selectionPolicyIdentity ?? "legacy")",
                                            leafMaterialIDs: batchLeafMaterialIDs[batchID] ?? [],
                                           twinSunRole: batchTwinSunRoles[batchID] ?? .unbakedCaster,
                                           materialRole: batchMaterialRoles[batchID] ?? .visible,
                                           prototypeID: batchPrototypeIDs[batchID])
        }.sorted { RangeCanonicalWire.utf8OrdinalLess($0.batchKey, $1.batchKey) } + turfBatches
        publishInstanceBatches(newInstanceBatches)
        // Publish the root after all children and batches are complete so a
        // representable update observes one coherent incoming transaction.
        renderedContentSignature = contentSignature
        bakedSceneRoot = root
        // Publish the generation second. If SwiftUI observes either property
        // separately, the representable's generation guard will defer the
        // root attach until both values describe the same transaction.
        bakedSceneGeneration = generation
        return true
    }

    /// Resolve the independent caster bits for one typed receiver class. An
    /// explicit selection may request A-only/B-only/both/neither; when no
    /// selection exists, legacy unbaked/matched defaults remain conservative.
    private func scopedTwinSunRole(_ base: RangeTwinSunRoleComponent.Role,
                                   selectedA: Bool,
                                   selectedB: Bool,
                                   explicitSelection: Bool = false) -> RangeTwinSunRoleComponent.Role {
        if base == .farPrelit { return .farPrelit }
        let receiver: RangeTwinSunRoleComponent.Role = base.contains(.receiverField)
            ? .receiverField
            : .receiverNonField
        let hasExplicitSelection = selectedA || selectedB
        if !hasExplicitSelection && !explicitSelection {
            return base
        }
        var result = receiver
        if selectedA { result.insert(.casterA) }
        if selectedB { result.insert(.casterB) }
        return result
    }

    /// Classify a static resource from the same source-qualified crosswalk and
    /// exact enabled field proof used while staging instance batches.  This
    /// helper belongs to the model because only the model owns the loader and
    /// committed field transaction; the UIKit representable receives the
    /// resulting typed role on each batch/entity instead of re-deriving it.
    private func twinSunRole(forStaticResource resourceID: String,
                             manifest: RangeBakedAssetManifest,
                             fieldConsumerReady: Bool,
                             forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy?) -> RangeTwinSunRoleComponent.Role {
        let effectiveForestShadowPolicy = forestShadowPolicy ??
            RangeEffectiveForestShadowMaterialPolicy(enabled: false)
        let prototypes = manifest.prototypes.filter { prototype in
            prototype.lods.contains(where: { $0.resourceID == resourceID })
        }
        let materialIDs = prototypes.flatMap { prototype in
            prototype.lods
                .filter { $0.resourceID == resourceID }
                .flatMap { lod in
                    Array((prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings).values)
                }
        }
        let materials = materialIDs.compactMap { materialID in
            manifest.materials.first(where: { $0.id == materialID })
        }
        if materials.contains(where: {
            $0.shaderRecipeID == RangeBakedTreeLeafRecipe.fixedFanRadianceV1 &&
            $0.shaderContractID == RangeBakedTreeLeafRecipe.fixedFanRadianceContractV1
        }) {
            return .farPrelit
        }
        if prototypes.contains(where: { Self.matchedCloseForestPrototypeCrosswalk[$0.id] != nil }) {
            return .matchedCloseCaster
        }
        let candidateProfile = forestShadowPolicy?.profileID.flatMap { forestShadowProfiles[$0] }
        let fieldIDs = activeForestShadowResourceIDs(
            manifest: manifest,
            profile: candidateProfile,
            enabled: fieldConsumerReady)
        let fieldProof = fieldConsumerReady && !fieldIDs.isEmpty &&
            prototypes.filter { prototype in
                prototype.lods.contains(where: { $0.resourceID == resourceID })
            }.allSatisfy { prototype in
                prototype.lods.filter { $0.resourceID == resourceID }.allSatisfy { lod in
                    let bindings = prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings
                    let signature = loader?.resolvedMaterialBindingSignature(
                        bindings: bindings,
                        modelResourceID: resourceID,
                        materialsByID: Dictionary(uniqueKeysWithValues: manifest.materials.map { ($0.id, $0) }),
                        resourcesByID: Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })) ??
                        rangeEffectiveMaterialBindingSignatureWithNormalTransport(
                            bindings: bindings,
                            materialsByID: Dictionary(uniqueKeysWithValues: manifest.materials.map { ($0.id, $0) }),
                            resourcesByID: Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) }),
                            modelResourceID: resourceID,
                            usedSlots: Self.actualGeometryMaterialSlotCrosswalk[prototype.id],
                            preparedSourceImageGrade: loader?.preparedSourceImageGradeBindings ?? [:],
                            preparedSourceNormalMap: loader?.preparedSourceNormalMapBindings ?? [:],
                            preparedSourceFourImagePBR: loader?.preparedSourceFourImagePBRBindings ?? [:],
                            preparedMulchLinearDiagnostic: loader?.preparedMulchLinearDiagnosticBindings ?? [:],
                            preparedSourceBunker: loader?.preparedSourceBunkerBindings ?? [:],
                            preparedSourceFloor: loader?.preparedSourceFloorBindings ?? [:],
                            sourceDefaultAuthorityIdentity: loader?.sourceDefaultDiagnosticAuthorityIdentity,
                            forestShadowPolicy: forestShadowPolicy)
                    return loader?.isForestShadowVariantBound(
                        resourceID: resourceID,
                        materialBindingSignature: signature,
                        resourceIDs: Set(fieldIDs)) == true
                }
            }
        if prototypes.contains(where: { $0.id == "prototype-23be4ee19d78e7b2" }),
           materials.contains(where: { $0.id == "mat-grass-fairway-0044" }),
           materials.contains(where: { $0.id == "mat-grass-rough-0045" }) {
            // The qualified meshbin proof says only Rough/Fairway own faces
            // in this resource; declared Tee/Bunker aliases are empty slots.
            return fieldProof ? .fieldGroundReceiverWithUnbakedCaster : .unbakedCaster
        }
        let fieldGroundMaterials = materials.filter {
            self.isFieldGroundMaterial($0, policy: effectiveForestShadowPolicy)
        }
        if !fieldGroundMaterials.isEmpty,
           fieldGroundMaterials.count == materials.count,
           fieldProof {
            return .fieldGroundReceiverWithUnbakedCaster
        }
        return .unbakedCaster
    }

    private func resourceContentSignature(resourceID: String,
                                          residentResourceIDs: Set<String>) -> String {
        guard let base = contentResourceSignatures[resourceID] else {
            return "\(resourceID):missing-manifest"
        }
        let dependencies = contentResourceDependencyIDs[resourceID] ?? []
        let residency = dependencies.map { "\($0)=\(residentResourceIDs.contains($0))" }.joined(separator: ",")
        return "\(base):resident=\(residentResourceIDs.contains(resourceID)):dependencies=\(residency)"
    }

    private func matrix(for values: [Double]) -> simd_float4x4? {
        guard values.count == 16,
              values.allSatisfy({ $0.isFinite && Float($0).isFinite }),
              values[3] == 0, values[7] == 0, values[11] == 0, values[15] == 1 else { return nil }
        return simd_float4x4(columns: (
            SIMD4<Float>(Float(values[0]), Float(values[1]), Float(values[2]), Float(values[3])),
            SIMD4<Float>(Float(values[4]), Float(values[5]), Float(values[6]), Float(values[7])),
            SIMD4<Float>(Float(values[8]), Float(values[9]), Float(values[10]), Float(values[11])),
            SIMD4<Float>(Float(values[12]), Float(values[13]), Float(values[14]), Float(values[15]))
        ))
    }

    private func invalidateLoadedTemplateCache() {
        loadedTemplateCache.removeAll(keepingCapacity: true)
        loadedTemplateCacheLoaderID = nil
        loadedTemplateCacheLease.removeAll(keepingCapacity: true)
    }

    /// Evict only templates whose resource/batch is no longer in the current
    /// resident transaction. A newly resident unrelated batch must not force
    /// every existing leaf bucket to clone and rebuild on the next SwiftUI
    /// body evaluation. Detached roots still retain any template already
    /// committed to UIKit until that handoff is replaced.
    private func pruneLoadedTemplateCache() {
        let activeKeys = Set(instanceBatches
            .filter { residentResourceIDs.contains($0.resourceID) }
            .map(\.templateKey))
        loadedTemplateCache = loadedTemplateCache.filter { activeKeys.contains($0.key) }
        loadedTemplateCacheLease = Set(instanceBatches
            .filter { residentResourceIDs.contains($0.resourceID) }
            .map(\.resourceID))
    }

    private func publishInstanceBatches(_ batches: [RangeBakedInstanceBatch]) {
        let newKeys = Set(batches.map(\.templateKey))
        instanceBatches = batches
        loadedTemplateCache = loadedTemplateCache.filter { newKeys.contains($0.key) }
    }

    var loadedTemplates: [String: Entity] {
        guard let loader else {
            invalidateLoadedTemplateCache()
            return [:]
        }
        let loaderID = ObjectIdentifier(loader)
        let modelLease = Set(instanceBatches.map(\.resourceID)).intersection(residentResourceIDs)
        if loadedTemplateCacheLoaderID != loaderID {
            loadedTemplateCache.removeAll(keepingCapacity: true)
            loadedTemplateCacheLoaderID = loaderID
            loadedTemplateCacheLease = modelLease
        } else if loadedTemplateCacheLease != modelLease {
            pruneLoadedTemplateCache()
        }
        var result: [String: Entity] = [:]
        for batch in instanceBatches {
            let key = batch.templateKey
            if let cached = loadedTemplateCache[key] {
                result[key] = cached
                continue
            }
            let entity: Entity?
            if batch.materialRole == .shadowOnly {
                // Warm role transitions must resolve the incoming caster
                // template through the same owner/prototype/closure gate as
                // cold scene assembly. A full authored fallback would retain
                // a map after its logical lease was retired, so fail closed
                // and let the presentation callback replan the full closure.
                guard let ownerID = batch.instanceIDs.first,
                      let prototypeID = batch.prototypeID else {
                    roleScopedCasterAdmissionFailed = true
                    continue
                }
                guard let caster = loader.shadowOnlyCasterEntity(
                    resourceID: batch.resourceID,
                    ownerID: ownerID,
                    prototypeID: prototypeID,
                    materialBindingSignature: batch.materialBindingSignature) else {
                    roleScopedCasterAdmissionFailed = true
                    entity = nil
                    continue
                }
                entity = caster
            } else {
                entity = loader.entity(
                    for: batch.resourceID,
                    materialBindingSignature: batch.materialBindingSignature)
            }
            guard let entity else {
                // The exact map/recipe variant is a required part of the
                // frame. Holding the prior transaction is safer than showing
                // a native/default material from the same shared mesh.
                continue
            }
            let template: Entity
            if let variant = batch.materialVariant {
                let copy = entity.clone(recursive: true)
                guard case .success = installTreeLeafVariantMaterials(
                    variant.sourceRandom,
                    leafMaterialIDs: batch.leafMaterialIDs,
                    resourceID: batch.resourceID,
                    materialBindingSignature: batch.materialBindingSignature,
                    loader: loader,
                    in: copy) else {
                    // A typed live recipe without its source-qualified factory
                    // is intentionally absent from the render transaction;
                    // never fall back to a stale uniform or ordinary PBR.
                    continue
                }
                template = copy
            } else {
                template = entity
            }
            loadedTemplateCache[key] = template
            result[key] = template
        }
        return result
    }

    /// Replace only verified tree-leaf slots with fresh CustomMaterials. The
    /// imported MeshResource and TextureResource handles remain shared by the
    /// factory base; mutable uniform storage is private to this bucket.
    private func installTreeLeafVariantMaterials(
        _ sourceRandom: Double,
        leafMaterialIDs: Set<String>,
        resourceID: String,
        materialBindingSignature: String?,
        loader: RangeBundleAssetLoader,
        in root: Entity
    ) -> Result<Void, RangeTreeLeafVariantInstallationFailure> {
        guard sourceRandom.isFinite, (0...1).contains(sourceRandom) else {
            return .failure(.invalidSourceRandom)
        }
        guard !leafMaterialIDs.isEmpty, #available(iOS 26.0, *) else {
            return .failure(.variantUnavailable)
        }
        guard let materialBindingSignature else {
            return .failure(.missingBindingSignature(resourceID: resourceID))
        }
        guard let variant = try? RangeTreeLeafMaterialVariant(sourceRandom: sourceRandom) else {
            return .failure(.variantUnavailable)
        }
        let variantRandom = Float(variant.sourceRandom)
        var identityTables: [RangeCanonicalMaterialSlotIdentityTable] = []
        var found = Set<String>()
        var modelCount = 0
        var mutableModels: [(ModelEntity, ModelComponent, RangeCanonicalMaterialSlotIdentityTable)] = []
        root.visit { entity in
            guard let modelEntity = entity as? ModelEntity,
                  let model = modelEntity.model else { return }
            modelCount += 1
            guard let identity = modelEntity.components[
                RangeCanonicalMaterialSlotIdentityComponent.self]?.table else {
                return
            }
            identityTables.append(identity)
            mutableModels.append((modelEntity, model, identity))
        }
        guard !mutableModels.isEmpty, mutableModels.count == modelCount else {
            return .failure(.missingIdentity(resourceID: resourceID))
        }
        for identity in identityTables {
            guard identity.resourceID == resourceID else {
                return .failure(.identityMismatch(
                    resourceID: resourceID,
                    expectedBindingSignature: materialBindingSignature,
                    actualResourceID: identity.resourceID,
                    actualBindingSignature: identity.bindingSignature))
            }
            if identity.bindingSignature != materialBindingSignature {
                return .failure(.identityMismatch(
                    resourceID: resourceID,
                    expectedBindingSignature: materialBindingSignature,
                    actualResourceID: identity.resourceID,
                    actualBindingSignature: identity.bindingSignature))
            }
        }
        let declaredVariantIDs = identityTables.reduce(into: Set<String>()) {
            $0.formUnion($1.variantMaterialIDs)
        }
        guard declaredVariantIDs == leafMaterialIDs else {
            return .failure(.variantSetMismatch(expected: leafMaterialIDs, actual: declaredVariantIDs))
        }
        for materialID in leafMaterialIDs where !loader.isQualifiedTreeLeafVariantMaterial(materialID: materialID) {
            return .failure(.unqualifiedVariantMaterial(materialID: materialID))
        }
        for (modelEntity, originalModel, identity) in mutableModels {
            var model = originalModel
            guard model.materials.count == identity.slots.count else {
                return .failure(.materialCountMismatch(
                    resourceID: resourceID,
                    expected: identity.slots.count,
                    actual: model.materials.count))
            }
            var materials = model.materials
            for index in materials.indices {
                let slot = identity.slots[index]
                guard slot.isUsed, let materialID = slot.materialID else {
                    continue
                }
                guard leafMaterialIDs.contains(materialID) else { continue }
                guard let current = materials[index] as? CustomMaterial else {
                    return .failure(.materialNotCustom(materialID: materialID, index: index))
                }
                do {
                    if loader.isFixedFanTreeLeafVariantMaterial(materialID: materialID) {
                        // Endpoint shelves share one immutable texture closure;
                        // only the 32-bucket midpoint uniform changes per
                        // batch. This keeps handles/cache keys stable while
                        // retaining each owner's authored random palette.
                        var fan = current
                        fan.withMutableUniforms(ofType: RangeFixedFanSurfaceUniforms.self, stage: .surfaceShader) { params, _ in
                            params.sourceRandomEndpoint.x = variantRandom
                        }
                        materials[index] = fan
                    } else {
                        materials[index] = try loader.makeTreeLeafMaterial(
                            materialID: materialID,
                            sourceRandom: variantRandom)
                    }
                    found.insert(materialID)
                } catch {
                    return .failure(.factoryFailure(
                        materialID: materialID,
                        detail: String(describing: error)))
                }
            }
            model.materials = materials
            modelEntity.model = model
        }
        guard found == leafMaterialIDs else {
            return .failure(.incompleteCoverage(expected: leafMaterialIDs, found: found))
        }
        return .success(())
    }

#if DEBUG
    /// Snapshot consumed only by the launch-argument enabled runtime profiler.
    /// The values are estimates from the declared manifest and current visible
    /// transaction; they are not a GPU memory query or a renderer FPS claim.
    func debugProfileSnapshot() -> RangeDebugProfileSnapshot {
        let profile = bakedManifest?.profiles.first(where: { $0.id == qualityID })
        let residentBytes = bakedManifest?.resources
            .filter { residentResourceIDs.contains($0.id) }
            .reduce(Int64(0)) { $0 + max(0, $1.estimatedDecodedBytes) } ?? 0
        let visibleInstances = instanceBatches.reduce(0) { $0 + $1.transforms.count }
        let visibleGPUBytes = instanceBatches.reduce(Int64(0)) { $0 + max(0, $1.estimatedGPUBytes) }
        return RangeDebugProfileSnapshot(
            targetID: target.id,
            cameraID: renderedCameraID,
            qualityID: qualityID,
            requestedFrameRate: quality.requestedFrameRate,
            declaredResidentBudgetBytes: profile?.warmCacheLimitBytes ?? 0,
            estimatedResidentBytes: residentBytes,
            residentResourceCount: residentResourceIDs.count,
            visibleBatchCount: instanceBatches.count,
            visibleInstanceCount: visibleInstances,
            visibleEstimatedGPUBytes: visibleGPUBytes,
            sceneGeneration: bakedSceneGeneration,
            transactionReady: bakedSceneRoot != nil && pendingRenderedCommit == nil
        )
    }
#endif

    private func makePlayback(_ analysis: TrajectoryAnalysis) -> TrajectoryPlayback? {
        guard let builder = try? TrajectoryPlaybackBuilder(frameRateHz: 60) else { return nil }
        if sceneManifest.physicsMode == .heightAwareV2 {
            guard sceneManifest.terrainContract != nil else { return nil }
        }
        return try? builder.build(analysis)
    }
}

private extension RangeViewport {
    static func unchecked(widthPoints: Double, heightPoints: Double, scale: Double) -> RangeViewport {
        try! RangeViewport(widthPoints: widthPoints, heightPoints: heightPoints, scale: scale)
    }
}

typealias RangeRenderedCommit = RangeRenderHandoffToken

/// Portable role marker used by the Apple6 layer-restricted twin-sun path.
/// The marker is deliberately attached to every imported child entity because
/// RealityKit components do not inherit from a parent entity.
// Internal because RangeBakedInstanceBatch carries this typed role across
// the model-to-UIKit boundary. The component is still file-scoped in use;
// keeping the type internal avoids exposing a private type from an internal
// batch property's API while preserving compile-time role identity.
struct RangeTwinSunRoleComponent: Component {
    /// Receiver class and the two independent caster memberships are separate
    /// bits. A field receiver can therefore cast A only, B only, both, or
    /// neither without being reclassified as a non-field receiver.
    struct Role: OptionSet, Equatable {
        let rawValue: UInt8
        init(rawValue: UInt8) { self.rawValue = rawValue }

        static let receiverField = Role(rawValue: 1 << 0)
        static let receiverNonField = Role(rawValue: 1 << 1)
        static let casterA = Role(rawValue: 1 << 2)
        static let casterB = Role(rawValue: 1 << 3)

        // Source-compatible names retained for existing construction sites;
        // their values now carry the explicit receiver/caster mask.
        static let fieldGroundReceiver = receiverField
        static let nonFieldGroundReceiver = receiverNonField
        static let matchedCloseCaster: Role = [.receiverNonField, .casterA]
        static let unbakedCaster: Role = [.receiverNonField, .casterA, .casterB]
        static let farPrelit: Role = [.receiverNonField]
        static let fieldGroundReceiverWithUnbakedCaster: Role = [.receiverField, .casterA, .casterB]
    }

    var role: Role
}

/// Apply the typed twin-sun role to every imported child.  RealityKit
/// components are not inherited, so this helper deliberately lives at file
/// scope and is shared by the model staging path and the UIKit GPU/clone
/// fallback path.  Keeping it out of either owner prevents the two paths from
/// accidentally calling helpers that only exist on the other type.
private func markTwinSunRole(_ root: Entity,
                             _ role: RangeTwinSunRoleComponent.Role) {
    root.visit { entity in
        entity.components.set(RangeTwinSunRoleComponent(role: role))
    }
}

struct RangeBakedInstanceBatch {
    /// Stable draw-batch identity. Static model batches historically used the
    /// resource id; compact turf batches add stream/variant/LOD/material so a
    /// new selected block never replaces an unrelated model batch.
    let batchKey: String
    let resourceID: String
    let instanceIDs: [String]
    let transforms: [simd_float4x4]
    let contentSignature: String
    let compactStreamID: String?
    /// Dynamic turf ownership is independent from compactStreamID.  Mesh-only
    /// sparse turf uses ordinary model resources and deliberately has a nil
    /// compact stream ID, but it still belongs to the camera-generation turf
    /// transaction and must be replaced with the point batches on refresh.
    let isDynamicTurf: Bool
    let estimatedGPUBytes: Int64
    /// Optional shared-material variant.  The key partitions instances while
    /// keeping one imported MeshResource and one set of TextureResource
    /// handles; the template lookup creates only a material-uniform variant.
    let materialVariant: RangeTreeLeafMaterialVariant?
    /// Exact manifest slot/material binding used to materialize this batch's
    /// template. It is distinct from `resourceID`: profile aliases may share
    /// geometry bytes while selecting different map/recipe resources.
    let materialBindingSignature: String?
    /// Effective field policy identity (enabled/profile/packed handle/proof)
    /// is part of every GPU/clone template key. A profile switch must never
    /// reuse a Q template under P, or a disabled source template under an
    /// enabled receiver policy.
    let forestShadowTemplateIdentity: String
    /// Verified live-leaf material IDs in this batch. This scopes uniform
    /// writes to exact imported slot identities instead of unrelated
    /// CustomMaterials in a shared resource.
    let leafMaterialIDs: Set<String>
    /// Typed receiver/caster role carried from the source material partition
    /// through GPU instance groups and clone fallback. A batch never relies on
    /// a later name heuristic to reconstruct this safety-critical policy.
    let twinSunRole: RangeTwinSunRoleComponent.Role
    /// Material role is separate from twin-sun membership: a proved caster
    /// can share SunA/SunB bits with an authored visible owner, but it must
    /// still resolve to the caster material/template identity.
    let materialRole: RangeTextureOwnerRole
    /// Prototype identity is retained for warm role-scoped template lookup;
    /// resource IDs can be shared by multiple authored prototypes/LODs.
    let prototypeID: String?
    /// Immutable identity for the instance vectors. It is computed once when
    /// a transaction creates the batch, so UIKit camera/ball updates do not
    /// serialize every point just to decide that the GPU group is reusable.
    let immutableInstanceSignature: String

    init(batchKey: String? = nil, resourceID: String, instanceIDs: [String], transforms: [simd_float4x4], contentSignature: String, compactStreamID: String? = nil, estimatedGPUBytes: Int64 = 0, materialVariant: RangeTreeLeafMaterialVariant? = nil, materialBindingSignature: String? = nil, forestShadowTemplateIdentity: String = "disabled", leafMaterialIDs: Set<String> = [], twinSunRole: RangeTwinSunRoleComponent.Role = .unbakedCaster, materialRole: RangeTextureOwnerRole = .visible, prototypeID: String? = nil, isDynamicTurf: Bool = false) {
        self.batchKey = batchKey ?? resourceID
        self.resourceID = resourceID
        self.instanceIDs = instanceIDs
        self.transforms = transforms
        self.contentSignature = contentSignature
        self.compactStreamID = compactStreamID
        self.isDynamicTurf = isDynamicTurf
        self.estimatedGPUBytes = max(0, estimatedGPUBytes)
        self.materialVariant = materialVariant
        self.materialBindingSignature = materialBindingSignature
        self.forestShadowTemplateIdentity = forestShadowTemplateIdentity
        self.leafMaterialIDs = leafMaterialIDs
        self.twinSunRole = twinSunRole
        self.materialRole = materialRole
        self.prototypeID = prototypeID
        // Follow replans can carry tens of thousands of clump transforms.
        // Formatting every Float into a large String made the supposedly
        // immutable batch key an O(points × text-formatting) MainActor cost.
        // Hash the canonical UTF-8 IDs plus IEEE-754 Float32 bit patterns
        // directly; this preserves transform-change invalidation without
        // allocating or formatting millions of decimal values per replan.
        var identity = Data()
        identity.reserveCapacity(instanceIDs.reduce(0) { $0 + $1.utf8.count + 1 } + transforms.count * 16 * MemoryLayout<UInt32>.size + 16)
        var idCount = UInt64(instanceIDs.count).littleEndian
        withUnsafeBytes(of: &idCount) { identity.append(contentsOf: $0) }
        for id in instanceIDs {
            identity.append(contentsOf: id.utf8)
            identity.append(0x1f)
        }
        var transformCount = UInt64(transforms.count).littleEndian
        withUnsafeBytes(of: &transformCount) { identity.append(contentsOf: $0) }
        for matrix in transforms {
            let values: [Float] = [
                matrix.columns.0.x, matrix.columns.0.y, matrix.columns.0.z, matrix.columns.0.w,
                matrix.columns.1.x, matrix.columns.1.y, matrix.columns.1.z, matrix.columns.1.w,
                matrix.columns.2.x, matrix.columns.2.y, matrix.columns.2.z, matrix.columns.2.w,
                matrix.columns.3.x, matrix.columns.3.y, matrix.columns.3.z, matrix.columns.3.w,
            ]
            for value in values {
                var bits = value.bitPattern.littleEndian
                withUnsafeBytes(of: &bits) { identity.append(contentsOf: $0) }
            }
        }
        self.immutableInstanceSignature = SHA256.hash(data: identity).map { String(format: "%02x", $0) }.joined()
    }

    var templateKey: String {
        let variant = materialVariant.map { "\($0.token):\($0.sourceRandom)" } ?? "base"
        let leaves = RangeCanonicalWire.utf8Sorted(Array(leafMaterialIDs)).joined(separator: ",")
        let binding = materialBindingSignature ?? "none"
        // Role is part of the cache identity: the same geometry/material
        // variant must not be reused across the field-ground and unbaked
        // caster light-layer policies.
        return "resource=\(resourceID)|prototype=\(prototypeID ?? "none")|binding=\(binding)|field=\(forestShadowTemplateIdentity)|batch=\(batchKey)|content=\(contentSignature)|variant=\(variant)|leaf=\(leaves)|materialRole=\(materialRole.rawValue)|twinSunRole=\(twinSunRole.rawValue)"
    }
}

@available(iOS 26.0, *)
private struct RangeGPUUpdateRetirement {
    let groups: [Entity]
    let clonePlacements: Set<RangeDynamicTurfBatchOwnership.ClonePlacement>
}

@available(iOS 26.0, *)
private struct RangeCloneRestorePlan {
    struct Replacement {
        let placement: RangeDynamicTurfBatchOwnership.ClonePlacement
        let oldEntity: Entity
        let stagedEntity: Entity
        let templateKey: String
    }

    var createdPlacements: Set<RangeDynamicTurfBatchOwnership.ClonePlacement> = []
    var createdEntityNames: Set<String> = []
    var replacements: [Replacement] = []
}

/// Immutable-for-a-transaction render inputs live behind one main-actor
/// reference so SwiftUI does not recursively compare large manifests,
/// instance transforms, or RealityKit template maps. A fresh box is created
/// for each representable value, so an older value cannot alias a newer root
/// or batch set while retaining its own generation/commit tokens.
@MainActor
final class Native29RangeRenderPayload {
    let root: Entity
    let manifest: RangeBakedAssetManifest
    let environment: EnvironmentResource?
    let cameraSky: EnvironmentResource?
    let lighting: RangeBakedLightingContract?
    let fieldConsumerReady: Bool
    let instanceBatches: [RangeBakedInstanceBatch]
    let templates: [String: Entity]
    let gpuBudgetBytes: Int64
    let ordinaryDrawClassifierSelection: Native29FloorPrelightWitnessPolicy.Selection?

    init(root: Entity,
         manifest: RangeBakedAssetManifest,
         environment: EnvironmentResource?,
         cameraSky: EnvironmentResource?,
         lighting: RangeBakedLightingContract?,
         fieldConsumerReady: Bool,
         instanceBatches: [RangeBakedInstanceBatch],
         templates: [String: Entity],
         gpuBudgetBytes: Int64,
         ordinaryDrawClassifierSelection: Native29FloorPrelightWitnessPolicy.Selection? = nil) {
        self.root = root
        self.manifest = manifest
        self.environment = environment
        self.cameraSky = cameraSky
        self.lighting = lighting
        self.fieldConsumerReady = fieldConsumerReady
        self.instanceBatches = instanceBatches
        self.templates = templates
        self.gpuBudgetBytes = gpuBudgetBytes
        self.ordinaryDrawClassifierSelection = ordinaryDrawClassifierSelection
    }

}

#if DEBUG && targetEnvironment(simulator)
private struct Native29GPUOwnerBatchIdentity {
    let batchKey: String
    let resourceID: String
    let prototypeID: String?
    let templateKey: String
    let materialBindingSignature: String?
    let expectedMaterialIDs: [String]
}
#endif

/// RealityKit view for the staged Native29 USDZ scene.  The scene root is
/// assembled from the loader's committed Entity templates, so this view never
/// treats package bytes as if they were a ready render resource.
struct RangeBakedRealityView: UIViewRepresentable {
    let payload: Native29RangeRenderPayload
    let rootGeneration: UInt64
    let cameraSample: RangeCameraSample?
    let frame: TrajectoryPlaybackFrame?
    let tracerFrames: [TrajectoryPlaybackFrame]
    let traceToken: String?
    let presentedNativeTime: Double
    let launchAnchorOPS: Vector3D
    let ballRadiusMeters: Double
    let cameraID: String
    let target: RangeTarget
    let renderAttemptSerial: UInt64
    let onViewportChange: (CGSize, CGFloat) -> Void
    let pendingRenderedCommit: RangeRenderedCommit?
    let onUIKitPreflight: (Entity, UInt64, UInt64, RangeRenderedCommit?) -> Bool
    let onUIKitHandoff: (RangeRenderHandoffToken, UInt64, Entity) -> Void
#if DEBUG && targetEnvironment(simulator)
    let onRenderedCommit: (RangeRenderHandoffToken, UInt64, Entity, (() -> [String: Any])?) -> Void
#else
    let onRenderedCommit: (RangeRenderHandoffToken, UInt64, Entity) -> Void
#endif
    let onGPUAdmissionFailure: (String, UInt64, UInt64, Entity) -> Void
#if DEBUG
    let debugSnapshot: (() -> RangeDebugProfileSnapshot)? = nil
#endif

    private var root: Entity { payload.root }
    private var manifest: RangeBakedAssetManifest { payload.manifest }
    private var environment: EnvironmentResource? { payload.environment }
    private var cameraSky: EnvironmentResource? { payload.cameraSky }
    private var lighting: RangeBakedLightingContract? { payload.lighting }
    private var fieldConsumerReady: Bool { payload.fieldConsumerReady }
    private var instanceBatches: [RangeBakedInstanceBatch] { payload.instanceBatches }
    private var templates: [String: Entity] { payload.templates }
    private var gpuBudgetBytes: Int64 { payload.gpuBudgetBytes }

#if DEBUG && targetEnvironment(simulator)
    private var diagnosticOwnerBatchIdentities: [Native29GPUOwnerBatchIdentity] {
        let ownerID = "obj-rangelandform-visual-4712"
        let prototypeID = "prototype-23be4ee19d78e7b2"
        let resourceID = "model-prototype-23be4ee19d78e7b2"
        let batches = instanceBatches.compactMap { batch -> Native29GPUOwnerBatchIdentity? in
            guard batch.instanceIDs.contains(ownerID) ||
                    (batch.prototypeID == prototypeID && batch.resourceID == resourceID) else { return nil }
            return Native29GPUOwnerBatchIdentity(
                batchKey: batch.batchKey,
                resourceID: batch.resourceID,
                prototypeID: batch.prototypeID,
                templateKey: batch.templateKey,
                materialBindingSignature: batch.materialBindingSignature,
                expectedMaterialIDs: RangeCanonicalWire.utf8Sorted(Array(batch.leafMaterialIDs)).prefix(2).map { String($0) })
        }
        return Array(batches.sorted { $0.batchKey < $1.batchKey }.prefix(2))
    }
#endif

    final class Coordinator {
        var anchor: AnchorEntity?
        weak var attachedRoot: Entity?
        var camera: PerspectiveCamera?
        var ball: ModelEntity?
        var tracer: Entity?
        var tracerSignature: String?
        var imageBasedLight: Entity?
        weak var imageBasedLightReceiverRoot: Entity?
        var imageBasedLightSignature: String?
        var cameraSkySignature: String?
        var cameraSkyBackgroundBeforeOwnership: ARView.Environment.Background?
        var directionalLight: DirectionalLight?
        var twinSunLights: [DirectionalLight] = []
        var twinSunSignature: String?
        var gpuGroups: [Entity] = []
        var gpuSignature = ""
        var gpuGroupsByBatch: [String: [Entity]] = [:]
        var gpuBatchSignatures: [String: String] = [:]
        var gpuBatchAdmissions: [String: RangeRenderBatchAdmission] = [:]
        var gpuBatchEstimatedBytes: [String: Int64] = [:]
        /// The last committed batch definitions let a failed transaction
        /// recreate clone fallbacks after their entities were staged out.
        var gpuBatchDefinitions: [String: RangeBakedInstanceBatch] = [:]
        /// Clone fallback ownership is tracked separately from GPU groups.
        /// It is part of the dynamic turf generation and must be retired when
        /// a same-root camera selection replaces that generation.
        /// Fallback ownership is keyed by the authenticated batch/child and
        /// instance, not by a globally reused owner ID.  One source owner can
        /// legitimately have several partition children.
        var gpuBatchClonePlacements: [String: Set<RangeDynamicTurfBatchOwnership.ClonePlacement>] = [:]
        /// A reused placement can move to another template only after a
        /// staged replacement is admitted; this map carries that identity
        /// through rollback and handoff.
        var gpuCloneTemplateKeys: [RangeDynamicTurfBatchOwnership.ClonePlacement: String] = [:]
#if DEBUG && targetEnvironment(simulator)
        /// Private diagnostic identity for the deliberately ordinary
        /// one-instance path. The value is the complete prepared template key;
        /// placement ownership remains in gpuBatchClonePlacements.
        var ordinaryModelBatchTemplateKeys: [String: String] = [:]
#endif
        var gpuResidentBytes: Int64 = 0
        var gpuPeakBytes: Int64 = 0
        var handoffGate = RangeRenderHandoffGate()
        var displayedRootGeneration: UInt64 = 0
#if DEBUG && targetEnvironment(simulator)
        var displayedRootAttempt: UInt64 = 0
        var displayedRootTrajectoryEpoch: UInt64 = 0
        var displayedRootResourceIDs: Set<String> = []
#endif
#if DEBUG
        var debugProfiler: RangeDebugProfiler?
#endif

#if DEBUG && targetEnvironment(simulator)
        /// Read the actual anchor-sibling GPU groups created for the exact
        /// committed batch keys.  The observer is deliberately transaction
        /// bound: a stale SwiftUI callback cannot inspect the latest mutable
        /// maps and present them as the acknowledged frame.
        fileprivate func actualGPUObservation(commit: RangeRenderedCommit,
                                              attempt: UInt64,
                                              root: Entity,
                                              ownerBatches: [Native29GPUOwnerBatchIdentity]) -> [String: Any] {
            func boundedString(_ value: String, maxBytes: Int = 64) -> String {
                String(decoding: value.utf8.prefix(maxBytes), as: UTF8.self)
            }
            func opaqueDigest(_ value: String) -> [String: Any] {
                [
                    "sha256": SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined(),
                    "byteLength": value.utf8.count
                ]
            }

            func incomplete(_ failure: String) -> [String: Any] {
                ["status": "incomplete", "failures": [failure]]
            }
            func observedMaterials(model: ModelComponent,
                                   drawnMaterialIndices: Set<Int>) -> [[String: Any]] {
                var actualMaterials: [[String: Any]] = []
                var materialIndicesToObserve = [0, 1]
                for materialIndex in drawnMaterialIndices.sorted() {
                    if !materialIndicesToObserve.contains(materialIndex) {
                        materialIndicesToObserve.append(materialIndex)
                    }
                }
                var cpuMaterialObservationCount = 0
                for slot in materialIndicesToObserve.prefix(4) {
                    guard slot >= 0, slot < model.materials.count else { continue }
                    let material = model.materials[slot]
                    var materialEntry: [String: Any] = [
                        "slot": slot,
                        "kind": boundedString(String(describing: type(of: material)))
                    ]
                    if let custom = material as? CustomMaterial {
                        materialEntry["lightingModel"] = boundedString(String(describing: custom.lightingModel))
                        let metallic = custom.metallic.scale
                        let roughness = custom.roughness.scale
                        materialEntry["metallicScale"] = metallic.isFinite ? metallic : NSNull()
                        materialEntry["roughnessScale"] = roughness.isFinite ? roughness : NSNull()
                        materialEntry["faceCulling"] = boundedString(String(describing: custom.faceCulling))
                        materialEntry["blending"] = boundedString(String(describing: custom.blending))
                        if #available(iOS 18.0, *) {
                            materialEntry["surfaceShaderName"] = boundedString(custom.program.surfaceShader.name)
                        } else {
                            materialEntry["surfaceShaderName"] = "unavailable-before-ios18"
                        }
#if DEBUG && targetEnvironment(simulator)
                        if (native29FloorPrelightWitnessMode == .worldPaletteClassification ||
                            native29FloorPrelightWitnessMode == .worldPaletteLegacy ||
                            native29FloorPrelightWitnessMode == .prelightConstants ||
                            native29FloorPrelightWitnessMode == .litConstants ||
                            native29FloorPrelightWitnessMode == .litConstantsNeutralNormal),
                           cpuMaterialObservationCount < 2,
                           drawnMaterialIndices.contains(slot) {
                            cpuMaterialObservationCount += 1
                            // Read only from a local value copy. This callback
                            // never assigns a material/uniform back to the
                            // live ModelEntity.
                            var localCopy = custom
                            let label = "CPU material values (not GPU)"
                            if native29FloorPrelightWitnessMode == .prelightConstants ||
                                native29FloorPrelightWitnessMode == .litConstants ||
                                native29FloorPrelightWitnessMode == .litConstantsNeutralNormal {
                                let value = localCopy.custom.value
                                let lanes = [value.x, value.y, value.z, value.w]
                                let finite = lanes.allSatisfy(\.isFinite)
                                var tokenObservation: [String: Any] = [
                                    "status": finite ? "finite" : "nonfinite",
                                    "transport": "CustomMaterial.custom.value",
                                    "label": "CPU integrity token (not GPU)"
                                ]
                                if finite { tokenObservation["tokenLanes"] = lanes }
                                materialEntry["cpuMaterialValues"] = tokenObservation
                            } else if native29FloorPrelightWitnessMode == .worldPaletteLegacy {
                                if #available(iOS 18.0, *) {
                                    let value = localCopy.custom.value
                                    let rgb = [value.x, value.y, value.z]
                                    if rgb.allSatisfy(\.isFinite) {
                                        materialEntry["cpuMaterialValues"] = [
                                            "status": "finite",
                                            "transport": "CustomMaterial.custom.value",
                                            "label": label,
                                            "worldPaletteRGB": rgb
                                        ]
                                    } else {
                                        materialEntry["cpuMaterialValues"] = [
                                            "status": "nonfinite",
                                            "transport": "CustomMaterial.custom.value",
                                            "label": label,
                                            "worldPaletteRGB": "nonfinite"
                                        ]
                                    }
                                } else {
                                    materialEntry["cpuMaterialValues"] = [
                                        "status": "unavailable",
                                        "transport": "CustomMaterial.custom.value",
                                        "label": label
                                    ]
                                }
                            } else {
                                var copiedUniforms: RangeLiveFloorSurfaceUniforms?
                                if #available(iOS 18.0, *) {
                                    localCopy.withMutableUniforms(
                                        ofType: RangeLiveFloorSurfaceUniforms.self,
                                        stage: .surfaceShader) { params, _ in
                                        copiedUniforms = params
                                    }
                                }
                                if let copiedUniforms {
                                    let rgb = [
                                        copiedUniforms.worldPalette.x,
                                        copiedUniforms.worldPalette.y,
                                        copiedUniforms.worldPalette.z
                                    ]
                                    if rgb.allSatisfy(\.isFinite) {
                                        materialEntry["cpuMaterialValues"] = [
                                            "status": "finite",
                                            "label": label,
                                            "worldPaletteRGB": rgb
                                        ]
                                    } else {
                                        materialEntry["cpuMaterialValues"] = [
                                            "status": "nonfinite",
                                            "label": label,
                                            "worldPaletteRGB": "nonfinite"
                                        ]
                                    }
                                } else {
                                    materialEntry["cpuMaterialValues"] = [
                                        "status": "unavailable",
                                        "label": label,
                                    ]
                                }
                            }
                        }
#endif
                    } else {
                        materialEntry["surfaceShaderName"] = "not-custom-material"
                    }
                    actualMaterials.append(materialEntry)
                }
                return actualMaterials
            }
            guard attachedRoot === root else { return incomplete("root-mismatch") }
            guard displayedRootGeneration == commit.generation else { return incomplete("generation-mismatch") }
            guard displayedRootAttempt == attempt else { return incomplete("attempt-mismatch") }
            guard displayedRootTrajectoryEpoch == commit.trajectoryEpoch else { return incomplete("trajectory-epoch-mismatch") }
            guard displayedRootResourceIDs == commit.resourceIDs else { return incomplete("resource-set-mismatch") }
            guard handoffGate.displayedGeneration == commit.generation,
                  handoffGate.displayedAttempt == attempt else { return incomplete("handoff-not-acknowledged") }
            guard !ownerBatches.isEmpty else { return incomplete("owner-batch-identity-missing") }
            var failures: [String] = []

            var groupsOutput: [[String: Any]] = []
            var groupBudget = 2
            for ownerBatch in ownerBatches.prefix(2) {
                let key = ownerBatch.batchKey
                guard let definition = gpuBatchDefinitions[key] else {
                    failures.append("batch-definition-missing")
                    continue
                }
                guard definition.batchKey == ownerBatch.batchKey,
                      definition.resourceID == ownerBatch.resourceID,
                      definition.prototypeID == ownerBatch.prototypeID,
                      definition.templateKey == ownerBatch.templateKey,
                      definition.materialBindingSignature == ownerBatch.materialBindingSignature else {
                    failures.append("batch-key-mismatch")
                    continue
                }
#if DEBUG && targetEnvironment(simulator)
                if #available(iOS 26.0, *),
                   let ordinaryTemplateKey = ordinaryModelBatchTemplateKeys[key] {
                    guard ordinaryTemplateKey == definition.templateKey else {
                        failures.append("ordinary-template-marker-mismatch")
                        continue
                    }
                    guard gpuBatchAdmissions[key] == .cloneFallback else {
                        failures.append("ordinary-admission-mismatch")
                        continue
                    }
                    let placements = (gpuBatchClonePlacements[key] ?? [])
                        .sorted { $0.diagnosticName < $1.diagnosticName }
                    var ordinaryEntries: [[String: Any]] = []
                    for (groupIndex, placement) in placements.prefix(groupBudget).enumerated() {
                        var clone: Entity?
                        root.visit { entity in
                            if entity.name == placement.diagnosticName {
                                clone = entity
                            }
                        }
                        guard let clone else {
                            failures.append("ordinary-placement-missing")
                            continue
                        }
                        let transformMatches: Bool = {
                            guard let expected = definition.transforms.first else { return false }
                            let actual = clone.transform.matrix
                            let expectedValues: [Float] = [
                                expected.columns.0.x, expected.columns.0.y, expected.columns.0.z, expected.columns.0.w,
                                expected.columns.1.x, expected.columns.1.y, expected.columns.1.z, expected.columns.1.w,
                                expected.columns.2.x, expected.columns.2.y, expected.columns.2.z, expected.columns.2.w,
                                expected.columns.3.x, expected.columns.3.y, expected.columns.3.z, expected.columns.3.w
                            ]
                            let actualValues: [Float] = [
                                actual.columns.0.x, actual.columns.0.y, actual.columns.0.z, actual.columns.0.w,
                                actual.columns.1.x, actual.columns.1.y, actual.columns.1.z, actual.columns.1.w,
                                actual.columns.2.x, actual.columns.2.y, actual.columns.2.z, actual.columns.2.w,
                                actual.columns.3.x, actual.columns.3.y, actual.columns.3.z, actual.columns.3.w
                            ]
                            return zip(expectedValues, actualValues).allSatisfy { $0.0.bitPattern == $0.1.bitPattern }
                        }()
                        if !transformMatches {
                            failures.append("ordinary-transform-mismatch")
                        }
                        let hasIBLReceiver: Bool
                        if #available(iOS 18.0, *) {
                            hasIBLReceiver = clone.components[ImageBasedLightReceiverComponent.self] != nil
                        } else {
                            hasIBLReceiver = false
                        }
                        if self.imageBasedLight != nil && !hasIBLReceiver {
                            failures.append("ordinary-ibl-receiver-missing")
                        }
                        var modelEntities: [ModelEntity] = []
                        clone.visit { entity in
                            guard let modelEntity = entity as? ModelEntity,
                                  modelEntity.model != nil else { return }
                            modelEntities.append(modelEntity)
                        }
                        var entry: [String: Any] = [
                            "groupIndex": groupIndex,
                            "attached": clone.parent != nil,
                            "enabled": clone.isEnabled,
                            "modelComponent": !modelEntities.isEmpty,
                            "iblReceiver": hasIBLReceiver,
                            "transformMatches": transformMatches,
                            "drawPath": "ordinary-model-entity"
                        ]
                        guard let modelEntity = modelEntities.first,
                              let model = modelEntity.model else {
                            failures.append("ordinary-model-component-missing")
                            ordinaryEntries.append(entry)
                            groupBudget -= 1
                            if groupBudget == 0 { break }
                            continue
                        }
                        entry["materialSlotCount"] = model.materials.count
                        let meshContents = model.mesh.contents
                        var drawnMaterialIndices = Set<Int>()
                        var modelEntries: [[String: Any]] = []
                        var partEntryCount = 0
                        let partEntryLimit = 8
                        let totalPartCount = meshContents.models.reduce(0) { $0 + $1.parts.count }
                        modelLoop: for (modelOrdinal, nativeModel) in meshContents.models.prefix(2).enumerated() {
                            var partEntries: [[String: Any]] = []
                            let remainingPartBudget = max(0, partEntryLimit - partEntryCount)
                            for (partOrdinal, part) in nativeModel.parts.prefix(remainingPartBudget).enumerated() {
                                partEntryCount += 1
                                let globalIndex = model.mesh.meshPartIndex(modelID: nativeModel.id,
                                                                           partID: part.id)
                                if globalIndex == nil {
                                    failures.append("ordinary-mesh-part-index-missing")
                                }
                                let materialIndex = part.materialIndex
                                drawnMaterialIndices.insert(materialIndex)
                                if materialIndex < 0 || materialIndex >= model.materials.count {
                                    failures.append("ordinary-mesh-material-index-out-of-range")
                                }
                                partEntries.append([
                                    "modelOrdinal": modelOrdinal,
                                    "partOrdinal": partOrdinal,
                                    "partID": boundedString(part.id),
                                    "globalPartIndex": globalIndex ?? NSNull(),
                                    "materialIndex": materialIndex,
                                    "indexCount": part.triangleIndices?.count ?? 0,
                                    "hasTriangleIndices": part.triangleIndices != nil
                                ])
                            }
                            modelEntries.append([
                                "modelOrdinal": modelOrdinal,
                                "modelID": boundedString(nativeModel.id),
                                "partCount": nativeModel.parts.count,
                                "parts": partEntries
                            ])
                            if partEntryCount >= partEntryLimit {
                                break modelLoop
                            }
                        }
                        if meshContents.models.isEmpty {
                            failures.append("ordinary-mesh-models-empty")
                        }
                        let metadataTruncated = meshContents.models.count > 2 ||
                            totalPartCount > partEntryLimit
                        if metadataTruncated {
                            failures.append("ordinary-mesh-metadata-truncated")
                        }
                        entry["modelEntityMesh"] = [
                            "modelCount": meshContents.models.count,
                            "models": modelEntries,
                            "observedPartCount": partEntryCount,
                            "drawnMaterialIndices": Array(drawnMaterialIndices.sorted().prefix(8)),
                            "metadataTruncated": metadataTruncated,
                            "instanceRepresentation": "ordinary-model-entity"
                        ]
                        entry["actualMaterials"] = observedMaterials(
                            model: model,
                            drawnMaterialIndices: drawnMaterialIndices)
                        ordinaryEntries.append(entry)
                        groupBudget -= 1
                        if groupBudget == 0 { break }
                    }
                    if ordinaryEntries.isEmpty {
                        failures.append("no-ordinary-model-placement-observed")
                    }
                    groupsOutput.append([
                        "batch": [
                            "batchKeyDigest": opaqueDigest(definition.batchKey),
                            "templateKeyDigest": opaqueDigest(definition.templateKey),
                            "bindingSignatureDigest": definition.materialBindingSignature.map(opaqueDigest) ?? opaqueDigest("missing"),
                            "resourceID": boundedString(definition.resourceID),
                            "prototypeID": boundedString(definition.prototypeID ?? "missing"),
                            "expectedMaterialIDs": ownerBatch.expectedMaterialIDs.map { boundedString($0) }
                        ],
                        "drawPath": "ordinary-model-entity",
                        "groups": ordinaryEntries
                    ] as [String: Any])
                    if groupBudget == 0 { break }
                    continue
                }
#endif
                let groups = gpuGroupsByBatch[key] ?? []
                guard gpuBatchAdmissions[key] == .gpu, !groups.isEmpty else {
                    failures.append("gpu-group-missing")
                    continue
                }
                var groupEntries: [[String: Any]] = []
                for (groupIndex, group) in groups.prefix(groupBudget).enumerated() {
                    let model = group.components[ModelComponent.self]
                    let hasIBLReceiver: Bool
                    if #available(iOS 18.0, *) {
                        hasIBLReceiver = group.components[ImageBasedLightReceiverComponent.self] != nil
                    } else {
                        hasIBLReceiver = false
                    }
                    var entry: [String: Any] = [
                        "groupIndex": groupIndex,
                        "attached": group.parent != nil,
                        "enabled": group.isEnabled,
                        "modelComponent": model != nil,
                        "iblReceiver": hasIBLReceiver
                    ]
                    guard let model else {
                        failures.append("model-component-missing")
                        groupEntries.append(entry)
                        groupBudget -= 1
                        if groupBudget == 0 { break }
                        continue
                    }
                    entry["materialSlotCount"] = model.materials.count
                    var nativeDrawnMaterialIndices = Set<Int>()
                    if #available(iOS 26.0, *) {
                        let meshInstances = group.components[MeshInstancesComponent.self]
                        let meshContents = model.mesh.contents
                        var nativeMeshModels: [[String: Any]] = []
                        var nativePartEntryCount = 0
                        let nativePartEntryLimit = 8
                        let totalNativePartCount = meshContents.models.reduce(0) { $0 + $1.parts.count }
                        modelLoop: for (modelOrdinal, nativeModel) in meshContents.models.prefix(2).enumerated() {
                            var partEntries: [[String: Any]] = []
                            let remainingPartBudget = max(0, nativePartEntryLimit - nativePartEntryCount)
                            for (partOrdinal, part) in nativeModel.parts.prefix(remainingPartBudget).enumerated() {
                                nativePartEntryCount += 1
                                let globalIndex = model.mesh.meshPartIndex(modelID: nativeModel.id,
                                                                           partID: part.id)
                                if globalIndex == nil {
                                    failures.append("native-mesh-part-index-missing")
                                }
                                let materialIndex = part.materialIndex
                                nativeDrawnMaterialIndices.insert(materialIndex)
                                if materialIndex < 0 || materialIndex >= model.materials.count {
                                    failures.append("native-mesh-material-index-out-of-range")
                                }
                                let instancePart = globalIndex.flatMap { meshInstances?[partIndex: $0] }
                                if instancePart == nil {
                                    failures.append("native-mesh-part-not-instanced")
                                }
                                partEntries.append([
                                    "modelOrdinal": modelOrdinal,
                                    "partOrdinal": partOrdinal,
                                    "partID": boundedString(part.id),
                                    "globalPartIndex": globalIndex ?? NSNull(),
                                    "materialIndex": materialIndex,
                                    "indexCount": part.triangleIndices?.count ?? 0,
                                    "hasTriangleIndices": part.triangleIndices != nil,
                                    "instancedPartPresent": instancePart != nil,
                                    "instanceCount": instancePart?.data.instanceCount ?? 0
                                ])
                            }
                            nativeMeshModels.append([
                                "modelOrdinal": modelOrdinal,
                                "modelID": boundedString(nativeModel.id),
                                "partCount": nativeModel.parts.count,
                                "parts": partEntries
                            ])
                            if nativePartEntryCount >= nativePartEntryLimit {
                                break modelLoop
                            }
                        }
                        if meshContents.models.count == 0 {
                            failures.append("native-mesh-models-empty")
                        }
                        let metadataTruncated = meshContents.models.count > 2 ||
                            totalNativePartCount > nativePartEntryLimit
                        if metadataTruncated {
                            failures.append("native-mesh-metadata-truncated")
                        }
                        entry["nativeMesh"] = [
                            "modelIDArgument": "nil",
                            "modelCount": meshContents.models.count,
                            "models": nativeMeshModels,
                            "observedPartCount": nativePartEntryCount,
                            "drawnMaterialIndices": Array(nativeDrawnMaterialIndices.sorted().prefix(8)),
                            "metadataTruncated": metadataTruncated
                        ]
                    } else {
                        failures.append("native-mesh-api-unavailable")
                        entry["nativeMesh"] = [
                            "modelIDArgument": "nil",
                            "status": "unavailable-before-ios26"
                        ]
                    }
                    entry["actualMaterials"] = observedMaterials(
                        model: model,
                        drawnMaterialIndices: nativeDrawnMaterialIndices)
                    groupEntries.append(entry)
                    groupBudget -= 1
                    if groupBudget == 0 { break }
                }
                groupsOutput.append([
                    "batch": [
                        "batchKeyDigest": opaqueDigest(definition.batchKey),
                        "templateKeyDigest": opaqueDigest(definition.templateKey),
                        "bindingSignatureDigest": definition.materialBindingSignature.map(opaqueDigest) ?? opaqueDigest("missing"),
                        "resourceID": boundedString(definition.resourceID),
                        "prototypeID": boundedString(definition.prototypeID ?? "missing"),
                        "expectedMaterialIDs": ownerBatch.expectedMaterialIDs.map { boundedString($0) }
                    ],
                    "groups": groupEntries
                ] as [String: Any])
                if groupBudget == 0 { break }
            }
            if groupsOutput.isEmpty { failures.append("no-owner-groups-observed") }
            return [
                "status": failures.isEmpty ? "observed" : "incomplete",
                "commit": [
                    "generation": commit.generation,
                    "trajectoryEpoch": commit.trajectoryEpoch,
                    "attempt": attempt,
                    "rootObject": boundedString(String(describing: ObjectIdentifier(root)))
                ],
                "groups": groupsOutput,
                "failures": failures
            ]
        }
#endif
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero)
        view.cameraMode = .nonAR
        view.automaticallyConfigureSession = false
#if DEBUG
        let debugConfiguration = RangeDebugProfiler.Configuration.fromLaunchArguments()
        if debugConfiguration.enabled, let debugSnapshot {
            let profiler = RangeDebugProfiler(configuration: debugConfiguration,
                                              snapshotProvider: debugSnapshot)
            profiler.start(on: view)
            context.coordinator.debugProfiler = profiler
        }
#endif
        guard onUIKitPreflight(root, rootGeneration, renderAttemptSerial, pendingRenderedCommit) else {
            // Keep an empty coordinator shell so the next authoritative
            // SwiftUI value can run updateUIView and perform the real attach.
            let anchor = AnchorEntity(world: .zero)
            view.scene.addAnchor(anchor)
            let camera = PerspectiveCamera()
            let ball = ModelEntity(mesh: .generateSphere(radius: 0.02135), materials: [SimpleMaterial(color: .white, isMetallic: false)])
            anchor.addChild(camera)
            anchor.addChild(ball)
            context.coordinator.anchor = anchor
            context.coordinator.camera = camera
            context.coordinator.ball = ball
            context.coordinator.displayedRootGeneration = 0
#if DEBUG && targetEnvironment(simulator)
            context.coordinator.displayedRootAttempt = 0
            context.coordinator.displayedRootTrajectoryEpoch = 0
            context.coordinator.displayedRootResourceIDs = []
#endif
            return view
        }
        if let environment {
            view.environment.lighting.resource = environment
            if let lighting {
                view.environment.lighting.intensityExponent = Float(lighting.intensityExponent + lighting.exposure)
            }
        }
        if #available(iOS 18.0, *) {
            updateCameraSky(view: view, coordinator: context.coordinator)
        }
        let anchor = AnchorEntity(world: .zero)
        view.scene.addAnchor(anchor)
        anchor.addChild(root)
        if #available(iOS 18.0, *), let environment, let lighting,
           lighting.environmentResourceID == (manifest.lighting?.environmentResourceID ?? lighting.environmentResourceID) {
            updateImageBasedLight(coordinator: context.coordinator,
                                  anchor: anchor,
                                  root: root,
                                  environment: environment,
                                  lighting: lighting)
        }
        var gpuAdmitted = true
        if #available(iOS 26.0, *) {
            gpuAdmitted = updateGPUInstances(coordinator: context.coordinator, anchor: anchor, root: root, batches: instanceBatches, templates: templates, gpuBudgetBytes: gpuBudgetBytes) != nil
            if !gpuAdmitted {
                root.removeFromParent()
                onGPUAdmissionFailure("compact turf GPU construction failed; no clone fallback is safe", rootGeneration, renderAttemptSerial, root)
            }
        }
        // GPU instance groups are created above and carry the same role
        // markers as clone/static children.  Apply the twin-sun layers after
        // that construction so every imported child, including newly admitted
        // groups, receives its explicit receiver/caster layer on the first
        // rendered frame.
        installDirectionalLights(coordinator: context.coordinator,
                                 anchor: anchor,
                                 root: root,
                                 lighting: lighting,
                                 fieldConsumerReady: fieldConsumerReady)
        let camera = PerspectiveCamera()
        camera.name = "native29.camera"
        anchor.addChild(camera)
        let ball = ModelEntity(mesh: .generateSphere(radius: Float(ballRadiusMeters)), materials: [SimpleMaterial(color: .white, isMetallic: false)])
        ball.name = "native29.gameplay-ball"
        // The gameplay ball is attached directly to the anchor, outside the
        // imported root and GPU groups. Keep its unbaked receiver/caster role
        // explicit for the layer-restricted twin-sun path.
        markTwinSunRole(ball, .unbakedCaster)
        let launchPosition = RangeRealityCoordinateAdapter.realityKitBallCenter(from: launchAnchorOPS, radiusMeters: ballRadiusMeters)
        ball.position = SIMD3<Float>(Float(launchPosition.x), Float(launchPosition.y), Float(launchPosition.z))
        anchor.addChild(ball)
        updateNativeTracer(coordinator: context.coordinator,
                           anchor: anchor,
                           frames: tracerFrames,
                           token: traceToken,
                           presentedTime: presentedNativeTime)
        if #available(iOS 18.0, *), let imageBasedLight = context.coordinator.imageBasedLight {
            ball.components.set(ImageBasedLightReceiverComponent(imageBasedLight: imageBasedLight))
        }
        context.coordinator.anchor = anchor
        context.coordinator.attachedRoot = gpuAdmitted ? root : nil
        context.coordinator.displayedRootGeneration = rootGeneration
#if DEBUG && targetEnvironment(simulator)
        context.coordinator.displayedRootAttempt = renderAttemptSerial
        context.coordinator.displayedRootTrajectoryEpoch = pendingRenderedCommit?.trajectoryEpoch ?? 0
        context.coordinator.displayedRootResourceIDs = pendingRenderedCommit?.resourceIDs ?? []
#endif
        context.coordinator.camera = camera
        context.coordinator.ball = ball
        // The ball is an anchor sibling, so it is not reached by the first
        // root/GPU role pass. Re-apply after attaching it; the light
        // signature is unchanged and the role pass remains idempotent.
        installDirectionalLights(coordinator: context.coordinator,
                                 anchor: anchor,
                                 root: root,
                                 lighting: lighting,
                                 fieldConsumerReady: fieldConsumerReady)
        updateCamera(context.coordinator, cameraID: cameraID, target: target, sample: cameraSample)
        if gpuAdmitted {
            if let commit = pendingRenderedCommit {
                onUIKitHandoff(commit, renderAttemptSerial, root)
            }
            scheduleRenderedCommit(commit: pendingRenderedCommit,
                                   root: root,
                                   coordinator: context.coordinator,
                                   attempt: renderAttemptSerial)
        }
        reportViewport(of: view)
        return view
    }

#if DEBUG
    @MainActor
    static func dismantleUIView(_ uiView: ARView, coordinator: Coordinator) {
        coordinator.debugProfiler?.stop()
        coordinator.debugProfiler = nil
    }
#endif

    func updateUIView(_ view: ARView, context: Context) {
        guard let anchor = context.coordinator.anchor else { return }
        guard onUIKitPreflight(root, rootGeneration, renderAttemptSerial, pendingRenderedCommit) else { return }
        // SwiftUI may deliver an older representable value after a newer
        // transaction has already been staged. Reject it before mutating
        // lighting, root ownership, GPU groups, or camera state.
        guard rootGeneration >= context.coordinator.displayedRootGeneration else { return }
        let outgoingRoot = context.coordinator.attachedRoot
        let rootChanged = outgoingRoot !== root
        guard !rootChanged || rootGeneration > context.coordinator.displayedRootGeneration else { return }
        if rootChanged {
            // Attach the complete incoming root before touching the old root.
            // The old root remains visible while the same update applies the
            // new camera and GPU groups; it is removed only after that work.
            anchor.addChild(root)
            context.coordinator.attachedRoot = root
        }
        if #available(iOS 26.0, *) {
            let outgoingGPU: RangeGPUUpdateRetirement
            if rootChanged || context.coordinator.gpuSignature != batchSignature(instanceBatches) {
                guard let installed = updateGPUInstances(coordinator: context.coordinator, anchor: anchor, root: root, batches: instanceBatches, templates: templates, gpuBudgetBytes: gpuBudgetBytes) else {
                    // A compact stream has no safe clone fallback. Roll back
                    // the staged root before touching the displayed camera or
                    // retiring its resources; the next transaction can retry
                    // after a real resource/device capability change.
                    if rootChanged {
                        root.removeFromParent()
                        context.coordinator.attachedRoot = outgoingRoot
                    }
                    onGPUAdmissionFailure("compact turf GPU construction failed; previous rendered transaction retained", rootGeneration, renderAttemptSerial, root)
                    return
                }
                outgoingGPU = installed
            } else {
                outgoingGPU = RangeGPUUpdateRetirement(groups: [], clonePlacements: [])
            }
            // Lighting/background mutation follows successful GPU admission;
            // a failed compact batch leaves the previous rendered transaction
            // untouched along with its camera and leases.
            if let environment {
                view.environment.lighting.resource = environment
                if let lighting {
                    view.environment.lighting.intensityExponent = Float(lighting.intensityExponent + lighting.exposure)
                }
            }
            updateCameraSky(view: view, coordinator: context.coordinator)
            if let environment, let lighting,
               lighting.environmentResourceID == (manifest.lighting?.environmentResourceID ?? lighting.environmentResourceID) {
                updateImageBasedLight(coordinator: context.coordinator,
                                      anchor: anchor,
                                      root: root,
                                      environment: environment,
                                      lighting: lighting)
            }
            installDirectionalLights(coordinator: context.coordinator,
                                     anchor: anchor,
                                     root: root,
                                     lighting: lighting,
                                     fieldConsumerReady: fieldConsumerReady)
            if let ball = context.coordinator.ball {
                // Native29 playback stores the contact/bottom trajectory point.
                // The visible gameplay sphere is centered one measured radius
                // above that point; apply this conversion exactly once.
                let position = RangeRealityCoordinateAdapter.realityKitBallCenter(from: frame?.positionMeters ?? launchAnchorOPS,
                                                                                  radiusMeters: ballRadiusMeters)
                ball.position = SIMD3<Float>(Float(position.x), Float(position.y), Float(position.z))
            }
            updateNativeTracer(coordinator: context.coordinator,
                               anchor: anchor,
                               frames: tracerFrames,
                               token: traceToken,
                               presentedTime: presentedNativeTime)
            updateCamera(context.coordinator, cameraID: cameraID, target: target, sample: cameraSample)
            context.coordinator.displayedRootGeneration = rootGeneration
#if DEBUG && targetEnvironment(simulator)
            context.coordinator.displayedRootAttempt = renderAttemptSerial
            context.coordinator.displayedRootTrajectoryEpoch = pendingRenderedCommit?.trajectoryEpoch ?? 0
            context.coordinator.displayedRootResourceIDs = pendingRenderedCommit?.resourceIDs ?? []
#endif
            if let commit = pendingRenderedCommit {
                onUIKitHandoff(commit, renderAttemptSerial, root)
            }
            if rootChanged {
                outgoingRoot?.removeFromParent()
            }
            // The incoming root and camera are now applied. Retire old GPU
            // groups at the same handoff point as the outgoing root.
            outgoingGPU.groups.forEach { $0.removeFromParent() }
            // Same-root replacements remove these synchronously before the
            // new clones are restored. On a root handoff the IDs belong to
            // the outgoing root, so remove them at the same commit boundary.
            removeClonePlacements(root: outgoingRoot ?? root,
                                  placements: Array(outgoingGPU.clonePlacements))
            scheduleRenderedCommit(commit: pendingRenderedCommit,
                                   root: root,
                                   coordinator: context.coordinator,
                                   attempt: renderAttemptSerial)
            reportViewport(of: view)
            return
        }
        if let environment {
            view.environment.lighting.resource = environment
            if let lighting {
                view.environment.lighting.intensityExponent = Float(lighting.intensityExponent + lighting.exposure)
            }
        }
        if #available(iOS 18.0, *) {
            updateCameraSky(view: view, coordinator: context.coordinator)
        }
        if #available(iOS 18.0, *), let environment, let lighting,
           lighting.environmentResourceID == (manifest.lighting?.environmentResourceID ?? lighting.environmentResourceID) {
            updateImageBasedLight(coordinator: context.coordinator,
                                  anchor: anchor,
                                  root: root,
                                  environment: environment,
                                  lighting: lighting)
        }
        installDirectionalLights(coordinator: context.coordinator,
                                 anchor: anchor,
                                 root: root,
                                 lighting: lighting,
                                 fieldConsumerReady: fieldConsumerReady)
        if let ball = context.coordinator.ball {
            // Native29 playback stores the contact/bottom trajectory point.
            // The visible gameplay sphere is centered one measured radius
            // above that point; apply this conversion exactly once.
            let position = RangeRealityCoordinateAdapter.realityKitBallCenter(from: frame?.positionMeters ?? launchAnchorOPS,
                                                                                radiusMeters: ballRadiusMeters)
            ball.position = SIMD3<Float>(Float(position.x), Float(position.y), Float(position.z))
        }
        updateNativeTracer(coordinator: context.coordinator,
                           anchor: anchor,
                           frames: tracerFrames,
                           token: traceToken,
                           presentedTime: presentedNativeTime)
        updateCamera(context.coordinator, cameraID: cameraID, target: target, sample: cameraSample)
        context.coordinator.displayedRootGeneration = rootGeneration
#if DEBUG && targetEnvironment(simulator)
        context.coordinator.displayedRootAttempt = renderAttemptSerial
        context.coordinator.displayedRootTrajectoryEpoch = pendingRenderedCommit?.trajectoryEpoch ?? 0
        context.coordinator.displayedRootResourceIDs = pendingRenderedCommit?.resourceIDs ?? []
#endif
        if let commit = pendingRenderedCommit {
            onUIKitHandoff(commit, renderAttemptSerial, root)
        }
        if rootChanged {
            outgoingRoot?.removeFromParent()
        }
        scheduleRenderedCommit(commit: pendingRenderedCommit,
                               root: root,
                               coordinator: context.coordinator,
                               attempt: renderAttemptSerial)
        reportViewport(of: view)
    }

    private func scheduleRenderedCommit(commit: RangeRenderedCommit?,
                                        root: Entity,
                                        coordinator: Coordinator,
                                        attempt: UInt64) {
        guard let commit,
              coordinator.handoffGate.prepare(commit, attempt: attempt) else { return }
        let callback = onRenderedCommit
        #if DEBUG && targetEnvironment(simulator)
        let ownerBatchIdentities = diagnosticOwnerBatchIdentities
        let diagnosticProvider: (() -> [String: Any])? = { [weak coordinator] in
            guard let coordinator else {
                return ["status": "incomplete", "failures": ["coordinator-released"]]
            }
            return coordinator.actualGPUObservation(commit: commit,
                                                   attempt: attempt,
                                                   root: root,
                                                   ownerBatches: ownerBatchIdentities)
        }
        #else
        let diagnosticProvider: (() -> [String: Any])? = nil
        #endif
        DispatchQueue.main.async { [weak coordinator] in
            guard let coordinator,
                  coordinator.handoffGate.isCurrent(commit, attempt: attempt),
                  coordinator.attachedRoot === root else { return }
            guard coordinator.handoffGate.acknowledge(commit, attempt: attempt) else { return }
#if DEBUG && targetEnvironment(simulator)
            callback(commit, attempt, root, diagnosticProvider)
#else
            callback(commit, attempt, root)
#endif
        }
    }

    /// Native-only world tracer. The host provides the immutable world frame
    /// sequence and the model supplies the acknowledged Native clock; no
    /// legacy RangeRealityView tracer is reused under Native terrain.
    private func updateNativeTracer(coordinator: Coordinator,
                                    anchor: AnchorEntity,
                                    frames: [TrajectoryPlaybackFrame],
                                    token: String?,
                                    presentedTime: Double) {
        let visible = frames.filter { $0.timeSeconds <= presentedTime + 1e-9 }
        let bounded = Array(visible.suffix(128))
        let signature = token.map { "\($0)|\(bounded.count)|\(bounded.last?.timeSeconds ?? 0)" }
        guard signature != coordinator.tracerSignature else { return }
        coordinator.tracerSignature = signature
        coordinator.tracer?.removeFromParent()
        coordinator.tracer = nil
        guard let token, !bounded.isEmpty else { return }
        let tracer = Entity()
        tracer.name = "native29.gameplay-tracer.\(token)"
        let orange = SimpleMaterial(color: .systemOrange, isMetallic: false)
        let up = SIMD3<Float>(0, 1, 0)
        for (index, pair) in zip(bounded, bounded.dropFirst()).enumerated() {
            let startOps = RangeRealityCoordinateAdapter.realityKitPosition(from: pair.0.positionMeters)
            let endOps = RangeRealityCoordinateAdapter.realityKitPosition(from: pair.1.positionMeters)
            let start = SIMD3<Float>(Float(startOps.x), Float(startOps.y), Float(startOps.z))
            let end = SIMD3<Float>(Float(endOps.x), Float(endOps.y), Float(endOps.z))
            let vector = end - start
            let length = simd_length(vector)
            guard length.isFinite, length > 0 else { continue }
            let segment = ModelEntity(mesh: .generateBox(size: [0.028, length, 0.028]), materials: [orange])
            segment.name = "native29.tracer.segment.\(index)"
            segment.position = (start + end) * 0.5
            segment.orientation = tracerOrientation(from: up, to: vector / length)
            tracer.addChild(segment)
        }
        anchor.addChild(tracer)
        coordinator.tracer = tracer
    }

    private func tracerOrientation(from source: SIMD3<Float>, to destination: SIMD3<Float>) -> simd_quatf {
        let dot = max(-1, min(1, simd_dot(source, destination)))
        let axis = simd_cross(source, destination)
        let axisLength = simd_length(axis)
        if axisLength > 0.0001 {
            return simd_quatf(angle: acos(dot), axis: axis / axisLength)
        }
        return dot < 0 ? simd_quatf(angle: .pi, axis: SIMD3<Float>(1, 0, 0)) : simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
    }

    private func reportViewport(of view: ARView) {
        guard view.bounds.width > 1, view.bounds.height > 1, view.contentScaleFactor > 0 else { return }
        let size = view.bounds.size
        let scale = view.contentScaleFactor
        DispatchQueue.main.async {
            onViewportChange(size, scale)
        }
    }

    @available(iOS 18.0, *)
    private func updateCameraSky(view: ARView, coordinator: Coordinator) {
        // The manifest hash is the stable identity of the decoded sky. Camera
        // and ball ticks therefore leave the existing skybox untouched, while
        // a late resource arrival or an asset replacement gets applied once.
        let signature: String?
        if let skyID = lighting?.cameraSkyResourceID, cameraSky != nil {
            let hash = manifest.resources.first(where: { $0.id == skyID })?.sha256 ?? ""
            do {
                signature = try RangeSourceCameraSkyPresentationIdentity.signature(
                    resourceID: skyID,
                    resourceSHA256: hash,
                    program: lighting?.sourceCameraSkyProgram)
            } catch {
                // The loader validates this program before publishing a
                // camera sky. Keep an invalid candidate distinct so a future
                // valid resource cannot be suppressed by a stale key.
                signature = "\(skyID):\(hash):invalid-program"
            }
        } else {
            signature = nil
        }
        switch RangeSourceCameraSkyPresentationTransition.action(
            currentSignature: coordinator.cameraSkySignature,
            incomingSignature: signature) {
        case .unchanged:
            return
        case .install(let newSignature):
            // Capture the exact pre-owned background once. This preserves a
            // caller-selected ARView background and does not guess a default
            // when the optional source sky later disappears.
            coordinator.cameraSkyBackgroundBeforeOwnership = view.environment.background
            coordinator.cameraSkySignature = newSignature
            if let cameraSky {
                view.environment.background = .skybox(cameraSky)
            }
        case .replace(let newSignature):
            coordinator.cameraSkySignature = newSignature
            if let cameraSky {
                view.environment.background = .skybox(cameraSky)
            }
        case .restore:
            if let previous = coordinator.cameraSkyBackgroundBeforeOwnership {
                view.environment.background = previous
            }
            coordinator.cameraSkyBackgroundBeforeOwnership = nil
            coordinator.cameraSkySignature = nil
        }
    }

    @available(iOS 18.0, *)
    private func updateImageBasedLight(coordinator: Coordinator,
                                       anchor: AnchorEntity,
                                       root: Entity,
                                       environment: EnvironmentResource,
                                       lighting: RangeBakedLightingContract) {
        let sourceWorldSuffix: String
        if let program = lighting.sourceWorldIlluminationProgram {
            sourceWorldSuffix = ":sourceWorld=\((try? program.fingerprint()) ?? "invalid")"
        } else {
            sourceWorldSuffix = ""
        }
        let signature = "\(lighting.environmentResourceID):\(lighting.rotationEulerRadians.x),\(lighting.rotationEulerRadians.y),\(lighting.rotationEulerRadians.z):\(lighting.intensityExponent):\(lighting.exposure)\(sourceWorldSuffix)"
        let rootChanged = coordinator.imageBasedLightReceiverRoot !== root
        let lightingChanged = coordinator.imageBasedLightSignature != signature
        let imageBasedLight: Entity
        if let existing = coordinator.imageBasedLight {
            imageBasedLight = existing
        } else {
            let created = Entity()
            created.name = "native29.authored-ibl"
            anchor.addChild(created)
            coordinator.imageBasedLight = created
            imageBasedLight = created
        }
        guard rootChanged || lightingChanged else { return }
        imageBasedLight.components.set(ImageBasedLightComponent(source: .single(environment), intensityExponent: Float(lighting.intensityExponent + lighting.exposure)))
        imageBasedLight.transform.rotation = eulerRotation(lighting.rotationEulerRadians)
        root.visit { entity in
            entity.components.set(ImageBasedLightReceiverComponent(imageBasedLight: imageBasedLight))
        }
        coordinator.gpuGroups.forEach { group in
            group.components.set(ImageBasedLightReceiverComponent(imageBasedLight: imageBasedLight))
        }
        coordinator.ball?.components.set(ImageBasedLightReceiverComponent(imageBasedLight: imageBasedLight))
        coordinator.imageBasedLightReceiverRoot = root
        coordinator.imageBasedLightSignature = signature
    }

    /// Install the authored directional light for the baked scene.
    ///
    /// The layer-restricted twin-sun API is newer than the minimum SDK used by
    /// this target. Keep the source directional light as the portable path;
    /// imported geometry still receives the authored IBL and this light on all
    /// supported devices without pretending that an unavailable layer API was
    /// applied.
    private func installDirectionalLights(coordinator: Coordinator,
                                          anchor: AnchorEntity,
                                          root: Entity,
                                          lighting: RangeBakedLightingContract?,
                                          fieldConsumerReady: Bool) {
        _ = fieldConsumerReady
        guard let lighting, lighting.sunIntensity > 0 else {
            coordinator.twinSunLights.forEach { $0.removeFromParent() }
            coordinator.twinSunLights.removeAll()
            coordinator.directionalLight?.removeFromParent()
            coordinator.directionalLight = nil
            coordinator.twinSunSignature = nil
            return
        }

        let signature = "\(ObjectIdentifier(root).hashValue):\(lighting.sunDirectionRealityKit.x),\(lighting.sunDirectionRealityKit.y),\(lighting.sunDirectionRealityKit.z):\(lighting.sunIntensity):\(lighting.exposure)"
        guard signature != coordinator.twinSunSignature else { return }
        coordinator.twinSunSignature = signature
        coordinator.twinSunLights.forEach { $0.removeFromParent() }
        coordinator.twinSunLights.removeAll()
        coordinator.directionalLight?.removeFromParent()

        let direction = SIMD3<Float>(Float(lighting.sunDirectionRealityKit.x),
                                     Float(lighting.sunDirectionRealityKit.y),
                                     Float(lighting.sunDirectionRealityKit.z))
        let sun = DirectionalLight()
        sun.name = "native29.sun"
        sun.light.color = linearLightColor(lighting.sunColorLinear)
        // Authored exposure is applied once to the directional energy. The
        // processed camera sky carries the same source-world exposure.
        sun.light.intensity = Float(lighting.sunIntensity * pow(2.0, lighting.exposure))
        sun.look(at: .zero, from: -direction, upVector: SIMD3<Float>(0, 1, 0), relativeTo: nil)
        sun.shadow = DirectionalLightComponent.Shadow()
        anchor.addChild(sun)
        coordinator.directionalLight = sun
    }

#if DEBUG && targetEnvironment(simulator)
    private func ordinaryDrawDecision(for batch: RangeBakedInstanceBatch) -> Native29FloorOrdinaryDrawPolicy.Decision {
        guard let classifierSelection = payload.ordinaryDrawClassifierSelection else {
            return .disabled
        }
        return Native29FloorOrdinaryDrawPolicy.decision(
            ordinaryDrawEnvironmentValue: native29FloorOrdinaryDrawEnvironmentValue,
            classifierSelection: classifierSelection,
            batch: Native29FloorOrdinaryDrawPolicy.BatchIdentity(
                resourceID: batch.resourceID,
                prototypeID: batch.prototypeID ?? "",
                instanceIDs: batch.instanceIDs,
                compactStreamID: batch.compactStreamID,
                isDynamicTurf: batch.isDynamicTurf,
                transformCount: batch.transforms.count))
    }
#endif

    private func inferredTwinSunRole(for entity: Entity) -> RangeTwinSunRoleComponent.Role {
        // Name tokens are not a runtime role contract: a water/wood/floor
        // asset can contain any of those words while remaining a non-field
        // receiver.  Every source-derived batch/static resource is tagged at
        // construction; an untagged imported child stays conservative and
        // remains an unbaked caster until a typed manifest binding assigns a
        // narrower role.
        return .unbakedCaster
    }

    private func updateCamera(_ coordinator: Coordinator, cameraID: String, target: RangeTarget, sample: RangeCameraSample?) {
        guard let camera = coordinator.camera else { return }
        let selectedID: String = {
            switch cameraID {
            case "camera.hole", "camera.green": return target.holeCameraPresetID
            default: return cameraID
            }
        }()
        let preset = manifest.cameraPresets.first(where: { $0.id == selectedID })
        let position = sample?.positionRealityKit ?? preset?.positionRealityKit ?? Vector3D(-8, 2.4, 0)
        let lookAt = sample?.lookAtRealityKit ?? preset?.lookAtRealityKit ?? Vector3D(80, 0, 0)
        let up = sample?.upRealityKit ?? preset?.upRealityKit ?? Vector3D(0, 1, 0)
        camera.position = SIMD3<Float>(Float(position.x), Float(position.y), Float(position.z))
        camera.look(at: SIMD3<Float>(Float(lookAt.x), Float(lookAt.y), Float(lookAt.z)),
                    from: camera.position,
                    upVector: SIMD3<Float>(Float(up.x), Float(up.y), Float(up.z)),
                    relativeTo: nil)
        let verticalFOV = sample?.verticalFOVDegrees ?? preset?.verticalFOVDegrees ?? 48
        camera.camera.near = Float(sample?.nearMeters ?? preset?.nearMeters ?? 0.05)
        camera.camera.far = Float(sample?.farMeters ?? preset?.farMeters ?? 2_000)
        camera.camera.fieldOfViewInDegrees = Float(verticalFOV)
        if #available(iOS 18.0, *) {
            camera.camera.fieldOfViewOrientation = .vertical
        }
    }

    private func eulerRotation(_ value: Vector3D) -> simd_quatf {
        let x = simd_quatf(angle: Float(value.x), axis: SIMD3<Float>(1, 0, 0))
        let y = simd_quatf(angle: Float(value.y), axis: SIMD3<Float>(0, 1, 0))
        let z = simd_quatf(angle: Float(value.z), axis: SIMD3<Float>(0, 0, 1))
        return z * y * x
    }

    private func linearLightColor(_ value: Vector3D) -> DirectionalLightComponent.Color {
        let colorSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let components: [CGFloat] = [CGFloat(value.x), CGFloat(value.y), CGFloat(value.z), 1]
        let cgColor = CGColor(colorSpace: colorSpace, components: components)!
        return UIColor(cgColor: cgColor)
    }

    @available(iOS 26.0, *)
    @discardableResult
    private func updateGPUInstances(coordinator: Coordinator, anchor: AnchorEntity, root: Entity, batches: [RangeBakedInstanceBatch], templates: [String: Entity], gpuBudgetBytes: Int64) -> RangeGPUUpdateRetirement? {
        // `loadedTemplates` is deliberately tolerant while SwiftUI is
        // resolving leases, but publication is not: every selected batch must
        // have its exact prepared template before any GPU group or fallback
        // ownership map is mutated.
        guard batches.allSatisfy({ templates[$0.templateKey] != nil }) else {
            return nil
        }
        // A role-scoped batch has already retired its omitted authored maps;
        // constructing a GPU group without its caster template would either
        // drop the geometry or invite an unsafe full-material fallback.
        // Reject before mutating any group so UIKit can retain the prior
        // complete frame and trigger conservative source-closure replan.
        for batch in batches where batch.materialRole == .shadowOnly {
            guard templates[batch.templateKey] != nil else {
                return nil
            }
        }
        let oldGroupsByBatch = coordinator.gpuGroupsByBatch
        let oldBatchSignatures = coordinator.gpuBatchSignatures
        let oldBatchAdmissions = coordinator.gpuBatchAdmissions
        let oldBatchEstimatedBytes = coordinator.gpuBatchEstimatedBytes
        let oldBatchDefinitions = coordinator.gpuBatchDefinitions
        let oldBatchClonePlacements = coordinator.gpuBatchClonePlacements
        let oldCloneTemplateKeys = coordinator.gpuCloneTemplateKeys
#if DEBUG && targetEnvironment(simulator)
        let oldOrdinaryModelBatchTemplateKeys = coordinator.ordinaryModelBatchTemplateKeys
#endif
        let oldGroups = coordinator.gpuGroups
        let oldGPUSignature = coordinator.gpuSignature
        let oldGPUResidentBytes = coordinator.gpuResidentBytes
        let oldGPUPeakBytes = coordinator.gpuPeakBytes
        // A same-root replacement may touch an existing fallback entity when
        // a globally reused instance ID arrives under a new batch key. Keep a
        // transform snapshot so a later compact admission failure restores
        // the exact displayed fallback before returning to the caller.
        let existingClonePlacements = oldBatchClonePlacements.values.reduce(into: Set<RangeDynamicTurfBatchOwnership.ClonePlacement>()) { $0.formUnion($1) }
        let oldCloneTransforms = cloneTransformSnapshot(root: root, placements: existingClonePlacements)
        var createdGroups: [Entity] = []
        var outgoingGroups: [Entity] = []
        var outgoingClonePlacements = Set<RangeDynamicTurfBatchOwnership.ClonePlacement>()
        var createdFallbackClonePlacements = Set<RangeDynamicTurfBatchOwnership.ClonePlacement>()
        var createdFallbackCloneEntityNames = Set<String>()
        var pendingCloneReplacements: [RangeCloneRestorePlan.Replacement] = []
        // Clones are the visible fallback while a replacement transaction is
        // being assembled. Defer removing them until every incoming GPU
        // group has succeeded; otherwise a later batch failure can leave the
        // old GPU maps restored but the old clone representation missing.
        var deferredCloneRemovals = Set<RangeDynamicTurfBatchOwnership.ClonePlacement>()
        let incomingGPUBytes = batches.reduce(Int64(0)) { partial, batch in
            let signature = batchSignature([batch])
            let alreadyInstalled: Bool
#if DEBUG && targetEnvironment(simulator)
            let ordinaryDecision = ordinaryDrawDecision(for: batch)
            let ordinaryRequested = ordinaryDecision.isEligible
            let ordinaryMarkerMatches = coordinator.ordinaryModelBatchTemplateKeys[batch.batchKey] == batch.templateKey
            alreadyInstalled = coordinator.gpuBatchSignatures[batch.batchKey] == signature &&
                (ordinaryRequested == ordinaryMarkerMatches)
#else
            alreadyInstalled = coordinator.gpuBatchSignatures[batch.batchKey] == signature
#endif
            return partial + (alreadyInstalled ? 0 : batch.estimatedGPUBytes)
        }
        let peakReservation = coordinator.gpuResidentBytes + incomingGPUBytes
        guard gpuBudgetBytes <= 0 || peakReservation <= gpuBudgetBytes else {
            // Reserve before constructing LowLevelInstanceData/MeshInstances;
            // outgoing groups are still live until root/camera handoff.
            return nil
        }
        coordinator.gpuPeakBytes = max(coordinator.gpuPeakBytes, peakReservation)
        let desired = Dictionary(uniqueKeysWithValues: batches.map { ($0.batchKey, $0) })
        for key in Array(coordinator.gpuGroupsByBatch.keys) where desired[key] == nil {
            // GPU groups live beside the scene root under the anchor. Keep a
            // removed batch visible until the caller has applied the incoming
            // camera, then retire it with the outgoing root handoff.
            outgoingGroups.append(contentsOf: coordinator.gpuGroupsByBatch[key] ?? [])
            outgoingClonePlacements.formUnion(coordinator.gpuBatchClonePlacements[key] ?? [])
            coordinator.gpuGroupsByBatch[key] = nil
            coordinator.gpuBatchSignatures[key] = nil
            coordinator.gpuBatchAdmissions[key] = nil
            coordinator.gpuBatchEstimatedBytes[key] = nil
            coordinator.gpuBatchDefinitions[key] = nil
            coordinator.gpuBatchClonePlacements[key] = nil
#if DEBUG && targetEnvironment(simulator)
            coordinator.ordinaryModelBatchTemplateKeys[key] = nil
#endif
        }
        for (key, oldBatchSignature) in Array(coordinator.gpuBatchSignatures) {
            guard let batch = desired[key], oldBatchSignature != batchSignature([batch]) else { continue }
            // Replacing one batch must not tear down unrelated batches. The
            // old groups remain attached for this synchronous handoff while
            // the replacement is built and the new root/camera is applied.
            outgoingGroups.append(contentsOf: coordinator.gpuGroupsByBatch[key] ?? [])
            outgoingClonePlacements.formUnion(coordinator.gpuBatchClonePlacements[key] ?? [])
            coordinator.gpuGroupsByBatch[key] = nil
            coordinator.gpuBatchSignatures[key] = nil
            coordinator.gpuBatchAdmissions[key] = nil
            coordinator.gpuBatchEstimatedBytes[key] = nil
            coordinator.gpuBatchDefinitions[key] = nil
            coordinator.gpuBatchClonePlacements[key] = nil
#if DEBUG && targetEnvironment(simulator)
            coordinator.ordinaryModelBatchTemplateKeys[key] = nil
#endif
        }
        for batch in batches {
            let key = batch.batchKey
            let signature = batchSignature([batch])
#if DEBUG && targetEnvironment(simulator)
            let ordinaryDecision = ordinaryDrawDecision(for: batch)
            let ordinaryRequested = ordinaryDecision.isEligible
            let ordinaryMarkerMatches = coordinator.ordinaryModelBatchTemplateKeys[key] == batch.templateKey
            let ordinaryPathChanged = ordinaryRequested != ordinaryMarkerMatches
#else
            let ordinaryRequested = false
            let ordinaryPathChanged = false
#endif
            if coordinator.gpuBatchSignatures[key] == signature && !ordinaryPathChanged {
                // The group is independent of the incoming root. Reconcile
                // any staged fallback entities, but keep both the old and
                // incoming representation alive until the whole transaction
                // has admitted its compact groups.
                if coordinator.gpuBatchAdmissions[key]?.shouldKeepStagedClones == true {
                    // An empty group list is the explicit portable fallback:
                    // the prior installation could not admit GPU instances.
                    // Recreate/retain clones instead of removing the only
                    // representation of this batch.
                    if batch.compactStreamID == nil {
                        let plan = restoreCloneInstances(root: root, coordinator: coordinator, batches: [batch], templates: templates)
                        createdFallbackClonePlacements.formUnion(plan.createdPlacements)
                        createdFallbackCloneEntityNames.formUnion(plan.createdEntityNames)
                        pendingCloneReplacements.append(contentsOf: plan.replacements)
                        coordinator.gpuBatchClonePlacements[key] = RangeDynamicTurfBatchOwnership.clonePlacements(batchKey: batch.batchKey, instanceIDs: batch.instanceIDs)
                    }
                } else if batch.compactStreamID == nil {
                    deferredCloneRemovals.formUnion(
                        RangeDynamicTurfBatchOwnership.clonePlacements(
                            batchKey: batch.batchKey,
                            instanceIDs: batch.instanceIDs))
                    coordinator.gpuBatchClonePlacements[key] = nil
                }
                continue
            }
#if DEBUG && targetEnvironment(simulator)
            if ordinaryPathChanged,
               coordinator.gpuBatchSignatures[key] == signature {
                // A private diagnostic toggle is not part of batchSignature.
                // Retire only the old representation here so the same-root
                // transaction can test the alternate draw path atomically.
                outgoingGroups.append(contentsOf: coordinator.gpuGroupsByBatch[key] ?? [])
                let oldPlacements = coordinator.gpuBatchClonePlacements[key] ?? []
                outgoingClonePlacements.formUnion(oldPlacements)
                if coordinator.attachedRoot === root {
                    removeClonePlacements(root: root, placements: Array(oldPlacements))
                }
                coordinator.gpuGroupsByBatch[key] = nil
                coordinator.gpuBatchSignatures[key] = nil
                coordinator.gpuBatchAdmissions[key] = nil
                coordinator.gpuBatchEstimatedBytes[key] = nil
                coordinator.gpuBatchDefinitions[key] = nil
                coordinator.gpuBatchClonePlacements[key] = nil
                coordinator.ordinaryModelBatchTemplateKeys[key] = nil
            }
#endif
            var ordinaryClonePlan: RangeCloneRestorePlan?
            let groups: [Entity]
#if DEBUG && targetEnvironment(simulator)
            if ordinaryRequested {
                ordinaryClonePlan = restoreCloneInstances(root: root,
                                                          coordinator: coordinator,
                                                          batches: [batch],
                                                          templates: templates,
                                                          imageBasedLight: coordinator.imageBasedLight)
                groups = []
            } else {
                ordinaryClonePlan = nil
                groups = installGPUInstances(anchor: anchor,
                                             root: root,
                                             batches: [batch],
                                             templates: templates,
                                             imageBasedLight: coordinator.imageBasedLight)
            }
#else
            ordinaryClonePlan = nil
            groups = installGPUInstances(anchor: anchor,
                                         root: root,
                                         batches: [batch],
                                         templates: templates,
                                         imageBasedLight: coordinator.imageBasedLight)
#endif
            let fallbackPlacements = RangeDynamicTurfBatchOwnership.fallbackPlacements(
                batchKey: batch.batchKey,
                instanceIDs: batch.instanceIDs,
                compactStreamID: batch.compactStreamID,
                gpuAdmitted: !groups.isEmpty)
            if fallbackPlacements == nil {
                // Compact turf cannot be represented by per-point clones. Undo
                // all map changes and detach only groups created in this
                // attempt; the old groups remain attached and visible.
                createdGroups.forEach { $0.removeFromParent() }
                coordinator.gpuGroupsByBatch = oldGroupsByBatch
                coordinator.gpuBatchSignatures = oldBatchSignatures
                coordinator.gpuBatchAdmissions = oldBatchAdmissions
                coordinator.gpuBatchEstimatedBytes = oldBatchEstimatedBytes
                coordinator.gpuBatchDefinitions = oldBatchDefinitions
                coordinator.gpuBatchClonePlacements = oldBatchClonePlacements
                coordinator.gpuCloneTemplateKeys = oldCloneTemplateKeys
#if DEBUG && targetEnvironment(simulator)
                coordinator.ordinaryModelBatchTemplateKeys = oldOrdinaryModelBatchTemplateKeys
#endif
                coordinator.gpuGroups = oldGroups
                coordinator.gpuSignature = oldGPUSignature
                coordinator.gpuResidentBytes = oldGPUResidentBytes
                coordinator.gpuPeakBytes = oldGPUPeakBytes
                removeClonePlacements(root: root, placements: Array(createdFallbackClonePlacements))
                removeCloneEntities(root: root, names: createdFallbackCloneEntityNames)
                createdFallbackClonePlacements.removeAll()
                restoreCloneTransforms(root: root, snapshot: oldCloneTransforms)
                return nil
            }
            if groups.isEmpty {
                // Keep a clone fallback for unsupported SDK/device meshes;
                // no batch may disappear just because one GPU part failed.
                let plan = ordinaryClonePlan ?? restoreCloneInstances(root: root,
                                                                      coordinator: coordinator,
                                                                      batches: [batch],
                                                                      templates: templates)
                createdFallbackClonePlacements.formUnion(plan.createdPlacements)
                createdFallbackCloneEntityNames.formUnion(plan.createdEntityNames)
                pendingCloneReplacements.append(contentsOf: plan.replacements)
                coordinator.gpuBatchClonePlacements[key] = fallbackPlacements!
#if DEBUG && targetEnvironment(simulator)
                if ordinaryRequested {
                    coordinator.ordinaryModelBatchTemplateKeys[key] = batch.templateKey
                } else {
                    coordinator.ordinaryModelBatchTemplateKeys[key] = nil
                }
#endif
            } else {
                deferredCloneRemovals.formUnion(fallbackPlacements!)
                coordinator.gpuBatchClonePlacements[key] = nil
#if DEBUG && targetEnvironment(simulator)
                coordinator.ordinaryModelBatchTemplateKeys[key] = nil
#endif
            }
            createdGroups.append(contentsOf: groups)
            coordinator.gpuGroupsByBatch[key] = groups
            coordinator.gpuBatchSignatures[key] = signature
            coordinator.gpuBatchAdmissions[key] = groups.isEmpty ? .cloneFallback : .gpu
            coordinator.gpuBatchEstimatedBytes[key] = groups.isEmpty ? 0 : batch.estimatedGPUBytes
            coordinator.gpuBatchDefinitions[key] = batch
        }
        coordinator.gpuGroups = coordinator.gpuGroupsByBatch.values.flatMap { $0 }
        coordinator.gpuResidentBytes = coordinator.gpuBatchEstimatedBytes.values.reduce(Int64(0), { $0 + $1 })
        coordinator.gpuSignature = batchSignature(batches)
        removeClonePlacements(root: root, placements: Array(deferredCloneRemovals))
        commitCloneReplacements(coordinator: coordinator, replacements: pendingCloneReplacements)
        // Retire the old fallback entities only after every incoming compact
        // group has been admitted.  The old entities were deliberately left
        // attached during staging, so a later failure can return the exact
        // prior scene without reconstructing it from incoming templates.
        // Only actual clone-fallback admissions own incoming placements. A
        // noncompact batch that just transitioned from cloneFallback to GPU
        // must leave its prior exact placements in the retirement set above;
        // listing every noncompact batch here would incorrectly protect those
        // old clones from handoff removal.
        let incomingCloneOwnership = Dictionary(
            uniqueKeysWithValues: batches.compactMap { batch -> (String, Set<RangeDynamicTurfBatchOwnership.ClonePlacement>)? in
                guard batch.compactStreamID == nil,
                      coordinator.gpuBatchAdmissions[batch.batchKey] == .cloneFallback,
                      let placements = coordinator.gpuBatchClonePlacements[batch.batchKey],
                      !placements.isEmpty else { return nil }
                return (batch.batchKey, placements)
            })
        outgoingClonePlacements.formUnion(
            RangeDynamicTurfBatchOwnership.clonePlacementRetirementsAfterAdmission(
                existing: oldBatchClonePlacements,
                incoming: incomingCloneOwnership,
                admissionSucceeded: true))
        // The replacement loops above intentionally collect outgoing exact
        // placements before admission so the caller can retire them at
        // handoff. Only placements still represented by a clone fallback are
        // subtracted; successful GPU admissions must not protect old clones.
        outgoingClonePlacements = RangeDynamicTurfBatchOwnership.committedClonePlacementRetirements(
            accumulated: outgoingClonePlacements,
            incoming: incomingCloneOwnership,
            admissionSucceeded: true)
        let incomingClonePlacements = incomingCloneOwnership.values.reduce(into: Set<RangeDynamicTurfBatchOwnership.ClonePlacement>()) { $0.formUnion($1) }
        coordinator.gpuCloneTemplateKeys = coordinator.gpuCloneTemplateKeys.filter { incomingClonePlacements.contains($0.key) }
#if DEBUG && targetEnvironment(simulator)
        coordinator.ordinaryModelBatchTemplateKeys = coordinator.ordinaryModelBatchTemplateKeys.filter { key, templateKey in
            guard let batch = desired[key],
                  coordinator.gpuBatchAdmissions[key] == .cloneFallback,
                  coordinator.gpuBatchClonePlacements[key]?.isEmpty == false else { return false }
            return templateKey == batch.templateKey
        }
#endif
        return RangeGPUUpdateRetirement(groups: outgoingGroups,
                                        clonePlacements: outgoingClonePlacements)
    }

    @available(iOS 26.0, *)
    private func installGPUInstances(anchor: AnchorEntity,
                                     root: Entity,
                                     batches: [RangeBakedInstanceBatch],
                                     templates: [String: Entity],
                                     imageBasedLight: Entity?) -> [Entity] {
        var groups: [Entity] = []
        for batch in batches {
            guard let template = templates[batch.templateKey] else { continue }
            // Imported USDZ prototypes can contain several model descendants.
            // Build one GPU part group per descendant and preserve the full
            // ancestor/local transform for every instance.
            let modelEntities = allModelEntities(in: template)
            guard !modelEntities.isEmpty else { continue }
            var batchGroups: [Entity] = []
            var batchSucceeded = true
            for (partIndex, source) in modelEntities.enumerated() {
                guard let model = source.model else { batchSucceeded = false; break }
                let local = accumulatedTransform(of: source, relativeTo: template)
                let transforms = batch.transforms.map { $0 * local }
                guard let data = try? LowLevelInstanceData(instanceCount: transforms.count) else { batchSucceeded = false; break }
                data.withMutableTransforms { values in
                    for index in transforms.indices { values[index] = transforms[index] }
                }
                var bounds = BoundingBox.empty
                for transform in transforms {
                    bounds.formUnion(model.mesh.bounds.transformed(by: transform))
                }
                guard !bounds.isEmpty,
                      let instances = try? MeshInstancesComponent(mesh: model.mesh, modelID: nil, instances: data, bounds: bounds) else {
                    batchSucceeded = false
                    break
                }
                let group = Entity()
                group.name = "native29.gpu.\(batch.batchKey).part\(partIndex)"
                group.components.set(ModelComponent(mesh: model.mesh, materials: model.materials))
                group.components.set(instances)
                markTwinSunRole(group, batch.twinSunRole)
                if let imageBasedLight {
                    group.components.set(ImageBasedLightReceiverComponent(imageBasedLight: imageBasedLight))
                }
                anchor.addChild(group)
                batchGroups.append(group)
            }
            if batchSucceeded {
                groups.append(contentsOf: batchGroups)
            } else {
                // Never remove a clone when only some model parts made it
                // through the GPU path.
                batchGroups.forEach { $0.removeFromParent() }
            }
        }
        return groups
    }

    @available(iOS 26.0, *)
    @discardableResult
    private func restoreCloneInstances(root: Entity,
                                       coordinator: Coordinator,
                                       batches: [RangeBakedInstanceBatch],
                                       templates: [String: Entity],
                                       imageBasedLight: Entity? = nil) -> RangeCloneRestorePlan {
        var existingEntities: [String: Entity] = [:]
        var plan = RangeCloneRestorePlan()
        root.visit { entity in
            existingEntities[entity.name] = entity
        }
        for batch in batches {
            guard batch.compactStreamID == nil, let template = templates[batch.templateKey] else { continue }
            for (index, instanceID) in batch.instanceIDs.enumerated() where index < batch.transforms.count {
                let placement = RangeDynamicTurfBatchOwnership.ClonePlacement(
                    batchKey: batch.batchKey,
                    instanceID: instanceID)
                let name = placement.diagnosticName
                if let existingEntity = existingEntities[name] {
                    let currentTemplateKey = coordinator.gpuCloneTemplateKeys[placement]
                    if currentTemplateKey == nil || currentTemplateKey == batch.templateKey {
                        // Update only the exact batch/child placement in place;
                        // another partition child with the same owner ID is a
                        // separate visible representation.
                        existingEntity.transform.matrix = batch.transforms[index]
                        coordinator.gpuCloneTemplateKeys[placement] = batch.templateKey
                    } else {
                        // Keep the old entity untouched until every incoming
                        // GPU group succeeds.  A changed template key can
                        // change mesh, material, or LOD, so mutating only the
                        // transform would display the wrong asset and would
                        // make rollback impossible.  The staged entity is
                        // committed atomically below.
                        let stagedName = "native29.staged.\(placement.diagnosticName)"
                        let copy = template.clone(recursive: true)
                        copy.name = stagedName
                        copy.transform.matrix = batch.transforms[index]
                        markTwinSunRole(copy, batch.twinSunRole)
                        if let imageBasedLight {
                            copy.components.set(ImageBasedLightReceiverComponent(imageBasedLight: imageBasedLight))
                        }
                        root.addChild(copy)
                        existingEntities[stagedName] = copy
                        plan.createdEntityNames.insert(stagedName)
                        plan.replacements.append(.init(placement: placement,
                                                       oldEntity: existingEntity,
                                                       stagedEntity: copy,
                                                       templateKey: batch.templateKey))
                    }
                    continue
                }
                let copy = template.clone(recursive: true)
                copy.name = name
                copy.transform.matrix = batch.transforms[index]
                markTwinSunRole(copy, batch.twinSunRole)
                if let imageBasedLight {
                    copy.components.set(ImageBasedLightReceiverComponent(imageBasedLight: imageBasedLight))
                }
                root.addChild(copy)
                existingEntities[name] = copy
                plan.createdPlacements.insert(placement)
                coordinator.gpuCloneTemplateKeys[placement] = batch.templateKey
            }
        }
        return plan
    }

    @available(iOS 26.0, *)
    private func commitCloneReplacements(coordinator: Coordinator,
                                         replacements: [RangeCloneRestorePlan.Replacement]) {
        for replacement in replacements {
            guard replacement.stagedEntity.parent != nil else { continue }
            replacement.oldEntity.removeFromParent()
            replacement.stagedEntity.name = replacement.placement.diagnosticName
            coordinator.gpuCloneTemplateKeys[replacement.placement] = replacement.templateKey
        }
    }

    private func cloneTransformSnapshot(
        root: Entity,
        placements: Set<RangeDynamicTurfBatchOwnership.ClonePlacement>
    ) -> [RangeDynamicTurfBatchOwnership.ClonePlacement: simd_float4x4] {
        let placementsByName = Dictionary(uniqueKeysWithValues: placements.map { ($0.diagnosticName, $0) })
        var snapshot: [RangeDynamicTurfBatchOwnership.ClonePlacement: simd_float4x4] = [:]
        root.visit { entity in
            guard let placement = placementsByName[entity.name] else { return }
            snapshot[placement] = entity.transform.matrix
        }
        return snapshot
    }

    private func restoreCloneTransforms(
        root: Entity,
        snapshot: [RangeDynamicTurfBatchOwnership.ClonePlacement: simd_float4x4]
    ) {
        guard !snapshot.isEmpty else { return }
        let matricesByName = Dictionary(uniqueKeysWithValues: snapshot.map { ($0.key.diagnosticName, $0.value) })
        root.visit { entity in
            guard let matrix = matricesByName[entity.name] else { return }
            entity.transform.matrix = matrix
        }
    }

    private func removeClonePlacements(root: Entity,
                                       placements: [RangeDynamicTurfBatchOwnership.ClonePlacement]) {
        let names = Set(placements.map(\.diagnosticName))
        var removals: [Entity] = []
        root.visit { entity in
            if names.contains(entity.name) { removals.append(entity) }
        }
        removals.forEach { $0.removeFromParent() }
    }

    private func removeCloneEntities(root: Entity, names: Set<String>) {
        guard !names.isEmpty else { return }
        var removals: [Entity] = []
        root.visit { entity in
            if names.contains(entity.name) { removals.append(entity) }
        }
        removals.forEach { $0.removeFromParent() }
    }

    private func batchSignature(_ batches: [RangeBakedInstanceBatch]) -> String {
        batches.map { batch in
            let variant = batch.materialVariant.map { "\($0.token):\($0.sourceRandom)" } ?? "base"
            let leaves = RangeCanonicalWire.utf8Sorted(Array(batch.leafMaterialIDs)).joined(separator: ",")
            let binding = batch.materialBindingSignature ?? "none"
            return "\(batch.batchKey):\(batch.resourceID):prototype=\(batch.prototypeID ?? "none"):materialRole=\(batch.materialRole.rawValue):dynamic=\(batch.isDynamicTurf):twinRole=\(batch.twinSunRole.rawValue):field=\(batch.forestShadowTemplateIdentity):binding=\(binding):variant=\(variant):leaf=\(leaves):\(batch.contentSignature):\(batch.immutableInstanceSignature)"
        }.joined(separator: "|")
    }

    private func accumulatedTransform(of entity: Entity, relativeTo root: Entity) -> simd_float4x4 {
        var result = matrix_identity_float4x4
        var current: Entity? = entity
        while let value = current, value !== root {
            result = value.transform.matrix * result
            current = value.parent
        }
        return result
    }

    private func allModelEntities(in root: Entity) -> [ModelEntity] {
        var result: [ModelEntity] = []
        root.visit { entity in
            if let model = entity as? ModelEntity { result.append(model) }
        }
        return result
    }
}

struct RangeMobileSceneView: View {
    @StateObject private var model = RangeMobileSceneModel()
    @ObservedObject var environment: AppEnvironment
    @Environment(\.displayScale) private var displayScale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(environment: AppEnvironment) {
        self.environment = environment
        _model = StateObject(wrappedValue: RangeMobileSceneModel(acceptedShot: environment.latestAcceptedShot))
    }

    var body: some View {
        GeometryReader { geometry in
            let analysisPolicy = RangeAnalysisPresentationPolicy.resolve(width: Double(geometry.size.width), isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
            VStack(spacing: 0) {
            HStack {
                Picker("Camera", selection: Binding(get: { model.cameraID }, set: model.setCamera)) {
                    Text("Tee").tag("camera.tee")
                    Text("Hole").tag("camera.hole")
                    Text("Overhead").tag("camera.overhead")
                    Text("Follow").tag("camera.follow")
                    Text("Landing").tag("camera.landing")
                }
                .pickerStyle(.menu)
                .frame(maxWidth: 145, alignment: .leading)
                Picker("Quality", selection: Binding(get: { model.qualityID }, set: model.setQuality)) {
                    Text("Quality").tag("quality")
                    Text("Balanced").tag("balanced")
                    Text("Performance").tag("performance")
                }
                .frame(maxWidth: 205)
            }
            .padding(.horizontal)
            Picker("Panel", selection: $model.panel) {
                ForEach(RangeMobileSceneModel.Panel.allCases) { panel in Text(panel.title).tag(panel) }
            }
            .pickerStyle(.segmented)
            .frame(minHeight: 44)
            .padding(.horizontal)

            if model.panel == .none {
                sceneContent
                sceneControls(geometry: geometry)
            } else if analysisPolicy.placement == .sideDrawer {
                HStack(spacing: 0) {
                    sceneContent
                    analysisPanel
                        .frame(width: min(420, max(320, geometry.size.width * 0.42)))
                        .background(.regularMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .padding(.trailing, 10)
                        .padding(.bottom, 10)
                }
            } else {
                ZStack(alignment: .topTrailing) {
                    sceneContent
                    analysisPanel
                        .frame(maxWidth: min(420, max(280, geometry.size.width - 16)),
                               maxHeight: min(280, max(170, geometry.size.height * 0.38)))
                        .background(.regularMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .padding(8)
                }
            }
            }
            .onAppear { model.setViewport(size: geometry.size, scale: displayScale) }
            .onChange(of: geometry.size) { _, size in model.setViewport(size: size, scale: displayScale) }
            .onChange(of: environment.latestAcceptedShot) { _, shot in model.setAcceptedShot(shot) }
        }
        .navigationTitle("Driving Range")
        .onReceive(Timer.publish(every: 1.0 / Double(model.quality.requestedFrameRate), on: .main, in: .common).autoconnect()) { model.tick(now: $0) }
    }

    @ViewBuilder
    private var sceneContent: some View {
        if let root = model.bakedSceneRoot, let manifest = model.bakedManifest {
            let streamIDs = Set(model.instanceBatches.compactMap(\.compactStreamID))
            let compactBudgetBytes = streamIDs.compactMap { streamID in
                manifest.resources.first(where: { $0.id == streamID })?.turfSpatial?.maxResidentBytes
            }.min() ?? 0
            // Mesh-only sparse turf chunks are normal model resources and are
            // selected alongside point batches. Reserve their decoded model
            // bytes with the same incoming GPU admission, rather than letting
            // a sparse chunk bypass the budget or making the smallest point
            // stream cache budget reject every valid edge candidate.
            let sparseBudgetBytes = model.instanceBatches
                .filter { $0.isDynamicTurf && $0.compactStreamID == nil && $0.batchKey.hasPrefix("sparse:") }
                .reduce(Int64(0)) { $0 + max(0, $1.estimatedGPUBytes) }
            let gpuBudgetBytes = compactBudgetBytes + sparseBudgetBytes
#if DEBUG && targetEnvironment(simulator)
            let renderedCommitCallback: (RangeRenderHandoffToken, UInt64, Entity, (() -> [String: Any])?) -> Void = { token, attempt, root, actualGPUObservationProvider in
                model.acknowledgeRenderedCommit(token: token,
                                                 attempt: attempt,
                                                 root: root,
                                                 actualGPUObservationProvider: actualGPUObservationProvider)
            }
#else
            let renderedCommitCallback: (RangeRenderHandoffToken, UInt64, Entity) -> Void = { token, attempt, root in
                model.acknowledgeRenderedCommit(token: token,
                                                 attempt: attempt,
                                                 root: root)
            }
#endif
            RangeBakedRealityView(payload: Native29RangeRenderPayload(
                                      root: root,
                                      manifest: manifest,
                                      environment: model.bakedEnvironment,
                                      cameraSky: model.bakedCameraSky,
                                      lighting: model.bakedLighting,
                                      fieldConsumerReady: model.forestShadowFieldConsumerReady,
                                      instanceBatches: model.instanceBatches,
                                      templates: model.loadedTemplates,
                                      gpuBudgetBytes: gpuBudgetBytes,
                                      ordinaryDrawClassifierSelection: model.native29FloorOrdinaryDrawClassifierSelection),
                                  rootGeneration: model.bakedSceneGeneration,
                                  cameraSample: model.renderCameraSample,
                                  frame: model.frame(),
                                  tracerFrames: model.playback?.frames ?? [],
                                  traceToken: model.acceptedShot?.id.uuidString,
                                  presentedNativeTime: model.elapsedSeconds,
                                  launchAnchorOPS: model.sceneManifest.launchAnchor.groundPositionMeters,
                                  ballRadiusMeters: model.sceneManifest.launchAnchor.ballRadiusMeters,
                                  cameraID: model.renderCameraID,
                                  target: model.renderTarget,
                                  renderAttemptSerial: model.renderAttemptSerial,
                                  onViewportChange: { model.setViewport(size: $0, scale: $1) },
                                  pendingRenderedCommit: model.pendingRenderedCommit,
                                  onUIKitPreflight: { root, generation, attempt, commit in
                                      model.preflightUIKitHandoff(root: root,
                                                                   rootGeneration: generation,
                                                                   attempt: attempt,
                                                                   offeredCommit: commit)
                                  },
                                  onUIKitHandoff: { token, attempt, root in
                                      model.recordUIKitHandoff(token: token, attempt: attempt, root: root)
                                  },
                                  onRenderedCommit: renderedCommitCallback,
                                  onGPUAdmissionFailure: { message, generation, attempt, failedRoot in
                                      model.acknowledgeGPUAdmissionFailure(message, generation: generation, attempt: attempt, failedRoot: failedRoot)
                                  }
            )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.bakedManifest != nil {
            VStack(spacing: 8) {
                ProgressView()
                Text("Preparing Native29 scene…").font(.caption)
                Text(model.residencyStatus).font(.caption2).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 12) {
                Image(systemName: "shippingbox")
                    .font(.title)
                    .accessibilityHidden(true)
                Text("Native29 visuals unavailable")
                    .font(.headline)
                Text(model.assetStatus)
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)
        }
    }

    private func sceneControls(geometry: GeometryProxy) -> some View {
        let acceptedShotPrefix = model.acceptedShot?.id.uuidString.prefix(8) ?? ""
        return Form {
            Section("Native29 scene") {
                Text(model.assetStatus).font(.caption)
                Text(model.residencyStatus).font(.caption2).foregroundStyle(.secondary)
                Picker("Target", selection: Binding(get: { model.target.id }, set: { value in
                    if let target = model.sceneManifest.targets.first(where: { $0.id == value }) { model.setTarget(target) }
                })) {
                    ForEach(model.sceneManifest.targets, id: \.id) { target in Text("\(target.nominalDistanceYards) yd · \(target.flagColor.rawValue.capitalized)").tag(target.id) }
                }
                if model.acceptedShot == nil {
                    Button("Play labeled demo shot", action: model.play)
                        .buttonStyle(.borderedProminent)
                        .accessibilityHint("Demo playback is available because no accepted shot is loaded")
                } else if model.playback == nil {
                    Text("Accepted shot: \(acceptedShotPrefix)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Live trajectory unavailable · \(model.assetStatus)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Button("Play accepted shot", action: model.play)
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .frame(maxHeight: min(190, max(130, geometry.size.height * 0.28)))
    }

    private var analysisPanel: some View {
        VStack(spacing: 0) {
            HStack {
                Text(model.panel.title)
                    .font(.headline)
                Spacer()
                Button("Close") { model.panel = .none }
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel("Close analysis panel")
            }
            RangeMobileAnalysisPanel(panel: model.panel, analysis: model.analysis, target: model.target, scene: model.sceneManifest)
        }
    }
}

private struct RangeMobileAnalysisPanel: View {
    let panel: RangeMobileSceneModel.Panel
    let analysis: RangeAnalysisData?
    let target: RangeTarget
    let scene: RangeSceneManifest

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(panel == .sideFlight ? "Side Flight" : "Overhead / Dispersion").font(.headline)
            if let analysis {
                if panel == .sideFlight {
                    HStack(spacing: 12) {
                        Text("Carry \(analysis.firstLandingCarryMeters ?? 0, specifier: "%.1f") m")
                        Text("Apex \(analysis.apexHeightMetersRelativeToLaunch ?? 0, specifier: "%.1f") m")
                        Text("Launch \(analysis.launchAngleDegrees ?? 0, specifier: "%.1f")°")
                    }.font(.caption)
                    RangeAnalysisCanvas(samples: analysis.samples, mode: .flight, targetDistanceMeters: nil, scene: scene, selectedTarget: target, lateralDataAvailable: analysis.lateralDataAvailable)
                        .frame(height: 106)
                        .accessibilityLabel("Side flight height over downrange distance")
                    Text("Downrange distance (m) · apex and first-landing markers are derived from the height-aware trajectory")
                        .font(.caption2).foregroundStyle(.secondary)
                } else {
                    RangeAnalysisCanvas(samples: analysis.samples,
                                        mode: .map,
                                        targetDistanceMeters: (try? RangeAimSolution(teeOriginMeters: scene.teeComplex.launchOriginMeters, flagPositionMeters: target.flagPositionMeters))?.distanceMeters,
                                        scene: scene,
                                        selectedTarget: target,
                                        lateralDataAvailable: analysis.lateralDataAvailable)
                        .frame(height: 106)
                        .accessibilityLabel("Overhead and dispersion landing map")
                    Text(analysis.lateralDataAvailable
                         ? "Overhead / dispersion · target \(Int(target.nominalDistanceYards)) yd · path, first landing and final anchors"
                         : "Overhead / dispersion · target \(Int(target.nominalDistanceYards)) yd · lateral dispersion unavailable")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            } else {
                Text("No valid shot samples yet").font(.caption)
            }
        }
        .padding()
    }
}

private struct RangeAnalysisCanvas: View {
    enum Mode { case map, flight }
    let samples: [RangeAnalysisSample]
    let mode: Mode
    let targetDistanceMeters: Double?
    let scene: RangeSceneManifest
    let selectedTarget: RangeTarget
    let lateralDataAvailable: Bool

    var body: some View {
        Canvas { context, size in
            let chartSamples: [RangeAnalysisSample]
            if mode == .flight {
                let flightPrefix = Array(samples.prefix(while: { $0.phase == .flight }))
                chartSamples = flightPrefix + (samples.first(where: { $0.phase != .flight }).map { [$0] } ?? [])
            } else {
                chartSamples = samples
            }
            guard mode == .map || chartSamples.count > 1 else { return }
            let aim = try? RangeAimSolution(teeOriginMeters: scene.teeComplex.launchOriginMeters, flagPositionMeters: selectedTarget.flagPositionMeters)
            func project(_ point: TerrainPoint2D) -> (Double, Double) {
                guard let aim else { return (point.x, point.y) }
                let dx = point.x - aim.teeOriginMeters.x
                let dy = point.y - aim.teeOriginMeters.y
                return (dx * cos(aim.yawRadians) + dy * sin(aim.yawRadians),
                        -dx * sin(aim.yawRadians) + dy * cos(aim.yawRadians))
            }
            let mapWorldCorners = [
                scene.playableBounds.minimum,
                TerrainPoint2D(scene.playableBounds.minimum.x, scene.playableBounds.maximum.y),
                scene.playableBounds.maximum,
                TerrainPoint2D(scene.playableBounds.maximum.x, scene.playableBounds.minimum.y),
                scene.sceneryBounds.minimum,
                TerrainPoint2D(scene.sceneryBounds.minimum.x, scene.sceneryBounds.maximum.y),
                scene.sceneryBounds.maximum,
                TerrainPoint2D(scene.sceneryBounds.maximum.x, scene.sceneryBounds.minimum.y)
            ].map(project)
            let anchorPoints = [project(TerrainPoint2D(scene.teeComplex.launchOriginMeters.x, scene.teeComplex.launchOriginMeters.y))] + scene.targets.map { project($0.flagPositionMeters) }
            let values: [(Double, Double)] = mode == .map
                ? (lateralDataAvailable ? chartSamples.map { ($0.downrangeMeters, $0.lateralMeters) } : [])
                : chartSamples.map { ($0.downrangeMeters, $0.heightMeters) }
            let targetX = mode == .map ? targetDistanceMeters : nil
            let domainValues = mode == .map ? mapWorldCorners + anchorPoints + values : values
            let minX = min(domainValues.map { $0.0 }.min() ?? 0, targetX ?? .greatestFiniteMagnitude)
            let maxX = max(domainValues.map { $0.0 }.max() ?? 1, targetX ?? -.greatestFiniteMagnitude)
            let minY = domainValues.map { $0.1 }.min() ?? 0, maxY = domainValues.map { $0.1 }.max() ?? 1
            let dx = max(1e-9, maxX - minX), dy = max(1e-9, maxY - minY)
            func point(_ value: (Double, Double)) -> CGPoint {
                CGPoint(x: (value.0 - minX) / dx * size.width,
                        y: size.height - (value.1 - minY) / dy * size.height)
            }

            if mode == .map {
                func drawRegion(_ corners: [(Double, Double)], color: Color, dashed: Bool = false) {
                    var region = Path()
                    for (index, value) in corners.enumerated() {
                        if index == 0 { region.move(to: point(value)) } else { region.addLine(to: point(value)) }
                    }
                    region.closeSubpath()
                    context.fill(region, with: .color(color.opacity(0.08)))
                    context.stroke(region, with: .color(color.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: dashed ? [4, 3] : []))
                }
                drawRegion(mapWorldCorners.prefix(4).map { $0 }, color: .green)
                drawRegion(mapWorldCorners.suffix(4).map { $0 }, color: .gray, dashed: true)
                func regionCorners(_ shape: TerrainRegionShape) -> [TerrainPoint2D] {
                    switch shape {
                    case let .rectangle(minimum, maximum):
                        return [minimum, TerrainPoint2D(minimum.x, maximum.y), maximum, TerrainPoint2D(maximum.x, minimum.y)]
                    case let .polygon(vertices):
                        return vertices
                    case let .circle(center, radius):
                        return (0..<20).map { index in
                            let angle = Double(index) * 2 * .pi / 20
                            return TerrainPoint2D(center.x + cos(angle) * radius, center.y + sin(angle) * radius)
                        }
                    }
                }
                func regionColor(_ kind: GroundSurfaceKind) -> Color {
                    switch kind {
                    case .green: return .mint
                    case .fringe: return .teal
                    case .fairway: return .green
                    case .rough: return .brown
                    case .sand: return .yellow
                    case .water: return .blue
                    }
                }
                for region in scene.terrainMap.regions {
                    let corners = regionCorners(region.shape).map(project)
                    drawRegion(corners, color: regionColor(region.profile.kind))
                }
                let tee = point(anchorPoints[0])
                context.fill(Path(ellipseIn: CGRect(x: tee.x - 3, y: tee.y - 3, width: 6, height: 6)), with: .color(.blue))
                for (index, anchor) in anchorPoints.dropFirst().enumerated() {
                    let flag = point(anchor)
                    context.fill(Path(ellipseIn: CGRect(x: flag.x - (index == 0 ? 4 : 3), y: flag.y - (index == 0 ? 4 : 3), width: index == 0 ? 8 : 6, height: index == 0 ? 8 : 6)), with: .color(index == 0 ? .yellow : .mint))
                }
            }
            var path = Path()
            for (index, value) in values.enumerated() {
                if index == 0 { path.move(to: point(value)) } else { path.addLine(to: point(value)) }
            }
            if values.count > 1 { context.stroke(path, with: .color(.accentColor), lineWidth: 2) }
            if let targetX {
                let marker = point((targetX, 0))
                context.stroke(Path(ellipseIn: CGRect(x: marker.x - 4, y: marker.y - 4, width: 8, height: 8)), with: .color(.yellow), lineWidth: 2)
            }
            if mode == .flight {
                if let apex = values.max(by: { $0.1 < $1.1 }) {
                    let marker = point(apex)
                    context.fill(Path(ellipseIn: CGRect(x: marker.x - 3, y: marker.y - 3, width: 6, height: 6)), with: .color(.orange))
                }
                if let landing = chartSamples.first(where: { $0.phase != .flight }) {
                    let marker = point((landing.downrangeMeters, landing.heightMeters))
                    context.fill(Path(ellipseIn: CGRect(x: marker.x - 3, y: marker.y - 3, width: 6, height: 6)), with: .color(.green))
                }
            } else if lateralDataAvailable {
                if let landing = chartSamples.first(where: { $0.phase != .flight }) {
                    let marker = point((landing.downrangeMeters, landing.lateralMeters))
                    context.fill(Path(ellipseIn: CGRect(x: marker.x - 3, y: marker.y - 3, width: 6, height: 6)), with: .color(.green))
                    if let final = chartSamples.last {
                        let finalPoint = point((final.downrangeMeters, final.lateralMeters))
                        context.fill(Path(ellipseIn: CGRect(x: finalPoint.x - 3, y: finalPoint.y - 3, width: 6, height: 6)), with: .color(.orange))
                    }
                }
            }
        }
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityLabel(mode == .map ? "Overhead dispersion path" : "Side flight height chart")
    }
}
