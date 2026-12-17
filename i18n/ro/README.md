# mooncf

Proiect minim de punere în practică pentru MoonBit `wasm-gc` și `workerd` standalone. În prezent au fost implementate cu succes rutarea HTTP, șiruri de caractere fără copiere prin JS String Builtins, `fetch` asincron prin JSPI și conexiuni TCP prin `cloudflare:sockets`; după optimizare, dimensiunea fișierului `.wasm` este de 4,0 KB (1,8 KB după compresia Brotli).

Pe baza acestui nivel de referință, următorul pas al proiectului va fi crearea de biblioteci native de conectare la PostgreSQL (Wire Protocol v3) și Redis (RESP2 / RESP3), destinate utilizării cu MoonBit `wasm-gc`, encapsulate pe baza `connect()` de la Cloudflare.

## I. Context

Cloudflare Workers și motorul de rulare open-source `workerd` rulează pe V8 Isolates, cu limite stricte privind dimensiunea pachetului de scripturi și timpul de pornire la rece. Într-un astfel de mediu, introducerea limbajelor care nu sunt JavaScript s-a lovit anterior în principal de trei obstacole:

- **Dimensiunea motorului de rulare**: limbajele cu colectare de gunoi (de exemplu, Go) trebuie, de obicei, să încapsuleze motorul de rulare și GC în fișierul `.wasm`, ceea ce duce adesea la dimensiuni de câțiva MB; Rust are o dimensiune redusă, dar logica de business necesită gestionarea proprietății și a codului de legătură `wasm-bindgen`.
- **Costul de codificare/decodificare a șirurilor**: Wasm-ul tradițional nu are un tip nativ pentru șiruri, astfel că la fiecare transmitere de șir între JS și Wasm trebuie efectuate conversii UTF-8 / UTF-16 și copieri de memorie în memoria liniară.
- **Adaptarea I/O asincron**: logica de la margine depinde în mare măsură de `fetch` și de conexiunile de rețea; Wasm-ul tradițional, sincron, nu poate aștepta direct un `Promise` din JS, iar trecerea la instrumentarea Asyncify mărește dimensiunea produsului final.

MoonBit, împreună cu trei caracteristici WebAssembly, rezolvă simultan toate cele trei tipuri de probleme:

- **WasmGC**: aranjarea obiectelor și colectarea de gunoi sunt predate direct motorului gazdă V8, nefiind necesară includerea unui motor de rulare în `.wasm`.
- **JS String Builtins**: prin `wasm:js-string` și `wasm:js/string-constants`, tipul `String` din MoonBit corespunde direct obiectelor de tip șir JS din V8, permițând transmiterea și returnarea parametrilor fără copiere.
- **JSPI (JavaScript Promise Integration)**: prin `WebAssembly.Suspending` și `WebAssembly.promising`, V8 suspendă și reia stiva de apeluri Wasm, permițând ca MoonBit să apeleze API-urile asincrone ale gazdei folosind o sintaxă sincronă obișnuită.

În versiunile timpurii, `workerd` nu transmitea opțiunile de compilare necesare pentru JS String Builtins la încărcarea modulelor `.wasm` statice, ceea ce ducea la eșecul instanțierii modulelor care foloseau `wasm:js-string`. Noua versiune de `workerd` (versiunea testată în acest articol: `workerd@1.20261216.1` / V8 `16.0.141.12`) a adăugat indicatorul de compatibilitate `wasm_esm_integration_builtins` și oferă acum suport nativ pentru JSPI, permițând acestei combinații să ruleze complet atât local, cât și în mediul de producție.

## II. Obiective

