# Fælles tastaturlukning

Lokal ændring efter build 108, 29. november 2026. Ingen push eller IPA.

FadedKeyboardDismiss starter én gang fra app-delegaten. Tekstfelter og
tekstområder får en fælles “Skjul tastatur”-knap som inputAccessoryView.
Et eksisterende værktøjsbånd bevares. Disse felter og WebKit bruger i stedet
en lille blå glas-knap ved tastaturets overkant i et separat vindue, som
ikke kan tage tastaturfokus og kun modtager tryk på selve knappen.
Skærmkoordinater omsættes til vinduets koordinater, også ved rotation.

Knappen kalder endEditing(true), uden at sende, slette eller ændre teksten.
De tidligere separate knapper inde i chatfelterne er fjernet. Løsningen
gælder FadedAIs skærme, sheets, søgefelter og indbyggede browser; den ændrer
ikke tastaturet i andre apps eller separate systemprocesser.

De seks portable tests bestod lokalt. De dækker placering ved docked/flydende
tastatur, rotation, små vinduer, lukning og ugyldige rammer. Swift-syntaks
for App/Tests samt projektkontrollen med 1136 objekter bestod også.
UIKit-tests er tilføjet, men ikke kørt. De dækker gentaget fokus,
bevarelse af eksisterende værktøjsbånd, tvungen lukning uden tab af tekst
og tryk uden for knappen. De sidste kræver Apples testmiljø.

Før udgivelse skal knappen prøves på iPhone i chat, privat chat, Sangstudie,
Indstillinger-søgning og et HTML-input i browseren. Kontroller både
stående/liggende skærm, skift mellem felter, sheet over sheet og tilbagekomst
fra baggrunden. Bekræft at der kun er én knap, at udkastet bliver stående,
og at resten af siden stadig kan betjenes.
