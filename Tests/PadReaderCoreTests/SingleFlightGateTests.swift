import Testing
import Foundation
@testable import PadReaderCore

@Suite
struct SingleFlightGateTests {

    // MARK: - Helpers

    enum Step: Equatable, Sendable {
        case begin, finish, reset
    }

    /// What one step is expected to produce: the returned value (`nil` for
    /// `reset`, which returns nothing) and the two flags afterwards.
    struct Expectation: Equatable, Sendable {
        var result: Bool?
        var isRunning: Bool
        var hasPendingRerun: Bool
    }

    static func apply(_ step: Step, to gate: inout SingleFlightGate) -> Expectation {
        let result: Bool?
        switch step {
        case .begin: result = gate.begin()
        case .finish: result = gate.finish()
        case .reset: gate.reset(); result = nil
        }
        return Expectation(result: result, isRunning: gate.isRunning, hasPendingRerun: gate.hasPendingRerun)
    }

    /// Brings a fresh gate into one of its four flag combinations.
    /// (idle + pending is only reachable in the original between two
    /// statements of the same synchronous block, so it cannot be built
    /// through the public API; the other three can.)
    static func gate(running: Bool, pending: Bool) -> SingleFlightGate {
        var gate = SingleFlightGate()
        if running {
            _ = gate.begin()
            if pending { _ = gate.begin() }
        }
        return gate
    }

    // MARK: - Table tests

    @Test("A new gate is idle with nothing pending")
    func initialState() {
        let gate = SingleFlightGate()
        #expect(!gate.isRunning)
        #expect(!gate.hasPendingRerun)
        #expect(gate == SingleFlightGate())
    }

    @Test("Every step from every reachable state")
    func transitionTable() {
        // (running, pending) before, step, expected result and flags after.
        let table: [(Bool, Bool, Step, Expectation)] = [
            // idle
            (false, false, .begin, Expectation(result: true, isRunning: true, hasPendingRerun: false)),
            (false, false, .finish, Expectation(result: false, isRunning: false, hasPendingRerun: false)),
            (false, false, .reset, Expectation(result: nil, isRunning: false, hasPendingRerun: false)),
            // running, nothing pending
            (true, false, .begin, Expectation(result: false, isRunning: true, hasPendingRerun: true)),
            (true, false, .finish, Expectation(result: false, isRunning: false, hasPendingRerun: false)),
            (true, false, .reset, Expectation(result: nil, isRunning: false, hasPendingRerun: false)),
            // running, follow-up pending
            (true, true, .begin, Expectation(result: false, isRunning: true, hasPendingRerun: true)),
            (true, true, .finish, Expectation(result: true, isRunning: false, hasPendingRerun: false)),
            (true, true, .reset, Expectation(result: nil, isRunning: false, hasPendingRerun: false)),
        ]
        for (running, pending, step, expected) in table {
            var gate = Self.gate(running: running, pending: pending)
            #expect(gate.isRunning == running)
            #expect(gate.hasPendingRerun == pending)
            let actual = Self.apply(step, to: &gate)
            #expect(actual == expected, "running=\(running) pending=\(pending) step=\(step)")
        }
    }

    @Test("A pass with no trigger during it asks for no follow-up")
    func quietPass() {
        var gate = SingleFlightGate()
        let outcome1 = gate.begin()
        #expect(outcome1)
        let outcome2 = gate.finish()
        #expect(!outcome2)
        #expect(gate == SingleFlightGate())
    }

    @Test("Any number of triggers during a pass cause exactly one follow-up")
    func triggersCoalesce() {
        for triggers in 1...50 {
            var gate = SingleFlightGate()
            let outcome3 = gate.begin()
            #expect(outcome3)
            for _ in 0..<triggers {
                let outcome4 = gate.begin()
                #expect(!outcome4)
                #expect(gate.isRunning)
                #expect(gate.hasPendingRerun)
            }
            // First pass ends: one follow-up is due, and the gate is idle
            // so that the follow-up's own begin() succeeds.
            let outcome5 = gate.finish()
            #expect(outcome5)
            #expect(!gate.isRunning)
            #expect(!gate.hasPendingRerun)
            let outcome6 = gate.begin()
            #expect(outcome6)
            // Follow-up ends with nothing new: no third pass.
            let outcome7 = gate.finish()
            #expect(!outcome7)
            #expect(gate == SingleFlightGate())
        }
    }