1. Furnizarea unui șablon minim de proiect MoonBit `wasm-gc` + `workerd`, care poate fi descompus și reutilizat direct.
2. Validarea comunicării fără copiere a `JS String Builtins` pentru ASCII, chineză și perechi de caractere emoji.
3. Validarea punții asincrone prin JSPI pentru `fetch` și conexiunile TCP de ieșire prin `cloudflare:sockets`.
4. Furnizarea parametrilor de optimizare a dimensiunii pentru `moon-wasm-opt`, a testelor automate locale și a scripturilor de publicare prin API-ul Cloudflare, pentru a pune bazele viitoarelor biblioteci de conectare la PostgreSQL / Redis.

## III. Arhitectură și lanț de instrumente

### Relații de apelare

```mermaid
flowchart TD
    Client["Client HTTP (curl / browser)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — Rutare HTTP"]
        WasmJS["src/worker/wasm.js — Împachetare JSPI (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4,0 KB)"]
        Upstream["src/worker/upstream.js — Legare serviciu UPSTREAM"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"apelează funcția exportată"| WasmJS
        WasmJS <-->|"String fără copiere (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (suspendare/restaurare JSPI)"| Upstream
        Wasm -.->|"env.tcp (suspendare/restaurare JSPI)"| TcpJS
    end

    TcpJS -->|"connect() TCP de ieșire"| TcpSrv["Serviciu TCP (127.0.0.1:19999 / internet)"]
```

`index.js` se ocupă de primirea cererilor și de distribuirea rutelor, `wasm.js` se ocupă de instanțierea fișierului `.wasm` și de puntea asincronă prin JSPI, iar procesarea șirurilor și asamblarea rezultatelor se execută în `_build/mooncf.wasm`.

### Lista directoarelor

**Cod sursă MoonBit (`src/`)**

- `src/moon.pkg`: configurația pachetului rădăcină, declară tipul `foreign_library` și opțiunile de legătură `wasm-gc`
- `src/app.mbt`: exportă `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` și `moon.pkg`, pentru concatenarea șirurilor și analiza Unicode
- `src/fetch/`: `fetch.mbt` și `moon.pkg`, pentru importarea `env.fetch` și returnarea unui rezumat al răspunsului
- `src/tcp/`: `tcp.mbt` și `moon.pkg`, importă `env.tcp` și returnează un rezumat al răspunsului TCP

**Stratul gazdă Worker (`src/worker/`)**

- `src/worker/index.js`: punctul de intrare `workerd` și rutarea HTTP
- `src/worker/wasm.js`: instanțiază WASM și împachetează `fetch` / `tcp` cu JSPI
- `src/worker/tcp.js`: implementarea citirii/scrierii pentru `connect()` din `cloudflare:sockets`
- `src/worker/upstream.js`: Worker upstream cu întârziere prin `scheduler.wait()`

**Configurații și scripturi (directorul rădăcină și `lib/`)**

- `workerd.capnp`: configurație locală independentă pentru `workerd`
- `moon.mod`, `package.json`: lista de module MoonBit și a dependențelor Bun
- `build.js` / `lib/build.js`: compilează MoonBit, comprimă cu `moon-wasm-opt` și calculează dimensiunea Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: verificarea importurilor statice și testele de integrare cu `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: pornirea unui `workerd` local și a unui serviciu TCP echo
- `dist.js` / `lib/cloudflare.js`: Încarcarea Worker-ului prin Cloudflare API și verificarea online

### Versiunile lanțului de instrumente

| Instrument | Versiune |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## IV. Punerea în practică pas cu pas

### Pasul 1: Pornirea inițială

După instalarea dependențelor, rulați `./test.js` pentru a confirma că MoonBit, Bun și `workerd` de pe mașina locală pot colabora corect:

```sh
bun install
./test.js
```

După trecerea testului, se va afișa următorul rezultat:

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

Dacă doriți să solicitați manual fiecare rută, puteți rula `./dev.js` pentru a porni serviciul local. Acest script ascultă simultan pe `127.0.0.1:8787` (HTTP) și `127.0.0.1:19999` (TCP echo):

```sh
./dev.js
```

Apoi puteți folosi `curl` pentru a verifica interfața:

```sh
# Starea de rulare, funcțiile exportate și suportul JSPI
curl http://127.0.0.1:8787/

