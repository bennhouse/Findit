# Findit

**Stato:** Esperimento · fa parte di [Selfmade Utilities](https://github.com/bennhouse)

App macOS che cerca un prodotto usato su Subito, Vinted ed eBay, prova più grafie del nome e tiene solo gli annunci che sono davvero quel prodotto.

Stato: motore di ricerca, comando di test e **app con interfaccia a schede** (Subito e Vinted). Analisi dei "catch" ed eBay arrivano dopo.

## Decisioni prese

- **Solo UE.** eBay con `itemLocationRegion:EUROPEAN_UNION` + `deliveryCountry:IT`, più un controllo del paese nell'app (il filtro di eBay a volte viene ignorato). UK e Svizzera con un interruttore, spento di default.
- **Captcha.** Né l'app né Claude li risolvono o li aggirano: se compare una verifica la fa l'utente nella finestra del sito, e gli altri siti continuano.
- **Catch.** Prima regole a parole chiave in più lingue, poi un **modello locale** tramite llama.cpp (`llama-server` già compilato per Apple Silicon, modello GGUF da 3-4 miliardi di parametri). Il Mac di sviluppo ha solo i Command Line Tools, senza Xcode e quindi senza compilatore Metal, per cui MLX è escluso. Il modello si sceglie con un piccolo confronto su annunci veri.
- **Interfaccia.** Finestra a schede come un piccolo browser super minimale: schede animate nella barra in alto in stile Chrome, "+" subito dopo l'ultima scheda come in Chrome, nuova scheda con barra di ricerca e cronologia a scomparsa (per ogni voce il simbolo aggiorna, che evidenzia gli annunci nuovi, e la lente per aprirla). Tema chiaro e scuro secondo il sistema, con i colori di sistema come Maintenance (sfondo `windowBackgroundColor`, testi primary/secondary, nessun nero fisso) e una leggera profondità alla Reeder: la pagina un gradino più chiara della barra, la scheda scelta unita alla pagina, campo di ricerca e selezioni rialzati con bordo sottile e ombra morbida. Niente blu di sistema, niente lineette lunghe nei testi, niente icona dell'app dentro l'app.

## Come cerca

- **Varianti del nome.** Da "benq w1070" nascono `benq w1070`, `benq w 1070`, `w1070`, `w 1070` e, come ricerca ampia, `benq`. Da "sony a7 iii" nasce anche `sony a7iii`. Le grafie con il trattino sono saltate: nei test di dicembre 2026 davano quasi gli stessi risultati dello spazio (Subito 22 contro 24, Vinted identici) e nessun annuncio in più.
- **Codice del modello.** Un gruppo corto di lettere si unisce al numero che lo segue ("w 1070" diventa `w1070`, "gtx 1080" `gtx1080`). Un suffisso di generazione resta attaccato al codice ("a7 iii", "1080 ti"), così una A7 IV o una GTX 1080 liscia non passano per il modello cercato.
- **Filtro di rilevanza.** Ogni annuncio ottiene un livello:
  - *esatto*: il titolo contiene il codice (in qualunque grafia) o tutte le parole cercate;
  - *variante*: un parente stretto (`W1070+`, `W1070ST`, una A7 III cercando "sony a7");
  - *solo descrizione*: il codice c'è solo nel testo, come per un titolo vago o un negozio che elenca tutto ciò che vende;
  - *debole*: il codice c'è ma la marca no ("Ray-Ban W1070"), oppure il titolo nomina un modello vicino.
  
  `W10700` e `KW1070` vengono scartati. Solo i livelli esatto e variante contano per i limiti qui sotto.
- **Segnali di accessorio** (non scartano nulla, abbassano in classifica):
  - *parole da accessorio* in cinque lingue prima del nome del prodotto ("Lampada proiettore BenQ W1070", "Schutzglas für Sony A7 III", "Batteria per ..."), oppure come ultima parola del titolo senza "+", "con", "kit" ecc. ("Sony A7 III cage");
  - *più modelli* della stessa famiglia nel titolo ("Œilleton Canon EOS 80d/90d/6d"): una lista di compatibilità;
  - *prezzo basso*: sotto un quarto della mediana dei match puliti. Può essere un accessorio, un oggetto rotto o un catch.
- **Seconda passata.** Dopo le grafie precise l'app impara dai risultati:
  - *nomi alternativi*: codici che ricorrono nei titoli giusti ("7M3", cioè ILCE-7M3, per la A7 III). Ognuno viene cercato e accettato solo se almeno il 25% dei titoli che lo contengono nomina anche il prodotto senza essere un accessorio ("a7riii" scartato al 3%);
  - *categoria Subito*: la ricerca ampia per marca gira nella categoria degli annunci giusti ("benq" passa da 1205 a 269 risultati in Audio/Video, e si sfoglia tutta).
- **Classifica.** Prima i match nel titolo senza segnali, poi quelli con prezzo basso, poi i probabili accessori, poi "solo descrizione" e "deboli". A parità di livello, dal più economico.
- **Quando fermarsi.** Una variante si ferma quando le pagine smettono di contenere annunci pertinenti; un sito si ferma a 400 annunci pertinenti; le ricerche ampie si sfogliano solo se il totale è piccolo.
- **Ritmo.** I siti girano in parallelo, ma ogni sito riceve una richiesta alla volta con una pausa casuale (Subito 0,8-1,6 s, Vinted 2-3,5 s).

## Siti

| Sito | Come | Note |
|---|---|---|
| Subito | API JSON del sito (`hades.subito.it`) | Descrizione e foto già nei risultati |
| Vinted | Vista WebKit nascosta che apre la pagina del catalogo e ne legge i dati Next.js (gli script `self.__next_f.push` nel DOM) | Agli script esterni risponde 403, e la vecchia `/api/v2/catalog/items` ora dà 404. Il catalogo di vinted.it include annunci di altri paesi UE. Nei risultati c'è solo il titolo: per la descrizione bisogna aprire l'annuncio. Ogni pagina ha un timeout di 30 s |
| eBay | Browse API ufficiale (da fare) | In attesa dell'attivazione dell'account sviluppatore |

Se un sito chiede una verifica umana, la ricerca su quel sito si ferma con `needsVerification` e la verifica la fa l'utente. L'app non prova ad aggirarla.

## App

Si chiama **Findit** (`/Applications/Findit.app`). Nel codice i moduli si chiamano ancora `ScovaCore` e `ScovaApp`, e l'identificativo (`local.scova.Scova`) e le cartelle dei dati (`~/Library/Application Support/Scova`, cache) non cambiano, così cronologia, preferenze e finestra restano.

Icona: la fa il generatore comune della suite, che segue i canoni di "Linee guida icone - Reeder.md" in Selfmade Utilities:
- `swift "../Selfmade Utilities/IconKit/Reeder/make-icon.swift" cart.fill 29 icona.png 0.56`;
- poi `scripts/make-icns.sh icona.png`, che scrive `Resources/AppIcon.icns` e `Resources/icon-source.png`.

```bash
scripts/build-app.sh               # compila, firma ad hoc, installa in /Applications e apre
NO_INSTALL=1 scripts/build-app.sh  # solo build/Findit.app
scripts/make-dmg.sh                # app universale (Apple Silicon + Intel) in build/Findit-<versione>.dmg, senza installare
```

- Schede: ⌘T nuova, ⌘W chiude; chiudendo l'ultima si chiude la finestra ma l'app resta aperta (⌘T o File > Nuova scheda la riapre su una scheda nuova, ⌘Q esce). ⌥⌘] / ⌥⌘[ e ⌃Tab per spostarsi, ⌘1-9 per scegliere. Le schede si riordinano trascinandole; la parte vuota della barra sposta la finestra. Doppio clic sulla barra: quello impostato nel sistema.
- Risultati in gruppi: Nuovi (dopo un Aggiorna), Migliori, Con problemi, Prezzo sospetto, e chiusi Probabili accessori, Solo nella descrizione, Deboli. Ordine per rilevanza, prezzo o data. Clic su un annuncio: si apre nel browser di sistema.
- Il titolo della ricerca (in alto a sinistra) si modifica con un clic: Invio cerca il nuovo nome nella stessa scheda (la voce di cronologia del nome vecchio resta), Esc annulla.
- **Etichette sulle foto** ("cartoncino", `Badges.swift`): attributi letti dai dati del sito e dalle parole dell'annuncio in 8 lingue (`ScovaCore/Traits.swift`): non in vendita, non spedisce, per ricambi, guasto segnalato, incompleto, negozio, valuta scambi, garanzia o scontrino, scatola originale, mai usato. Al massimo quattro per foto, prima i problemi; "per ricambi", "guasto" e "non in vendita" spostano l'annuncio in "Con problemi". Le frasi negate ("non è rotto", "garanzia scaduta") non contano.
- **Funzioni "smart" senza modelli da scaricare** (solo framework di macOS, tutto sul Mac):
  - *Foto diversa dalle altre* (`PhotoSmarts.swift`): dopo ogni ricerca, in background, Vision calcola un'"impronta" della prima foto di ogni annuncio (cache in `~/Library/Caches/local.scova.Scova/prints`). Una foto molto lontana dalle sue 8 più vicine, più della quasi totalità delle altre, prende l'etichetta ocra "foto diversa dalle altre": custodie, gabbie, kit, schermate, portachiavi. Soglia tarata su Sony A7 III (514 foto) e Canon EOS 80D (227), circa il 2-3 % degli annunci.
  - *Gusti dell'utente* (`Taste.swift`): aprire un annuncio nel popup vale 1, aprirlo nel browser 2, metterlo nella lista 3 (toglierlo lo riporta a 1). Per ogni ricerca si contano le caratteristiche degli annunci scelti (parole del titolo oltre a quelle cercate, sito, condizione, prezzo rispetto alla mediana, etichette) in `taste.json` accanto alla cronologia. Con l'ordine per rilevanza, quando ci sono almeno 4 punti su 2 annunci, gli annunci simili salgono nel loro gruppo (al massimo di un quarto del gruppo). L'ordine si calcola solo quando l'elenco si apre o cambia ordinamento, così le schede non si spostano mentre si guarda.
- **Foto e descrizione senza aprire l'annuncio.** Al passaggio del mouse compaiono le frecce sulla foto (pulsanti chiari, leggibili su foto chiare e scure). Le altre foto si caricano solo quando si preme una freccia: Subito le ha già nei risultati, Vinted le legge dalla pagina dell'annuncio alla prima pressione. Un clic sull'annuncio apre l'anteprima con la descrizione intera in un popup sopra la pagina scurita (x, clic fuori o Esc per chiudere; si scurisce tutta la finestra, barra delle schede compresa; la rotellina non muove l'elenco dietro). In fondo al popup tre simboli: traduci (traduzione di macOS sul Mac, solo a richiesta e solo se il testo non è nella lingua dell'utente), "+" per la lista, cerchio chiaro con la freccia per aprire l'annuncio nel browser predefinito. Tasto destro sulla scheda: apri nel browser.
- **Barra sotto le schede.** A sinistra il nome cercato in un riquadro di ricerca (clic per modificarlo, Invio cerca, clic fuori annulla), mai oltre metà barra. A destra la lista della scheda: il "+" in alto a destra su ogni foto aggiunge l'annuncio (ruota in una x e la foto prende una cornice bianca), le caselle mostrano numero, foto, prezzo e sito; clic apre l'anteprima, la x lo toglie, il cerchio chiaro con la freccia (Apri tutti), subito dopo l'ultima casella, apre ogni annuncio in una scheda del browser predefinito. Dopo l'ultimo annuncio c'è sempre una casella libera; con più annunci la lista si allunga fino alla fine della barra e poi scorre sotto il cerchio. La lista appartiene alla ricerca ed è salvata su disco (`saved.json` accanto alla cronologia): quando la stessa ricerca si riapre dalla cronologia, si aggiorna o si riscrive, la lista torna com'era. A fine ricerca gli annunci ancora presenti prendono i dati freschi (prezzo, foto), quelli spariti restano come erano. Togliere una voce dalla cronologia non cancella la sua lista. Il riepilogo della ricerca (con il simbolo per aggiornare, che durante la ricerca diventa la rotella: clic per fermarla) e l'ordinamento stanno in cima all'elenco e scorrono via con esso. La barra di scorrimento è sempre sovrapposta (solo la barra, niente binario), così non restringe la griglia; quando cambia il numero di colonne le schede scivolano al loro posto. Il lavoro pesante a fine ricerca (etichette, salvataggio nella cronologia) gira fuori dal thread principale.
- Leggerezza: miniature scaricate una volta (cache su disco in `~/Library/Caches/local.scova.Scova/photos`), ridotte a 600 px fuori dal thread principale e tenute in memoria; i dati delle card e i gruppi si preparano una volta per ricerca, in background; la vista Vinted nascosta non carica immagini, font e video (tornano durante la verifica).
- Cronologia in `~/Library/Application Support/Scova` (`history.json` + un file di risultati per ricerca). "Nuovi" solo per i siti letti per intero in entrambe le ricerche; un sito che fallisce tiene gli annunci della volta prima.
- Verifica: se Vinted chiede una verifica, si apre un foglio con la pagina del sito; la fa l'utente, poi Riprova.

Snapshot per lo sviluppo (`SCOVA_SNAPSHOT=<cartella>`, cronologia in una cartella temporanea, mai quella vera): `SCOVA_RESULTS=<json della CLI>` + `SCOVA_QUERY`, `SCOVA_NEW`, `SCOVA_DEMO`, `SCOVA_TABS`, `SCOVA_SELECT`, `SCOVA_SEARCH` / `SCOVA_SEARCH2` (due ricerche vere insieme), `SCOVA_VERIFY`, `SCOVA_ANIM=add|close|select`, `SCOVA_APPEARANCE=light|dark`, `SCOVA_POPUP=<i>` (apre la descrizione del risultato i), `SCOVA_SAVED=<n>` (mette i primi n risultati nella lista), `SCOVA_TASTE=<i,j,...>` (salva quei risultati prima che l'elenco si formi, per provare l'ordine per gusti), `SCOVA_OPEN=1` / `SCOVA_RESIZE=1` (tempi dei fotogrammi all'arrivo dei risultati e ridimensionando la finestra, in `open.txt` / `resize.txt`), `SCOVA_SCROLL=1` (scorre l'elenco per 8 s e scrive i tempi dei fotogrammi in `scroll.txt`). Elenco completo in `Sources/ScovaApp/Snapshots.swift`.

## Comando di test

```bash
swift build
.build/debug/scova selftest
.build/debug/scova variants "benq w1070"
.build/debug/scova match "benq w1070" "Proiettore Benq W 1070"
.build/debug/scova search "benq w1070" --sites subito,vinted --json risultati.json
```

`--max N` cambia il tetto di annunci per sito, `--quiet` stampa solo il riepilogo.

Per lo sviluppo: `scova traits <file.json> [--n N]` (conteggio degli attributi con esempi spiegati), `scova vinted-details <url>` (foto e descrizione di un annuncio Vinted), `scova vinted-raw "<ricerca>"` e `scova vinted-item <url> <chiave>` (dati grezzi delle pagine).

## Limiti noti (fase 1)

- I segnali di accessorio sono regole: un accessorio con un titolo insolito ("Smallrig Sony A7iii Griffverlängerung") passa per pulito, a meno che il prezzo basso lo tradisca.
- I nomi alternativi aiutano poco sui modelli già scritti in modo uniforme: per la A7 III "ilce 7m3" ha portato 1 annuncio nuovo.
- Su Vinted la rilevanza si basa solo sul titolo e sul campo marca.
- La strada della verifica umana su Vinted (`needsVerification`) non è mai stata provata davvero: nei test non è comparso nessun captcha.
- Le immagini di Subito arrivano in AVIF (macOS 15 le legge).
