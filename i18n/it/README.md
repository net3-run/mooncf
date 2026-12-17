# mooncf

Progetto minimo e pratico di MoonBit `wasm-gc` con `workerd` standalone. Attualmente sono già funzionanti il routing HTTP, le stringhe zero-copy tramite JS String Builtins, il `fetch` asincrono via JSPI e le connessioni TCP con `cloudflare:sockets`. Dopo l'ottimizzazione, la dimensione del file `.wasm` è di 4,0 KB (1,8 KB con compressione Brotli).

Sulla base di questa baseline, il passo successivo del progetto sarà l'incapsulamento, tramite Cloudflare `connect()`, delle librerie di connessione native per PostgreSQL (Wire Protocol v3) e Redis (RESP2 / RESP3) destinate all'uso con MoonBit `wasm-gc`.

## 1. Contesto

Cloudflare Workers e il relativo runtime open source `workerd` operano su V8 Isolates, con limiti rigorosi sulla dimensione dei pacchetti di script e sui tempi di avvio a freddo. In un ambiente del genere, l'introduzione di linguaggi non-JavaScript si è finora scontrata principalmente con tre problemi:

- **Dimensione del runtime**: i linguaggi con garbage collection (ad esempio Go) richiedono solitamente di includere nel file `.wasm` sia il runtime sia il GC, con dimensioni che spesso raggiungono diversi MB; Rust, pur essendo più compatto, impone di gestire ownership e il codice collante di `wasm-bindgen` nella logica applicativa.
- **Overhead di codifica/decodifica delle stringhe**: il Wasm tradizionale non dispone di un tipo di stringa nativo; a ogni passaggio di stringhe tra JS e Wasm è necessario eseguire conversioni UTF-8 / UTF-16 e copie di memoria nella memoria lineare.
- **Adattamento I/O asincrono**: la logica edge fa ampio uso di `fetch` e connessioni di rete; il tradizionale Wasm sincrono non può attendere direttamente un `Promise` di JS, e l'impiego di Asyncify per l'istruzione aumenterebbe ulteriormente le dimensioni del prodotto finale.

MoonBit, abbinato a tre funzionalità di WebAssembly, risolve contemporaneamente queste tre tipologie di problemi:

- **WasmGC**: la disposizione degli oggetti e il garbage collection sono delegati direttamente al motore host V8, senza necessità di includere un runtime nel `.wasm`.
- **JS String Builtins**: tramite `wasm:js-string` e `wasm:js/string-constants`, i `String` di MoonBit corrispondono direttamente agli oggetti stringa JS di V8, consentendo il passaggio e il ritorno di parametri senza copie.
- **JSPI (JavaScript Promise Integration)**: tramite `WebAssembly.Suspending` e `WebAssembly.promising`, V8 sospende e riprende lo stack di chiamata Wasm, consentendo a MoonBit di invocare le API asincrone dell'host con una sintassi sincrona ordinaria.

Le prime versioni di `workerd` non trasmettevano le opzioni di compilazione necessarie per i JS String Builtins al caricamento di moduli `.wasm` statici, causando il fallimento dell'istanziazione dei moduli con `wasm:js-string`. La nuova versione di `workerd` (versione verificata in questo articolo: `workerd@1.20261216.1` / V8 `16.0.141.12`) introduce il flag di compatibilità `wasm_esm_integration_builtins` e fornisce nativamente JSPI, permettendo a questa combinazione di funzionare completamente sia in locale che in produzione.

## II. Obiettivi

1. Fornire un template di progetto minimo per MoonBit `wasm-gc` + `workerd`, direttamente scomponibile e riutilizzabile.
2. Verificare l'interoperabilità zero-copy di `JS String Builtins` con ASCII, caratteri cinesi e coppie surrogate di emoji.
3. Verificare il collegamento tramite JSPI tra `fetch` asincrono e le connessioni TCP in uscita di `cloudflare:sockets`.
4. Indicare i parametri di ottimizzazione delle dimensioni per `moon-wasm-opt`, i test automatizzati locali e lo script di pubblicazione tramite Cloudflare API, gettando le basi per la successiva incapsulazione di librerie di connessione a PostgreSQL / Redis.

## III. Struttura e toolchain

### Relazioni di chiamata

```mermaid
flowchart TD
    Client["Client HTTP (curl / browser)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — Routing HTTP"]
        WasmJS["src/worker/wasm.js — Wrapper JSPI (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"Chiamata a funzione esportata"| WasmJS
        WasmJS <-->|"String zero-copy (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (sospensione/ripristino JSPI)"| Upstream
        Wasm -.->|"env.tcp (sospensione/ripristino JSPI)"| TcpJS
    end

    TcpJS -->|"connect() TCP in uscita"| TcpSrv["Servizio TCP (127.0.0.1:19999 / Internet pubblico)"]
```

