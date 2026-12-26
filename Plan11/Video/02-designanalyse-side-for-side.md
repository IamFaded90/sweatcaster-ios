# 02 — Designanalyse side for side

Facit: det godkendte Dark-board (blå→lilla glas, cyan accenter) —
`media-generation-one-unified-full-app-design-bo-0-…015d68de….webp`.

## MASKOT-REGEL (brugerens endelige afklaring, 2026-12-27)

> **Maskotten bor KUN i Dynamic Island.** Ingen maskot og intet logo-badge
> øverst til venstre (eller andre hjørner) på nogen side.

- I alle skitser og i al fremtidig UI vises kun Dynamic Island med brugerens
  godkendte maskot: **Young YN** — ung mand, varm brun hud, camo-bøllehat og
  camo-hoodie, anime-stil.
- Aldrig tilfældige figurer, aldrig hjørne-badge.
- **Overhalet:** billedstudie-rundens skitser med hjørne-badge øverst til venstre
  er forældede og må ikke bruges som designreference. Denne beslutning erstatter dem.

## Side for side

| Side/visning | Mod facit | Afvigelser |
|---|---|---|
| Videostudie-forside (faner/generering) | Mest Faded-system | Begrebsblanding: "Video Studio"-fanen er klipkompilering, ikke generering (se 01 §2) |
| PC-generering (`PCVideoGenerationView`) | **Afviger** | Bruger `MuseStudioBackground` og `MuseStudioButtonStyle` i stedet for Faded-systemet; ingen annuller-knap (findes heller ikke i backend) |
| iPhone-generering (`PhoneVideoStudio`) | Faded-system | Ingen seed/steps/CFG/opløsning vist eller valgbar; fremdrift er ægte trin-%, men intet genoptag ved afbrydelse |
| Veo-cloud (`VeoCloudVideo`) | Faded-system | Resultater landede før runden uden for "Gemte videoer" |
| Klip-fanen / `GamingClipEditor` (VideoEditorKit) | Kittets eget udtryk i Faded-ramme | Tidslinje med miniaturer er god; ingen split ved playhead; ingen autosave-indikator |
| `GamingClipChat` ("Ret i chat") | Faded-system | Dansk tekst → `GamingEditPlan` er en reel styrke; planen kan ikke fortrydes trinvis i UI |
| Montage (`GamingMontage`) | Faded-system | Ét video+lydspor, ingen overgange — UI lover visuelt mere, end motoren kan |
| "Gemte videoer" (`SavedVideos`/`GeneratedVideos`) | Faded-system | Dækker kun 2 af 6 slutsteder; ingen favoritter/søgning/duplikering før runden |
| Video Studio-fanen "Projekter" | **Vildledende** | Viser kun PC-spilmapper, hvis navn indeholder "fortnite" eller "finals" (verificeret i `VideoStudioView.swift`) — det er ikke brugerens projekter |
| Widget / Live Activity | **Afviger** | Hårdkodet gradient i stedet for Faded-systemets farver |

## Samlet vurdering

Overfladen er tæt på facit de fleste steder; de reelle designproblemer er
(1) to fremmede stilsystemer (MuseStudio på PC-generering, hårdkodet gradient i
widget/Live Activity), (2) vildledende labels ("Projekter", "Gem på telefonen",
"Gem eller del video") og (3) manglende tilstande: ingen annuller-, genoptag-,
autosave- eller storyboard-tilstand nogen steder.
