# Plan 11 · Chat — 05 Implementerede forbedringer (fase 2)

Alt nedenfor er **implementeret + statisk kontrolleret** (parentes-/tuborgbalance verificeret identisk med baseline på alle 18 filer; symbol- og kaldestedstjek med grep). **Intet er kompileret eller funktionstestet** — der er ingen build i denne runde. Markering pr. punkt følger opgavens 10 punkter + M0.

## Punkt 1 — Slet + omdøb samtaler · Hold A · IMPLEMENTERET

- `ChatSidebarView`: "Slet samtale" + "Omdøb samtale" i samtalemenuen, med bekræftelse og ærlig omfangstekst.
- Omdøb gemmes som `ChatShelfMark.customTitle` — bagudkompatibel Codable, samme nøgle `faded.chat.shelf.v1`.
- Sletning hærdet efter selvkritik (SK-1/2/13): `ChatArchive.removeFromSlots(_:)` fjerner samtalen fra alle gemte pladser; kladder ryddes under alle storageKey-/ejer-varianter; succes meldes kun, når samtalen beviseligt er væk — ellers ærlig fejlbesked, og hyldeposten fjernes ikke.

## Punkt 2 — Én dybdestyring · Hold B · IMPLEMENTERET

- `ChatResponseDepthButton` viser nu altid Øko/Auto/Dyb + aktuel værdi med rigtigt navn — også når den gemte værdi er simple/thorough/maximum fra et andet tema. Visningen skriver aldrig til bindingen; brugerens valg i faded (Øko/Auto/Dyb) er urørt.
- `effortPicker` i PCModelsView erstattet af samme knap — én styring, samme navne/antal overalt.

## Punkt 3 — Ægte regenerér + ægte redigér · Hold A · IMPLEMENTERET

- `performTurnEdit`: afkorter historikken ved den redigerede besked og sender igen via den eksisterende sendevej. Returnerer Bool efter selvkritik (SK-4): arket lukkes kun ved succes; tegntæller "N / 2.000 tegn", send deaktiveret over 2.000.
- Regenerér: samme model/kilde som oprindeligt svar, nyt svar som ny tur; deaktiveret ved `ownerNeedsSelection` (SK-14).
- Kladde-vejen omdøbt til "Brug som kladde" i hovedchatten og i AgentPhoneChat (SK-6) — navnet siger nu, hvad der sker.

## Punkt 4 — Én chatflade · Hold C · DELVIST IMPLEMENTERET (bevisført rest)

- Miniplayer ikke længere skjult i chat: `spacesBar`s `space != .notes`-betingelse fjernet i HomeNavigation. Sikkerhedsbevis i C's rapport: VStack-led under TabView med reserveret højde; skjules ved tastatur.
- **0 af 19 AgentPhoneChat-kaldesteder konverteret — med bevis:** ChatView har ingen bot-parameter og ingen entry-request til en forvalgt bot, og de to fladers historikmodeller er forskellige. En app-lags-rutning ville bryde kalderne. Alle 19 steder er listet med begrundelse i 08 som Codex-opgave C-14.

## Punkt 5 — Samlet hukommelse + privat viden · Hold D · IMPLEMENTERET

- `AgentMemoryView` er nu "Hvad ved min bot om mig?" med alle tre lagre samlet; faste ønsker kan rettes/slettes via eksisterende `AgentChatPreferences.replace/remove`.
- Private noter er **wired ind i almindelig chat** i AgentChatSending: kun ved `source == .phone`, bag samme porte som hukommelsen, og registreres i `turn.memorySources` kun, når blokken `"private-knowledge"` reelt blev pakket. AnswerBasisView viser dem i egen sektion. Selv
...[truncated 4657 chars]