`index.js` gestisce la ricezione delle richieste e la distribuzione del routing, `wasm.js` istanzia il `.wasm` e collega le capacità asincrone tramite JSPI; l'elaborazione delle stringhe e l'assemblaggio dei risultati avvengono in `_build/mooncf.wasm`.

### Elenco directory

**Codice sorgente MoonBit (`src/`)**

- `src/moon.pkg`: configurazione del pacchetto radice, dichiara il tipo `foreign_library` e le opzioni di collegamento per `wasm-gc`
- `src/app.mbt`: esporta `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` e `moon.pkg`, concatenamento di stringhe e analisi Unicode
- `src/fetch/`: `fetch.mbt` e `moon.pkg`, importano `env.fetch` e restituiscono un riassunto della risposta
- `src/tcp/`: `tcp.mbt` e `moon.pkg`, importano `env.tcp` e restituiscono un riepilogo della risposta TCP

**Livello host del Worker (`src/worker/`)**

- `src/worker/index.js`: punto di ingresso di `workerd` e routing HTTP
- `src/worker/wasm.js`: istanzia il WASM e incapsula `fetch` / `tcp` tramite JSPI
- `src/worker/tcp.js`: implementazione di lettura/scrittura per `connect()` di `cloudflare:sockets`
- `src/worker/upstream.js`: Worker upstream con ritardo tramite `scheduler.wait()`

**Configurazioni e script (directory radice e `lib/`)**

- `workerd.capnp`: configurazione locale autonoma per `workerd`
- `moon.mod`, `package.json`: elenco dei moduli MoonBit e delle dipendenze Bun
- `build.js` / `lib/build.js`: compila MoonBit, comprime con `moon-wasm-opt` e calcola le dimensioni Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: controllo degli import statici e test di integrazione con `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: avvio del `workerd` locale e del servizio TCP echo
- `dist.js` / `lib/cloudflare.js`: caricamento del Worker tramite l'API Cloudflare e verifica in produzione

### Versione della toolchain

| Strumento | Versione |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## 4. Procedura passo dopo passo

### Passo 1: Avvio iniziale

Dopo l'installazione delle dipendenze, eseguire `./test.js` per verificare che MoonBit, Bun e `workerd` collaborino correttamente in locale:

```sh
bun install
./test.js
```

Superato il test, l'output sarà il seguente:

```text
PASSED moon-build-release-wasm-opt: 6.2 KB -> 4.0 KB (saved 2.2 KB, 35.9%), br=1.8 KB
PASSED wasm-js-string-builtins-imports
PASSED workerd-start
PASSED http-root
PASSED http-hello-unicode-string
PASSED http-echo-post-body
PASSED string-analyze-builtins
PASSED string-analyze-empty
PASSED async-fetch-jspi
PASSED tcp-connect-local
PASSED http-not-found
PASSED http-method-not-allowed

SUMMARY passed=12 failed=0 skipped=0
```

Per richiedere manualmente i vari percorsi, eseguire `./dev.js` per avviare il servizio locale. Lo script ascolta simultaneamente su `127.0.0.1:8787` (HTTP) e `127.0.0.1:19999` (TCP echo):

```sh
./dev.js
```

Successivamente è possibile verificare le interfacce con `curl`:

```sh
# Stato di supporto del runtime, delle funzioni esportate e di JSPI
curl http://127.0.0.1:8787/

# Passare un parametro in cinese, restituisce una stringa di saluto
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Analisi di stringhe miste ASCII, cinese ed Emoji
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# Round-trip di testo multiriga tramite POST
curl -X POST --data-binary 'line1
Ciao 👋' http://127.0.0.1:8787/echo

# Richiesta asincrona tramite JSPI all'interfaccia upstream con ritardo
curl 'http://127.0.0.1:8787/fetch'

# Richiesta al servizio TCP echo locale sulla porta 19999 tramite JSPI e connect()
curl 'http://127.0.0.1:8787/tcp'

# Invio di una richiesta HTTP/1.0 grezza a example.com:80 tramite TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Il codice del repository è stato anche distribuito su <https://mooncf-app.5kk.workers.dev/>: sostituire `http://127.0.0.1:8787` nei comandi sopra con l'indirizzo di produzione per accedervi direttamente (i limiti TCP in produzione sono descritti al passo 4).

### Passo 2: Zero-copy delle stringhe (JS String Builtins)

