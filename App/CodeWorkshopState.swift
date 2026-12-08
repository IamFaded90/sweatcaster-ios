import Foundation

struct CodeWorkshopFile: Codable, Identifiable, Sendable {
    let id: UUID
    let name: String
    let original: String
    var text: String

    var isEdited: Bool { !original.utf8.elementsEqual(text.utf8) }
}

struct CodeWorkshopProject: Codable, Identifiable, Sendable {
    let id: UUID
    let name: String
    var files: [CodeWorkshopFile] = []
    var tabs: [UUID] = []
    var active: UUID?
}

struct CodeWorkshopState: Codable, Sendable {
    enum Failure: LocalizedError {
        case invalidName, duplicateName, invalidSelection, limit, unreadable, versionChanged

        var errorDescription: String? {
            switch self {
            case .invalidName: "Brug et navn uden skråstreger, punktmapper eller kontroltegn."
            case .duplicateName: "Projektet eller filen findes allerede."
            case .invalidSelection: "Projektet eller filen er ikke længere åben."
            case .limit: "Projektet eller filen overskrider pladsgrænsen."
            case .versionChanged: "Projekterne er ændret et andet sted. Kopiér dit udkast, før du åbner værkstedet igen."
            case .unreadable: "Gemte projekter kunne ikke læses. Intet er overskrevet."
            }
        }
    }

    static let maxFileBytes = 65_536
    static let maxFiles = 24
    static let maxProjects = 12
    static let maxContentBytes = 1_500_000
    var revision: UUID?
    var projects: [CodeWorkshopProject] = []
    var activeProject: UUID?

    static func checkedName(_ input: String) throws -> String {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != ".", name != "..", name.utf8.count <= 100,
              !name.contains("/"), !name.contains("\\"),
              name.rangeOfCharacter(from: .controlCharacters) == nil else { throw Failure.invalidName }
        return name
    }

    func project(_ id: UUID) -> CodeWorkshopProject? { projects.first { $0.id == id } }

    mutating func createProject(named input: String) throws {
        let name = try Self.checkedName(input)
        guard projects.count < Self.maxProjects else { throw Failure.limit }
        guard !projects.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw Failure.duplicateName
        }
        let project = CodeWorkshopProject(id: UUID(), name: name)
        projects.append(project)
        activeProject = project.id
    }

    mutating func removeProject(_ id: UUID) throws {
        let index = try projectIndex(id)
        projects.remove(at: index)
        activeProject = projects.first?.id
    }

    mutating func selectProject(_ id: UUID) throws {
        guard project(id) != nil else { throw Failure.invalidSelection }
        activeProject = id
    }

    mutating func addFile(named input: String, text: String, to id: UUID) throws {
        let index = try projectIndex(id)
        let name = try Self.checkedName(input)
        guard projects[index].files.count < Self.maxFiles,
              text.utf8.count <= Self.maxFileBytes,
              2 * text.utf8.count <= Self.maxContentBytes - contentBytes else { throw Failure.limit }
        guard !projects[index].files.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw Failure.duplicateName
        }
        let file = CodeWorkshopFile(id: UUID(), name: name, original: text, text: text)
        projects[index].files.append(file)
        try open(file.id, in: id)
    }

    mutating func open(_ file: UUID, in project: UUID) throws {
        let index = try projectIndex(project)
        guard projects[index].files.contains(where: { $0.id == file }) else { throw Failure.invalidSelection }
        if !projects[index].tabs.contains(file) { projects[index].tabs.append(file) }
        projects[index].active = file
    }

    mutating func close(_ file: UUID, in project: UUID) throws {
        let index = try projectIndex(project)
        guard let position = projects[index].tabs.firstIndex(of: file) else { throw Failure.invalidSelection }
        projects[index].tabs.remove(at: position)
        if projects[index].active == file {
            let tabs = projects[index].tabs
            projects[index].active = tabs.isEmpty ? nil : tabs[min(position, tabs.count - 1)]
        }
    }

    mutating func edit(_ text: String, file: UUID, in project: UUID) throws {
        let index = try projectIndex(project)
        guard projects[index].active == file,
              let fileIndex = projects[index].files.firstIndex(where: { $0.id == file }) else {
            throw Failure.invalidSelection
        }
        guard text.utf8.count <= Self.maxFileBytes,
              text.utf8.count <= Self.maxContentBytes - contentBytes + projects[index].files[fileIndex].text.utf8.count
        else { throw Failure.limit }
        projects[index].files[fileIndex].text = text
    }

    func validate() throws {
        guard projects.count <= Self.maxProjects, contentBytes <= Self.maxContentBytes,
              Set(projects.map(\.id)).count == projects.count,
              Set(projects.map { $0.name.lowercased() }).count == projects.count,
              activeProject.map({ project($0) != nil }) ?? projects.isEmpty else { throw Failure.unreadable }
        for project in projects {
            let ids = Set(project.files.map(\.id))
            guard (try? Self.checkedName(project.name)) == project.name, project.files.count <= Self.maxFiles,
                  ids.count == project.files.count, Set(project.tabs).isSubset(of: ids),
                  Set(project.files.map { $0.name.lowercased() }).count == project.files.count,
                  Set(project.tabs).count == project.tabs.count,
                  project.active.map({ project.tabs.contains($0) }) ?? project.tabs.isEmpty,
                  project.files.allSatisfy({
                      (try? Self.checkedName($0.name)) == $0.name &&
                      $0.text.utf8.count <= Self.maxFileBytes && $0.original.utf8.count <= Self.maxFileBytes
                  }) else { throw Failure.unreadable }
        }
    }

    private var contentBytes: Int {
        projects.flatMap(\.files).reduce(0) { $0 + $1.original.utf8.count + $1.text.utf8.count }
    }

    private func projectIndex(_ id: UUID) throws -> Int {
        guard activeProject == id, let index = projects.firstIndex(where: { $0.id == id }) else {
            throw Failure.invalidSelection
        }
        return index
    }
}