import Foundation

// A destination is always an app-owned screen. External metadata never grants rights or selects a route.
enum FadedCatalogRoute: Hashable {
    case apple, cloud, pc, huggingFace, composio(String), direct(String)

    var label: String {
        switch self {
        case .apple: "Apple og iPhone"
        case .cloud: "Cloud på iPhone"
        case .pc: "PC"
        case .huggingFace: "Modelcenter på iPhone"
        case .direct: "Direkte på iPhone"
        case .composio("gmail"): "Composio på iPhone eller PC"
        case .composio: "Composio på PC"
        }
    }
}

struct FadedServiceCatalog: Identifiable {
    enum Category: String, CaseIterable {
        case productivity, documents, research, design, automation, coding, data = "data-analytics", other
        var title: String {
            switch self {
            case .productivity: "Planlægning og kontakt"
            case .documents: "Dokumenter"
            case .research: "Søgning og viden"
            case .design: "Design og medier"
            case .automation: "Automatisering"
            case .coding: "Udvikling"
            case .data: "Data og analyse"
            case .other: "Øvrige"
            }
        }
        var symbol: String {
            switch self {
            case .productivity: "calendar"
            case .documents: "doc.on.doc"
            case .research: "magnifyingglass"
            case .design: "paintpalette"
            case .automation: "arrow.triangle.branch"
            case .coding: "chevron.left.forwardslash.chevron.right"
            case .data: "chart.bar"
            case .other: "square.grid.2x2"
            }
        }
    }

    let id: String
    let name: String
    let category: Category
    let summary: String
    let route: FadedCatalogRoute?
    let example: String?
    let connection: String
    private let terms: String