Senza gli String Builtins di JS, lo scambio di stringhe tra JS e Wasm richiede conversioni di codifica e copie attraverso la memoria lineare. Con questa funzione abilitata, la `String` di MoonBit corrisponde direttamente a un riferimento JS stringa nativo di V8, e il passaggio di parametri, i valori di ritorno e la concatenazione di stringhe non copiano più la memoria lineare.

Il file di configurazione del pacchetto radice `src/moon.pkg` è il seguente:

```moonbit
pkgtype(kind: "foreign_library")

import {
  "mooncf/src/text" @text,
  "mooncf/src/fetch" @fetch,
  "mooncf/src/tcp" @tcp,
}

options(
  link: {
    "wasm-gc": {
      "use-js-builtin-string": true,
      "imported-string-constants": "wasm:js/string-constants",
    },
  },
)
```

`foreign_library` indica che il pacchetto radice viene compilato come modulo di libreria da chiamare dall'host. I sottopacchetti `src/text/moon.pkg`, `src/fetch/moon.pkg` e `src/tcp/moon.pkg` sono dichiarati come `pkgtype(kind: "library")` e configurati con le stesse opzioni di linking `wasm-gc`.

`src/app.mbt` usa `#export_name(...)` per esportare la funzione di ingresso; `src/text/text.mbt` utilizza direttamente i metodi standard delle stringhe:

```moonbit
///|
pub fn hello(name : String) -> String {
  "Hello, " + name + "! 👋"
}

///|
pub fn analyze(text : String) -> String {
  let code_units = text.length()
  let code_points = text.char_length()
  let first = match text.get_char(0) {
    Some(c) => c.to_string()
    None => "<empty>"
  }
  let prefix = text.clamped_view(start=0, end=3).to_owned()
  let reversed = text.rev()
  "code_units=" +
  code_units.to_string() +
  "|code_points=" +
  code_points.to_string() +
  "|first=" +
  first +
  "|prefix=" +
  prefix +
  "|reversed=" +
  reversed
}
```

Passando `"Hello 世界 👋"`, `/analyze` restituisce `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. L'emoji `👋` occupa 2 unità di codice UTF-16, quindi `length()` è `11`, `char_length()` che conta per punti di codice Unicode è `10`, e `rev()` non spezza le coppie di surrrogati.

Il lato host deve abilitare il flag di compatibilità in `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Se questo flag manca, `workerd` tratterà `wasm:js-string` come una normale import lookup, causando il fallimento dell'istantiazione.

Analizzando `_build/mooncf.wasm` con `lib/wasm.js` si possono vedere tutte le import statiche:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 global di costanti stringa
```

Accedendo a `GET /` in runtime con `workerd`, `WebAssembly.Module.imports()` restituirà solo `env`, poiché builtins e costanti di stringa sono già forniti direttamente dall'embedder.

### Passo 3: `fetch` asincrono (JSPI)

`moonbitlang/core/async` attualmente non ha un'implementazione dell'event loop per `wasm-gc`; chiamare direttamente `@async.sleep` restituirà l'errore `sleep() is unimplemented on WASM backend`. Il progetto adotta JSPI per integrare l'I/O asincrono: il lato MoonBit mantiene la scrittura di funzioni sincrone, durante l'attesa V8 sospende e riprende lo stack delle chiamate Wasm.

Prima di tutto, dichiara nella `src/fetch/fetch.mbt` la funzione di importazione host `env.fetch` con firma sincrona:

```moonbit
///|
fn host_fetch(path : String) -> String = "env" "fetch"