# Transmiterea unui parametru în chineză, returnarea unui șir de salut
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Analiza unui șir care combină ASCII, chineză și emoji-uri
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# Trimitere și primire de text pe mai multe linii prin POST
curl -X POST --data-binary 'line1
Salut 👋' http://127.0.0.1:8787/echo

# Solicitare asincronă către o interfață cu întârziere prin JSPI
curl 'http://127.0.0.1:8787/fetch'

# Solicitare către serviciul TCP echo de pe portul local 19999 prin JSPI și connect()
curl 'http://127.0.0.1:8787/tcp'

# Trimiterea unei cereri HTTP/1.0 brute către example.com:80 prin TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Codul din depozit a fost, de asemenea, implementat la <https://mooncf-app.5kk.workers.dev/>. Înlocuiți `http://127.0.0.1:8787` din comenzile de mai sus cu adresa online pentru a accesa direct (pentru restricțiile TCP online, consultați pasul 4).

### Pasul 2: Copiere zero a șirurilor (JS String Builtins)

Fără JS String Builtins, schimbul de șiruri între JS și Wasm necesită codare, decodare și copiere prin memoria liniară. După activarea acestei funcționalități, `String` din MoonBit corespunde direct referințelor native de șiruri JS din V8, iar transmiterea parametrilor, returnarea valorilor și concatenarea șirurilor nu mai implică copierea memoriei liniare.

Fișierul de configurare al pachetului rădăcină `src/moon.pkg` este următorul:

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

`foreign_library` indică faptul că pachetul rădăcină este compilat într-un modul de bibliotecă ce poate fi apelat de gazdă. Pachetele copil `src/text/moon.pkg`, `src/fetch/moon.pkg` și `src/tcp/moon.pkg` sunt declarate ca `pkgtype(kind: "library")` și au aceleași opțiuni de legare `wasm-gc`.

`src/app.mbt` folosește `#export_name(...)` pentru a exporta funcția de intrare, iar `src/text/text.mbt` utilizează direct metodele standard pentru șiruri:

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

Când se transmite `"Hello 世界 👋"`, `/analyze` returnează `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Emoji-ul `👋` ocupă 2 unități de cod UTF-16, prin urmare `length()` este `11`, iar `char_length()`, care numără puncte de cod Unicode, este `10`; `rev()` nu va rupe perechi de surrogat.

Pe partea gazdă trebuie activat semnalul de compatibilitate în `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Dacă acest semnal lipsește, `workerd` va trata `wasm:js-string` ca pe un import obișnuit, ceea ce va duce la eșecul instanțierii.

