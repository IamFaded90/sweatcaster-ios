import SwiftUI

@MainActor struct FilmLaunchPanel: View {
    @ObservedObject var launch: FilmLaunchController
    var body: some View {
        if let request = launch.request {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(request.title, systemImage: "film").font(.headline).lineLimit(2)
                    Spacer()
                    Button("Luk filmforespørgsel", systemImage: "xmark") { launch.cancel() }
                        .labelStyle(.iconOnly).frame(width: 44, height: 44)
                }
                Text(launch.status).font(.subheadline).accessibilityAddTraits(.updatesFrequently)
                if launch.phase == .destination {
                    HStack {
                        ForEach(FilmPlaybackRequest.Destination.allCases, id: \.rawValue) { target in
                            Button(target.title, systemImage: target == .phone ? "iphone" : "tv") { launch.choose(target) }
                                .frame(minHeight: 44).buttonStyle(.bordered)
                        }
                    }
                }
                if launch.phase == .searching { ProgressView().accessibilityLabel("Finder film") }
                if launch.phase == .results {
                    ScrollView(.horizontal) {
                        HStack(spacing: 12) {
                            ForEach(launch.results) { result in
                                Button { launch.select(result) } label: {
                                    HStack {
                                        AsyncImage(url: result.poster.flatMap { URL(string: $0) }) { image in image.resizable().scaledToFill() }
                                            placeholder: { Image(systemName: "film").foregroundStyle(.secondary) }
                                            .frame(width: 44, height: 64).clipped().clipShape(.rect(cornerRadius: 6))
                                        VStack(alignment: .leading) {
                                            Text(result.title).font(.subheadline.bold()).lineLimit(2)
                                            Text(result.year ?? "Årstal ikke oplyst").font(.caption)
                                        }.frame(width: 150, alignment: .leading)
                                    }.padding(8).background(Style.card, in: RoundedRectangle(cornerRadius: 12))
                                }.buttonStyle(.plain).accessibilityLabel("Vælg \(result.title), \(result.year ?? "")")
                            }
                        }
                    }
                }
                if launch.phase == .media {
                    ScrollView(.horizontal) { HStack {
                        if launch.destination == .phone {
                            Button("Start på iPhone", systemImage: "play.fill") { launch.startOnPhone() }.frame(minHeight: 44)
                        } else {
                            ForEach(launch.candidates.prefix(6), id: \.url) { video in
                                Button("Afspil \(video.title)", systemImage: "tv") { launch.play(video) }
                                    .lineLimit(2).frame(maxWidth: 240, minHeight: 44)
                            }
                        }
                    }.buttonStyle(.bordered) }
                }
                if [.searching, .results, .needsHelp].contains(launch.phase) {
                    HStack {
                        Menu("Filmside", systemImage: "globe") {
                            ForEach(launch.model?.bookmarks ?? []) { bookmark in
                                Button(bookmark.title) { launch.changeSite(bookmark.url) }
                            }
                        }.frame(minHeight: 44)
                        Button("Brug denne filmside") { launch.useCurrentPage() }.frame(minHeight: 44)
                    }.font(.subheadline)
                }
                if launch.canRetry {
                    Button("Prøv afspilningen igen", systemImage: "arrow.clockwise") { launch.retry() }.frame(minHeight: 44)
                }
                if launch.hasSelectedPage && (launch.phase == .needsHelp || launch.phase == .connecting) {
                    Button("Vis afspilleren på iPhone") { launch.model?.selectedTab = .browser; launch.startOnPhone() }
                        .frame(minHeight: 44)
                }
            }.padding(12).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
                .padding(.horizontal, Style.space).padding(.bottom, 6)
        }
    }
}