///|
pub fn summarize(path : String) -> String {
  let body = host_fetch(path)
  let size = body.length()
  let preview = body.clamped_view(start=0, end=32).to_owned()
  "moonbit-fetched(" + preview + ") size=" + size.to_string()
}
```

Successivamente, prepara l'involucro JSPI su entrambi i lati in `src/worker/wasm.js`: le importazioni asincrone vengono avvolte con `WebAssembly.Suspending`, gli entry point asincroni vengono esportati con `WebAssembly.promising` come funzione che restituisce una `Promise`:

```js
const imports = {
  env: {
    fetch: new WebAssembly.Suspending(async (path) => {
      const response = await env.UPSTREAM.fetch(new Request("http://upstream" + path));
      return await response.text();
    }),
    tcp: new WebAssembly.Suspending(async (host, port, request) => {
      try {
        return await tcpExchange(host, port, request);
      } catch (error) {
        return "TCP_ERROR: " + String(error?.message ?? error);
      }
    }),
  },
};
const instance = new WebAssembly.Instance(wasmModule, imports);
const ex = instance.exports;
return {
  hello: ex.hello,
  analyze: ex.analyze,
  fetchSummary: WebAssembly.promising(ex.fetch_summary),
  tcpExchange: WebAssembly.promising(ex.tcp_exchange),
};
```

Per verificare il processo di sospensione e ripresa, `src/worker/upstream.js` utilizza `await scheduler.wait(ms)` per creare un ritardo asincrono reale:

```js
export default {
  async fetch(request) {
    const url = new URL(request.url);
    if (url.pathname !== "/delay") {
      return Response.json({ error: "not_found" }, { status: 404 });
    }
    const ms = Number(url.searchParams.get("ms") ?? 200);
    const body = url.searchParams.get("text") ?? "upstream ok";
    await scheduler.wait(ms);
    return new Response(body, {
      headers: { "content-type": "text/plain; charset=utf-8" },
    });
  },
};
```

Alla richiesta di `/fetch?path=/delay?ms=300&text=...`, V8 entra in Wasm tramite `fetchSummary`, chiama `host_fetch` che incontra l'importazione `Suspending` e sospende lo stack frame corrente; quando la risposta di `upstream.js` viene restituita, V8 ripristina lo stack frame, continua a eseguire `summarize` e infine risolve la `Promise`.

### Passo 4: TCP nativo (`cloudflare:sockets`)

Il TCP in uscita riusa lo stesso meccanismo JSPI. `src/tcp/tcp.mbt` dichiara l'importazione `host_tcp` e restituisce un abstract dei primi 64 caratteri:

```moonbit
///|
fn host_tcp(host : String, port : Int32, request : String) -> String = "env" "tcp"

///|
pub fn exchange(host : String, port : Int32, request : String) -> String {
  let response = host_tcp(host, port, request)
  let size = response.length()
  let preview = response.clamped_view(start=0, end=64).to_owned()
  "moonbit-tcp(" + preview + ") size=" + size.to_string()
}
```

`src/worker/tcp.js` chiama `connect()` di Cloudflare Workers per stabilire la connessione e leggere/scrivere dati di flusso, con un limite di lettura singolo di `MAX_BYTES = 65536`; alla fine chiude lo socket nel blocco `finally`:

```js
import { connect } from "cloudflare:sockets";

const socket = connect({ hostname: host, port }, { secureTransport: "off" });
try {
  await socket.opened;
  const writer = socket.writable.getWriter();
  await writer.write(encoder.encode(request));
  const reader = socket.readable.getReader();
  ...
} finally {
  socket.close();
}
```

`src/worker/wasm.js` protegge `tcpExchange` con `try/catch`; in caso di eccezione di connessione restituisce a MoonBit `"TCP_ERROR: <messaggio di errore>"`.

Per l'esecuzione locale è necessario consentire a `workerd` di accedere al loopback e alla rete locale. `workerd.capnp` configura il servizio `internet`:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Il relativo `lib/tcp-server.js` ascolta su `127.0.0.1:19999`; ricevenuti i dati, restituisce `"echo:" + payload` e chiude la connessione. Con un `workerd` locale indipendente, tutti i test su `/tcp` superano; l'account di test corrente, eseguendo `connect()` su Cloudflare in produzione, restituisce `TCP_ERROR: proxy request failed`, pertanto `./dist.js` salta di default la verifica TCP in produzione; è possibile forzarla con `CF_TEST_TCP=1 ./dist.js`.

### Fase 5: ottimizzazione delle dimensioni (`moon-wasm-opt`)

`lib/build.js`, dopo la compilazione `release`, invoca `moon-wasm-opt` (Binaryen 125), incluso nella toolchain di MoonBit, per un'ulteriore ottimizzazione:

| Fase | Dimensione |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (riduzione di 2.2 KB, -35.9%) |
| Dopo compressione Brotli | `1.8 KB` |

I comandi utilizzati sono i seguenti:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

I parametri si dividono in tre gruppi per funzione:

- `--enable-gc --enable-reference-types --enable-multivalue`: abilitano WasmGC, i tipi di riferimento e il supporto ai valori multipli.
- `-O4 --converge`: ottimizzazione di livello massimo, iterata finché le dimensioni non variano più.
- `--strip-debug --strip-producers --strip-target-features`: rimuovono le informazioni di debug e le sezioni di metadati non necessarie al runtime.

Due categorie di pass non possono essere abilitate: `--gto` / `--remove-unused-types` / `--type-merging` richiedono l'ipotesi `--closed-world` e comprometterebbero i moduli di libreria con `imports` verso l'host; `--minify-imports` riscriverebbe i nomi delle importazioni, violando le convenzioni di binding tra moduli e API integrate di `workerd`.

### Fase 6: routing, test e distribuzione

#### Routing HTTP

| Metodo | Percorso | Descrizione |
| --- | --- | --- |
| `GET` | `/` | Informazioni su runtime, esportazioni Wasm e supporto JSPI |
| `GET` | `/hello?name=World` | La stringa viene passata a MoonBit per comporre un saluto, che viene restituito |
| `GET` | `/analyze?text=Hello%20世界%20👋` | Lunghezza UTF-16, numero di punti di codice, primo carattere, primi 3 caratteri, risultato dell'inversione |
| `POST` | `/echo` | La stringa del corpo della richiesta viene restituita invariata (per metodi non POST restituisce `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit chiama `UPSTREAM.fetch` del upstream tramite JSPI |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit chiama `cloudflare:sockets` tramite JSPI |
| Altro | Altri percorsi | Restituisce `404` `{ error: "not_found" }` |

