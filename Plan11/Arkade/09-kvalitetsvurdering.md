# 09 · Kvalitetsvurdering — scores FØR → EFTER

**Metode:** FØR er fase 1's statiske vurdering af baseline `07fbee5`
(0–100, kode/designsammenhæng). EFTER er en tilsvarende **statisk**
vurdering af fase 2-koden — samme metode, samme ærlighed: intet er
kompileret eller set på en enhed, så ingen score kan nærme sig 95.

**Loftet for denne runde (gælder alle sider):** ingen build og ingen
enhedstest, DS-BIOS ubekræftet (M2), og kerneflags/DeltaCore-signaturer
ubekræftede ved den pinnede revision. Selv en perfekt statisk levering
kan derfor ikke scores i 90'erne — det, der mangler til 95, er i høj
grad *bevis*, ikke kun funktioner.

| Side / del | FØR | EFTER | Begrundelse (én linje) + afstand til 95 |
|---|---|---|---|
| Indstillinger | 38 | **76** | Fra ingen side til en samlet side med profiler for alle 7 konsoller, biblioteksinfo med målt spilletid + lagerforbrug, favorit-toggle og licenser. Til 95 mangler: profilerne rækker stadig kun til eksterne controllere/kun A/B (M4), og der er ingen lyd/billede/hastigheds-standardvalg |
| Spildetaljer | 66 | **81** | Navngivne pladser med lås/backups/gendan/promote, checkpoint-backups, snydekoder og statistik løser fase 1's tre kritikpunkter (checkpoint kunne ikke vælges, ingen spilletid/metadata). Til 95 mangler: FADED-omslag-vejen og genre/serie-metadata, som kræver Codex (`08`) |
| Gameplay | 62 | **77** | Spilmenuen gik fra tyndt FadedAI-lag til hastighed, navngivne pladser, live snydekoder, skærmbillede til Fotos og Spørg Young YN oven på den bevarede Delta-rygrad. Til 95 mangler: hold button, rewind og filtre — og en eneste bekræftet kørsel på enhed |
| Forside / bibliotek | 78 | **83** | Spilletid på kort, konsol-accentidentiteter i Dark, indstillings-/assistent-indgange og opdatering efter spil — uden at bryde den struktur, der scorede 78. Til 95 mangler: alt er stadig én lang scroll-skærm, og accentfarverne er ubedømt på en rigtig skærm |
| Konsolvælger | 72 | **76** | Egne accentfarver giver hver konsol identitet, og profilerne er nu også samlet på indstillingssiden. Til 95 mangler: vælgeren er stadig kun et filter på forsiden — ingen egen side/statistik pr. konsol |
| Fortsæt spil | 64 | **71** | Promote gør enhver navngiven plads til fortsæt-position med miniaturekvittering, hvor der før kun fandtes resume. Til 95 mangler: Arbejde-sidens fortsæt viser stadig kun 3 spil uden miniaturer og uden vej til hele biblioteket (urørt del) |
| Om / Licenser | 55 | **58** | Indholdet er det samme, men siden kan nu også nås fra indstillingerne i stedet for kun info-knappen. Til 95 mangler: licenserne er stadig en ren tekstfil-visning uden søgning eller pr.-kerne-overblik |
| Klip | 70 | **70** | **Urørt i denne runde** — samme kode, samme score. Scoren er ikke bekræftet på ny; den er videreført fra fase 1 |
| Import | 74 | **74** | **Urørt i denne runde** — samme kode, samme score. De kendte svagheder (M5, ét spil pr. ZIP) står åbne |
| Find spil-browser | 48 | **48** | **Urørt i denne runde** — samme kode, samme score. Én hardkodet side, fortsat ubekræftet ende-til-ende (M7) |

## Læsning af tabellen

- **Største reelle løft:** Indstillinger (+38) og Spildetaljer (+15) —
  de to steder, fase 1 scorede lavest af indholdsgrunde, og hvor runden
  byggede nyt indhold i stedet for at flytte rundt på det gamle.
- **Ærlig ikke-løft:** tre sider står på præcis samme score, fordi de er
  urørte. De er med i tabellen, så ingen læser en samlet fremgang, der
  ikke findes.
- **Hvorfor intet over 83:** hver eneste EFTER-score er en vurdering af
  kode, der aldrig har kørt. Første build + de 16 scenarier i
  `07-testlog.md` kan flytte scorene i begge retninger — ned, hvis den
  pinnede DeltaCore afviser en signatur; op, hvis DS starter og
  scenarierne består. Denne tabel revideres efter den test, ikke før.
