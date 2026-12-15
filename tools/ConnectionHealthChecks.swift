// Concatenate with App/ConnectionHealth.swift, then run with swift -swift-version 5 -.
@MainActor func exerciseConnectionLedger() throws {
    let name = "ConnectionChecks." + UUID().uuidString
    let storage = UserDefaults(suiteName: name)!
    defer { storage.removePersistentDomain(forName: name) }
    let ledger = ConnectionLedger(storage)
    let date = Date(timeIntervalSince1970: 1_700_000_000)
    let key = PhoneConnection.openRouter
    precondition(PhoneConnection.visibleSuffix("   ") == nil)
    precondition(PhoneConnection.visibleSuffix(" abc ") == "")
    precondition(PhoneConnection.visibleSuffix(" sample-1234 ") == "1234")
    let old = ledger.begin(key)
    try ledger.validate(key, old)
    let newer = ledger.begin(key)
    do { try ledger.validate(key, old); preconditionFailure("Accepted late response") }
    catch is CancellationError {}
    try ledger.validate(key, newer)
    precondition(ledger.evidence(key).state(configured: true, now: date) == .stored)
    ledger.record(.installed, for: key, now: date)
    let reopened = ConnectionLedger(storage)
    precondition(reopened.evidence(key).state(configured: false, now: date) == .absent)
    precondition(reopened.evidence(key).state(configured: true, now: date) == .checked)
    precondition(reopened.evidence(key).state(configured: true, now: date.addingTimeInterval(90 * 86_400)) == .review)
    ledger.record(.failed, for: key, now: date.addingTimeInterval(1))
    precondition(ledger.evidence(key).state(configured: true, now: date.addingTimeInterval(1)) == .retry)
    precondition(ledger.evidence(key).checked == date)
    ledger.record(.used, for: key, now: date.addingTimeInterval(2))
    precondition(ledger.evidence(key).failed == nil && ledger.evidence(key).used != nil)
    ledger.record(.installed, for: key, now: date.addingTimeInterval(3))
    precondition(ledger.evidence(key).used == nil)
    ledger.record(.used, for: .grok, now: date)
    ledger.record(.forget, for: key)
    precondition(reopened.evidence(key) == .init())
    precondition(reopened.evidence(.grok).used == date)
    do { try ledger.validate(key, newer); preconditionFailure("Recreated removed connection") }
    catch is CancellationError {}
    for query in ["  Offentlig  ", "nettet", " web ", "SØGNING", "uden pc"] {
        precondition(PhoneConnection.matchesPublicSearch(query))
    }
    precondition(!PhoneConnection.matchesPublicSearch("Claude"))
    for event in [ConnectionLedger.Event.installed, .used, .checked, .forget] {
        let obsolete = ledger.startCheck(key)
        ledger.record(event, for: key)
        precondition(!ledger.reportFailure(key, ticket: obsolete))
        precondition(ledger.evidence(key).failed == nil)
    }
    let first = ledger.startCheck(key)
    let second = ledger.startCheck(key)
    ledger.record(.used, for: .grok)
    precondition(!ledger.reportFailure(key, ticket: first))
    precondition(ledger.reportFailure(key, ticket: second))
    precondition(!ledger.reportFailure(key, ticket: second))
    precondition(ledger.evidence(key).state(configured: true, now: Date()) == .retry)
    print("Connection health checks passed")
}
try await exerciseConnectionLedger()