    private init(_ id: String, _ name: String, _ category: Category, _ summary: String,
                 _ route: FadedCatalogRoute?, _ example: String?, _ connection: String = "") {
        self.id = id
        self.name = name
        self.category = category
        self.summary = summary
        self.route = route
        self.example = example
        self.connection = connection
        terms = Self.fold([id, name, category.title, summary, route?.label ?? "", example ?? "",
                           Self.aliases[id] ?? ""].joined(separator: " "))
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "da_DK"))
    }

    private static let aliases = [
        "gmail": "google mail indbakke email e-mail",
        "googlecalendar": "kalender møde aftale",
        "googledrive": "fildeling drev mapper",
        "googlesheets": "excel regneark tabel",
        "outlook": "microsoft indbakke email e-mail",
        "canva": "lave grafik opslag præsentation",
        "cartesia": "oplæsning tekst til tale lyd",
        "elevenlabs": "oplæsning tekst til tale lyd",
        "fal": "fal.ai generere billeder video",
        "figma": "skitser brugerflader",
        "excalidraw": "tegne flowchart diagram",
        "cloudinary": "upload gemme billeder video",
        "github": "kode issues pull requests",
        "exa": "internet nettet web søgning"
    ]

    static func results(_ query: String, category: Category?, in entries: [Self]) -> [Self] {
        let ignore: Set<String> = ["i", "på", "og", "at", "en", "et", "min", "mine", "mit", "find", "vis", "hent", "med", "til"]
        let tokens = fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
        let significant = tokens.filter { !ignore.contains($0) }
        let words = significant.isEmpty ? tokens : significant
        return entries.filter { row in
            (category == nil || row.category == category) && words.allSatisfy { row.terms.contains($0) }
        }
    }

    static func extra(toolkit: String, name: String) -> Self {
        Self("composio:" + toolkit, name, .other, "Tjeneste fra Composio", nil, nil)
    }

    var directID: String? {
        if case .direct(let id) = route { return id }
        return ["gmail", "googlecalendar", "googledrive", "googlesheets"].contains(id) ? id : nil
    }

    var usesPC: Bool {
        switch route {
        case .composio, .pc: true
        default: false
        }
    }

    // Reviewed provider URLs only. They prefill the setup screen and confer no access or tool permissions.
    struct Server {
        let url: String
        let note: String
        init(_ url: String, _ note: String) { self.url = url; self.note = note }
    }
    var server: Server? { Self.servers[id] }
    private static let servers: [String: Server] = [
        "canva": .init("https://api.canva.com/connect/v1/mcp", "Canva kræver en registreret app. Login kan kræve godkendelse fra Canva."),
        "cartesia": .init("https://mcp.cartesia.ai/mcp", "Brug din Cartesia-konto. Tale og transskription kan koste credits."),
        "cloudinary": .init("https://asset-management.mcp.cloudinary.com/mcp", "Serveren bruges til mediebiblioteker. Din Cloudinary-hemmelighed er ikke et Bearer-token."),
        "elevenlabs": .init("https://api.elevenlabs.io/v1/mcp", "Lyd kan bruge credits fra dit arbejdsområde. Den almindelige API-nøgle er ikke et MCP-token."),
        "excalidraw": .init("https://api.excalidraw.com/api/v1/mcp", "Kræver et Excalidraw+ arbejdsområde med API-adgang."),
        "fal": .init("https://mcp.fal.ai/mcp-relay", "Brug din fal-konto. Generering koster credits."),
        "figma": .init("https://mcp.figma.com/mcp", "Figma tillader kun godkendte apps. FadedAI har ingen bekræftet godkendelse."),
        "higgsfield": .init("https://mcp.higgsfield.ai/mcp", "Medier via MCP bruger credits, også på abonnementer med fri brug på nettet."),
        "invideo": .init("https://mcp.invideo.io/mcp", "invideo bruger normalt browserlogin. Direkte adgang kræver et kompatibelt token."),
        "magicpatterns": .init("https://mcp.magicpatterns.com/mcp", "Brug en personlig API-nøgle fra Magic Patterns. Adgang afhænger af abonnementet."),
        "magnific": .init("https://mcp.magnific.com", "Kræver betalt abonnement og credits."),
        "miro": .init("https://mcp.miro.com/", "Adgang er knyttet til dit Miro-team. Din administrator kan begrænse den."),
        "mobbin": .init("https://api.mobbin.com/mcp", "Kræver Pro, Team eller Enterprise."),
        "mural": .init("https://mcp-canvas.mural.co/mcp", "Mural kan kræve godkendelse af appen og din administrator."),
        "omneky": .init("https://mcp.omneky.com/mcp", "Tjek om din konto har adgang til det valgte annonceprojekt."),
        "openart": .init("https://mcp.openart.ai/mcp", "Generering bruger credits fra dit arbejdsområde."),
        "opusclip": .init("https://mcp.opus.pro/mcp", "Klip bruger credits. OpusClips REST-nøgle er adskilt fra MCP-login."),
        "picsart": .init("https://api.picsart.com/gen-ai/mcp", "Serveren er til AI-generering. Brug af modeller kan koste credits."),
        "refero": .init("https://api.refero.design/mcp", "Kræver Refero Pro."),
        "riverside": .init("https://mcp.riverside.com/mcp", "Kræver Grow, Webinar eller Business. Nye apps skal godkendes af Riverside."),
        "runway": .init("https://mcp.runwayml.com/mcp", "Generering bruger credits fra din Runway-konto."),
        "videogen": .init("https://mcp.videogen.io/mcp", "Serveren accepterer en VideoGen-nøgle som Bearer-token. Forbruget afregnes på dit team."),
        "webflow": .init("https://mcp.webflow.com/mcp", "CMS kan nås på nettet. Visse designfunktioner kræver Webflow Designer åben.")
    ]

    // Only list routes that already have dedicated views and supported readers.
    static let services: [Self] = [
        .init("apple", "Apple og iPhone", .productivity, "Kalender, påmindelser, kontakter og kladder", .apple,
              "Se dine aftaler, eller opret en påmindelse på iPhone."),
        .init("cloud", "Cloud", .automation, "OpenAI, Claude, Grok, NVIDIA, OpenRouter og Composio", .cloud,
              "Vælg en udbyder, og se om der er gemt en API-nøgle."),
        .init("huggingface", "Hugging Face", .research, "Lokale AI-modeller til iPhone", .huggingFace,
              "Find GGUF-modeller, og sammenlign deres størrelse inden download."),
        .init("pc", "PC-tjenester", .research, "YouTube, websøgning og PC-måler", .pc,
              "Tjek hvilke søgemuligheder din PC tilbyder."),
        .init("composio", "Composio", .automation, "Konti og værktøjer på iPhone og PC", .composio(""),
              "Se hvilke af dine forbindelser der kan bruges i FadedAI."),
        .init("gmail", "Gmail", .productivity, "Søg i mail og læs tråde", .composio("gmail"),
              "Find ordrebekræftelsen i indbakken, og åbn mailtråden."),
        .init("googlecalendar", "Google Kalender", .productivity, "Aftaler og møder", .composio("googlecalendar"),
              "Se dine kommende aftaler."),
        .init("googledrive", "Google Drive", .documents, "Dokumenter og filer", .composio("googledrive"),
              "Find et dokument i dit drev, og læs indholdet."),
        .init("googlesheets", "Google Sheets", .data, "Tabeller og regneark", .composio("googlesheets"),
              "Åbn et regneark, og læs rækkerne i det."),
        .init("notion", "Notion", .documents, "Sider og noter", .composio("notion"),
              "Find en delt projektside, og åbn noterne."),
        .init("github", "GitHub", .coding, "Kodeprojekter og opgaver", .composio("github"),
              "Find et projekt, og se dets åbne opgaver."),
        .init("googledocs", "Google Docs", .documents, "Dokumenter og tekst", .direct("googledocs"), "Find et tekstdokument."),
        .init("googleslides", "Google Slides", .documents, "Præsentationer", .direct("googleslides"), "Find en præsentation."),
        .init("googlecontacts", "Google Kontakter", .productivity, "Navne og adresser", .direct("googlecontacts"), "Find en kontakt."),
        .init("googletasks", "Google Tasks", .productivity, "Opgaver og lister", .direct("googletasks"), "Se opgavelister."),
        .init("googlechat", "Google Chat", .productivity, "Samtaler og rum", .direct("googlechat"), "Se chatrum."),
        .init("outlook", "Microsoft Outlook", .productivity, "Mail og beskeder", .direct("outlook"), "Se mail i indbakken."),
        .init("onedrive", "Microsoft OneDrive", .documents, "Filer og mapper", .direct("onedrive"), "Se filer i dit drev."),
        .init("microsoftcalendar", "Microsoft Kalender", .productivity, "Outlook-aftaler og møder", .direct("microsoftcalendar"), "Se kalenderaftaler."),
        .init("mcp", "Egen MCP-server", .automation, "Tilføj en tjeneste med en HTTPS-adresse", .direct("mcp"), "Tjek hvilke værktøjer serveren tilbyder."),
        .init("youtube", "YouTube", .design, "Dine kanaler", .composio("youtube"),
              "Se hvilke kanaler der er knyttet til din konto.")
    ]

    // Only needed when viewing the catalogue. No endpoint, credentials, tool definitions or remote artwork.
    static let suggestions: [Self] = {
        let builtIn = Set(services.map(\.id))
        return directory.split(separator: "\n").compactMap { line -> Self? in
            let fields = line.split(separator: "|").map(String.init)
            guard fields.count == 6, !builtIn.contains(fields[0]), let category = Category(rawValue: fields[2]) else { return nil }
            let transport = fields[3] == "http" ? "Netværk (HTTP)" : "Kræver et eksternt program"
            let auth: String
            switch fields[4] {
            case "link": auth = "login"
            case "key": auth = "API-nøgle"
            case "link+key": auth = "login eller API-nøgle"
            case "local": auth = "lokal adgang"
            default: auth = "adgangskrav ukendt"
            }
            return Self(fields[0], fields[1], category, fields[5], nil, nil, transport + " · " + auth)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }()

    // Generated from Kilde/Kode/01/ekstra/plugin-catalog with tools/faded_service_catalog.py.
    private static let directory = #"""
    1inch|1inch|coding|http|unknown|API-dokumentation og kodeeksempler
    21st|21st|coding|http|link|React-komponenter til brugerflader
    2chat|2Chat|productivity|http|link|WhatsApp, sms og opkald
    aave|Aave|data-analytics|http|unknown|Lån og transaktioner på Aave
    adobe-analytics|Adobe Analytics|data-analytics|http|link|Rapporter og segmenter for webtrafik
    adspirer|Adspirer|data-analytics|http|link|Rapporter om annoncer
    affinity|Affinity|productivity|http|link|Kunderelationer og forhandlinger
    agentmail|AgentMail|automation|http|link|Indbakker til AI-agenter
    ahrefs|Ahrefs|research|http|link|Søgeord og synlighed på nettet
    airtable|Airtable|data-analytics|stdio|key|Databaser og poster
    airwallex|Airwallex|other|http|link|Erhvervskonti og firmakort
    akiflow|Akiflow|productivity|http|link|Opgaver og kalenderplanlægning
    aleph|Aleph|data-analytics|http|link|Økonomisk planlægning og analyse
    algolia|Algolia|coding|http|link|Søgeindeks
    allo|Allo|productivity|http|link|Virksomhedstelefoni og sms
    alphavantage|Alpha Vantage|data-analytics|http|link|Aktier og markedsdata
    amplemarket|Amplemarket|research|http|link|Potentielle kunder og salgsdata
    amplitude|Amplitude|data-analytics|http|link|Produktanalyse
    ando|Ando|productivity|http|link|Teamchat med agenter
    apify|Apify|research|http|link|Udtræk og automatisering på nettet
    apollo|Apollo|research|http|link|Virksomhedskontakter og kundeemner
    appsignal|AppSignal|coding|http|link|Fejl, hastighed og logfiler
    artie|Artie|data-analytics|http|link|Løbende overførsel af data
    atlan|Atlan|data-analytics|http|link|Datakatalog og datakilder
    atlassian|Atlassian|productivity|http|link|Opgaver i Jira og sider i Confluence
    attio|Attio|productivity|http|link|Kunderelationer og salgsaftaler
    aws-knowledge|AWS Knowledge|coding|http|unknown|Dokumentation for AWS
    base44|Base44|coding|http|link|Udvikling af apps med AI
    basecamp|Basecamp|productivity|http|link|Projekter, opgaver og beskeder
    beehiiv|beehiiv|productivity|http|link|Nyhedsbreve og abonnenter
    betterstack|Better Stack|coding|http|link|Oppetid, logfiler og driftsfejl
    bird|Bird|automation|http|link|Mail, sms og WhatsApp
    blotato|Blotato|automation|http|link|Udgivelse på sociale medier
    brave-search|Brave Search|research|stdio|key|Privat websøgning
    brex|Brex|other|http|link|Udgifter, kort og regninger
    brightdata|Bright Data|research|http|link|Søgning og dataudtræk på nettet
    browserless|Browserless|automation|http|link|Browsere i cloud til AI-agenter
    buffer|Buffer|automation|http|link|Planlægning af sociale opslag
    buildkite|Buildkite|coding|http|link|Automatiske kodekontroller og builds
    calendly|Calendly|productivity|http|link|Møder og ledige tider
    canva|Canva|design|http|link|Design, billeder og eksport af grafik
    cartesia|Cartesia|design|http|link|Tale og stemmer
    circleback|Circleback|productivity|http|link|Mødereferater og udskrifter
    clarify|Clarify|data-analytics|http|link|Industridata og signaler
    clerk|Clerk|coding|http|link|Login og brugere
    clickhouse|ClickHouse Cloud|data-analytics|http|link|Forespørgsler med læseadgang i ClickHouse Cloud
    clickup|ClickUp|productivity|http|link|Opgaver, dokumenter og teamstatus
    close|Close|productivity|http|link|Kundekartotek og salg
    cloud66|Cloud 66|coding|http|link|Apps, udgivelser og servere
    cloudflare|Cloudflare|coding|http|link|DNS, lager, Workers og logfiler
    cloudinary|Cloudinary|design|http|link|Billed- og videofiler
    cobrain|Cobrain|productivity|http|link|Fælles hukommelse for AI-agenter
    coda|Coda|documents|http|link|Dokumenter, sider og tabeller
    coinbase|Coinbase|data-analytics|http|link|Kryptokurser, porteføljer og handel
    coingecko|CoinGecko|data-analytics|http|unknown|Markedsdata for kryptovaluta
    coinmarketcap|CoinMarketCap|data-analytics|http|link+key|Nyheder og kurser for kryptovaluta
    composio|Composio|automation|http|link+key|Forbindelser til andre apps og konti
    context7|Context7|research|http|unknown|Aktuel dokumentation af kodebiblioteker
    convex|Convex|coding|http|unknown|Hjælp til opsætning af Convex-apps
    craft|Craft|documents|http|link|Noter, dokumenter og opgaver
    crustdata|Crustdata|research|http|link|Virksomheder og personer
    customerio|Customer.io|automation|http|link|Kundekommunikation
    dart|Dart|productivity|http|link|Opgaver og projektdokumenter
    datadog-eu|Datadog EU|coding|http|link|Driftsovervågning og logfiler i EU
    datadog|Datadog|coding|http|link|Driftsovervågning og logfiler
    dataforseo|DataForSEO|research|http|link|Søgninger og placering på nettet
    dealroom|Dealroom|research|http|link|Iværksættere og investorer
    deepledger|DeepLedger|other|http|link|Bogføring i QuickBooks og Xero
    deepwiki|DeepWiki|coding|http|unknown|Dokumentation af offentlige GitHub-projekter
    dida365|DIDA|productivity|http|link|Opgaver og lister
    digitalocean|DigitalOcean|coding|http|link|Cloudressourcer og apps
    dropbox|Dropbox|documents|http|link|Filer og mapper
    eden|Eden|productivity|http|link|Indhold og opslag
    elevenlabs|ElevenLabs|design|http|link|Tale, stemmer og stemmeassistenter
    era|Era|productivity|http|link|Privatøkonomi
    etoro|eToro|data-analytics|http|link|Portefølje og markedsdata
    evernote|Evernote|documents|http|link|Noter og notesbøger
    exa|Exa|research|http|unknown|Websøgning for agenter
    excalidraw|Excalidraw|design|http|unknown|Håndtegnede diagrammer
    extend|Extend|other|http|link|Virtuelle kort og udgifter
    fal|fal|design|http|link|AI-modeller til medier
    fanvue|Fanvue|other|http|link|Statistik for indholdsskabere
    fastmail|Fastmail|productivity|http|link|Mail, kalender og kontakter
    fathom|Fathom|productivity|http|link|Mødereferater og udskrifter
    feishu|Feishu|productivity|http|link|Dokumenter, beskeder og grupper
    fellow|Fellow|productivity|http|link|Mødereferater og opfølgning
    figma|Figma|design|http|local|Design og interaktive prototyper
    firecrawl|Firecrawl|research|stdio|key|Søgning og udtræk fra websider
    fireflies|Fireflies.ai|productivity|http|link|Mødeudskrifter og søgning
    floot|Floot|coding|http|link|Udvikling og redigering af webapps
    folk|folk|productivity|http|link|Kundekontakter og relationer
    freee|freee|other|http|link|Regnskab, personale og fakturaer
    futu|Futu|data-analytics|http|link|Markedsdata og portefølje
    gitbook|GitBook|documents|http|link|Dokumentation og vejledninger
    godaddy|GoDaddy|other|http|unknown|Søgning efter domænenavne
    gojiberry|Gojiberry|research|http|link|Kundeemner blandt virksomheder
    grafana|Grafana Cloud|coding|http|link|Overblik, målinger og logfiler
    granola|Granola|productivity|http|link|Søgning i mødenoter
    greenhouse|Greenhouse|productivity|http|link|Rekruttering og kandidater
    guru|Guru|documents|http|link|Søgning i virksomhedens viden
    harmonic|Harmonic|research|http|link|Virksomheder og investorer
    helium10|Helium 10|data-analytics|http|link|Research for sælgere på Amazon
    helpscout|Help Scout|productivity|http|link|Kundehenvendelser og rapporter
    hex|Hex|data-analytics|http|link|Dataprojekter og analyse
    heyreach|HeyReach|automation|http|link|LinkedIn-kampagner
    higgsfield|Higgsfield|design|http|link|Billeder, video og lyd med AI
    highlevel|HighLevel|productivity|http|key|Kundekontakter og markedsføring
    hospitable|Hospitable|productivity|http|link|Korttidsudlejning
    hostinger|Hostinger|coding|http|link|Webhoteller, domæner og DNS
    hubspot|HubSpot|productivity|stdio|key|Kundekartotek, aftaler og noter
    huggingface|Hugging Face|research|http|unknown|AI-modeller, datasæt og forskning
    ibkr|IBKR|data-analytics|http|link|Oplysninger om investeringskonti
    ifttt|IFTTT|automation|http|link|Automatisering mellem apps og enheder
    incidentio|incident.io|coding|http|link|Driftshændelser og vagtplaner
    instantly|Instantly|productivity|http|link|Opsøgende salg via mail
    intercom|Intercom|productivity|http|link|Kundesamtaler og support
    invideo|invideo|design|http|link|Video med AI
    jobtread|JobTread|productivity|http|link|Byggeprojekter og opgaver
    kajabi|Kajabi|productivity|http|link|Kurser og digitale forretninger
    kensho|Kensho|data-analytics|http|link|Økonomiske data fra S&P Global
    kit|Kit|productivity|http|link|Nyhedsbreve til følgere
    klaviyo|Klaviyo|productivity|http|link|Markedsføring via mail og sms
    knowify|Knowify|productivity|http|link|Opgaver for håndværkere
    krisp|Krisp|productivity|http|link|Mødereferater og udskrifter
    lark|Lark|documents|http|link|Dokumenter og teamchat
    launchdarkly|LaunchDarkly|coding|http|link|Funktionsstyring og forsøg
    lemlist|lemlist|productivity|http|link|Opsøgende salgskampagner
    linear|Linear|coding|http|link|Fejl, opgaver og projekter
    littlebird|Littlebird|productivity|http|link|Personlig arbejdshukommelse
    localmcp|LMCP|productivity|http|link|Apps på din computer
    longbridge|Longbridge|data-analytics|http|link|Investeringer og markedsdata
    lovable|Lovable|coding|http|link|Udvikling af apps ud fra beskrivelser
    lusha|Lusha|research|http|link|Virksomhedskontakter og salgsdata
    magicpatterns|Magic Patterns|design|http|link|Prototyper til brugerflader med AI
    magnific|Magnific|design|http|link|Billed- og videoværktøjer med AI
    mailerlite|MailerLite|productivity|http|link|Markedsføring via mail
    make|Make|automation|http|link|Visuel automatisering af arbejdsgange
    massive|Massive|data-analytics|http|link|Aktier og kryptokurser
    mem|Mem|productivity|http|link|Noter og samlinger
    mercury|Mercury|other|http|link|Virksomhedskonti og transaktioner
    metricool|Metricool|data-analytics|http|link|Sociale medier, statistik og planlægning
    miro|Miro|design|http|link|Tavler, diagrammer og dokumenter
    mixpanel|Mixpanel|data-analytics|http|link|Produktanalyse og rapporter
    mobbin|Mobbin|design|http|link|Inspiration til design af apps
    monarch|Monarch|other|http|link|Privatøkonomi og budgetter
    monday|monday.com|productivity|http|link|Tavler, opgaver og status
    moomoo|moomoo|data-analytics|http|link|Børskurser og investeringer
    mural|Mural|design|http|link|Tavler, noter og diagrammer
    navan|Navan|data-analytics|http|link|Rejser og udgifter
    neon|Neon|coding|http|link|Postgres-projekter, grene og migrering
    netlify|Netlify|coding|http|link|Projekter, udgivelser og webtrafik
    northbeam|Northbeam|data-analytics|http|link|Effekt af markedsføring
    notion|Notion|productivity|http|link|Noter, dokumenter og fælles viden
    omneky|Omneky|design|http|link|Annoncegrafik med AI
    omnisend|Omnisend|automation|http|key|Markedsføring via mail og sms
    openart|OpenArt|design|http|link|Billeder og video med AI
    opusclip|OpusClip|design|http|link|Korte klip fra lange videoer
    otter|Otter.ai|productivity|http|link|Mødeudskrifter og noter
    pandadoc|PandaDoc|documents|http|link|Dokumenter, tilbud og digitale underskrifter
    parallel|Parallel|research|http|unknown|Søgning og udtræk fra nettet
    pennylane|Pennylane|other|http|link|Regnskab og fakturaer
    picsart|Picsart|design|http|link|Billeder, video og lyd med AI
    pipedrive|Pipedrive|productivity|http|link|Salgsaftaler og kontakter
    planetscale|PlanetScale|coding|http|link|Databaser, grene og forespørgsler
    planningcenter|Planning Center|productivity|http|link|Kirkelige aktiviteter, grupper og personer
    plaud|Plaud|productivity|http|link|Optagelser, udskrifter og resuméer
    posthog|PostHog|data-analytics|http|key|Produktanalyse og styring af funktioner
    postiz|Postiz|automation|http|link+key|Planlægning af sociale opslag
    postman|Postman|coding|http|link|API-samlinger og arbejdsrum
    prisma|Prisma|coding|http|link|Postgres, sikkerhedskopier og apps
    profound|Profound|data-analytics|http|link|Synlighed i AI-søgninger
    public|Public|data-analytics|http|link|Investeringskonti og handel
    pylon|Pylon|productivity|http|link|Kundehenvendelser
    qonto|Qonto|other|http|link|Erhvervsbank og kort
    quo|Quo|productivity|http|link|Forretningsopkald og sms
    railway|Railway|coding|http|link|Projekter, tjenester og udgivelser
    raindrop|Raindrop.io|productivity|http|link|Bogmærker og markeringer
    ramp|Ramp|other|http|link|Udgifter, kort og regninger
    readai|Read AI|productivity|http|link|Møderapporter og udskrifter
    readwise|Readwise|research|http|link|Markeringer og gemte artikler
    refero|Refero|design|http|link|Inspiration til brugerflader
    render|Render|coding|http|key|Tjenester, udgivelser og logfiler
    resend|Resend|automation|stdio|key|Automatiske mails fra apps
    restream|Restream|productivity|http|link|Direkte udsendelser og optagelser
    revenuecat|RevenueCat|other|http|key|Abonnementer, produkter og betalingsmure
    riverside|Riverside|design|http|link|Optagelser, klip og udskrifter
    roam|Roam Research|productivity|http|link|Noter og sider med forbindelser
    robinhood|Robinhood|data-analytics|http|link|Investeringskonti og handel
    runpod|Runpod|coding|http|link|GPU-ressourcer og cloudfunktioner
    runway|Runway|design|http|link|Billeder og video med AI
    ryze|Ryze AI|data-analytics|http|link|Analyse af annoncer
    salesloft|Salesloft|productivity|http|link|Salg og opfølgning
    sanity|Sanity|coding|http|link|Indhold og dokumenter
    scrapecreators|Scrape Creators|research|http|link|Offentlige data fra sociale medier
    searchatlas|Search Atlas|research|http|link|Søgeord, indhold og annoncer
    semrush|Semrush|research|http|link|Søgeord og trafikdata
    sentry|Sentry|coding|http|link|Fejl og nedbrud i apps
    seranking|SE Ranking|research|http|link|Søgeord og websideanalyse
    servicem8|ServiceM8|productivity|http|link|Udgående serviceopgaver
    smartlead|Smartlead|automation|http|link|Opsøgende salg via mail
    snaptrade|SnapTrade|data-analytics|http|link|Porteføljer og investeringer
    sonarqube|SonarQube Cloud|coding|http|link|Kodekvalitet og sikkerhedsproblemer
    spacefast|Spacefast|productivity|http|link|Udgivelse af sider
    speko|Speko|automation|http|link|AI-stemmeassistenter
    square|Square|other|http|link|Betalinger, ordrer og produkter
    statsig|Statsig|coding|http|link|Funktionsstyring og forsøg
    stripe|Stripe|other|http|link|Betalinger og fakturering
    sunsama|Sunsama|productivity|http|link|Dagsplaner og opgaver
    supabase|Supabase|coding|http|link|Databaser, funktioner og logfiler
    superhuman|Superhuman Mail|productivity|http|link|Mail og kalender
    supermemory|Supermemory|productivity|http|link|Hukommelse på tværs af samtaler
    superme|SuperMe|research|http|link|Råd fra erfarne brugere
    svelte|Svelte|coding|http|unknown|Dokumentation for Svelte og SvelteKit
    syncro|Syncro|productivity|http|link|Supportopgaver og udstyr
    tableau|Tableau|data-analytics|http|link|Dataanalyse i Tableau Cloud
    tavily|Tavily|research|http|link|Websøgning for agenter
    tessie|Tessie|other|http|key|Køretøjsdata fra Tesla
    ticktick|TickTick|productivity|http|link|Lister, vaner og fokustid
    tinyfish|TinyFish|automation|http|link|Websøgning og browsing
    todoist|Todoist|productivity|http|link|Opgaver, projekter og påmindelser
    tradingview|TradingView|data-analytics|http|link|Markedsdata og analyse
    transcriptapi|TranscriptAPI|research|http|link|Udskrifter fra YouTube
    trello|Trello|productivity|http|link|Tavler, lister og opgavekort
    truthifi|Truthifi|data-analytics|http|link|Overblik over investeringer
    turso|Turso|coding|http|link|Databaser i Turso Cloud
    twilio-docs|Twilio Docs|coding|http|unknown|API-dokumentation for Twilio
    typeform|Typeform|productivity|http|link|Formularer og svar
    typefully|Typefully|productivity|http|link|Kladder til sociale opslag
    ubersuggest|Ubersuggest|data-analytics|http|link|Analyse af søgeord
    upwork|Upwork|other|http|link|Freelanceopgaver og kompetencer
    vercel|Vercel|coding|http|link|Udgivelser, projekter og byggelog
    videogen|VideoGen|design|http|link|Video med AI
    vidiq|vidIQ|data-analytics|http|link|YouTube-analyse og research
    webflow|Webflow|design|http|link|Websider og indhold
    wellnessproject|Wellness Project|other|http|link|Motion og sundhedsdata
    whop|Whop|other|http|link|Digitale produkter og medlemskaber
    windsor|Windsor.ai|data-analytics|http|link|Samlet analyse af markedsføring
    withings|Withings|other|http|link|Sundhedsmålinger
    wix|Wix|coding|http|link|Websider og udviklervejledninger
    wordpress|WordPress.com|productivity|http|link|Hjemmesider og opslag
    workable|Workable|productivity|http|link|Ansættelser og kandidater
    workos|WorkOS|coding|http|link|Login og enkeltlogon for virksomheder
    wpvibe|WPVibe|productivity|http|link|Drift af WordPress på egen server
    ynab|YNAB|productivity|http|link|Budget og forbrug
    you|You.com|research|http|link|Websøgning og research
    zapier|Zapier|automation|http|link|Handlinger på tværs af apps
    zoominfo|ZoomInfo|research|http|link|Virksomheder og kontakter
    """#
}
