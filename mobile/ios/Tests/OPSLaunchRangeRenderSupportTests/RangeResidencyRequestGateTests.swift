// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import XCTest
@testable import OPSLaunchRangeRenderSupport

private final class LockedResidencyRequestHarness: @unchecked Sendable {
    private let lock = NSLock()
    private var gate = RangeResidencyRequestGate()
    private var committedTickets: [RangeResidencyRequestGate.Ticket] = []

    func begin() -> RangeResidencyRequestGate.Ticket {
        lock.lock()
        defer { lock.unlock() }
        return gate.begin()
    }

    func supersedeAndBegin() -> RangeResidencyRequestGate.Ticket {
        lock.lock()
        defer { lock.unlock() }
        gate.cancel()
        return gate.begin()
    }

    func shouldContinue(_ ticket: RangeResidencyRequestGate.Ticket) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return gate.shouldContinueWork(ticket, taskIsCancelled: false)
    }

    func commitIfCurrent(_ ticket: RangeResidencyRequestGate.Ticket) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard gate.isCurrent(ticket) else { return false }
        committedTickets.append(ticket)
        return true
    }

    var committedCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return committedTickets.count
    }
}

private final class FirstCheckBoundary: @unchecked Sendable {
    private let entered = DispatchSemaphore(value: 0)
    private let release = DispatchSemaphore(value: 0)

    func waitForFirstCheck() -> Bool {
        entered.wait(timeout: .now() + 5) == .success
    }

    func releaseFirstCheck() {
        release.signal()
    }

    func cancellationCheck(for ticket: RangeResidencyRequestGate.Ticket,
                           harness: LockedResidencyRequestHarness) throws {
        entered.signal()
        release.wait()
        guard harness.shouldContinue(ticket) else { throw CancellationError() }
    }
}

final class RangeResidencyRequestGateTests: XCTestCase {
    func testSupersededPlanningStopsAtAwaitBoundaryWhileReplacementProgresses() async throws {
        let context = Native29RangeSourceContext.fixture(scene: .privateCourseDrivingRange)
        let viewport = try RangeViewport(widthPoints: 852, heightPoints: 393, scale: 3)
        let target = try XCTUnwrap(context.sceneManifest.targets.first)
        let samples = try RangeCameraPathBuilder.samples(
            playback: nil,
            target: target,
            scene: context.sceneManifest,
            assets: context.visualManifest,
            camera: .tee,
            viewport: viewport)
        let planner = try RangeResidencyPlanner(assets: context.visualManifest)
        let request = RangeResidencyPlanningRequest(
            planner: planner,
            samples: samples,
            currentTimeSeconds: 0,
            profileID: "quality",
            residentResourceIDs: [],
            nowSeconds: 0)
        let harness = LockedResidencyRequestHarness()
        let staleTicket = harness.begin()
        let boundary = FirstCheckBoundary()

        let staleTask = Task {
            try await RangeResidencyPlanningWorker.planOffMain(request) {
                try boundary.cancellationCheck(for: staleTicket, harness: harness)
            }
        }
        defer { boundary.releaseFirstCheck() }
        XCTAssertTrue(boundary.waitForFirstCheck(), "stale worker did not reach its awaited cancellation boundary")

        let replacementTicket = harness.supersedeAndBegin()
        let replacementTask = Task {
            try await RangeResidencyPlanningWorker.planOffMain(request) {
                guard harness.shouldContinue(replacementTicket) else { throw CancellationError() }
            }
        }
        let replacementResult = try await replacementTask.value
        XCTAssertTrue(harness.commitIfCurrent(replacementTicket))

        boundary.releaseFirstCheck()
        do {
            _ = try await staleTask.value
            XCTFail("superseded planning must not return a candidate")
        } catch is CancellationError {
            // Expected: the gate is checked after the awaited boundary.
        } catch {
            XCTFail("unexpected stale planning error: \(error)")
        }

        XCTAssertTrue(replacementResult.decision.admittedThroughTimeSeconds.isFinite)
        XCTAssertEqual(harness.committedCount, 1)
    }

    func testPeriodicSubmissionsCoalesceWithoutChangingTheOwnedTicket() {
        var gate = RangeResidencyRequestGate()
        let owner = gate.begin()

        XCTAssertTrue(gate.isCurrent(owner))

        for _ in 0..<200 {
            XCTAssertTrue(gate.shouldCoalesce(.periodic))
        }

        XCTAssertTrue(gate.finish(owner))
        XCTAssertFalse(gate.isCurrent(owner))
    }

