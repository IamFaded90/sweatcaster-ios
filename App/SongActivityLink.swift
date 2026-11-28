import SwiftUI

/// One shared song task remains reachable while the user changes tabs.
@MainActor struct SongActivityLink: View {
    let api: LiveAPI?
    var includeFinished = false
    @ObservedObject private var session = SongStudioSession.shared
    @ObservedObject private var phone = PhoneSongStudio.shared
    @ObservedObject private var workbench = MusicWorkbench.shared
    @State private var showStudio = false
    @Environment(\.scenePhase) private var phase
    private var jobs: [SongJob] {
        let all = phone.songs + (session.catalog?.jobs ?? [])
        var seen = Set<UUID>()
        return all.filter { seen.insert($0.id).inserted }.sorted { $0.created > $1.created }
    }
    private var active: SongJob? { jobs.first { !$0.finished } }
    var body: some View {
        VStack(spacing: 8) {
            if phone.busy || session.busy || active != nil || workbench.busy {
                Button { showStudio = true } label: {
                    HStack(spacing: 10) {
                        ProgressView()
                        VStack(alignment: .leading, spacing: 2) {
                            Text(workbench.busy ? "Lydværkstedet arbejder" : active?.title ?? "Sangstudiet arbejder").font(.subheadline.bold()).lineLimit(1)
                            Text(workbench.busy ? workbench.status : phone.busy ? phone.progress : session.busy ? session.notice ?? "Gør klar…" :
                                session.pcStatusUnavailable ? "PC-status mangler · tryk for at følge op" : active?.progressTitle ?? "Arbejder…")
                                .font(.caption).lineLimit(2).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                    }.padding(10).frame(minHeight: 44).background(.thinMaterial, in: .rect(cornerRadius: 16))
                }.buttonStyle(.plain)
            }
            if includeFinished {
                ForEach(jobs.filter { $0.finished && $0.state != "removed" }.prefix(4)) { job in
                    Button { showStudio = true } label: {
                        HStack {
                            Image(systemName: job.state == "completed" ? "waveform" : "exclamationmark.circle")
                            VStack(alignment: .leading) {
                                Text(job.title).font(.headline)
                                Text(job.state == "completed" ? "Sang klar · lyt eller ret i chat" : "Sangen blev ikke færdig · prøv igen")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(); Image(systemName: "chevron.right")
                        }.padding().frame(minHeight: 44).background(.thinMaterial, in: .rect(cornerRadius: 16))
                    }.buttonStyle(.plain)
                }
            }
        }
        .sheet(isPresented: $showStudio) { SongStudioView(api: api) }
        .task(id: api?.queueTargetID) {
            // The dock owns polling across tab changes; requests never resubmit the song.
            guard !includeFinished, let api else { return }
            while !Task.isCancelled {
                if phase == .active, !session.busy, session.connectionID == api.queueTargetID, session.needsPCStatus {
                    await session.pollPC(api)
                }
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
            }
        }
        .onChange(of: api?.queueTargetID) { _, value in
            if value == nil, session.catalog?.hasActiveJobs == true { session.pcStatusUnavailable = true }
        }
    }
}
