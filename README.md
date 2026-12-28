# Expressive Keyboard per iPhone

Versione iOS non ufficiale di [Expressive Keyboard](https://github.com/kotlalipopus/Expressive-Keyboard) 11.3.4, riscritta in Swift.

**Stato: mai compilata.** Il codice è stato scritto senza Xcode. Il motore C++ e i plugin JavaScript sono stati provati, la parte Swift no: aspettati errori da sistemare alla prima build.

## Compilare

Con un Mac (Xcode 16 o più recente):

1. In `Config/Project.xcconfig` metti un identificatore tuo in `EK_BUNDLE` (es. `com.mario.expressivekb`).
2. Apri `ExpressiveKeyboard.xcodeproj`. Per entrambi i target, in *Signing & Capabilities*, scegli il tuo team.
3. Collega l'iPhone e premi ▶︎.

Senza Mac: carica la cartella in un repository GitHub. *Actions → iOS build* compila su un Mac in cloud e lascia tra gli *Artifacts* il file `build.log` con gli errori e, se tutto va bene, `Expressive-unsigned.ipa`, da firmare con il tuo Apple ID usando uno strumento come AltStore o Sideloadly. Con un Apple ID gratuito l'app scade dopo 7 giorni e va rinnovata.

## Attivare

*Impostazioni → Generali → Tastiera → Tastiere → Aggiungi nuova tastiera → Expressive*, poi toccala e attiva **Consenti accesso completo** (serve per GIF, traduttore, IA, appunti, vibrazione e impostazioni condivise).

## Cosa c'è

| Funzione | Su iPhone |
|---|---|
| 9 stili, opzioni dei temi, 35 forme, font, colori, foto di sfondo | Stessi file JSON dell'app Android |
| 209 layout, simboli, varianti, numeri, una mano, tastiera divisa | Sì |
| Coreano, vietnamita, amarico, bengalese, cinese, giapponese | Sì |
| Suggerimenti, correzione, parole imparate | Sì, con dizionari per 57 lingue; per le altre quelli di iOS quando ci sono |
| Scrittura a scorrimento | Sì, con le stesse reti neurali e una classifica delle parole più semplice |
| GIF | KLIPY o GIPHY con la tua chiave, raccolta di base senza. La GIF si copia e si incolla |
| Traduttore | Google, poi MyMemory |
| IA | Gemini, Claude, OpenAI, Groq, OpenRouter, servizi compatibili, modello Apple su iOS 26; LanguageTool senza chiave |
| Appunti, emoji (5 stili), annulla/ripeti, incognito, calcolatrice | Sì |
| Plugin JSON e mod JavaScript | Azioni, simboli, temi, pannelli, disegno, suoni, rete, archivio |
| Dettatura | Nell'app: tocca il microfono, detta, torna indietro e il testo si inserisce |

## Cosa manca

- **Server dell'autore** (Expressive Cloud, Supporter/Pro, Whisper, Kumo): sono il servizio privato di un'altra app.
- **Kumo**, la mascotte, e l'editor avanzato dei temi. Al loro posto ci sono l'editor dei colori e l'esportazione del tema.
- **Tastiera fluttuante, sfondo video, screenshot negli appunti, controllo musica, effetti OpenGL/shader e sensori** delle mod: iOS non li permette o non hanno un equivalente leggero.
- **Selezionare testo dalla tastiera**: iOS non lo consente. Copia e Taglia lavorano sulla selezione fatta a mano o su tutto il testo visibile.
- **Plugin .zip** e backup creati su Android.

## Da controllare su un iPhone vero

- Il microfono e l'ingranaggio aprono l'app con un collegamento dalla tastiera: iOS potrebbe bloccarlo.
- Memoria con cinese, giapponese e russo (dizionari grandi).
- Il traduttore usa indirizzi pubblici di Google non documentati, come l'originale: possono smettere di funzionare. Per l'App Store conviene un servizio ufficiale.
- Lo stile «Pixel» riprende l'aspetto di Minecraft e altri stili imitano marchi: valutali prima di pubblicare.

## Cartelle

`App` impostazioni · `Keyboard` tastiera · `Shared` temi, layout, servizi · `Core` motore C++ · `Assets` temi, lingue, dizionari, emoji

## Licenze

Codice: MIT (vedi `LICENSE`). `Core/swipekb` © 2026 Destin Moss, MIT. `ml/swipe-latin.bin`: © 2025 FUTO, MIT. Liste di parole di [FrequencyWords](https://github.com/hermitdave/FrequencyWords): CC BY-SA 4.0. Emoji: Twemoji CC BY 4.0, Noto e Blob Apache 2.0, OpenMoji CC BY-SA 4.0. Font Inter, Geist, Tektur e Pixelify Sans: SIL OFL 1.1; Matrix Mono Print: licenza non indicata nel progetto originale, da verificare prima di pubblicare.

Dall'app Android: nomi delle emoji Unicode CLDR; pinyin di mozillazg (MIT) e OpenCC (Apache 2.0); kanji da Mozc; coppie di parole inglesi di Peter Norvig; coppie e terne russe da Google Books Ngram (CC BY 3.0), OpenSubtitles 2018 e Leipzig Corpora Collection (CC BY 4.0); lista amarica da Leipzig Corpora Collection (CC BY 4.0).