    func testRetiredLateResultCannotWriteCacheOrCurrentOwnerState() {
        var gate = RangeResidencyRequestGate()
        let staleOwner = gate.begin()
        gate.cancel()
        let currentOwner = gate.begin()
        var cache: [String: [RangeCameraSample]] = [:]
        let staleIdentity = RangeCameraSamplePreparationIdentity(
            cacheKey: "follow", contextLoadGeneration: 1,
            manifestGeneration: 2, trajectoryEpoch: 3, residencySerial: 4)
        let staleResult = RangeCameraSamplePreparationResult(identity: staleIdentity, samples: [])

        // Use the production post-await commit fence: identity equality alone
        // is insufficient after lifecycle retirement.
        XCTAssertFalse(RangeCameraSamplePreparationAdmission.commit(
            staleResult, into: &cache, key: "follow",
            currentIdentity: staleIdentity, gate: gate, ticket: staleOwner))
        XCTAssertNil(cache["follow"])

        let currentIdentity = RangeCameraSamplePreparationIdentity(
            cacheKey: "follow", contextLoadGeneration: 1,
            manifestGeneration: 2, trajectoryEpoch: 3, residencySerial: 5)
        let currentResult = RangeCameraSamplePreparationResult(identity: currentIdentity, samples: [])
        XCTAssertFalse(RangeCameraSamplePreparationAdmission.commit(
            staleResult, into: &cache, key: "follow",
            currentIdentity: currentIdentity, gate: gate, ticket: currentOwner),
                   "a changed current identity must reject the old result")
        XCTAssertNil(cache["follow"])

        let changedContextIdentity = RangeCameraSamplePreparationIdentity(
            cacheKey: "follow", contextLoadGeneration: 99,
            manifestGeneration: 2, trajectoryEpoch: 3, residencySerial: 5)
        XCTAssertFalse(RangeCameraSamplePreparationAdmission.commit(
            currentResult, into: &cache, key: "follow",
            currentIdentity: changedContextIdentity, gate: gate, ticket: currentOwner),
                   "a changed context generation must reject the result")

        let changedManifestIdentity = RangeCameraSamplePreparationIdentity(
            cacheKey: "follow", contextLoadGeneration: 1,
            manifestGeneration: 99, trajectoryEpoch: 3, residencySerial: 5)
        XCTAssertFalse(RangeCameraSamplePreparationAdmission.commit(
            currentResult, into: &cache, key: "follow",
            currentIdentity: changedManifestIdentity, gate: gate, ticket: currentOwner),
                   "a changed manifest generation must reject the result")

        let changedCacheIdentity = RangeCameraSamplePreparationIdentity(
            cacheKey: "different-camera", contextLoadGeneration: 1,
            manifestGeneration: 2, trajectoryEpoch: 3, residencySerial: 5)
        XCTAssertFalse(RangeCameraSamplePreparationAdmission.commit(
            currentResult, into: &cache, key: "follow",
            currentIdentity: changedCacheIdentity, gate: gate, ticket: currentOwner),
                   "a changed cache key must reject the result")

        XCTAssertTrue(RangeCameraSamplePreparationAdmission.commit(
            currentResult, into: &cache, key: "follow",
            currentIdentity: currentIdentity, gate: gate, ticket: currentOwner))
        XCTAssertNotNil(cache["follow"])
        XCTAssertTrue(gate.isCurrent(currentOwner))
    }

    func testExplicitSupersessionRetiresOldOwnerAndOldFinishCannotClearNewOwner() {
        var gate = RangeResidencyRequestGate()
        let oldOwner = gate.begin()

        gate.cancel()
        let newOwner = gate.begin()

        XCTAssertFalse(gate.finish(oldOwner))
        XCTAssertTrue(gate.finish(newOwner))
    }

    func testCurrentCompletionPermitsTheNextPeriodicRequest() {
        var gate = RangeResidencyRequestGate()
        let firstOwner = gate.begin()

        XCTAssertTrue(gate.finish(firstOwner))
        XCTAssertFalse(gate.shouldCoalesce(.periodic))

        let secondOwner = gate.begin()
        XCTAssertTrue(gate.shouldCoalesce(.periodic))
        XCTAssertTrue(gate.finish(secondOwner))
    }

    func testCancellationKeepsTicketIdentityMonotonic() {
        var gate = RangeResidencyRequestGate()
        let firstOwner = gate.begin()

        gate.cancel()
        let secondOwner = gate.begin()

        XCTAssertNotEqual(firstOwner, secondOwner)
        XCTAssertTrue(gate.finish(secondOwner))
    }