#### Test automatizzati e distribuzione

`./test.js` esegue in sequenza tre verifiche: compilazione e controllo della riduzione delle dimensioni, verifica statica delle 5 esportazioni di `wasm:js-string` e delle costanti di `wasm:js/string-constants`, avvio di `workerd` e del servizio TCP echo locale per eseguire tutti i casi HTTP/JSPI/TCP in `lib/cases.js`.

La distribuzione in produzione è gestita da `./dist.js` e `lib/cloudflare.js`, che chiamano direttamente la REST API v4 di Cloudflare Workers senza necessità di installare `wrangler`. Prima della distribuzione, esportare `CF_ID` e `CF_TOKEN` in `~/.config/token/cf.js` (o in un percorso specificato tramite `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API Token con permessi di modifica dei Workers";
```

Dopo l'esecuzione di `./dist.js`, lo script ricompila e ottimizza il `.wasm`, carica `mooncf-upstream` e `mooncf-app`, associa `UPSTREAM`, abilita i sottodomini `workers.dev` di entrambi, quindi esegue la validazione `onlineCases` sull'indirizzo di produzione.

#### Comandi comuni

| Comando | Descrizione |
| --- | --- |
| `bun install` | Installa le dipendenze (incluso `workerd`) |
| `./build.js` | Compila, ottimizza ed esporta il `.wasm` con le dimensioni in Brotli |
| `./test.js` | Esegue la compilazione, gli import statici e i test di integrazione locali |
| `./dev.js` | Avvia il `workerd` locale (`127.0.0.1:8787`) e il servizio TCP echo (`127.0.0.1:19999`) |
| `./dist.js` | Distribuisce su Cloudflare ed esegue la validazione in produzione |
| `CF_TEST_TCP=1 ./dist.js` | Distribuisce ed esegue in modo forzato la validazione TCP in produzione |

## 5. Pianificazione dei prossimi passi

Il progetto attuale ha già validato l'interazione tra `wasm-gc`, JS String Builtins, JSPI e `cloudflare:sockets`. In futuro si prevede di estendere queste capacità in librerie client indipendenti per PostgreSQL e Redis:

1. **Livello di trasferimento stream di byte (`mooncf/socket`)**: trasformare l'attuale singola richiesta testuale in un ponte di lettura/scrittura per stream di byte binari a connessione persistente (`Bytes` / `Uint8Array`), con supporto per `secureTransport: "off" | "on" | "starttls"`, upgrade `socket.startTls()` e gestione dei timeout.
2. **Client Redis (`mooncf/redis`)**: implementazione in puro MoonBit di parsing e codifica in streaming per RESP2 / RESP3, con supporto per `AUTH` / `HELLO`, comandi KV/Hash/List/ZSet comuni, Pipeline e `MULTI` / `EXEC`.
3. **Client PostgreSQL (`mooncf/pg`)**: implementazione in puro MoonBit del Wire Protocol v3, incluso `SSLRequest`, `StartupMessage`, autenticazione Cleartext / MD5 / SCRAM-SHA-256, query parametriche Simple/Extended Query, transazioni e decodifica dei tipi comuni.

## 6. Riferimenti

- [Blog ufficiale MoonBit: supporto per JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Documentazione ufficiale MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Repository della proposta WebAssembly GC](https://github.com/WebAssembly/gc)
- [Proposta WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [Proposta WebAssembly JavaScript Promise Integration (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [Blog ufficiale V8: Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Repository open source Cloudflare workerd](https://github.com/cloudflare/workerd)
- [Documentazione Cloudflare Workers: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Documentazione Cloudflare Workers: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Indirizzo di demo online di mooncf](https://mooncf-app.5kk.workers.dev/)
