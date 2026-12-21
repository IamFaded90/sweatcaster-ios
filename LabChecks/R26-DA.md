# R26 · Deling og kvittering

A29 · I Safari vælger du Del → Indstillinger → PDF → OK → FadedAI Test under Mere, hvis iOS tilbyder appen. Alternativt åbnes en tekstfil fra Filer. Tjek den valgte bot, annullér først og bekræft at kladden er bevaret. Gentag og føj til kladde. Der må ikke ske afsendelse. Ingen ekstra ID til dokumentåbning. Direkte deling af URL som tekst kræver stadig udvidelsen eller en genvej.

A99 · På et isoleret Test-skrivebord vælges Overtag → klik eller Enter → Trin → Signeret kvittering. Brug kun med en kompatibel tjeneste. Den parrede PC skal have tjenestens betroede offentlige Ed25519-nøgle i FADEDAI_RECEIPT_PUBLIC_KEY som base64. Ingen privat nøgle i appen. Kontrollen sker på PC'en uden eksternt kald. Ryd felt eller luk livevisning for at fjerne input. Ryd trin og bekræftelser for at fjerne resultatet.

Formatet er base64 af 64 signaturbytes efterfulgt af den signerede ASCII-tekst faded-v1|session|actionID|receiptUUID|accepted|unixSeconds. Ved afvisning erstattes accepted af rejected. Session er lille UUID og actionID er den præcise værdi fra Trin. Fem minutters gyldighed. En ny handling erstatter den tidligere reference. Almindelige hjemmesider leverer ikke automatisk dette format. Ingen ekstern udsteder er afprøvet.

Ingen fysisk iPhone-prøve. Udseendet vurderes alene af brugeren.