    func testStaleCompletionCannotClearReplacementOwner() {
        var gate = RangeResidencyRequestGate()
        let staleOwner = gate.begin()

        gate.cancel()
        let currentOwner = gate.begin()

        XCTAssertFalse(gate.finish(staleOwner))
        XCTAssertTrue(gate.shouldCoalesce(.periodic))
        XCTAssertTrue(gate.finish(currentOwner))
        XCTAssertFalse(gate.shouldCoalesce(.periodic))
    }

    func testFailedExplicitPreparationRetiresGateAndLeaseBeforeLateOldCompletion() {
        var gate = RangeResidencyRequestGate()
        var lease = Native29TrajectoryLeaseState()

        let oldOwner = gate.begin()
        let oldLease = lease.beginResidencyRequest()

        // This is the synchronous explicit-supersession boundary. Preparation
        // may fail after this point, but old async work must already be stale.
        gate.cancel()
        let replacementLease = lease.beginResidencyRequest()

        XCTAssertFalse(lease.accepts(oldLease))
        XCTAssertTrue(lease.accepts(replacementLease))
        XCTAssertFalse(gate.finish(oldOwner))
        XCTAssertFalse(gate.shouldCoalesce(.periodic))
    }

    func testTaskCompletionDoesNotReleaseOwnershipBeforeTheMatchingRenderAck() {
        var gate = RangeResidencyRequestGate()
        let owner = gate.begin()

        XCTAssertTrue(gate.markAwaitingPresentation(owner, generation: 12, attempt: 4))
        XCTAssertFalse(gate.finish(owner), "task completion must retain the handoff owner")
        XCTAssertTrue(gate.shouldCoalesce(.periodic))
        XCTAssertFalse(gate.completePresentation(owner, generation: 12, attempt: 3))
        XCTAssertTrue(gate.shouldCoalesce(.periodic))
        XCTAssertTrue(gate.completePresentation(owner, generation: 12, attempt: 4))
        XCTAssertFalse(gate.shouldCoalesce(.periodic))
    }

    func testStaleHandoffCannotReleaseExplicitReplacement() {
        var gate = RangeResidencyRequestGate()
        let oldOwner = gate.begin()
        XCTAssertTrue(gate.markAwaitingPresentation(oldOwner, generation: 21, attempt: 7))
        XCTAssertFalse(gate.finish(oldOwner))

        gate.cancel()
        let newOwner = gate.begin()
        XCTAssertTrue(gate.markAwaitingPresentation(newOwner, generation: 22, attempt: 8))
        XCTAssertFalse(gate.completePresentation(oldOwner, generation: 21, attempt: 7))
        XCTAssertTrue(gate.shouldCoalesce(.periodic))
        XCTAssertTrue(gate.completePresentation(newOwner, generation: 22, attempt: 8))
    }

    func testMatchingFailureReleasesHandoffForTheNextPeriodicRequest() {
        var gate = RangeResidencyRequestGate()
        let owner = gate.begin()
        XCTAssertTrue(gate.markAwaitingPresentation(owner, generation: 31, attempt: 9))
        XCTAssertFalse(gate.finish(owner))

        XCTAssertTrue(gate.completePresentation(owner, generation: 31, attempt: 9))
        XCTAssertFalse(gate.shouldCoalesce(.periodic))
        let retry = gate.begin()
        XCTAssertTrue(gate.shouldCoalesce(.periodic))
        XCTAssertTrue(gate.finish(retry))
    }

    func testExplicitTriggerNeverCoalesces() {
        var gate = RangeResidencyRequestGate()
        XCTAssertFalse(gate.shouldCoalesce(.explicit))

        let owner = gate.begin()
        XCTAssertFalse(gate.shouldCoalesce(.explicit))
        XCTAssertTrue(gate.finish(owner))
    }

    func testCancelledOrSupersededTicketStopsBoundedPreparationWork() {
        var gate = RangeResidencyRequestGate()
        let staleOwner = gate.begin()

        XCTAssertTrue(gate.shouldContinueWork(staleOwner, taskIsCancelled: false))

        gate.cancel()
        XCTAssertFalse(gate.shouldContinueWork(staleOwner, taskIsCancelled: false))

        let currentOwner = gate.begin()
        XCTAssertFalse(gate.shouldContinueWork(currentOwner, taskIsCancelled: true))
        XCTAssertTrue(gate.shouldContinueWork(currentOwner, taskIsCancelled: false))
    }
}
