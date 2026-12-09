# Findit e i modelli linguistici: resoconto e proposta

Dicembre 2026. Solo resoconto e proposta: nessun codice scritto, nessun modello scaricato.

## Resoconto: cosa c'è oggi

**Nessuna funzione dell'app usa un LLM.** Tutto ciò che sembra "capire" un annuncio è fatto da regole scritte a mano:

| Cosa | Come funziona oggi | Dove |
|---|---|---|
| Rilevanza (esatto, variante, solo descrizione, debole) | codici del modello, grafie, parole della ricerca | `QueryPlan.match` |
| Probabili accessori | parole da accessorio in 5 lingue, più modelli nel titolo | `Analyzer` |
| Prezzo sospetto | sotto un quarto della mediana dei match puliti | `Analyzer` |
| Nomi alternativi (seconda passata) | statistica sui codici che ricorrono nei titoli giusti | `Analyzer.aliasCandidates`, `SearchEngine` |
| Etichette sulle foto (10 attributi) | frasi in 8 lingue con negazioni ("non è rotto", "garanzia scaduta") | `Traits.swift` |

Del modello locale esiste solo la decisione scritta nel README: llama.cpp (`llama-server`) con un modello GGUF da 3-4 miliardi di parametri, scelto con un confronto su annunci veri. MLX è escluso perché sul Mac ci sono solo i Command Line Tools.

Fatti che pesano sulla proposta:
- **Il Mac è un M1 con 8 GB.** Un modello da 4 miliardi quantizzato a 4 bit occupa circa 2,5-3 GB in memoria e scrive indicativamente 15-25 parole al secondo. Leggere un annuncio (circa 300 parole in ingresso, 80 in uscita) richiede alcuni secondi: centinaia di annunci a ogni ricerca sono troppi.
- **`llama-server` non è installato.** Servono due scaricamenti (il programma e il modello), da approvare prima.
- **Vinted non dà la descrizione nei risultati.** Per leggerla serve aprire la pagina di ogni annuncio, una alla volta, nella stessa vista delle ricerche. Analizzare tutto Vinted vorrebbe dire centinaia di pagine aperte e più rischio di verifiche umane. Subito invece dà la descrizione completa nei risultati.
- Le regole sbagliano in modi prevedibili: "vendo a parte la gabbia" non è un accessorio venduto da solo, "batteria non inclusa" non è un guasto, un titolo vago può essere il prodotto giusto. Un modello che legge la frase intera corregge proprio questi casi.

## Proposta

Principi: tutto in locale, niente esce dal Mac; il modello lavora **su richiesta o su pochi annunci scelti**, mai su tutta la ricerca; i risultati si salvano per annuncio (stesso testo, nessuna nuova lettura); l'app funziona uguale senza modello.

### Funzioni, in ordine di valore e costo

1. **"Leggi per me" nel popup della descrizione** (su richiesta, un annuncio):
   - stato vero e difetti citati;
   - cosa è incluso (solo corpo, batteria, caricatore, scatola);
   - numeri utili: scatti, ore della lampada, anno, scontrino;
   - motivo della vendita;
   - segnali di truffa: solo bonifico, contatto fuori dal sito, corriere "suo", prezzo troppo basso.

   Risposta in 3-6 righe con le etichette "cartoncino" confermate o smentite. È il caso più economico (un annuncio, quando lo apri) e copre anche Vinted, perché il popup la descrizione la legge già.
2. **Verifica delle etichette sui gruppi delicati.** Su "Con problemi", "Prezzo sospetto", "Solo nella descrizione" e i "nome simile", il modello conferma o smentisce le regole e dice se l'annuncio è il prodotto, un accessorio o un ricambio:
   - di solito sono 10-40 annunci, in coda in background con il progresso visibile;
   - solo Subito più gli annunci Vinted già aperti, senza aprire pagine nuove.

   Toglie gran parte dei falsi allarmi.
3. **Punteggio "affare".** Il prezzo confrontato con la mediana *e* con quello che il modello ha letto (stato, accessori inclusi, scatti), applicato ai migliori N. Nasce un gruppo "Possibili affari" in cima, con una riga sul perché. Dipende dalle funzioni 1 e 2.
4. **Capire la ricerca.** Prima di cercare, il modello propone:
   - nomi alternativi (ILCE-7M3 per A7 III);
   - nomi del prodotto nelle altre lingue di Vinted;
   - parole da escludere.

   Li vedi e li modifichi; completa la seconda passata statistica, non la sostituisce.
5. **Riassunto della ricerca.** Due righe in cima, per esempio "4 corpi puliti tra 850 e 1.000 €, il più economico ha 15.000 scatti; 2 venduti per ricambi".
6. **Bozza di domanda al venditore**, per esempio "Quanti scatti ha? È inclusa la batteria?". Solo testo da copiare: l'app non invia nulla.

### Come si costruisce

- **Motore.** `llama-server` (binario ufficiale di llama.cpp per macOS arm64, con Metal già compilato), avviato dall'app solo quando serve, in ascolto solo su `127.0.0.1` e chiuso dopo 5 minuti senza uso per liberare memoria su 8 GB. Le risposte usano JSON con schema fisso (grammar di llama.cpp): niente testo libero da interpretare.
- **Modello.** Due o tre candidati da 3-4 miliardi forti nelle lingue europee (oggi per esempio Qwen3 4B e Gemma 3 4B, da ricontrollare al momento del download), quantizzati Q4. La scelta si fa con un confronto su circa 60 annunci veri dalle ricerche già salvate:
  - io preparo le risposte giuste e tu le controlli;
  - si misurano precisione e secondi per annuncio.
- **Dove sta il codice.**
  - In ScovaCore: un `ListingReader` con il prompt, lo schema e una cache per id dell'annuncio più l'impronta del testo.
  - Nella CLI: `scova read <file.json>` per provarlo come le altre funzioni.
  - Nell'app: la sezione nel popup e il lavoro in coda per la funzione 2.
- **Impostazioni.** Il modello si attiva e si disattiva, e si vede quanto spazio occupa. Senza modello restano le regole di oggi.

### Fasi

| Fase | Cosa | Serve da te |
|---|---|---|
| A | Motore, confronto tra modelli, "Leggi per me" nel popup (funzione 1) | OK ai due scaricamenti (ti dico prima file, fonte e dimensione), controllo delle risposte del confronto |
| B | Verifica dei gruppi delicati in background (2) | niente |
| C | Affari e riassunto (3, 5), poi capire la ricerca (4) e la bozza di domanda (6) | scegliere quali tenere |
