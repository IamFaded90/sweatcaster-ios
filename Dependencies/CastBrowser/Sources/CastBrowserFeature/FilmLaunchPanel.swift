import SwiftUI

@MainActor struct FilmLaunchPanel: View {
    @ObservedObject var launch: FilmLaunchController
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var manualChoice: FilmLaunchController.ManualChoice?
    @State private var showAllCandidates = false

    /// Plan 11 (Film #26): de første seks kandidater som før — resten kan
    /// foldes ud med "Vis flere" i stedet for at være utilgængelige.
    private var visibleCandidates: [VideoCandidate] {
        showAllCandidates ? launch.candidates : Array(launch.candidates.prefix(6))
    }

    private func resultCard(_ result: FilmSearchResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { launch.select(result) } label: {
                HStack {
                    AsyncImage(url: result.poster.flatMap { URL(string: $0) }) { image in image.resizable().scaledToFill() }
                        placeholder: { Image(systemName: "film").foregroundStyle(.secondary) }
                        .frame(width: 44, height: 64).clipped().clipShape(.rect(cornerRadius: 6))
                    VStack(alignment: .leading) {
                        Text(result.title).font(.subheadline.bold()).lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                        Text(result.year ?? "Årstal ikke oplyst").font(.caption)
                    }.frame(width: typeSize.isAccessibilitySize ? 205 : 150, alignment: .leading)
                }.padding(8).filmSurface(radius: 12)
            }.buttonStyle(.plain).accessibilityLabel("Vælg \(result.label)")
            if launch.canSavePage {
                Button("Gem og brug siden", systemImage: "bookmark") {
                    launch.select(result, savePage: true)
                }
                .buttonStyle(.bordered).frame(minHeight: 44)
                .accessibilityLabel("Gem \(result.label) som bogmærke og knyt siden til se-listen")
            }
        }
    }

    var body: some View {
        if let request = launch.request {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(launch.selection?.label ?? request.title, systemImage: "film").font(.headline).lineLimit(2)
                    Spacer()
                    Button("Luk filmforespørgsel", systemImage: "xmark") { launch.cancel() }
                        .labelStyle(.iconOnly).frame(width: 44, height: 44)
                }
                Text(launch.status).font(.subheadline).accessibilityAddTraits(.updatesFrequently)
                if launch.phase == .destination {
                    ViewThatFits(in: .horizontal) {
                        HStack { destinations }
                        VStack(alignment: .leading) { destinations }
                    }
                }
                if launch.phase == .searching { ProgressView().accessibilityLabel("Finder film") }
                if launch.phase == .results {
                    // Plan 11 (Film #27): vis antallet i stedet for den tavse
                    // trunkering ved 20 i FilmSearchResult.validated.
                    Text("\(launch.results.count) resultater").font(.caption).foregroundStyle(.secondary)
                    ScrollView(.horizontal) {
                        HStack(spacing: 12) {
                            ForEach(launch.results) { result in resultCard(result) }
                        }
                    }
                }
                if launch.phase == .media {
                    ScrollView(.horizontal) { HStack {
                        if launch.destination == .phone {
                            if launch.requiresExplicitVideo {
                                ForEach(visibleCandidates, id: \.url) { video in
                                    Button("Afspil \(video.title)", systemImage: "play.fill") { launch.play(video) }
                                        .lineLimit(2).frame(maxWidth: 240, minHeight: 44)
                                }
                            } else {
                                Button("Start på iPhone", systemImage: "play.fill") { launch.startOnPhone() }.frame(minHeight: 44)
                            }
                            Button("Skift til Chromecast", systemImage: "tv") { launch.choose(.television) }.frame(minHeight: 44)
                        } else {
                            ForEach(visibleCandidates, id: \.url) { video in
                                Button("Afspil \(video.title)", systemImage: "tv") { launch.play(video) }
                                    .lineLimit(2).frame(maxWidth: 240, minHeight: 44)
                            }
                            Button("Se på iPhone", systemImage: "iphone") { launch.startOnPhone() }.frame(minHeight: 44)
                        }
                    }.buttonStyle(.bordered) }
                    if launch.candidates.count > 6 {
                        Button(showAllCandidates ? "Vis færre" : "Vis flere kandidater",
                               systemImage: showAllCandidates ? "chevron.up" : "chevron.down") {
                            showAllCandidates.toggle()
                        }.frame(minHeight: 44)
                    }
                }
                if [.destination, .media].contains(launch.phase), !launch.results.isEmpty {
                    Button("Vælg en anden udgave", systemImage: "list.bullet") { launch.showResults() }
                        .frame(minHeight: 44)
                }
                if [.searching, .results, .needsHelp].contains(launch.phase), !launch.availableSites.isEmpty {
                    let layout = typeSize > .xLarge ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                    layout {
                        Menu(launch.siteName ?? "Favoritside", systemImage: "globe") {
                            ForEach(launch.availableSites) { bookmark in
                                Button(bookmark.title) { launch.changeSite(bookmark.url) }
                            }
                        }.frame(minHeight: 44)
                        Button(launch.canSavePage ? "Brug uden at gemme" : "Brug denne filmside") {
                            launch.useCurrentPage()
                        }.frame(minHeight: 44)
                    }.font(.subheadline)
                    if launch.canSavePage {
                        Button("Gem denne side på se-listen", systemImage: "bookmark") {
                            manualChoice = launch.manualChoice()
                        }.frame(minHeight: 44)
                    }
                    if launch.phase == .needsHelp {
                        Button("Åbn favoritsiden", systemImage: "globe") { launch.openSite() }.frame(minHeight: 44)
                    }
                }
                if launch.canRetry {
                    Button("Prøv afspilningen igen", systemImage: "arrow.clockwise") { launch.retry() }.frame(minHeight: 44)
                }
                if launch.hasSelectedPage && (launch.phase == .needsHelp || launch.phase == .connecting) {
                    Button("Vis afspilleren på iPhone") { launch.startOnPhone() }
                        .frame(minHeight: 44)
                }
                if launch.hasSelectedPage && launch.phase == .needsHelp {
                    Button("Åbn den valgte film igen", systemImage: "arrow.clockwise") { launch.reopenSelectedPage() }
                        .frame(minHeight: 44)
                }
            }.padding(12).filmSurface(radius: 18)
                .padding(.horizontal, Style.space).padding(.bottom, 6)
                .alert(item: $manualChoice) { choice in
                    Alert(title: Text("Knyt siden til »\(choice.target)«?"),
                          message: Text("»\(choice.title)« fra \(choice.page.host ?? "filmsiden") gemmes som bogmærke. Tjek titel og afsnit først."),
                          primaryButton: .default(Text("Gem og brug")) { launch.useCurrentPage(saving: choice) },
                          secondaryButton: .cancel(Text("Annuller")))
                }
                .onChange(of: launch.request?.id) { _, _ in showAllCandidates = false }
        }
    }

    @ViewBuilder private var destinations: some View {
        ForEach(FilmPlaybackRequest.Destination.allCases, id: \.rawValue) { target in
            Button(target.title, systemImage: target == .phone ? "iphone" : "tv") { launch.choose(target) }
                .frame(minHeight: 44).buttonStyle(.bordered)
        }
    }
}