Folosind `lib/wasm.js` pentru a analiza `_build/mooncf.wasm`, se pot vedea toate importurile statice:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 constante de șir global
```

La accesarea `GET /` în timpul rulării `workerd`, `WebAssembly.Module.imports()` va returna doar `env`, deoarece built-in-urile și constantele de șir sunt furnizate direct de embedder.

### Pasul 3: `fetch` asincron (JSPI)

`moonbitlang/core/async` nu dispune în prezent de o implementare a buclei de evenimente `wasm-gc`; apelarea directă a `@async.sleep` va genera eroarea `sleep() is unimplemented on WASM backend`. Acest proiect utilizează JSPI pentru I/O asincron: partea MoonBit menține scrierea funcțiilor sincron, iar în timpul așteptării V8 suspendă și reia stiva de apeluri Wasm.

În primul rând, declară funcția de import gazdă `env.fetch` cu semnătură sincronă în `src/fetch/fetch.mbt`:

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

Apoi, configurează ambalarea JSPI pe ambele părți din `src/worker/wasm.js`: importurile asincrone sunt ambalate cu `WebAssembly.Suspending`, iar intrările asincrone sunt exportate cu `WebAssembly.promising` ca funcții care returnează `Promise`:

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

Pentru a verifica procesul de suspendare și reluare, `src/worker/upstream.js` folosește `await scheduler.wait(ms)` pentru a construi o întârziere asincronă reală:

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

Când se solicită `/fetch?path=/delay?ms=300&text=...`, V8 intră în Wasm prin `fetchSummary`, apelează `host_fetch`, atinge importul `Suspending` și suspendă cadrul de stivă curent; odată ce `upstream.js` returnează răspunsul, V8 reia cadrul de stivă, continuă execuția `summarize` și rezolvă în final `Promise`.

### Pasul 4: TCP nativ (`cloudflare:sockets`)

TCP-ul în direcție externă reutilizează același mecanism JSPI. `src/tcp/tcp.mbt` declară importul `host_tcp` și returnează un rezumat din primele 64 de caractere:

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

`src/worker/tcp.js` apelează `connect()` din Cloudflare Workers pentru a stabili conexiunea și a citi/scrie datele de flux, cu limita de citire unică de `MAX_BYTES = 65536`, închizând socket-ul în `finally` la final:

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

`src/worker/wasm.js` adaugă `try/catch` pentru `tcpExchange`; în caz de excepție de conexiune, returnează către MoonBit `"TCP_ERROR: <mesaj de eroare>"`.

Rulezarea locală necesită permisiunea ca `workerd` să acceseze bucla locală și rețeaua. `workerd.capnp` configurează serviciul `internet`:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Fișierul asociat `lib/tcp-server.js` ascultă pe `127.0.0.1:19999`, scrie înapoi `"echo:" + payload` la primirea datelor și închide conexiunea. Sub `workerd` local independent, toate testele `/tcp` reușesc; contul de testare curent pe Cloudflare în producție execută `connect()` și primește `TCP_ERROR: proxy request failed`, astfel `./dist.js` omitte implicit validarea TCP în producție, se poate forța rularea prin `CF_TEST_TCP=1 ./dist.js`.

### Pasul 5: Optimizarea dimensiunii (`moon-wasm-opt`)

`lib/build.js` invocă `moon-wasm-opt` (Binaryen 125) inclus în lanțul de instrumente MoonBit pentru optimizare secundară după compilarea `release`:

| Etapă | Dimensiune |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (scădere de 2,2 KB, reducere de 35,9%) |
| După comprimare Brotli | `1.8 KB` |

Comanda folosită este următoarea:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Parametrii sunt grupați în trei categorii:

- `--enable-gc --enable-reference-types --enable-multivalue`: activează suportul pentru WasmGC, tipuri de referință și valori multiple de retur.
- `-O4 --converge`: optimizare la nivelul maxim, cu iterații până când dimensiunea nu se mai modifică.
- `--strip-debug --strip-producers --strip-target-features`: elimină informațiile de depanare și segmentele de metadate non-runtime.

Două categorii de pas nu pot fi activate: `--gto` / `--remove-unused-types` / `--type-merging` necesită ipoteza `--closed-world` și ar strica modulele de bibliotecă cu `imports` de gazdă; `--minify-imports` ar rescrie numele importurilor, năruind convențiile de module și legături încorporate ale `workerd`.

### Pasul 6: Rutare, testare și publicare

#### Rutare HTTP

| Metoda | Calea | Descriere |
| --- | --- | --- |
| `GET` | `/` | Informații despre runtime, exporturi wasm și suport JSPI |
| `GET` | `/hello?name=World` | Șirul este transmis către MoonBit, se adaugă un salut prin concatenare, apoi rezultatul este returnat |
| `GET` | `/analyze?text=Hello%20世界%20👋` | Lungime UTF-16, număr de coduri, primul caracter, primele 3 caractere, rezultatul inversat |
| `POST` | `/echo` | Șirul din corpul cererii este trimis și returnat (non-POST returnează `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit apelează upstream `UPSTREAM.fetch` prin JSPI |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit apelează `cloudflare:sockets` prin JSPI |
| Alte | Alte căi | Returnează `404` `{ error: "not_found" }` |