    @Test("Triggers during the follow-up earn one further follow-up")
    func chainedFollowUps() {
        var gate = SingleFlightGate()
        var passes = 0
        let outcome101 = gate.begin()
        #expect(outcome101); passes += 1
        for _ in 0..<5 {
            let outcome8 = gate.begin()
            #expect(!outcome8)
            let outcome9 = gate.begin()
            #expect(!outcome9)
            let outcome10 = gate.finish()
            #expect(outcome10)
            let outcome102 = gate.begin()
            #expect(outcome102); passes += 1
        }
        let outcome11 = gate.finish()
        #expect(!outcome11)
        #expect(passes == 6)
        #expect(gate == SingleFlightGate())
    }

    @Test("finish() on an idle gate is harmless and repeatable")
    func finishWhenIdle() {
        var gate = SingleFlightGate()
        let outcome12 = gate.finish()
        #expect(!outcome12)
        let outcome13 = gate.finish()
        #expect(!outcome13)
        #expect(gate == SingleFlightGate())
    }

    @Test("Reset mid-pass forgets the pending follow-up; the late finish asks for nothing")
    func resetMidPassThenFinish() {
        var gate = SingleFlightGate()
        let outcome14 = gate.begin()
        #expect(outcome14)
        let outcome15 = gate.begin()
        #expect(!outcome15)
        gate.reset()
        #expect(gate == SingleFlightGate())
        // The pass that was in flight ends after the reset.
        let outcome16 = gate.finish()
        #expect(!outcome16)
        #expect(gate == SingleFlightGate())
    }

    @Test("Reset mid-pass does not cancel: the next trigger is granted an overlapping pass")
    func resetMidPassAllowsOverlap() {
        var gate = SingleFlightGate()
        let outcome103 = gate.begin()
        #expect(outcome103)          // pass A
        gate.reset()
        let outcome104 = gate.begin()
        #expect(outcome104)          // pass B, while A is still in flight
        #expect(gate.isRunning)
        let outcome105 = gate.begin()
        #expect(!outcome105)         // trigger during B: noted
        #expect(gate.hasPendingRerun)
        // A ends first. It marks the gate idle and collects the follow-up
        // that was noted during B.
        let outcome17 = gate.finish()
        #expect(outcome17)
        #expect(!gate.isRunning)
        let outcome106 = gate.begin()
        #expect(outcome106)          // pass C, while B is still in flight
        // B ends: nothing pending, but the gate goes idle under C.
        let outcome18 = gate.finish()
        #expect(!outcome18)
        #expect(!gate.isRunning)
        // C ends.
        let outcome19 = gate.finish()
        #expect(!outcome19)
        #expect(gate == SingleFlightGate())
    }

    @Test("Reset on an idle gate changes nothing")
    func resetWhenIdle() {
        var gate = SingleFlightGate()
        gate.reset()
        #expect(gate == SingleFlightGate())
        let outcome20 = gate.begin()
        #expect(outcome20)
    }

    @Test("Equality follows both flags")
    func equality() {
        let idle = SingleFlightGate()
        let running = Self.gate(running: true, pending: false)
        let pending = Self.gate(running: true, pending: true)
        #expect(idle != running)
        #expect(running != pending)
        #expect(idle != pending)
        #expect(running == Self.gate(running: true, pending: false))
    }

    // MARK: - Differential test

    /// Faithful transcription of the original bookkeeping in
    /// Apps/iOS/OpenMDict-iOS/OpenMDict-iOS/Services/DictionaryService.swift.
    /// The `Task` is replaced by a count of passes in flight; the part of
    /// the task body after `await processRemoteChange()` is `passDidEnd()`.
    private struct Reference {
        // lines 101-102
        var isHandlingRemoteChange = false
        var remoteChangeRerunPending = false

        /// Passes started so far (each `Task { … }` at line 421).
        var passesStarted = 0

        // lines 415-430
        mutating func handleRemoteChange() {
            guard !isHandlingRemoteChange else {        // 416
                remoteChangeRerunPending = true         // 417
                return                                  // 418
            }
            isHandlingRemoteChange = true               // 420
            passesStarted += 1                          // 421: Task { await processRemoteChange() …
        }

        // lines 423-428, the task body after the await at line 422
        mutating func passDidEnd() {
            isHandlingRemoteChange = false              // 423
            if remoteChangeRerunPending {               // 424
                remoteChangeRerunPending = false        // 425
                handleRemoteChange()                    // 427
            }
        }

        // lines 226-227 (the only two lines of resetAllState that touch
        // this bookkeeping; no task is cancelled there)
        mutating func resetAllState() {
            isHandlingRemoteChange = false              // 226
            remoteChangeRerunPending = false            // 227
        }
    }

    /// The service as it is meant to be rewired on top of the gate.
    private struct Rewired {
        var gate = SingleFlightGate()
        var passesStarted = 0

