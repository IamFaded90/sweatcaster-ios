import Foundation

@main enum LabComputerChecks {
    static func main() throws {
        for address in ["10.0.0.5", "172.16.0.3", "172.31.255.9", "192.168.10.8", "100.127.10.1"] {
            precondition(LabComputerInvite.local(address))
        }
        for address in ["127.0.0.1", "8.8.8.8", "192.168.5.7:8080", "100.128.0.1", "172.32.0.1", "10.0.0.1.evil", "010.0.0.1"] {
            precondition(!LabComputerInvite.local(address))
        }
        let timestamp = Date(timeIntervalSince1970: 2_000_000_000)
        let invite = LabComputerInvite(version: 1, address: "100.80.90.1", id: UUID().uuidString.lowercased(),
                                      secret: Data(repeating: 3, count: 32), expires: 2_000_000_100)
        let text = try String(decoding: JSONEncoder().encode(invite), as: UTF8.self)
        let decoded = try LabComputerInvite.parse(text, now: timestamp)
        precondition(decoded.id == invite.id && decoded.secret == invite.secret)
        precondition((try? LabComputerInvite.parse(text, now: timestamp.addingTimeInterval(101))) == nil)
        precondition((try? LabComputerInvite.parse(text, now: timestamp.addingTimeInterval(-500))) == nil)
        precondition((try? LabComputerInvite.parse(text + String(repeating: " ", count: 1024), now: timestamp)) == nil)
        var old = invite
        let owner = UUID(uuidString: "aabbccdd-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        old.existing = UUID().uuidString.lowercased()
        func ticket(_ value: LabComputerInvite) throws -> LabComputerInvite {
            try LabComputerInvite.parse(String(decoding: JSONEncoder().encode(value), as: UTF8.self), now: timestamp)
        }
        precondition((try? ticket(old)) == nil)
        old.expected = "aabbccdd"
        let attached = try ticket(old)
        precondition(attached.existing == old.existing && attached.matches(owner: owner))
        precondition(!attached.matches(owner: UUID(uuidString: "00112233-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!))
        old.expected = "aa"
        precondition((try? ticket(old)) == nil)
        old.expected = "aabbccdd"
        old.existing = "not-a-workspace"
        precondition((try? ticket(old)) == nil)
        print("PASS LabComputerChecks · private adresser, format, udløb og valg af bot og skrivebord")
    }
}
