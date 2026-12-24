import EventKit
import Contacts
import Foundation
import PhoneAgentCore
import UserNotifications

@MainActor enum PhoneAgentTools {
    static let specs: [AgentToolSpec] = [
        AgentToolDiscovery.spec,
        .init("connected_read", "Læs en oversigt hos en tilsluttet tjeneste. Kun med den valgte kontos læseadgang til denne AI."),
        .init("date", "Dato/klokkeslæt. input: helt antal dage fra nu, fx 0 eller 1."),
        AgentToolSpec.calculator,
        AgentSourceAccess.listSpec, AgentSourceAccess.readSpec, AgentSourceAccess.sourceSpec, AgentSharedDocumentSearch.spec,
        .init("receipt_read", "Læs en hel kvittering fra samme opgave. input JSON: id (UUID), offset (tegnposition som streng, fx 0). Brug ved store kilder og tidligere resultater."),
        .init("document_create", "Gem et nyt dokument. input: tekst, eller JSON med text og valgfri title. Manglende titel dannes fra opgaven. Originaler bevares.", changesData: true),
        .init("memory_search", "Find tidligere gemte oplysninger. input: søgeord."),
        .init("task_recall", "Find tidligere opgaver og resultater. input: søgeord. Historik er ikke bevis for den aktuelle tilstand."),
        .init("memory_remember", "Husk et kort udsagn, som brugeren udtrykkeligt beder om at huske. input: udsagnet.", changesData: true),
        .init("calendar_list", "Læs kalenderen én dag. input: antal dage fra nu (0=i dag)."),
        .init("reminder_list", "Læs uafsluttede påmindelser. input: søgeord eller tom tekst."),
        .init("contacts_find", "Find en kontakt på iPhone. input: personens navn."),
        .init("mail_find", "Find mails i den tilsluttede Gmail via telefonens internet. input: søgeord."),
        .init("mail_read", "Læs én mail med dens id, eller læs en hel mailtråd med thread:<id> fra mail_find. Læs separat vedhæftede filer via source_read.", inputSources: ["mail_find"]),
        .init("calendar_create", "Opret kalenderaftale. input JSON: title, start, end (ISO8601), location samt calendarID, sourceID, calendarName, sourceName fra calendar_list. Kontoen indgår i godkendelsen.", changesData: true, approval: true, inputSources: ["calendar_list"]),
        .init("reminder_create", "Opret påmindelse. input JSON: title, due (ISO8601) samt calendarID, sourceID, calendarName, sourceName fra reminder_list. Kontoen indgår i godkendelsen.", changesData: true, approval: true, inputSources: ["reminder_list"]),
        .init("web_search", "Find offentlige kilder via telefonens internet. input: søgeord fra brugerens opgave.", textFields: ["query","search"]),
        .init("web_read", "Læs en offentlig salgsside/kilde. input: præcis HTTPS-URL fra web_search eller brugerens opgave. Login omgås ikke.", inputSources: ["web_search"], textFields: ["url"]),
        CardSaleEvidence.identitySpec, CardSaleEvidence.salesSpec,
        .init("parcel_status", "Find Proshop-ordre/PostNord-status i godkendt mail. input JSON: order eller tracking. Ingen varsler aktiveres. Brug id fra opgaven eller billedets tekst; spørg ved flere pakker."),
        .init("parcel_follow", "Følg en kontrolleret forsendelse. input JSON: receiptID (parcel_status-kvittering), trackingID, accountID. Varsel kræver dit ja.", changesData: true, approval: true, inputSources: ["parcel_status"]),
        .init("run_javascript", "Bearbejd data lokalt og gem som ny fil. Input JSON: name, code (JavaScript), input eller fileID fra workspace_list. Ingen net/systemadgang.", changesData: true),
        .init("follow_up", "Gem opfølgning og lokal notifikation. input JSON: date (ISO8601), text. Fortsættes i appen.", changesData: true, approval: true)
    ] + AssistantPageTools.specs
    /// Reject malformed calls before the durable 'executing' checkpoint or an approval prompt.
    static func validate(_ call: AgentCall, task: AgentRecord) throws {
        guard task.permitsMemoryRoute(call.tool) else { throw PhoneAgentError.invalid("Vælg iPhone for at læse privat hukommelse eller tidligere opgaver.") }
        guard PhoneAgentToolAccess.allowed(call.tool, owner: task.owner) else { throw PhoneAgentError.invalid("Dette værktøj er slået fra for denne bot. Ret adgangen i dens iPhone-computer.") }
        if AssistantPageTools.names.contains(call.tool) { try AssistantPageTools.validate(call, task: task); return }
        switch call.tool {
        case "connected_read": _ = try AgentConnectionAccess.validate(call,task:task)
        case "source_search":
            _ = try AgentSharedDocumentSearch.Request.decode(call.input)
        case "document_create":
            guard AgentIntent.permitsDocument(task) else { throw PhoneAgentError.invalid("Der er ikke bestilt en fil i denne opgave.") }
            _ = try AgentDocumentInput.decode(call.input)
        case "calendar_create", "reminder_create", "follow_up":
            let fields = try object(call.input)
            if call.tool == "calendar_create" {
                _ = try AgentDestination.validated(fields, task: task, readTool: "calendar_list")
                _ = try required(fields, "title", max: 160)
                let start = try date(fields, "start"), end = try date(fields, "end")
                guard start > .now, end > start else { throw PhoneAgentError.invalid("Aftalens start og slut skal ligge i rigtig rækkefølge og frem i tiden.") }
            } else {
                if call.tool == "reminder_create" { _ = try AgentDestination.validated(fields, task: task, readTool: "reminder_list") }
                _ = try required(fields, call.tool == "follow_up" ? "text" : "title", max: 500)
                guard try date(fields, call.tool == "follow_up" ? "date" : "due") > .now else { throw PhoneAgentError.invalid("Tidspunktet er passeret.") }
            }
        case "memory_remember":
            guard !call.input.isEmpty, call.input.count <= 1_200 else { throw PhoneAgentError.tooLarge }
            guard AgentMemoryReview.permitsDirectWrite(call.input, task: task) else {
                throw PhoneAgentError.invalid("Gem kun det præcise udsagn, som brugeren selv har bedt om at huske.")
            }
        case "run_javascript":
            try AssistantScriptExecution.validate(AssistantScriptRequest.decode(call.input), task: task)
        case "web_search":
            guard publicSearch(call.input, task: task) else { throw PhoneAgentError.invalid("Brug kun offentlige søgeord fra brugerens opgave eller det aflæste kort.") }
        case "web_read":
            guard AssistantWatchRequest.url(call.input) != nil,
                  task.permitsSourceURL(call.input) else { throw PhoneAgentError.invalid("Find kilden først. Kun et præcist offentligt link fra din besked eller søgeresultaterne kan læses.") }
        case "parcel_status": _ = try parcelReference(call.input, task: task)
        case "parcel_follow":
            let fields = try object(call.input)
            _ = try parcelReceipt(fields, task: task)
        case "card_identity":
            _ = try CardSaleEvidence.validatedIdentity(call.input, task: task)
        case "card_sales":
            _ = try CardSaleEvidence.validatedRequest(call.input, task: task)
        case "mail_find", "mail_read":
            guard !PhoneConnectionRules.outlookOnly(task.userRequest), AgentMailEvidence.permitsMailboxAccess(task) else {
                throw PhoneAgentError.invalid("Brug de kilder, der er delt i opgaven. Der er ikke bedt om opslag i mailkontoen.")
            }
            if call.tool == "mail_read" {
                _ = try AgentMailEvidence.selection(for: call.input, task: task)
            }
        default: break
        }
        try PhoneServiceAccess.require(call, task: task)
    }
    static func execute(_ call: AgentCall, task: AgentRecord, store: AgentTaskStore) async throws -> AgentReceipt {
        guard task.permitsMemoryRoute(call.tool) else { throw PhoneAgentError.invalid("Opgaven kan kun læse lokal hukommelse på iPhone.") }
        guard PhoneAgentToolAccess.allowed(call.tool, owner: task.owner) else { throw PhoneAgentError.invalid("Adgangen til værktøjet er ændret. Intet nyt kald blev udført.") }
        try Task.checkCancellation()
        try PhoneServiceAccess.require(call, task: task)
        if AssistantPageTools.names.contains(call.tool) {
            return try await AssistantPageTools.execute(call, task: task)
        }
        if ["mail_find", "mail_read", "run_javascript", "web_read", "memory_remember", "document_create"].contains(call.tool) { try validate(call, task: task) }
        let workspace = AgentWorkspace(botID: task.owner)
        func receipt(_ text: String, checked: Bool = true) -> AgentReceipt {
            .init(call: call, output: text, verified: checked, changesData: specs.first { $0.name == call.tool }?.changesData ?? false)
        }
        switch call.tool {
        case "connected_read": return receipt(try await AgentConnectionAccess.read(call,task:task))
        case "tool_help":
            let recipe = AgentSkillLibrary.Recipe.selected(in: task.goal)
            let available = PhoneAgentToolAccess.taskCatalog(task, recipe: recipe)
            return receipt(try AgentToolDiscovery.describe(call.input, allowed: AgentToolDiscovery.scoped(available, for: task)))
        case "date":
            guard let days = Int(call.input), (-3650...3650).contains(days),
                  let date = Calendar.current.date(byAdding: .day, value: days, to: .now) else { throw PhoneAgentError.invalid("Ugyldigt antal dage.") }
            return receipt(date.formatted(.iso8601) + " · " + TimeZone.current.identifier)
        case "calculator":
            guard let result = AgentLocalTool.calculate(call.input) else { throw PhoneAgentError.invalid("Regnestykket kunne ikke beregnes.") }
            return receipt(String(result))
        case "workspace_list":
            let readContent = PhoneAgentToolAccess.allowed("workspace_read", owner: task.owner)
            let allFiles = try workspace.load().files
            let files = allFiles.filter {
                call.input.isEmpty || $0.name.localizedCaseInsensitiveContains(call.input) ||
                    (readContent && $0.text.localizedCaseInsensitiveContains(call.input))
            }
            if !files.isEmpty {
                return receipt(files.prefix(15).map { AgentSourceAccess.fileEntry(id: $0.id, name: $0.name) }.joined(separator: "\n"))
            }
            let matches = AgentWorkspaceSearch.fallback(query: call.input, names: allFiles.map(\.name))
            guard !matches.isEmpty else { return receipt("Ingen filer matcher.") }
            let suggestions = matches.map { index in
                AgentSourceAccess.fileEntry(id: allFiles[index].id, name: allFiles[index].name)
            }
            return receipt("Mulige filnavne · ingen præcise træffere. Kontrollér navnet før brug.\n" + suggestions.joined(separator: "\n"))
        case "workspace_read":
            guard let id = UUID(uuidString: call.input), let file = try workspace.load().files.first(where: { $0.id == id }) else { throw PhoneAgentError.missing }
            return receipt("Fil \(file.id) · \(file.name)\n" + String(file.text.prefix(10_000)) + (file.text.count > 10_000 ? "\n[Uddrag; resten er ikke læst]" : ""))
        case "source_search":
            let request = try AgentSharedDocumentSearch.Request.decode(call.input)
            let hits = try AgentSharedDocumentSearch.search(request, in: task) { query, candidates in
                try LocalTextRanking.lexicalOrder(query: query, texts: candidates)
            }
            var result = receipt(hits.isEmpty ? "Ingen passager matcher i de dokumentuddrag, der er delt i denne opgave."
                                 : "Uddrag fra opgavens valgte dokumenter. Søgningen beviser ikke, at hele filen er læst.\n\n"
                                 + hits.map(\.toolText).joined(separator: "\n\n"))
            result.sharedDocumentHits = hits
            return result
        case "source_read":
            return receipt(try AgentSourceAccess.attachment(task.context, input: call.input))
        case "receipt_read":
            let fields = try object(call.input)
            guard let id = fields["id"].flatMap(UUID.init(uuidString:)), !task.deletedResults.contains(id),
                  let previous = task.receipts.first(where: { $0.id == id && $0.verified && $0.tool != AgentToolDiscovery.spec.name && $0.tool != "receipt_read" }),
                  PhoneAgentToolAccess.allowed(previous.tool, owner: task.owner),
                  let offset = Int(fields["offset"] ?? "0"), offset >= 0, offset <= previous.output.count else { throw PhoneAgentError.missing }
            return receipt("Kildedata fra \(id), position \(offset) af \(previous.output.count):\n" + String(previous.output.dropFirst(offset).prefix(4_000)))
        case "document_create":
            let document = try AgentDocumentInput.decode(call.input), title = document.title, text = document.text
            if let existing = try workspace.load().files.first(where: { $0.id == call.id }) {
                guard existing.name == title, existing.text == text else { throw PhoneAgentError.invalid("Den gemte fil er ændret siden sidste forsøg.") }
            } else { _ = try workspace.addFile(name: title, text: text, id: call.id) }
            guard try workspace.load().files.contains(where: { $0.id == call.id && $0.text == text }) else { throw PhoneAgentError.invalid("Dokumentet kunne ikke genlæses.") }
            return receipt("Dokument gemt og genlæst: \(title), UUID \(call.id). Find og slet det under Arbejdsrum → Filer.")
        case "memory_search":
            let memories = try store.memories(owner: task.owner, query: call.input).filter { $0.permits(task.id) }.prefix(8)
            let previous = try AgentMemory.Store(botID: task.owner).load()
            let legacy = previous.enabled ? AgentMemory.candidates(call.input, items: previous.items).prefix(3).map(\.quote) : []
            let found = memories.map { "\($0.id): \($0.text)" } + legacy.map { "Tidligere gemt brugerudsagn: " + $0 }
            return receipt(found.isEmpty ? "Ingen gemte oplysninger matcher." : found.joined(separator: "\n"))
        case "task_recall":
            let words = AgentMemory.words(call.input)
            let tasks = try store.tasks(owner: task.owner).filter { $0.id != task.id && $0.state == .completed && $0.deletedResults.isEmpty &&
                !$0.calls.contains(where: { $0.tool == "memory_remember" || $0.tool == "memory_search" }) &&
                ($0.memoryInputs ?? []).isEmpty && $0.isSharedExcerpt != true &&
                !AgentMemory.words($0.goal + " " + $0.answer).isDisjoint(with: words) }.prefix(4)
            return receipt(tasks.isEmpty ? "Ingen tidligere opgaver matcher." : tasks.map { "Tidligere opgave \($0.id), \($0.updated.formatted()): \($0.goal)\n\(String($0.answer.prefix(1_500)))" }.joined(separator: "\n\n"))
        case "memory_remember":
            try store.remember(.init(id: call.id, taskID: task.id, text: call.input))
            guard try store.memories().contains(where: { $0.id == call.id && $0.text == call.input }) else { throw PhoneAgentError.missing }
            return receipt("Brugerudsagn gemt og genlæst i hukommelsen: " + call.input)
        case "calendar_list":
            guard let days = Int(call.input), (-365...365).contains(days), let date = Calendar.current.date(byAdding: .day, value: days, to: .now) else { throw PhoneAgentError.invalid("Vælg en dag inden for et år.") }
            let events = EKEventStore()
            guard try await events.requestFullAccessToEvents() else { throw PhoneAgentError.invalid("Kalenderadgang mangler. Giv adgang i iPhone-indstillinger.") }
            try Task.checkCancellation()
            try PhoneServiceAccess.require(call, task: task)
            let snapshot = AgentDestination.Snapshot(summary: String(AgentTodayOverview.calendarSummary(for: date).prefix(2_000)), destinations: destinations(events, type: .event))
            return receipt(String(decoding: try JSONEncoder().encode(snapshot), as: UTF8.self))
        case "calendar_create":
            let fields = try object(call.input)
            let destination = try AgentDestination.validated(fields, task: task, readTool: "calendar_list")
            let title = try required(fields, "title", max: 160), start = try date(fields, "start"), end = try date(fields, "end")
            let checked = try await PhoneActions.saveEvent(title: title, start: start, end: end, location: fields["location"] ?? "",
                jobID: call.id, store: EKEventStore(), requiresAvailableTime: true, calendarID: destination.calendarID, sourceID: destination.sourceID)
            return receipt(checked.summary(for: .calendar), checked: checked == .matched)
        case "reminder_list":
            let events = EKEventStore()
            guard try await events.requestFullAccessToReminders() else { throw PhoneAgentError.invalid("Påmindelsesadgang mangler.") }
            try Task.checkCancellation()
            try PhoneServiceAccess.require(call, task: task)
            let predicate = events.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
            let found: [String]? = await withCheckedContinuation { continuation in
                events.fetchReminders(matching: predicate) { reminders in
                    continuation.resume(returning: reminders.map { list in list.filter { call.input.isEmpty || ($0.title ?? "").localizedCaseInsensitiveContains(call.input) }.prefix(25).map { "\($0.title ?? "") · \($0.dueDateComponents?.date?.formatted() ?? "Uden frist")" } })
                }
            }
            try Task.checkCancellation()
            try PhoneServiceAccess.require(call, task: task)
            guard let found else { throw PhoneAgentError.invalid("Påmindelser kunne ikke læses.") }
            let snapshot = AgentDestination.Snapshot(summary: String((found.isEmpty ? "Ingen uafsluttede påmindelser matcher." : found.joined(separator: "\n")).prefix(2_000)), destinations: destinations(events, type: .reminder))
            return receipt(String(decoding: try JSONEncoder().encode(snapshot), as: UTF8.self))
        case "contacts_find":
            let contacts = CNContactStore()
            guard !call.input.isEmpty, call.input.count <= 80, try await contacts.requestAccess(for: .contacts) else { throw PhoneAgentError.invalid("Vælg et navn, og giv adgang til Kontakter.") }
            try Task.checkCancellation()
            try PhoneServiceAccess.require(call, task: task)
            let keys: [CNKeyDescriptor] = [CNContactGivenNameKey as CNKeyDescriptor, CNContactFamilyNameKey as CNKeyDescriptor, CNContactPhoneNumbersKey as CNKeyDescriptor, CNContactEmailAddressesKey as CNKeyDescriptor]
            let matches = try contacts.unifiedContacts(matching: CNContact.predicateForContacts(matchingName: call.input), keysToFetch: keys)
            return receipt(matches.isEmpty ? "Ingen kontakt matcher." : matches.prefix(6).map { contact in
                "\(contact.givenName) \(contact.familyName)\n" + contact.phoneNumbers.prefix(2).map { $0.value.stringValue }.joined(separator: ", ") + "\n" + contact.emailAddresses.prefix(2).map { String($0.value) }.joined(separator: ", ")
            }.joined(separator: "\n\n"))
        case "mail_find":
            let query = PhoneConnectionRules.inboxQuery(String(call.input.prefix(500)), request: task.userRequest)
            let review = AgentMailEvidence.inboxReviewQuery(task.goal) == query
            let previews = review && PhoneAgentToolAccess.allowed("mail_read", owner: task.owner)
            let found = try await AgentInternetTools.phoneAgentMailSearch(query: query, accountID: PhoneServiceAccess.mailbox(task), previews: previews)
            try Task.checkCancellation()
            try PhoneServiceAccess.require(call, task: task)
            guard try PhoneServiceAccess.mailbox(task) == found.accountID else { throw AgentPhoneMail.Failure.changed }
            let messages = Array(found.messages.messages.prefix(8))
            guard Set(messages.map(\.id)).count == messages.count else {
                throw PhoneAgentError.invalid("Flere søgeresultater har samme mail-ID. Gentag søgningen.")
            }
            var result = AgentMailEvidence(accountID: found.accountID, messageIDs: messages.map(\.id),
                summary: messages.isEmpty ? "Ingen mails matcher. Prøv samme konto med et andet emneord eller afsendernavn fra brugerens besked." : String(messages.map { mail in
                    let thread = mail.threadID.map { " thread:" + $0 } ?? ""
                    return "id=" + mail.id + thread + "\n" + mail.sender + " · " + mail.subject + " · " + mail.timestamp
                }.joined(separator: "\n\n").prefix(6_000)), threadIDs: Array(Set(messages.compactMap(\.threadID))).sorted(),
                messageThreads: Dictionary(uniqueKeysWithValues: messages.compactMap { message in message.threadID.map { (message.id, $0) } }))
            result.confirmPair(in: task, headers: messages.map { ($0.id, $0.sender, $0.subject) })
            if review {
                let includeSnippets = previews && PhoneAgentToolAccess.allowed("mail_read", owner: task.owner)
                result.previewHeaders = messages.map {
                    .init(id: $0.id, sender: $0.sender, subject: $0.subject, snippet: includeSnippets ? $0.snippet : nil)
                }
            }
            return receipt(String(decoding: try JSONEncoder().encode(result), as: UTF8.self))
        case "mail_read":
            let selected = try AgentMailEvidence.selection(for: call.input, task: task)
            let account = try AgentMailEvidence.account(for: selected, task: task)
            guard try PhoneServiceAccess.mailbox(task) == account else { throw AgentPhoneMail.Failure.changed }
            if selected.hasPrefix("thread:") {
                let id = String(selected.dropFirst(7))
                let thread = try await AgentInternetTools.phoneAgentThreadRead(id: id, accountID: account)
                try Task.checkCancellation()
                var read = receipt(thread.text)
                if thread.complete { read.completeMailThreadID = id }
                return read
            }
            let message = try await AgentInternetTools.phoneAgentMailRead(id: selected, accountID: account)
            try Task.checkCancellation()
            guard message.messageID == selected else { throw PhoneAgentError.invalid("Mailens id kunne ikke kontrolleres.") }
            guard !message.text.isEmpty else { throw PhoneAgentError.invalid("Mailen indeholdt ingen læsbar tekst.") }
            return receipt(message.text)
        case "reminder_create":
            let fields = try object(call.input), due = try date(fields, "due")
            let destination = try AgentDestination.validated(fields, task: task, readTool: "reminder_list")
            let checked = try await PhoneActions.saveReminder(title: required(fields, "title", max: 160), due: due,
                jobID: call.id, store: EKEventStore(), calendarID: destination.calendarID, sourceID: destination.sourceID)
            return receipt(checked.summary(for: .reminder), checked: checked == .matched)
        case "web_search":
            // External content cannot choose a new destination or smuggle private workspace data into a query.
            guard let query = CardSaleEvidence.publicSearchTerms(call.input, task:task) else {
                throw PhoneAgentError.invalid("Søgningen indeholder oplysninger, du ikke har bedt om at søge offentligt efter. Skriv de ønskede søgeord.")
            }
            // The provider extracts a page when given an absolute URL. Do not let
            // web_search silently upgrade to web_read, or log a read as a search.
            if let url = URL(string: query.trimmingCharacters(in: .whitespacesAndNewlines)),
               url.host != nil, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                throw PhoneAgentError.invalid("Et direkte link skal åbnes med web_read, når der er adgang til det.")
            }
            let rankWithNvidia = task.cloudProvider == ChatView.ReplySource.nvidia.rawValue
                && NvidiaCloudAccount.shared.rerankPublicSources
            let result = try await AgentInternetTools.research(query: query, api: nil, rankWithNvidia: rankWithNvidia, phoneOwner: task.owner)
            guard !result.sources.isEmpty else { throw PhoneAgentError.invalid("Søgningen gav ingen kilder, der kunne kontrolleres.") }
            var found = receipt("Søgning: \(query)\n" + result.context + "\n" + result.sources.prefix(5).map { $0.title + " " + $0.url.absoluteString }.joined(separator: "\n"))
            found.sourceURLs = result.sources.prefix(5).map { $0.url.absoluteString }
            return found
        case "web_read":
            let result = try await AgentInternetTools.research(query: call.input, api: nil, phoneOwner: task.owner)
            guard result.sources.count == 1, let page = result.sources.first,
                  page.url.absoluteString == call.input, page.readPage == true else {
                throw PhoneAgentError.invalid("Læsningen gav ikke én entydig offentlig side på den angivne adresse. Vælg en anden kilde.")
            }
            var pageText = String(result.context.prefix(9_000))
            guard !pageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw PhoneAgentError.invalid("Siden gav ingen læsbar tekst.")
            }
            // Keep the entire JSON envelope inside AgentReceipt's character cap.
            while !pageText.isEmpty {
                let json = String(decoding: try JSONEncoder().encode(["url": call.input, "text": pageText]), as: UTF8.self)
                if json.count <= 12_000 {
                    var read = receipt(json)
                    read.sourceURLs = [call.input]
                    return read
                }
                pageText = String(pageText.prefix(pageText.count * 3 / 4))
            }
            throw PhoneAgentError.tooLarge
        case "card_identity":
            let identity = try CardSaleEvidence.validatedIdentity(call.input, task:task)
            return receipt(String(decoding: try JSONEncoder().encode(identity), as:UTF8.self))
        case "card_sales":
            let request = try CardSaleEvidence.validatedRequest(call.input, task: task)
            return receipt(try CardSaleEvidence.report(request, task: task))
        case "parcel_status":
            let lookup = try await AgentInternetTools.parcelEvidence(reference: parcelReference(call.input, task: task),
                                                                      onAccount: PhoneServiceAccess.mailbox(task))
            try Task.checkCancellation()
            guard let tracking = lookup.trackingID, let observation = lookup.observation else { throw PhoneAgentError.invalid("Ingen entydig forsendelse med dokumenteret PostNord-status. Bed om ordrenummer/pakke-ID; flere pakker må ikke gættes sammen.") }
            let fields = ["trackingID": tracking, "accountID": lookup.accountID,
                "status": String(observation.status.rawValue), "mailTime": observation.date.formatted(.iso8601),
                "eventTime": "Hændelsestid ikke særskilt bekræftet; mailens modtagelsestid vises.",
                "messageID": observation.sourceID ?? "", "subject": observation.sourceSubject ?? "",
                "checked": Date.now.formatted(.iso8601), "summary": observation.status.label,
                "source": "Matchende PostNord-mail i godkendt Gmail. Ordrebinding via Proshop-mail; ikke et live-opslag hos transportøren."]
            return receipt(String(decoding: try JSONEncoder().encode(fields), as: UTF8.self))
        case "parcel_follow":
            let fields = try object(call.input), prior = try parcelReceipt(fields, task: task)
            let lookup = try await AgentInternetTools.parcelEvidence(trackingID: prior["trackingID"]!, onAccount: prior["accountID"]!)
            try Task.checkCancellation()
            guard PhoneAgentToolAccess.allowed(call.tool, owner: task.owner) else { throw PhoneAgentError.missing }
            guard let baseline = lookup.observation else { throw PhoneAgentError.invalid("Status kunne ikke genkontrolleres. Ingen opfølgning blev oprettet.") }
            let message = try AssistantWatches.shared.followParcel(owner: task.owner, trackingID: prior["trackingID"]!, accountID: lookup.accountID, baseline: baseline)
            var result = receipt(message)
            result.monitorID = AssistantWatches.shared.saved.watches.first { $0.owner == task.owner && $0.kind == .parcel && $0.target == prior["trackingID"] && $0.parcel?.accountID == lookup.accountID }?.id
            return result
        case "run_javascript":
            if let previous = try workspace.load().files.first(where: { $0.id == call.id }) { return receipt("Tidligere resultat genlæst: \(previous.id)\n\(previous.text)") }
            return receipt(try await AssistantScriptExecution.run(call.input, task: task, workspace: workspace, id: call.id))
        case "follow_up":
            let fields = try object(call.input), when = try date(fields, "date"), text = try required(fields, "text", max: 500)
            let notifications = UNUserNotificationCenter.current()
            let identifier = "phone-agent-" + task.id.uuidString
            func matches(_ request: UNNotificationRequest) -> Bool {
                request.identifier == identifier && request.content.body == text &&
                    request.content.userInfo["phoneAgentCall"] as? String == call.id.uuidString
            }
            func saved() -> AgentReceipt {
                var result = receipt("Opfølgning gemt til \(when.formatted()). iOS giver besked; selve arbejdet genoptages, når FadedAI åbnes.")
                result.followUp = when; result.followUpText = text
                return result
            }
            // Reconcile after interruption, even if the notification fired while the app was closed.
            if await notifications.pendingNotificationRequests().contains(where: matches) { return saved() }
            if await notifications.deliveredNotifications().contains(where: { matches($0.request) }) { return saved() }
            guard when > .now else { throw PhoneAgentError.invalid("Tidspunktet er passeret, og opfølgningen kunne ikke genfindes. Vælg et nyt tidspunkt.") }
            guard try await notifications.requestAuthorization(options: [.alert, .sound]) else { throw PhoneAgentError.invalid("Tillad notifikationer, så opfølgningen kan give besked.") }
            try Task.checkCancellation()
            guard PhoneAgentToolAccess.allowed(call.tool, owner: task.owner) else { throw PhoneAgentError.missing }
            let content = UNMutableNotificationContent(); content.title = "Opfølgning i FadedAI"; content.body = text
            content.userInfo = ["phoneAgentTask": task.id.uuidString, "phoneAgentCall": call.id.uuidString]
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, when.timeIntervalSinceNow), repeats: false)
            try await notifications.add(.init(identifier: identifier, content: content, trigger: trigger))
            guard await notifications.pendingNotificationRequests().contains(where: matches) else { throw PhoneAgentError.invalid("Notifikationen kunne ikke genlæses.") }
            return saved()
        default: throw PhoneAgentError.invalid("Værktøjet findes ikke på iPhone.")
        }
    }
    static func object(_ text: String) throws -> [String: String] {
        guard let fields = try? JSONDecoder().decode([String: String].self, from: Data(text.utf8)) else { throw PhoneAgentError.invalid("Værktøjet mangler gyldige felter.") }
        return fields
    }
    private static func destinations(_ store: EKEventStore, type: EKEntityType) -> [AgentDestination] {
        let preferred = type == .event ? store.defaultCalendarForNewEvents?.calendarIdentifier : store.defaultCalendarForNewReminders()?.calendarIdentifier
        let calendars = store.calendars(for: type).filter(\.allowsContentModifications).sorted { left,right in
            if (left.calendarIdentifier == preferred) != (right.calendarIdentifier == preferred) { return left.calendarIdentifier == preferred }
            return left.calendarIdentifier < right.calendarIdentifier
        }
        return calendars.prefix(8).compactMap { calendar in
            guard let source = calendar.source else { return nil }
            return AgentDestination(calendarID:calendar.calendarIdentifier,sourceID:source.sourceIdentifier,
                calendarName:calendar.title,sourceName:source.title)
        }
    }
    static func publicSearch(_ query: String, task: AgentRecord) -> Bool {
        return CardSaleEvidence.publicSearchTerms(query, task:task) != nil
    }
    static func parcelReference(_ input: String, task: AgentRecord) throws -> AssistantParcelWatch.Reference {
        let fields = try object(input)
        let evidence = task.userRequest + " " + task.context
        if let order = fields["order"], AssistantParcelWatch.proshopOrderID(order) == order, evidence.contains(order) { return .proshopOrder(order) }
        if let tracking = fields["tracking"], AssistantParcelWatch.trackingID(tracking) == tracking, evidence.contains(tracking) { return .tracking(tracking) }
        throw PhoneAgentError.invalid("Brug et ordrenummer eller sporings-ID fra brugerens tekst/billede. Spørg ved tvivl.")
    }
    static func parcelReceipt(_ fields: [String: String], task: AgentRecord) throws -> [String: String] {
        guard let id = fields["receiptID"], let prior = task.receipts.first(where: { $0.id.uuidString == id && $0.tool == "parcel_status" && $0.verified }),
              let value = try? object(prior.output), value["trackingID"] == fields["trackingID"], value["accountID"] == fields["accountID"] else { throw PhoneAgentError.invalid("Opfølgningen matcher ikke et kontrolleret opslag for denne opgave og konto.") }
        return value
    }
    static func required(_ fields: [String: String], _ key: String, max: Int) throws -> String {
        guard let value = fields[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty, value.count <= max else { throw PhoneAgentError.invalid("Udfyld \(key) (højst \(max) tegn).") }
        return value
    }
    static func date(_ fields: [String: String], _ key: String) throws -> Date {
        guard let raw = fields[key], let value = ISO8601DateFormatter().date(from: raw) else { throw PhoneAgentError.invalid("\(key) skal have dato, klokkeslæt og tidszone.") }
        return value
    }
    static func canDelete(_ name: String) -> Bool {
        ["document_create", "run_javascript", "memory_remember", "calendar_create", "reminder_create"].contains(name)
    }
    /// Only items with this operation's app-owned identifier/marker can be removed.
    static func deleteCreated(_ call: AgentCall, task: AgentRecord, store: AgentTaskStore?) async throws {
        switch call.tool {
        case "document_create", "run_javascript":
            _ = try AgentWorkspace(botID: task.owner).edit { $0.files.removeAll { $0.id == call.id } }
            NotificationCenter.default.post(name: AgentWorkspaceRunner.changed, object: task.owner)
        case "memory_remember": try store?.forget(call.id)
        case "calendar_create":
            let events = EKEventStore(), fields = try object(call.input)
            guard try await events.requestFullAccessToEvents() else { throw PhoneAgentError.invalid("Kalenderadgang mangler.") }
            let start = try date(fields, "start"), end = try date(fields, "end")
            let marker = "fadedai://bot-action/" + call.id.uuidString.lowercased()
            let predicate = events.predicateForEvents(withStart: start.addingTimeInterval(-86400), end: end.addingTimeInterval(86400), calendars: nil)
            let found = events.events(matching: predicate).filter { $0.url?.absoluteString == marker }
            guard found.count == 1 else { throw PhoneAgentError.invalid("Aftalen kunne ikke findes entydigt på det oprindelige tidspunkt. Den kan være flyttet eller slettet; tjek Kalender.") }
            if let event = found.first {
                guard event.title == fields["title"], PhoneActionVerification.sameTime(event.startDate, start), PhoneActionVerification.sameTime(event.endDate, end),
                      (event.location ?? "") == (fields["location"] ?? ""), (event.notes ?? "").isEmpty,
                      fields["calendarID"] == nil || event.calendar.calendarIdentifier == fields["calendarID"],
                      fields["sourceID"] == nil || event.calendar.source?.sourceIdentifier == fields["sourceID"] else {
                    throw PhoneAgentError.invalid("Aftalen er ændret siden oprettelsen. Slet den i Kalender, hvis du stadig ønsker det.")
                }
                try events.remove(event, span: .thisEvent, commit: true)
            }
        case "reminder_create":
            let reminders = EKEventStore()
            guard try await reminders.requestFullAccessToReminders() else { throw PhoneAgentError.invalid("Påmindelsesadgang mangler.") }
            let marker = "fadedai://bot-action/" + call.id.uuidString.lowercased()
            let ids: [String]? = await withCheckedContinuation { continuation in
                reminders.fetchReminders(matching: reminders.predicateForReminders(in: nil)) { values in
                    continuation.resume(returning: values.map { $0.filter { $0.url?.absoluteString == marker }.map(\.calendarItemIdentifier) })
                }
            }
            guard let ids, ids.count <= 1 else { throw PhoneAgentError.invalid("Påmindelsen kunne ikke identificeres entydigt.") }
            if let id = ids.first, let item = reminders.calendarItem(withIdentifier: id) as? EKReminder {
                let fields = try object(call.input)
                let expected = try date(fields, "due")
                let actual = item.dueDateComponents.flatMap { $0.date ?? Calendar.current.date(from: $0) }
                guard item.title == fields["title"], PhoneActionVerification.sameTime(actual, expected), (item.notes ?? "").isEmpty,
                      fields["calendarID"] == nil || item.calendar.calendarIdentifier == fields["calendarID"],
                      fields["sourceID"] == nil || item.calendar.source?.sourceIdentifier == fields["sourceID"] else {
                    throw PhoneAgentError.invalid("Påmindelsen er ændret. Slet den i Påmindelser, hvis du stadig ønsker det.")
                }
                try reminders.remove(item, commit: true)
            }
        default: throw PhoneAgentError.invalid("Dette er et læseresultat. Det slettes sammen med opgaven.")
        }
    }
}

