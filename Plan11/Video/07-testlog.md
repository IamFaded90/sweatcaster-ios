# 07 — Testlog

## Ærlig status

**0 tests kørt i denne runde.** Dokumentationsholdet kører ingen tests, og
V1/V2's ændringer er statisk kontrolleret, ikke enhedstestede.
Ingen side i Videostudiet er verificeret på en fysisk iPhone i denne runde.

## Konkrete iPhone-testscenarier (klar til udførelse på enhed)

### Generering
1. iPhone-lokal Wan 2.1: start generering, kontrollér at trin-% stiger ægte, og at resultatet afspiller.
2. iPhone FastWan: samme forløb; notér tid og varme/batteri ved 848×480.
3. Seed: generér et klip, aflæs det viste seed på resultatet, og notér om samme prompt giver et nyt, tilfældigt seed næste gang.
4. Kamera-chips: vælg hver kamera-preset én gang og bekræft, at chip-valget fremgår af den sendte prompt (sammenlign resultatskærm/log).
5. Afbrydelse: luk appen midt i en iPhone-generering, genåbn — forventet i dag: ingen genoptagelse (dokumentér den faktiske adfærd).
6. Notifikation: start en generering, lås telefonen, og bekræft at færdig-notifikationen fra `JobNotifications` ankommer og åbner det rigtige resultat.

### PC-generering
7. Start en LTX- og en Wan 2.2-generering fra `PCVideoGenerationView`; bekræft at trin-% opdaterer, og at der (stadig) ingen annuller-knap findes.
8. Frame-kædning: brug `prepareContinuation` på et færdigt klip og bekræft, at sidste frame bruges som startbillede.

### Gemte videoer / Fotos
9. Generér via Veo og bekræft, at klippet vises i "Gemte videoer".
10. Markér en gemt video som favorit, genstart appen, bekræft at markeringen består.
11. "Gem i Fotos": gem en video og find den bagefter i Fotos-appen (ikke kun i appens mappe).
12. Del en video via det omdøbte del/gem-flow og bekræft, at teksten matcher det, der sker.

### Editor og klip
13. Åbn et klip i `GamingClipEditor`, trim + slowmotion, gem — bekræft ny `edit-<uuid>.mp4`, og at originalen er urørt; brug `restorePrevious` til at fortryde.
14. "Ret i chat": skriv en dansk instruktion (fx "gør midten langsommere og tilføj musik") og bekræft, at `GamingEditPlan` rammer de rigtige valg.
15. Montage: saml 3 klip i `GamingMontage`, eksportér, og bekræft at der (stadig) ingen overgange er — resultatet dokumenteres som kendt mangel, ikke som bestået funktion.
16. Undertekster: læs V0-teksten og bekræft, at den ikke længere lover automatiske undertekster; generér Whisper-SRT til et gaming-klip og del den.