        mutating func handleRemoteChange() {
            guard gate.begin() else { return }
            passesStarted += 1
        }

        mutating func passDidEnd() {
            if gate.finish() {
                handleRemoteChange()
            }
        }

        mutating func resetAllState() {
            gate.reset()
        }
    }

    /// Small deterministic generator (64-bit linear congruential).
    private struct Generator {
        var state: UInt64

        mutating func next(below bound: UInt64) -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return (state >> 33) % bound
        }
    }

    @Test("Matches the original bookkeeping over generated trigger / end / reset sequences")
    func differential() {
        var generator = Generator(state: 0x5EED_1234_ABCD_0001)
        var sequences = 0
        var steps = 0
        var overlapsSeen = 0
        var followUpsSeen = 0

        for sequence in 0..<400 {
            var reference = Reference()
            var rewired = Rewired()
            // Passes whose end has not been delivered yet. Derived from
            // the reference only, so the rewired side cannot steer the
            // schedule.
            var inFlight = 0
            // Resets are rare in some sequences and frequent in others.
            let resetWeight: UInt64 = sequence % 4 == 0 ? 3 : (sequence % 4 == 1 ? 0 : 1)
            let length = 5 + Int(generator.next(below: 60))

            for index in 0..<length {
                let startedBefore = reference.passesStarted
                let roll = generator.next(below: 10 + resetWeight)
                let step: Step
                if roll < 5 {
                    step = .begin
                } else if roll < 10 {
                    // A pass can only end if one is in flight.
                    step = inFlight > 0 ? .finish : .begin
                } else {
                    step = .reset
                }

                switch step {
                case .begin:
                    reference.handleRemoteChange()
                    rewired.handleRemoteChange()
                case .finish:
                    inFlight -= 1
                    reference.passDidEnd()
                    rewired.passDidEnd()
                    if reference.passesStarted > startedBefore { followUpsSeen += 1 }
                case .reset:
                    reference.resetAllState()
                    rewired.resetAllState()
                }
                inFlight += reference.passesStarted - startedBefore
                if inFlight > 1 { overlapsSeen += 1 }
                steps += 1

                let context: Comment = "sequence \(sequence) step \(index) \(step)"
                #expect(rewired.gate.isRunning == reference.isHandlingRemoteChange, context)
                #expect(rewired.gate.hasPendingRerun == reference.remoteChangeRerunPending, context)
                #expect(rewired.passesStarted == reference.passesStarted, context)
            }

            // Drain: deliver the end of every pass still in flight,
            // including follow-ups started while draining.
            while inFlight > 0 {
                let startedBefore = reference.passesStarted
                inFlight -= 1
                reference.passDidEnd()
                rewired.passDidEnd()
                inFlight += reference.passesStarted - startedBefore
                #expect(rewired.gate.isRunning == reference.isHandlingRemoteChange)
                #expect(rewired.gate.hasPendingRerun == reference.remoteChangeRerunPending)
                #expect(rewired.passesStarted == reference.passesStarted)
            }
            #expect(!rewired.gate.isRunning)
            #expect(!rewired.gate.hasPendingRerun)
            sequences += 1
        }

        // The generator must actually have exercised the interesting paths.
        #expect(sequences == 400)
        #expect(steps > 5_000)
        #expect(followUpsSeen > 100)
        #expect(overlapsSeen > 0)
    }

    @Test("Without resets passes never overlap and every burst of triggers gets one follow-up")
    func invariantsWithoutReset() {
        var generator = Generator(state: 0x0BAD_C0DE_0000_0042)
        for _ in 0..<200 {
            var rewired = Rewired()
            var inFlight = 0
            var triggeredSinceLastStart = false
            let length = 5 + Int(generator.next(below: 60))
            for _ in 0..<length {
                let startedBefore = rewired.passesStarted
                if inFlight > 0, generator.next(below: 2) == 0 {
                    inFlight -= 1
                    rewired.passDidEnd()
                    let started = rewired.passesStarted - startedBefore
                    #expect(started == (triggeredSinceLastStart ? 1 : 0))
                    inFlight += started
                    triggeredSinceLastStart = false
                } else {
                    let wasIdle = inFlight == 0
                    rewired.handleRemoteChange()
                    let started = rewired.passesStarted - startedBefore
                    #expect(started == (wasIdle ? 1 : 0))
                    inFlight += started
                    if !wasIdle { triggeredSinceLastStart = true }
                }
                #expect(inFlight <= 1)
                #expect(rewired.gate.isRunning == (inFlight == 1))
                #expect(rewired.gate.hasPendingRerun == triggeredSinceLastStart)
            }
        }
    }
}