/// Per-profile restrictions are enforced at the call boundary, not just hidden in a menu.
@MainActor enum PhoneAgentToolAccess {
    static let groups = AgentToolPolicy.groups
    static func skillCapabilities(owner: UUID) -> Set<String> {
        let names = Set(catalog(owner: owner).map(\.name))
        let required = [
            "documents": ["source_read"], "files": ["document_create"],
            "workspace": ["workspace_list", "workspace_read"],
            "mail": ["mail_find", "mail_read"], "web": ["web_search", "web_read"],
            "calendar": ["calendar_list"], "reminders": ["reminder_list"], "contacts": ["contacts_find"],
            "pages": ["list_pages", "get_page", "create_page", "update_page"]
        ]
        return Set(required.compactMap { capability, tools in
            Set(tools).isSubset(of: names) ? capability : nil
        })
    }
    static func checkedRecipe(goal: String, owner: UUID, onPhone: Bool, hasMaterial: Bool) throws -> AgentSkillLibrary.Recipe? {
        guard AgentSkillLibrary.Recipe.hasMarker(goal) else { return nil }
        guard let method = AgentSkillLibrary.Recipe.selected(in: goal) else {
            throw PhoneAgentError.invalid("Vælg iPhone-metoden igen eller fjern den første linje.")
        }
        guard owner != VillageBot.lumiID, onPhone else {
            throw PhoneAgentError.invalid("Denne metode kræver iPhone i den almindelige chat eller i en agents gemte samtale.")
        }
        if let message = method.issue(available: skillCapabilities(owner: owner), hasMaterial: hasMaterial) {
            throw PhoneAgentError.invalid(message)
        }
        if !hasMaterial, method != .day, [method.heading, method.introduction].contains(goal.trimmingCharacters(in: .whitespacesAndNewlines)) {
            throw PhoneAgentError.invalid(method.hint)
        }
        return method
    }
    static func policy(owner: UUID) -> AgentToolPolicy {
        let defaults = UserDefaults.standard
        return AgentToolPolicy(
            deniedGroups: Set(defaults.stringArray(forKey: "phone-agent.denied." + owner.uuidString) ?? []),
            deniedTools: Set(defaults.stringArray(forKey: "phone-agent.denied-tools." + owner.uuidString) ?? []))
    }
    static func enabled(_ group: String, owner: UUID) -> Bool {
        !((UserDefaults.standard.stringArray(forKey: "phone-agent.denied." + owner.uuidString) ?? []).contains(group))
    }
    static func set(_ group: String, owner: UUID, enabled: Bool) {
        let key = "phone-agent.denied." + owner.uuidString
        var denied = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        if enabled { denied.remove(group) } else { denied.insert(group) }
        UserDefaults.standard.set(denied.sorted(), forKey: key)
        if !enabled { PhoneAgentCoordinator.shared.stopOwner(owner) }
    }
    static func setTool(_ tool: String, owner: UUID, enabled: Bool) {
        guard AgentToolPolicy.group(tool) != nil else { return }
        var denied = policy(owner: owner).deniedTools
        if enabled { denied.remove(tool) } else { denied.insert(tool) }
        UserDefaults.standard.set(denied.sorted(), forKey: "phone-agent.denied-tools." + owner.uuidString)
        if !enabled { PhoneAgentCoordinator.shared.stopOwner(owner) }
    }
    static func allowed(_ tool: String, owner: UUID) -> Bool { policy(owner: owner).allows(tool) }
    static func require(_ tool: String, owner: UUID) throws {
        guard allowed(tool, owner: owner) else {
            let name = PhoneAgentTools.specs.first(where: { $0.name == tool })?.title ?? tool
            throw PhoneAgentError.invalid("Adgang mangler på iPhone. Se »\(name)« under Værktøjer og adgang.")
        }
    }
    static func taskCatalog(_ task: AgentRecord, recipe: AgentSkillLibrary.Recipe?) -> [AgentToolSpec] {
        let pageTask = AgentIntent.requestsPage(task.goal) || AgentIntent.requestsPage(task.userRequest)
            || task.calls.contains { AssistantPageTools.names.contains($0.tool) }
        let selected = catalog(owner: task.owner).filter { spec in
            guard task.permitsMemoryRoute(spec.name) else { return false }
            if (spec.name == "mail_find" || spec.name == "mail_read"), PhoneConnectionRules.outlookOnly(task.userRequest) { return false }
            if let recipe { return recipe.permittedTools.contains(spec.name) }
            return !AssistantPageTools.names.contains(spec.name) || (pageTask && task.cloudProvider == nil)
        }
        return selected.compactMap { spec in
            spec.name == "connected_read" ? AgentConnectionAccess.scoped(task) : spec
        }
    }
    static func catalog(owner: UUID) -> [AgentToolSpec] {
        policy(owner: owner).catalog(PhoneAgentTools.specs, web: AgentInternetTools.phoneWebAvailable,
                                     mail: AgentInternetTools.phoneMailAvailable).filter { spec in
            AgentInternetTools.phoneAvailable || !["parcel_status", "parcel_follow"].contains(spec.name)
        }
    }
}
