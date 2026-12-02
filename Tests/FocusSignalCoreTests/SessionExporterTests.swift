import XCTest
@testable import FocusSignalCore

final class SessionExporterTests: XCTestCase {
    func testStudyUploadPayloadIncludesCountersButExcludesAppProfileDetails() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var database = SessionDatabase()
        try database.start(title: "Private local title", mode: .shortcuts, configuration: .init(),
                           experimentCondition: .everyOpen, participantCode: "P-test",
                           apps: [SelectedApp(id: "instagram", tokenData: Data([1, 2, 3]))], at: start)
        let trigger = try XCTUnwrap(database.recordShortcutOpen(appID: "instagram",
                                                                 returnURL: "instagram://app", at: start))
        let session = try XCTUnwrap(database.activeSession)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let object = try XCTUnwrap(JSONSerialization.jsonObject(
            with: encoder.encode(StudySessionPayload(session: session, participantCode: "P-test"))
        ) as? [String: Any])

        XCTAssertEqual(object["reportedAppOpenings"] as? Int, 1)
        XCTAssertEqual(object["interventionOpenings"] as? Int, 1)
        XCTAssertEqual(object["belowThresholdOpenings"] as? Int, 0)
        XCTAssertEqual(object["suppressedOpenings"] as? Int, 0)
        XCTAssertNil(object["apps"])
        XCTAssertNil(object["title"])
        let triggers = try XCTUnwrap(object["triggers"] as? [[String: Any]])
        XCTAssertEqual(triggers.first?["id"] as? String, trigger.id.uuidString)
        XCTAssertNil(triggers.first?["appID"])
        XCTAssertNil(triggers.first?["returnURL"])
        XCTAssertNil(object["tokenData"])
    }

    func testCSVExportsInterventionsMetricsAndSessionMetadata() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var database = SessionDatabase()
        try database.start(title: "Study", mode: .shortcuts, configuration: .init(),
                           experimentCondition: .everyOpen, participantCode: "P,01",
                           apps: [SelectedApp(id: "feed")], at: start)
        let sessionID = try XCTUnwrap(database.activeSession?.id)
        let trigger = try XCTUnwrap(database.recordShortcutOpen(appID: "feed", at: start))
        XCTAssertTrue(database.reportIntent(sessionID: sessionID, triggerID: trigger.id,
                                            intent: .intentional, at: start.addingTimeInterval(0.5)))
        XCTAssertTrue(database.decide(sessionID: sessionID, appID: "feed", triggerID: trigger.id,
                                      decision: .goBack, at: start.addingTimeInterval(1)))
        database.end(sessionID: sessionID, at: start.addingTimeInterval(181))
        try database.rate(sessionID: sessionID, usefulness: 5, annoyance: 2,
                          endReason: .neededBreak, returnedToTask: .partly)

        let csv = SessionCSVExporter.csv(sessions: database.sessions)
        let lines = csv.components(separatedBy: "\r\n").filter { !$0.isEmpty }
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].contains("reported_intent"))
        XCTAssertTrue(lines[0].contains("false_positive_rate"))
        XCTAssertTrue(lines[0].contains("session_ended_early"))
        XCTAssertTrue(lines[0].contains("reported_app_openings"))
        XCTAssertTrue(lines[0].contains("intervention_openings"))
        XCTAssertTrue(lines[0].contains("below_threshold_openings"))
        XCTAssertTrue(lines[0].contains("suppressed_openings"))
        XCTAssertTrue(lines[1].contains("\"P,01\""))
        XCTAssertTrue(lines[1].contains("everyOpen"))
        XCTAssertTrue(lines[1].contains("intentional"))
        XCTAssertTrue(lines[1].contains("goBack"))
        XCTAssertTrue(lines[1].contains("no_reopen_observed"))
        XCTAssertTrue(lines[1].contains("true"))
        XCTAssertTrue(lines[1].contains("1.0"))
        XCTAssertTrue(lines[1].contains(",1,1,0,0,1.0,"))
        XCTAssertTrue(lines[1].hasSuffix(",5,2,neededBreak,partly"))
    }

    func testCSVIncludesSessionsWithoutInterventionsAndProtectsFormulaCells() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        var database = SessionDatabase()
        try database.start(title: "Study", mode: .shortcuts, configuration: .init(),
                           experimentCondition: .behaviorTriggered, participantCode: "=1+1",
                           apps: [SelectedApp(id: "feed")], at: date)
        let id = try XCTUnwrap(database.activeSession?.id)
        database.end(sessionID: id, at: date.addingTimeInterval(15))

        let csv = SessionCSVExporter.csv(sessions: database.sessions)
        XCTAssertTrue(csv.contains("session_without_interventions"))
        XCTAssertTrue(csv.contains("'=1+1"))
    }
}
