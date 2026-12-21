import SwiftUI

struct LabRoutineCatalog: View {
    @ObservedObject var chat: LabChat
    private struct Routine: Identifiable {
        let name: String
        let example: String
        let steps: [String]
        let services: [String]
        var id: String { name }
    }
    @State private var demoInput = ""
    @State private var preview = ""
    private let routines = [
        Routine(name: "Morgenpost", example: "Hvilke nye mails kræver min opmærksomhed?", steps: ["Læs de seneste ulæste mails efter tilladelse.", "Saml frister og spørgsmål med afsender og emne.", "Vis de vigtigste tre først."], services: ["Gmail"]),
        Routine(name: "Mødeforberedelse", example: "Hjælp mig med en dagsorden ud fra mine noter.", steps: ["Bed om mødenoter og formål.", "Udtræk beslutninger og åbne spørgsmål.", "Foreslå en kort dagsorden."], services: [])
    ]
    var body: some View {
        List(routines) { routine in
            NavigationLink(routine.name) {
                List {
                    Section("Prøv uden konto") {
                        Text(routine.example)
                        TextField("En linje pr. punkt", text: $demoInput, axis: .vertical)
                            .onChange(of: demoInput) { _,_ in preview = "" }
                        Button("Kør lokal prøve") {
                            preview = LabPreview.run(demoInput, mail: !routine.services.isEmpty)
                        }
                        if !preview.isEmpty { Text(preview).privacySensitive() }
                        Text("Enkel sortering af prøvedata uden AI eller opslag.").font(.caption)
                    }.onAppear {
                        demoInput = routine.services.isEmpty ? "Budget\nValg af dato\nNæste møde" : "Nyhedsbrev\nSvar i dag\nFrist i morgen"
                        preview = ""
                    }
                    Section("Rutine") { ForEach(routine.steps, id: \.self) { Text($0) } }
                    Section("Tjenester") {
                        if routine.services.isEmpty { Text("Kører med dine noter") }
                        else {
                            ForEach(routine.services, id: \.self) { Text($0) }
                            NavigationLink("Administrer adgang") {
                                LabConnections(owner: chat.bot.id, servicesAllowed: chat.bot.access.services, cloudAllowed: chat.bot.access.cloud) { chat.grant($0) }
                            }
                        }
                    }
                    let exists = chat.bot.skills?.contains { $0.name.caseInsensitiveCompare(routine.name) == .orderedSame } == true
                    Button(exists ? "Findes i bottens skills" : "Gem som inaktiv metode") {
                        let owner = chat.bot.id
                        let method = LabSkill(name: routine.name, instructions: routine.steps.joined(separator: "\n"), enabled: false, summary: routine.example)
                        _ = chat.navigate { directory in
                            try directory.editBot(owner) { bot in
                                var items = bot.skills ?? []
                                guard !items.contains(where: { $0.name.caseInsensitiveCompare(method.name) == .orderedSame }) else { return }
                                items.append(method)
                                bot.skills = items
                            }
                        }
                    }.disabled(exists || chat.busy)
                }.navigationTitle(routine.name)
            }
        }.navigationTitle("Skabeloner")
    }
}

enum LabPreview {
    static func run(_ input: String, mail: Bool) -> String {
        let lines = input.split(separator:"\n").map { $0.trimmingCharacters(in:.whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return "Skriv mindst ét punkt." }
        if mail {
            let urgent = lines.filter { text in ["frist","svar","i dag","?"].contains { text.localizedCaseInsensitiveContains($0) } }
            return urgent.isEmpty ? "Ingen tydelige frister eller spørgsmål." : urgent.prefix(3).joined(separator:"\n")
        }
        return lines.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator:"\n")
    }
}
