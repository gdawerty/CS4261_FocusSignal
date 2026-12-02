import XCTest
@testable import FocusSignalCore

final class SessionTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let apps = [SelectedApp(id: "video", tokenData: Data([1])), SelectedApp(id: "feed", tokenData: Data([2]))]

    func testEnrollmentCachePersistsPerAccountAndRejectsInvalidIdentity() throws {
        let firstOwner = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
        let secondOwner = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
        let first = StudyEnrollment(ownerID: firstOwner, participantCode: "P-" + String(repeating: "a", count: 32),
                                    condition: .everyOpen, enrolledAt: now)
        let second = StudyEnrollment(ownerID: secondOwner, participantCode: "P-" + String(repeating: "b", count: 32),
                                     condition: .behaviorTriggered, enrolledAt: now)
        var cache = StudyEnrollmentCache()
        cache.store(first)
        cache.store(second)
        XCTAssertEqual(cache.verifiedEnrollment(for: firstOwner), first)
        XCTAssertEqual(cache.verifiedEnrollment(for: secondOwner), second)
        XCTAssertNil(cache.verifiedEnrollment(for: UUID()))

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let restored = try decoder.decode(StudyEnrollmentCache.self, from: encoder.encode(cache))
        XCTAssertEqual(restored.verifiedEnrollment(for: firstOwner), first)
        XCTAssertEqual(restored.verifiedEnrollment(for: secondOwner), second)

        var invalidCache = StudyEnrollmentCache()
        invalidCache.store(StudyEnrollment(ownerID: firstOwner, participantCode: "P01",
                                           condition: .everyOpen, enrolledAt: now))
        XCTAssertNil(invalidCache.verifiedEnrollment(for: firstOwner))
        cache.remove(ownerID: firstOwner)
        XCTAssertNil(cache.verifiedEnrollment(for: firstOwner))
        XCTAssertEqual(cache.verifiedEnrollment(for: secondOwner), second)
    }

    func testLocalSimulatedSessionsCanExerciseBothConditions() throws {
        var everyOpen = SessionDatabase()
        try everyOpen.start(title: "Local test", mode: .simulated, configuration: .init(),
                            experimentCondition: .everyOpen, apps: apps, at: now)
        let everyID = try XCTUnwrap(everyOpen.activeSession?.id)
        XCTAssertEqual(everyOpen.activeSession?.experimentCondition, .everyOpen)
        XCTAssertNotNil(everyOpen.simulateAttempt(sessionID: everyID, appID: "video", at: now))

        var behavior = SessionDatabase()
        try behavior.start(title: "Local test", mode: .simulated, configuration: .init(),
                           experimentCondition: .behaviorTriggered, apps: apps, at: now)
        let behaviorID = try XCTUnwrap(behavior.activeSession?.id)
        XCTAssertEqual(behavior.activeSession?.experimentCondition, .behaviorTriggered)
        XCTAssertNil(behavior.simulateAttempt(sessionID: behaviorID, appID: "video", at: now))
        XCTAssertNil(behavior.simulateAttempt(sessionID: behaviorID, appID: "feed", at: now.addingTimeInterval(1)))
        XCTAssertNotNil(behavior.simulateAttempt(sessionID: behaviorID, appID: "video", at: now.addingTimeInterval(2)))
    }

    func makeSession(mode: TriggerMode = .simulated, config: SessionConfiguration = .init()) throws -> SessionDatabase {
        var state = SessionDatabase()
        try state.start(title: "Studying", mode: mode, configuration: config, apps: apps, at: now)
        return state
    }

    func testThreeSelectedAttemptsTriggerAndProductiveAppsAreIgnored() throws {
        var state = try makeSession()
        let id = try XCTUnwrap(state.activeSession?.id)
        XCTAssertNil(state.simulateAttempt(sessionID: id, appID: "docs", at: now))
        XCTAssertNil(state.simulateAttempt(sessionID: id, appID: "video", at: now))
        XCTAssertNil(state.simulateAttempt(sessionID: id, appID: "chatgpt", at: now.addingTimeInterval(1)))
        XCTAssertNil(state.simulateAttempt(sessionID: id, appID: "feed", at: now.addingTimeInterval(2)))
        let trigger = state.simulateAttempt(sessionID: id, appID: "video", at: now.addingTimeInterval(3))
        XCTAssertEqual(trigger?.attemptCount, 3)
        XCTAssertEqual(trigger?.kind, .repeatedAttempts)
        XCTAssertNil(state.simulateAttempt(sessionID: id, appID: "feed", at: now.addingTimeInterval(4)))
        XCTAssertEqual(state.activeSession?.triggers.count, 1)
    }

    func testWindowBoundaryAndOldAttemptsExpire() throws {
        var state = try makeSession()
        let id = try XCTUnwrap(state.activeSession?.id)
        _ = state.simulateAttempt(sessionID: id, appID: "video", at: now)
        _ = state.simulateAttempt(sessionID: id, appID: "video", at: now.addingTimeInterval(1))
        XCTAssertNil(state.simulateAttempt(sessionID: id, appID: "video", at: now.addingTimeInterval(301.01)))
        XCTAssertEqual(state.activeSession?.attemptTimes.count, 1)
        _ = state.simulateAttempt(sessionID: id, appID: "video", at: now.addingTimeInterval(400))
        XCTAssertNotNil(state.simulateAttempt(sessionID: id, appID: "video", at: now.addingTimeInterval(601.01)))
    }

    func testBehaviorTriggeredCountsSelectedAliasesAndContinueDoesNotExemptForSession() throws {
        var state = SessionDatabase()
        try state.start(title: "Studying", mode: .shortcuts, configuration: .init(),
                        experimentCondition: .behaviorTriggered,
                        apps: [SelectedApp(id: "video"), SelectedApp(id: "feed"), SelectedApp(id: "forum")], at: now)
        let id = try XCTUnwrap(state.activeSession?.id)
        XCTAssertNil(state.simulateAttempt(sessionID: id, appID: "video", at: now))
        XCTAssertNil(state.recordShortcutAttempt(sessionID: id, appID: "productive", at: now))
        XCTAssertNil(state.recordShortcutAttempt(sessionID: id, appID: "video", at: now))
        XCTAssertNil(state.recordShortcutAttempt(sessionID: id, appID: "feed", at: now.addingTimeInterval(30)))
        let trigger = try XCTUnwrap(state.recordShortcutAttempt(sessionID: id, appID: "forum", at: now.addingTimeInterval(60)))
        XCTAssertEqual(trigger.attemptCount, 3)
        XCTAssertEqual(trigger.appID, "forum")

        XCTAssertTrue(state.reportIntent(sessionID: id, triggerID: trigger.id,
                                          intent: .intentional, at: now.addingTimeInterval(60.5)))
        XCTAssertTrue(state.decide(sessionID: id, appID: "forum", triggerID: trigger.id,
                                   decision: .continue, at: now.addingTimeInterval(61),
                                   continueReason: .takingBreak))
        XCTAssertNil(state.recordShortcutAttempt(sessionID: id, appID: "forum", at: now.addingTimeInterval(62)))
        XCTAssertTrue(state.activeSession?.allowedAppIDs.isEmpty == true)
        XCTAssertNil(state.recordShortcutAttempt(sessionID: id, appID: "video", at: now.addingTimeInterval(122)))
        XCTAssertNil(state.recordShortcutAttempt(sessionID: id, appID: "feed", at: now.addingTimeInterval(123)))
        XCTAssertNotNil(state.recordShortcutAttempt(sessionID: id, appID: "video", at: now.addingTimeInterval(124)))
    }

    func testExperimentConditionsIntentMetricsAndContinueForThisOpenOnly() throws {
        var everyOpen = SessionDatabase()
        try everyOpen.start(title: "Study", mode: .shortcuts,
                            configuration: .init(attemptThreshold: 10, windowSeconds: 60, cooldownSeconds: 0),
                            experimentCondition: .everyOpen, participantCode: " P01 ",
                            apps: [SelectedApp(id: "feed")], at: now)
        let sessionID = try XCTUnwrap(everyOpen.activeSession?.id)
        XCTAssertEqual(everyOpen.activeSession?.experimentCondition, .everyOpen)
        XCTAssertEqual(everyOpen.activeSession?.participantCode, "P01")
        XCTAssertEqual(everyOpen.activeSession?.configuration.attemptThreshold, 1)
        XCTAssertEqual(everyOpen.activeSession?.configuration.windowSeconds, 300)
        XCTAssertEqual(everyOpen.activeSession?.configuration.cooldownSeconds, 60)

        let first = try XCTUnwrap(everyOpen.recordShortcutOpen(appID: "feed", at: now))
        XCTAssertFalse(everyOpen.decide(sessionID: sessionID, appID: "feed", triggerID: first.id,
                                        decision: .goBack, at: now.addingTimeInterval(0.5)))
        XCTAssertTrue(everyOpen.reportIntent(sessionID: sessionID, triggerID: first.id,
                                             intent: .distracting, at: now.addingTimeInterval(0.5)))
        XCTAssertFalse(everyOpen.reportIntent(sessionID: sessionID, triggerID: first.id,
                                              intent: .intentional, at: now.addingTimeInterval(0.6)))
        XCTAssertFalse(everyOpen.decide(sessionID: sessionID, appID: "feed", triggerID: first.id,
                                        decision: .continue, at: now.addingTimeInterval(0.7)))
        XCTAssertTrue(everyOpen.decide(sessionID: sessionID, appID: "feed", triggerID: first.id,
                                       decision: .goBack, at: now.addingTimeInterval(1)))

        let second = try XCTUnwrap(everyOpen.recordShortcutOpen(appID: "feed", at: now.addingTimeInterval(62)))
        XCTAssertTrue(everyOpen.reportIntent(sessionID: sessionID, triggerID: second.id,
                                             intent: .intentional, at: now.addingTimeInterval(62.5)))
        XCTAssertFalse(everyOpen.decide(sessionID: sessionID, appID: "feed", triggerID: second.id,
                                        decision: .continue, at: now.addingTimeInterval(62.8)))
        XCTAssertTrue(everyOpen.decide(sessionID: sessionID, appID: "feed", triggerID: second.id,
                                       decision: .continue, at: now.addingTimeInterval(63),
                                       continueReason: .takingBreak))
        XCTAssertTrue(everyOpen.activeSession?.allowedAppIDs.isEmpty == true)

        let third = try XCTUnwrap(everyOpen.recordShortcutOpen(appID: "feed", at: now.addingTimeInterval(124)))
        XCTAssertTrue(everyOpen.reportIntent(sessionID: sessionID, triggerID: third.id,
                                             intent: .unsure, at: now.addingTimeInterval(124.5)))
        XCTAssertTrue(everyOpen.decide(sessionID: sessionID, appID: "feed", triggerID: third.id,
                                       decision: .goBack, at: now.addingTimeInterval(125)))
        everyOpen.end(sessionID: sessionID, at: now.addingTimeInterval(200))

        let metrics = SessionMetrics(session: try XCTUnwrap(everyOpen.sessions.first))
        XCTAssertEqual(metrics.distractingInterventionCount, 1)
        XCTAssertEqual(metrics.intentionalInterventionCount, 1)
        XCTAssertEqual(metrics.unsureInterventionCount, 1)
        XCTAssertEqual(metrics.unansweredIntentCount, 0)
        XCTAssertEqual(metrics.falsePositiveRate ?? -1, 0.5, accuracy: 0.0001)
        XCTAssertEqual(metrics.goBackFraction ?? -1, 2.0 / 3.0, accuracy: 0.0001)
        XCTAssertEqual(metrics.reopenedAfterGoBackCount, 1)
        XCTAssertEqual(metrics.incompleteFollowUpCount, 1)
        XCTAssertEqual(metrics.reopenRate, 1)
        XCTAssertEqual(metrics.sessionDurationSeconds, 200)

        var behaviorTriggered = SessionDatabase()
        try behaviorTriggered.start(title: "Study", mode: .shortcuts, configuration: .init(),
                                    experimentCondition: .behaviorTriggered,
                                    apps: [SelectedApp(id: "feed")], at: now)
        XCTAssertEqual(behaviorTriggered.activeSession?.configuration.attemptThreshold, 3)
        XCTAssertEqual(behaviorTriggered.activeSession?.configuration.windowSeconds, 300)
        let behaviorSessionID = try XCTUnwrap(behaviorTriggered.activeSession?.id)
        XCTAssertNil(behaviorTriggered.recordShortcutOpen(appID: "feed", at: now))
        XCTAssertNil(behaviorTriggered.recordShortcutOpen(appID: "feed", at: now.addingTimeInterval(1)))
        XCTAssertNotNil(behaviorTriggered.recordShortcutOpen(appID: "feed", at: now.addingTimeInterval(2)))
        XCTAssertEqual(behaviorTriggered.activeSession?.id, behaviorSessionID)
    }

    func testReportedShortcutOpenCountersSeparateThresholdTriggerAndCooldown() throws {
        var state = SessionDatabase()
        try state.start(title: "Study", mode: .shortcuts, configuration: .init(),
                        experimentCondition: .behaviorTriggered, participantCode: "P-test",
                        apps: [SelectedApp(id: "feed")], at: now)
        let sessionID = try XCTUnwrap(state.activeSession?.id)

        XCTAssertNil(state.recordShortcutOpen(appID: "not-selected", at: now))
        XCTAssertNil(state.recordShortcutOpen(appID: "feed", at: now))
        XCTAssertNil(state.recordShortcutOpen(appID: "feed", at: now.addingTimeInterval(1)))
        let trigger = try XCTUnwrap(state.recordShortcutOpen(appID: "feed", at: now.addingTimeInterval(2)))
        XCTAssertNil(state.recordShortcutOpen(appID: "feed", at: now.addingTimeInterval(3))) // pending intervention

        XCTAssertTrue(state.reportIntent(sessionID: sessionID, triggerID: trigger.id,
                                         intent: .distracting, at: now.addingTimeInterval(3.5)))
        XCTAssertTrue(state.decide(sessionID: sessionID, appID: "feed", triggerID: trigger.id,
                                   decision: .goBack, at: now.addingTimeInterval(4)))
        XCTAssertNil(state.recordShortcutOpen(appID: "feed", at: now.addingTimeInterval(5))) // cooldown

        let session = try XCTUnwrap(state.sessions.first)
        XCTAssertEqual(session.reportedAppOpenings, 5)
        XCTAssertEqual(session.interventionOpenings, 1)
        XCTAssertEqual(session.belowThresholdOpenings, 2)
        XCTAssertEqual(session.suppressedOpenings, 2)
        XCTAssertEqual(session.reportedAppOpenings,
                       (session.interventionOpenings ?? 0) + (session.belowThresholdOpenings ?? 0) + (session.suppressedOpenings ?? 0))
        XCTAssertEqual(SessionMetrics(session: session).interventionsPerReportedOpening, 0.2)
        XCTAssertNil(SessionMetrics(session: session).interventionsPerHour, "Active sessions have no completed duration")
    }

    func testSimulatedAndLegacyShortcutSessionsDoNotInventOpeningMeasurement() throws {
        var simulated = SessionDatabase()
        try simulated.start(title: "Demo", mode: .simulated, configuration: .init(),
                           experimentCondition: .everyOpen, participantCode: "P-demo",
                           apps: [SelectedApp(id: "feed")], at: now)
        let simulatedID = try XCTUnwrap(simulated.activeSession?.id)
        _ = simulated.simulateAttempt(sessionID: simulatedID, appID: "feed", at: now)
        XCTAssertNil(simulated.activeSession?.reportedAppOpenings)

        var legacy = SessionDatabase()
        try legacy.start(title: "Older session", mode: .shortcuts, configuration: .init(),
                         experimentCondition: .everyOpen, apps: [SelectedApp(id: "feed")], at: now)
        _ = legacy.recordShortcutOpen(appID: "feed", at: now)
        XCTAssertNil(legacy.activeSession?.reportedAppOpenings)
        XCTAssertNil(legacy.activeSession?.interventionOpenings)
    }

    func testOpeningCountersPersistAndOldPayloadsDecodeAsUnknown() throws {
        var state = SessionDatabase()
        try state.start(title: "Study", mode: .shortcuts, configuration: .init(),
                        experimentCondition: .everyOpen, participantCode: "P-test",
                        apps: [SelectedApp(id: "feed")], at: now)
        let storeURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try LocalStore(directory: storeURL)
        try store.transaction { stored in stored = state }
        XCTAssertEqual(try store.read().activeSession?.reportedAppOpenings, 0)

        let encoder = JSONEncoder()
        var oldPayload = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(state)) as? [String: Any])
        var sessions = try XCTUnwrap(oldPayload["sessions"] as? [[String: Any]])
        for key in ["reportedAppOpenings", "interventionOpenings", "belowThresholdOpenings", "suppressedOpenings"] {
            sessions[0].removeValue(forKey: key)
        }
        oldPayload["sessions"] = sessions
        let oldData = try JSONSerialization.data(withJSONObject: oldPayload)
        let decoded = try JSONDecoder().decode(SessionDatabase.self, from: oldData)
        XCTAssertNil(decoded.activeSession?.reportedAppOpenings)
        XCTAssertNil(decoded.activeSession?.interventionOpenings)
    }

    func testShortcutBackgroundEventIsNoOpWithoutActiveShortcutSession() throws {
        var state = SessionDatabase()
        XCTAssertNil(state.recordShortcutOpen(appID: "feed", returnURL: "instagram://app", at: now))
        XCTAssertNil(state.activeSession)

        try state.start(title: "Not a Shortcut session", mode: .simulated, configuration: .init(),
                        apps: [SelectedApp(id: "feed")], at: now)
        XCTAssertNil(state.recordShortcutOpen(appID: "feed", returnURL: "instagram://app",
                                              at: now.addingTimeInterval(1)))
    }

    func testShortcutGoBackResetsAllAliasesThenCooldownAllowsNormalCounting() throws {
        var state = SessionDatabase()
        let configuration = SessionConfiguration(attemptThreshold: 3, windowSeconds: 300, cooldownSeconds: 60)
        try state.start(title: "Studying", mode: .shortcuts, configuration: configuration,
                        experimentCondition: .behaviorTriggered,
                        apps: [SelectedApp(id: "feed"), SelectedApp(id: "video")], at: now)
        let id = try XCTUnwrap(state.activeSession?.id)

        XCTAssertNil(state.recordShortcutOpen(appID: "feed", at: now))
        XCTAssertNil(state.recordShortcutOpen(appID: "video", at: now.addingTimeInterval(1)))
        let firstTrigger = try XCTUnwrap(state.recordShortcutOpen(appID: "feed", at: now.addingTimeInterval(2)))
        XCTAssertTrue(state.reportIntent(sessionID: id, triggerID: firstTrigger.id,
                                          intent: .distracting, at: now.addingTimeInterval(2.5)))
        XCTAssertTrue(state.decide(sessionID: id, appID: "feed", triggerID: firstTrigger.id,
                                   decision: .goBack, at: now.addingTimeInterval(3)))
        XCTAssertTrue(state.activeSession?.attemptTimes.isEmpty == true)

        for seconds in [4.0, 30, 62.9] {
            XCTAssertNil(state.recordShortcutOpen(appID: "video", at: now.addingTimeInterval(seconds)))
            XCTAssertTrue(state.activeSession?.attemptTimes.isEmpty == true)
        }
        XCTAssertNil(state.recordShortcutOpen(appID: "feed", at: now.addingTimeInterval(63)))
        XCTAssertEqual(state.activeSession?.attemptTimes.count, 1)
        XCTAssertNil(state.recordShortcutOpen(appID: "video", at: now.addingTimeInterval(64)))
        let secondTrigger = try XCTUnwrap(state.recordShortcutOpen(appID: "feed", at: now.addingTimeInterval(65)))
        XCTAssertEqual(secondTrigger.attemptCount, 3)
        XCTAssertEqual(state.activeSession?.triggers.count, 2)
    }

    func testShortcutGoBackTracksFirstSelectedAppReopenDuringCooldown() throws {
        var state = SessionDatabase()
        try state.start(title: "Studying", mode: .shortcuts,
                        configuration: .init(), experimentCondition: .everyOpen,
                        apps: [SelectedApp(id: "feed"), SelectedApp(id: "video")], at: now)
        let id = try XCTUnwrap(state.activeSession?.id)
        let trigger = try XCTUnwrap(state.recordShortcutOpen(appID: "feed", at: now))
        XCTAssertTrue(state.reportIntent(sessionID: id, triggerID: trigger.id,
                                          intent: .distracting, at: now.addingTimeInterval(0.5)))
        XCTAssertTrue(state.decide(sessionID: id, appID: "feed", triggerID: trigger.id,
                                   decision: .goBack, at: now.addingTimeInterval(1)))

        let goBack = try XCTUnwrap(state.activeSession?.decisions.first)
        XCTAssertEqual(goBack.reopenObservationEndsAt,
                       now.addingTimeInterval(1 + ReopenObservation.windowSeconds))
        // This event is suppressed as a new trigger by cooldown, but is still outcome evidence.
        XCTAssertNil(state.recordShortcutOpen(appID: "video", at: now.addingTimeInterval(30)))
        XCTAssertEqual(state.activeSession?.decisions.first?.reopenedAt, now.addingTimeInterval(30))
        XCTAssertEqual(state.activeSession?.triggers.count, 1)
        XCTAssertTrue(state.activeSession?.attemptTimes.isEmpty == true)

        let restored = try JSONDecoder().decode(SessionDatabase.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(restored.activeSession?.decisions.first?.reopenedAt, now.addingTimeInterval(30))
        state.end(sessionID: id, at: now.addingTimeInterval(181))
        let metrics = SessionMetrics(session: try XCTUnwrap(state.sessions.first))
        XCTAssertEqual(metrics.trackedGoBackCount, 1)
        XCTAssertEqual(metrics.reopenedAfterGoBackCount, 1)
        XCTAssertEqual(metrics.noReopenObservedCount, 0)
        XCTAssertEqual(metrics.incompleteFollowUpCount, 0)
    }

    func testShortcutGoBackFollowUpDistinguishesNoReopenFromIncompleteAndIgnoresLateOpen() throws {
        func stateAfterGoBack() throws -> (SessionDatabase, UUID) {
            var state = SessionDatabase()
            try state.start(title: "Studying", mode: .shortcuts,
                            configuration: .init(), experimentCondition: .everyOpen,
                            apps: [SelectedApp(id: "feed")], at: now)
            let id = try XCTUnwrap(state.activeSession?.id)
            let trigger = try XCTUnwrap(state.recordShortcutOpen(appID: "feed", at: now))
            XCTAssertTrue(state.reportIntent(sessionID: id, triggerID: trigger.id,
                                              intent: .distracting, at: now.addingTimeInterval(0.5)))
            XCTAssertTrue(state.decide(sessionID: id, appID: "feed", triggerID: trigger.id,
                                       decision: .goBack, at: now.addingTimeInterval(1)))
            return (state, id)
        }

        var completed = try stateAfterGoBack()
        completed.0.end(sessionID: completed.1, at: now.addingTimeInterval(181))
        var metrics = SessionMetrics(session: try XCTUnwrap(completed.0.sessions.first))
        XCTAssertEqual(metrics.noReopenObservedCount, 1)
        XCTAssertEqual(metrics.incompleteFollowUpCount, 0)

        var incomplete = try stateAfterGoBack()
        incomplete.0.end(sessionID: incomplete.1, at: now.addingTimeInterval(60))
        // Even when viewed later, observation ceased when the session ended.
        metrics = SessionMetrics(session: try XCTUnwrap(incomplete.0.sessions.first),
                                 asOf: now.addingTimeInterval(600))
        XCTAssertEqual(metrics.noReopenObservedCount, 0)
        XCTAssertEqual(metrics.incompleteFollowUpCount, 1)

        var late = try stateAfterGoBack()
        XCTAssertNotNil(late.0.recordShortcutOpen(appID: "feed", at: now.addingTimeInterval(182)))
        late.0.end(sessionID: late.1, at: now.addingTimeInterval(183))
        metrics = SessionMetrics(session: try XCTUnwrap(late.0.sessions.first))
        XCTAssertEqual(metrics.reopenedAfterGoBackCount, 0)
        XCTAssertEqual(metrics.noReopenObservedCount, 1)
    }

    func testShortcutContinueClearsReturnURLAndDoesNotExemptFutureOpen() throws {
        var state = SessionDatabase()
        try state.start(title: "Studying", mode: .shortcuts,
                        configuration: .init(), experimentCondition: .everyOpen,
                        apps: [SelectedApp(id: "feed"), SelectedApp(id: "video")], at: now)
        let id = try XCTUnwrap(state.activeSession?.id)
        let trigger = try XCTUnwrap(state.recordShortcutOpen(appID: "feed", returnURL: "instagram://app", at: now))
        XCTAssertEqual(trigger.returnURL, "instagram://app")

        XCTAssertTrue(state.reportIntent(sessionID: id, triggerID: trigger.id,
                                          intent: .distracting, at: now.addingTimeInterval(0.5)))
        XCTAssertTrue(state.decide(sessionID: id, appID: "feed", triggerID: trigger.id,
                                   decision: .continue, at: now.addingTimeInterval(1),
                                   continueReason: .takingBreak))
        XCTAssertNil(state.activeSession?.triggers.first?.returnURL)
        XCTAssertNil(state.recordShortcutOpen(appID: "feed", returnURL: "instagram://app",
                                              at: now.addingTimeInterval(2)))
        XCTAssertFalse(state.activeSession!.allowedAppIDs.contains("feed"))
        XCTAssertNotNil(state.recordShortcutOpen(appID: "video", at: now.addingTimeInterval(62)))
    }

    func testExpiredShortcutSessionDoesNotReturnAnIntervention() throws {
        var state = SessionDatabase()
        let session = try state.start(title: "Short session", mode: .shortcuts,
                                      configuration: .init(durationMinutes: 15),
                                      experimentCondition: .everyOpen,
                                      apps: [SelectedApp(id: "feed")], at: now)
        XCTAssertNil(state.recordShortcutOpen(appID: "feed", at: session.scheduledEnd))
        XCTAssertNil(state.activeSession)
        XCTAssertTrue(state.sessions[0].triggers.isEmpty)
    }

    func testCooldownAndDoubleDecision() throws {
        var state = try makeSession()
        let id = try XCTUnwrap(state.activeSession?.id)
        let trigger = try XCTUnwrap(state.simulateAttempt(sessionID: id, appID: "video", at: now, force: true))
        XCTAssertTrue(state.decide(sessionID: id, appID: "video", triggerID: trigger.id, decision: .goBack, at: now))
        XCTAssertFalse(state.decide(sessionID: id, appID: "video", triggerID: trigger.id, decision: .continue, at: now))
        for seconds in [1.0, 2, 59.9] {
            XCTAssertNil(state.simulateAttempt(sessionID: id, appID: "video", at: now.addingTimeInterval(seconds)))
        }
        XCTAssertEqual(state.activeSession?.attemptTimes.count, 0)
        for seconds in [60.0, 61] {
            XCTAssertNil(state.simulateAttempt(sessionID: id, appID: "video", at: now.addingTimeInterval(seconds)))
        }
        XCTAssertNotNil(state.simulateAttempt(sessionID: id, appID: "video", at: now.addingTimeInterval(62)))
        XCTAssertEqual(state.activeSession?.decisions.count, 1)
    }

    func testContinueExemptsOnlyChosenAppAndDoesNotLeakToNextSession() throws {
        var state = try makeSession(mode: .deviceActivity)
        let id = try XCTUnwrap(state.activeSession?.id)
        XCTAssertTrue(state.activeSession!.shieldedAppIDs(at: now).isEmpty)
        XCTAssertTrue(state.reachUsageThreshold(sessionID: id, at: now.addingTimeInterval(60)))
        let trigger = try XCTUnwrap(state.activeSession?.triggers.first)
        XCTAssertEqual(state.activeSession!.shieldedAppIDs(at: now.addingTimeInterval(60)), ["video", "feed"])
        XCTAssertTrue(state.decide(sessionID: id, appID: "video", triggerID: trigger.id, decision: .continue, at: now.addingTimeInterval(61)))
        XCTAssertEqual(state.activeSession!.shieldedAppIDs(at: now.addingTimeInterval(62)), ["feed"])
        XCTAssertTrue(state.decide(sessionID: id, appID: "feed", triggerID: trigger.id, decision: .goBack, at: now.addingTimeInterval(63)))
        XCTAssertEqual(state.activeSession!.shieldedAppIDs(at: now.addingTimeInterval(64)), ["feed"])
        state.end(sessionID: id, at: now.addingTimeInterval(65))
        XCTAssertTrue(state.sessions[0].apps.allSatisfy { $0.tokenData == nil })
        XCTAssertTrue(state.sessions[0].shieldedAppIDs(at: now.addingTimeInterval(66)).isEmpty)
        let next = try state.start(title: "Next", mode: .deviceActivity, configuration: .init(), apps: apps, at: now.addingTimeInterval(70))
        XCTAssertTrue(next.allowedAppIDs.isEmpty)
        XCTAssertFalse(state.reachUsageThreshold(sessionID: id, at: now.addingTimeInterval(71)))
        XCTAssertTrue(state.reachUsageThreshold(sessionID: next.id, at: now.addingTimeInterval(130)))
        XCTAssertEqual(state.activeSession!.shieldedAppIDs(at: now.addingTimeInterval(130)), ["video", "feed"])
    }

    func testDuplicateThresholdAndUnknownAppDecisionAreIgnored() throws {
        var state = try makeSession(mode: .deviceActivity)
        let id = try XCTUnwrap(state.activeSession?.id)
        XCTAssertTrue(state.reachUsageThreshold(sessionID: id, at: now))
        XCTAssertFalse(state.reachUsageThreshold(sessionID: id, at: now))
        let trigger = try XCTUnwrap(state.activeSession?.triggers.first)
        XCTAssertFalse(state.decide(sessionID: id, appID: "docs", triggerID: trigger.id, decision: .continue, at: now))
        let request = UUID()
        XCTAssertTrue(state.decide(sessionID: id, appID: "video", triggerID: trigger.id, decision: .goBack, at: now, requestID: request))
        XCTAssertFalse(state.decide(sessionID: id, appID: "video", triggerID: trigger.id, decision: .goBack, at: now, requestID: request))
        XCTAssertEqual(state.activeSession?.decisions.count, 1)
    }

    func testExpiredSessionCannotShieldOrAcceptDecision() throws {
        var state = try makeSession(mode: .deviceActivity)
        let session = try XCTUnwrap(state.activeSession)
        _ = state.reachUsageThreshold(sessionID: session.id, at: now)
        let trigger = try XCTUnwrap(state.activeSession?.triggers.first)
        XCTAssertTrue(state.activeSession!.shieldedAppIDs(at: session.scheduledEnd).isEmpty)
        XCTAssertFalse(state.decide(sessionID: session.id, appID: "video", triggerID: trigger.id, decision: .continue, at: session.scheduledEnd))
        XCTAssertNil(state.activeSession)
        XCTAssertEqual(state.sessions[0].endedAt, session.scheduledEnd)
        XCTAssertFalse(state.reachUsageThreshold(sessionID: session.id, at: session.scheduledEnd.addingTimeInterval(10)))
    }

    func testCancellationAndStaleEndCannotAffectNewSession() throws {
        var state = try makeSession(mode: .deviceActivity)
        let old = try XCTUnwrap(state.activeSession)
        state.end(sessionID: old.id, status: .cancelled, at: now.addingTimeInterval(1))
        let next = try state.start(title: "Next", mode: .deviceActivity, configuration: .init(), apps: apps, at: now.addingTimeInterval(2))
        state.end(sessionID: old.id, at: now.addingTimeInterval(3))
        XCTAssertEqual(state.activeSession?.id, next.id)
        XCTAssertFalse(state.reachUsageThreshold(sessionID: old.id, at: now.addingTimeInterval(4)))
    }

    func testInvalidConfigurationSelectionAndSecondSessionRejected() throws {
        var state = SessionDatabase()
        XCTAssertThrowsError(try state.start(title: "", mode: .simulated, configuration: .init(), apps: [], at: now))
        for config in [SessionConfiguration(durationMinutes: 14), .init(usageThresholdSeconds: 0), .init(attemptThreshold: 0), .init(windowSeconds: -1), .init(cooldownSeconds: -1)] {
            XCTAssertThrowsError(try state.start(title: "", mode: .simulated, configuration: config, apps: apps, at: now))
        }
        try state.start(title: "  ", mode: .simulated, configuration: .init(), apps: apps, at: now)
        XCTAssertEqual(state.activeSession?.title, "Studying")
        XCTAssertThrowsError(try state.start(title: "Next", mode: .simulated, configuration: .init(), apps: apps, at: now))
    }

    func testMetricsDistinguishTriggersFromAnswersAndRatingsValidate() throws {
        var state = try makeSession(mode: .deviceActivity)
        let id = try XCTUnwrap(state.activeSession?.id)
        XCTAssertNil(SessionMetrics(session: state.activeSession!).goBackFraction)
        _ = state.reachUsageThreshold(sessionID: id, at: now)
        let trigger = try XCTUnwrap(state.activeSession?.triggers.first)
        _ = state.decide(sessionID: id, appID: "video", triggerID: trigger.id, decision: .goBack, at: now)
        _ = state.decide(sessionID: id, appID: "video", triggerID: trigger.id, decision: .continue,
                         at: now, continueReason: .takingBreak)
        let metrics = SessionMetrics(session: state.activeSession!)
        XCTAssertEqual(metrics.triggerCount, 1)
        XCTAssertEqual(metrics.decisionCount, 2)
        XCTAssertEqual(metrics.goBackFraction, 0.5)
        XCTAssertEqual(metrics.continueFraction, 0.5)
        XCTAssertEqual(metrics.continueReasonCounts[.takingBreak], 1)
        XCTAssertFalse(metrics.reopenTrackingAvailable)
        XCTAssertEqual(metrics.trackedGoBackCount, 0)
        XCTAssertThrowsError(try state.rate(sessionID: id, usefulness: 5, annoyance: 1))
        state.end(sessionID: id, at: now)
        XCTAssertThrowsError(try state.rate(sessionID: id, usefulness: 0, annoyance: 1))
        try state.rate(sessionID: id, usefulness: 5, annoyance: 1)
        XCTAssertEqual(state.sessions[0].ratings?.usefulness, 5)
        try state.rate(sessionID: id, usefulness: 2, annoyance: 4, returnedToTask: .partly)
        XCTAssertEqual(state.sessions[0].ratings?.usefulness, 2)
        XCTAssertEqual(state.sessions[0].ratings?.annoyance, 4)
        XCTAssertEqual(state.sessions[0].ratings?.returnedToTask, .partly)
    }

    func testEndReasonCannotBeAddedToOnScheduleSession() throws {
        var state = try makeSession()
        let id = try XCTUnwrap(state.activeSession?.id)
        let session = try XCTUnwrap(state.activeSession)
        state.end(sessionID: id, at: session.scheduledEnd)
        XCTAssertThrowsError(try state.rate(sessionID: id, usefulness: 4, annoyance: 2,
                                             endReason: .neededBreak, returnedToTask: .yes))
    }

    func testPostSessionFeedbackRoundTripsInLocalSessionStoreModel() throws {
        var state = try makeSession()
        let id = try XCTUnwrap(state.activeSession?.id)
        state.end(sessionID: id, at: now.addingTimeInterval(60))
        try state.rate(sessionID: id, usefulness: 4, annoyance: 2,
                       endReason: .lostFocus, returnedToTask: .yes)

        let encoded = try JSONEncoder().encode(state)
        let restored = try JSONDecoder().decode(SessionDatabase.self, from: encoded)
        let session = try XCTUnwrap(restored.sessions.first)
        XCTAssertEqual(session.endReason, .lostFocus)
        XCTAssertEqual(session.ratings?.returnedToTask, .yes)
    }

    func testContinueReasonIsStoredAndGoBackDoesNotRecordAReason() throws {
        var state = try makeSession()
        let id = try XCTUnwrap(state.activeSession?.id)
        let first = try XCTUnwrap(state.simulateAttempt(sessionID: id, appID: "video", at: now, force: true))
        XCTAssertTrue(state.decide(sessionID: id, appID: "video", triggerID: first.id,
                                   decision: .continue, at: now, continueReason: .needSomething))
        let second = try XCTUnwrap(state.simulateAttempt(sessionID: id, appID: "feed",
                                                         at: now.addingTimeInterval(1), force: true))
        XCTAssertTrue(state.decide(sessionID: id, appID: "feed", triggerID: second.id,
                                   decision: .goBack, at: now.addingTimeInterval(1), continueReason: .browsing))

        let restored = try JSONDecoder().decode(SessionDatabase.self, from: JSONEncoder().encode(state))
        let decisions = try XCTUnwrap(restored.sessions.first?.decisions)
        XCTAssertEqual(decisions[0].continueReason, .needSomething)
        XCTAssertNil(decisions[1].continueReason)
    }

    func testLegacyDecisionWithoutReopenFieldsStillDecodes() throws {
        let legacy = #"{"id":"00000000-0000-0000-0000-000000000001","triggerID":"00000000-0000-0000-0000-000000000002","appID":"feed","timestamp":1800000000,"decision":"goBack"}"#
        let decoded = try JSONDecoder().decode(DecisionRecord.self, from: Data(legacy.utf8))
        XCTAssertNil(decoded.continueReason)
        XCTAssertNil(decoded.reopenObservationEndsAt)
        XCTAssertNil(decoded.reopenedAt)
    }

    func testSimulationCannotSpoofDeviceModeAndClockGoingBackIsIgnored() throws {
        var real = try makeSession(mode: .deviceActivity)
        let id = real.activeSession!.id
        XCTAssertNil(real.simulateAttempt(sessionID: id, appID: "video", at: now, force: true))
        var demo = try makeSession()
        let demoID = demo.activeSession!.id
        XCTAssertFalse(demo.reachUsageThreshold(sessionID: demoID, at: now))
        _ = demo.simulateAttempt(sessionID: demoID, appID: "video", at: now.addingTimeInterval(10))
        _ = demo.simulateAttempt(sessionID: demoID, appID: "video", at: now.addingTimeInterval(5))
        XCTAssertEqual(demo.activeSession?.attemptTimes.count, 1)
    }
}