#### Testare automată și publicare

`./test.js` completează succesiv trei etape de validare: compilare și verificare a reducerii dimensiunii, verificare statică a celor 5 exporturi `wasm:js-string` și a constantelor `wasm:js/string-constants`, pornire a `workerd` și a serviciului local TCP echo pentru rulare a tuturor cazurilor HTTP/JSPI/TCP din `lib/cases.js`.

Publicarea în producție este realizată de `./dist.js` și `lib/cloudflare.js` prin apelul direct la Cloudflare Workers REST API v4, fără necesitatea instalării `wrangler`. Înainte de publicare, exportează `CF_ID` și `CF_TOKEN` în `~/.config/token/cf.js` (sau calea specificată prin `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "Token API cu permisiuni de editare pentru Workers";
```

După rularea `./dist.js`, scriptul va recompila și optimiza `.wasm`, va încărca `mooncf-upstream` și `mooncf-app` și le va asocia cu `UPSTREAM`, va activa subdomeniile `workers.dev` pentru ambele, apoi va rula validarea `onlineCases` pe adresele online.

#### Comenzi frecvente

| Comandă | Descriere |
| --- | --- |
| `bun install` | Instalează dependențele (inclusiv `workerd`) |
| `./build.js` | Construiește, optimizează și afișează dimensiunile `.wasm` și Brotli |
| `./test.js` | Rulează testele de construcție, importuri statice și teste de integrare locală |
| `./dev.js` | Pornește `workerd` local (`127.0.0.1:8787`) și serviciul TCP echo (`127.0.0.1:19999`) |
| `./dist.js` | Publică pe Cloudflare și rulează validarea online |
| `CF_TEST_TCP=1 ./dist.js` | Publică și forțează rularea validării TCP online |

## V. Planuri viitoare

Proiectul actual a validat deja modul de colaborare între `wasm-gc`, JS String Builtins, JSPI și `cloudflare:sockets`. Planificăm extinderea acestor capacități în biblioteci independente de client pentru PostgreSQL și Redis:

1. **Stratul de transfer al fluxului de byte (`mooncf/socket`)**: Transformă cererea actuală unică de text într-un pod de citire/scriere pe flux binar de byte (`Bytes` / `Uint8Array`) cu conexiune persistentă, suportând `secureTransport: "off" | "on" | "starttls"`, upgrade-ul prin `socket.startTls()` și gestionarea timeout-urilor.
2. **Client Redis (`mooncf/redis`)**: Implementează în MoonBit pur parsarea și codificarea în flux pentru RESP2 / RESP3, suportând `AUTH` / `HELLO`, comenzile frecvente KV/Hash/List/ZSet, Pipeline și `MULTI` / `EXEC`.
3. **Client PostgreSQL (`mooncf/pg`)**: Implementează în MoonBit pur protocolul Wire v3, inclusiv `SSLRequest`, `StartupMessage`, autentificarea Cleartext / MD5 / SCRAM-SHA-256, interogările parametrizate Simple/Extended Query, tranzacțiile și decodarea tipurilor frecvente.

## VI. Resurse de referință

- [Blogul oficial MoonBit: Despre suportul pentru JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Documentația oficială MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Depozitul propunerii WebAssembly GC](https://github.com/WebAssembly/gc)
- [Propunerea WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [Propunerea WebAssembly JavaScript Promise Integration (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [Blogul oficial V8: Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Depozitul open-source Cloudflare workerd](https://github.com/cloudflare/workerd)
- [Documentația Cloudflare Workers: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Documentația Cloudflare Workers: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Adresa demonstrației online mooncf](https://mooncf-app.5kk.workers.dev/)
