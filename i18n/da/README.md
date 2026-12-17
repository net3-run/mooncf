# mooncf

Minimumpraksisprojekt med MoonBit `wasm-gc` og et standalone `workerd`. HTTP-routning, JS String Builtins med null-copy-streng, JSPI asynkron `fetch` og `cloudflare:sockets` TCP-tilslutning er i øjeblikket kørende. Efter optimering er `.wasm`-størrelsen 4,0 KB (1,8 KB efter Brotli-komprimering).

På denne baseline vil projektets næste skridt være at implementere native tilslutningsbiblioteker til MoonBit `wasm-gc` for PostgreSQL (Wire Protocol v3) og Redis (RESP2 / RESP3), baseret på Cloudflares `connect()`.

## 1. Baggrund

Cloudflare Workers og dens open source-runtime `workerd` kører på V8 Isolates og har strenge begrænsninger for skriptpakkestørrelse og kolde starttider. At indføre ikke-JavaScript-sprog i sådant et miljø blev tidligere primært hæmmet ved tre ting:

- **Runtime-størrelse**: Sprog med garbasseopsamling (f.eks. Go) skal typisk pakke både runtime og GC ind i `.wasm`, og størrelsen når ofte flere MB; Rust er mindre, men forretningslogikken kræver håndtering af ejerskab og `wasm-bindgen`-glue.
- **Streng-encode/decode-omkostninger**: Traditionelt Wasm har ingen indfødt strengtype, så ved hvert strengudveksling mellem JS og Wasm skal der udføres UTF-8 / UTF-16-konvertering og mindekopi i lineær hukommelse.
- **Asynkron I/O-tilpasning**: Kantlogik afhænger i høj grad af `fetch` og netværkstilschlutninger. Traditionel synkron Wasm kan ikke direkte afvente en JS `Promise`, og skift til Asyncify-instrumentering forstørre produktets størrelse.

MoonBit og tre WebAssembly-funktioner løser disse tre kategorier af problemer samtidig:

- **WasmGC**: Objektlayout og garbasseopsamling overlades direkte til værtens V8-motor; der skal ikke pakkes en runtime ind i `.wasm`.
- **JS String Builtins**: Via `wasm:js-string` og `wasm:js/string-constants` kan MoonBits `String` direkte repræsentere JS-strengobjekter i V8, hvilket giver null-copy-parameteroverdragelse og returnering.
- **JSPI (JavaScript Promise Integration)**: Via `WebAssembly.Suspending` og `WebAssembly.promising` suspenderer og genoptager V8 Wasm-kaldeslæt, så MoonBit kan kalde værtens asynkrone API'er med almindelig synkron kode.

Tidlige versioner af `workerd` overførte ikke de kompileringsindstillinger, der kræves af JS String Builtins, ved indlæsning af statiske `.wasm`-moduler, hvilket medførte, at moduler med `wasm:js-string` ikke kunne instansieres. Den nyere `workerd` (valideret version i denne artikel: `workerd@1.20261216.1` / V8 `16.0.141.12`) tilføjer kompatibilitetsflagget `wasm_esm_integration_builtins` og understøtter JSPI indbygget, så denne kombination kan køre fuldt ud både lokalt og online.

## 2. Mål

1. Fremstille en minimal projekt-mal for MoonBit `wasm-gc` + `workerd`, der kan dekonstrueres og genbruges direkte.
2. Valider `JS String Builtins` null-copy-udveksling med ASCII, kinesisk og Emoji-proxy-par.
3. Valider JSPI-broen for asynkron `fetch` og `cloudflare:sockets` udgående TCP-forbindelser.
4. Angive `moon-wasm-opt` reduktionsparametre, lokal automatiseret test og Cloudflare API-publiceringsskript, og derved lægge grundstenen for senere at implementere PostgreSQL / Redis-forbindelsesbiblioteker.

## 3. Struktur og værktøjskæde

### Kaldrelationer

```mermaid
flowchart TD
    Client["HTTP-klient (curl / browser)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP-routning"]
        WasmJS["src/worker/wasm.js — JSPI-wrapper (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4,0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"kald eksporterede funktioner"| WasmJS
        WasmJS <-->|"null-copy Streng (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI suspend/resume)"| Upstream
        Wasm -.->|"env.tcp (JSPI suspend/resume)"| TcpJS
    end

    TcpJS -->|"connect() udgående TCP"| TcpSrv["TCP-tjeneste (127.0.0.1:19999 / offentligt netværk)"]
```

`index.js` er ansvarlig for at modtage anmodninger og distribuere routning, `wasm.js` instansierer `.wasm` og broer asynkrone evner via JSPI, mens strengbehandling og resultatsammensætning kører i `_build/mooncf.wasm`.

### Katalogoversigt

**MoonBit kildekode (`src/`)**

- `src/moon.pkg`: Rødbasepakkekonfiguration, der deklarerer `foreign_library`-typer og `wasm-gc`-linksindstillinger
- `src/app.mbt`: Eksternerer `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` og `moon.pkg`, strengsammensætning og Unicode-analyse
- `src/fetch/`: `fetch.mbt` og `moon.pkg`, importerer `env.fetch` og returnerer responsresumé
- `src/tcp/`: `tcp.mbt` og `moon.pkg`, importerer `env.tcp` og returnerer TCP-respons-opsamling

**Worker-værte-lag (`src/worker/`)**

- `src/worker/index.js`: `workerd`-indgang og HTTP-ruter
- `src/worker/wasm.js`: Instansierer wasm og wrapper `fetch` / `tcp` med JSPI
- `src/worker/tcp.js`: Læse/skrive-implementation af `cloudflare:sockets` `connect()`
- `src/worker/upstream.js`: Upstream Worker med `scheduler.wait()`-forsinkelse

**Konfiguration og scripts (roddir og `lib/`)**

- `workerd.capnp`: Lokal selvstændig `workerd`-konfiguration
- `moon.mod`, `package.json`: MoonBit-modul og Bun-afhængighedsliste
- `build.js` / `lib/build.js`: Kompilering af MoonBit, `moon-wasm-opt`-komprimering og Brotli-størrelsesstatistik
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: Statisk import-tjek og `workerd`-integrationstest
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: Starter lokal `workerd` og TCP echo-tjeneste
- `dist.js` / `lib/cloudflare.js`: Uploader Worker via Cloudflare API og udfører online-verifikation

### Værktøjkædeversioner

| Værktøj | Version |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12`（`workerd@1.20261216.1`） |
| Bun | `1.4.5` |

## Fire, trin for trin i praksis

### Trin 1: Få det til at køre

Efter installation af afhængigheder køres `./test.js` for at bekræfte, at MoonBit, Bun og `workerd` lokalt alle kan samarbejde korrekt:

```sh
bun install
./test.js
```

Efter bestået test vises følgende:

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

Hvis du manuelt vil anmode om de enkelte ruter, kan du køre `./dev.js` for at starte den lokale tjeneste. Skriptet lytter samtidig på `127.0.0.1:8787` (HTTP) og `127.0.0.1:19999` (TCP-echo):

```sh
./dev.js
```

Derefter kan du verificere grænsefladen med `curl`:

```sh
# Tilstand for køretid, eksporterede funktioner og JSPI-understøttelse
curl http://127.0.0.1:8787/

# Overfør kinesiske parametre, og returner en hilsenstegnestreng
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Analyse af en tegnestreng med en blanding af ASCII, kinesisk og emoji
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# Flersidet tekst via POST-rundtur
curl -X POST --data-binary 'line1
Hej 👋' http://127.0.0.1:8787/echo

# Asynkron anmodning via JSPI til en forsinket upstream-grænseflade
curl 'http://127.0.0.1:8787/fetch'

# Anmodning via JSPI og connect() til den lokale TCP-ekkotjeneste på port 19999
curl 'http://127.0.0.1:8787/tcp'

# Send en rå HTTP/1.0-anmodning via TCP til example.com:80
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Repositoriets kode er også blevet implementeret på <https://mooncf-app.5kk.workers.dev/>. Udskift blot `http://127.0.0.1:8787` i ovenstående kommandoer med den onlineadresse, så kan du få direkte adgang (se trin 4 for begrænsningerne for online TCP).

### Trin 2: Nul-kopiering af tegnestrenge (JS String Builtins)

Uden JS String Builtins kræver udveksling af tegnestrenge mellem JS og Wasm kodning, konvertering og kopiering via lineært hukommelsesområde. Når funktionen aktiveres, svarer MoonBits `String` direkte til V8's native JS-referencer til tegnestrenge, og der kopieres ikke længere data i det lineære hukommelsesområde ved funktionsparametre, returværdier eller sammenføjning af tegnestrenge.

Konfigurationsfilen for rodpakken `src/moon.pkg` ser således ud:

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

`foreign_library` angiver, at rodpakken kompileres til et biblioteksmodul, som værten kan kalde. Underpakkerne `src/text/moon.pkg`, `src/fetch/moon.pkg` og `src/tcp/moon.pkg` deklareres som `pkgtype(kind: "library")` og konfigureres med de samme `wasm-gc`-linkindstillinger.

`src/app.mbt` bruger `#export_name(...)` til at eksportere indgangsfunktionen, mens `src/text/text.mbt` direkte bruger standardmetoder til tegnestrenge:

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

Når `"Hello 世界 👋"` overføres, returnerer `/analyze` `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Emoji'en `👋` optager 2 UTF-16-kodeenheder, så `length()` er `11`, mens `char_length()`, der tæller efter Unicode-kodepunkter, er `10`. `rev()` vil heller ikke ødelægge surrogateparret.

Værtsiden skal aktivere kompatibilitetsflaget i `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Hvis dette flag mangler, vil `workerd` behandle `wasm:js-string` som en almindelig import og søge efter den, hvilket medfører, at instanseringen mislykkes.

Brug `lib/wasm.js` til at analysere `_build/mooncf.wasm` for at se alle statiske imports:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 globale tegnestrengkonstanter
```

Når man i `workerd`-køretiden tilgår `GET /`, returnerer `WebAssembly.Module.imports()` kun `env`, fordi builtins og tegnestrengkonstanter allerede er blevet leveret direkte af embedderen.

### Trin 3: Asynkron `fetch` (JSPI)

`moonbitlang/core/async` har i øjeblikket ingen `wasm-gc`-implementering af eventloop. Et direkte kald af `@async.sleep` giver fejlen `sleep() is unimplemented on WASM backend`. Dette projekt bruger JSPI til at tilslutte asynkron I/O: MoonBit-siden beholder en synkron funktionsstruktur, mens V8 suspenderer og genoptager Wasm-kaldsstakken under ventetiden.

Først skal den host-importerede funktion `env.fetch` deklareres i `src/fetch/fetch.mbt` med en synkron signatur:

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

Derefter tilføjes JSPI-indpakning på begge sider i `src/worker/wasm.js`: Asynkron import indpakkes med `WebAssembly.Suspending`, mens den asynkrona indgangspunkt eksporteres med `WebAssembly.promising` som en funktion, der returnerer en `Promise`:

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

For at verificere processen med suspendering og genoptagelse anvender `src/worker/upstream.js` `await scheduler.wait(ms)` til at skabe en reel asynkron forsinkelse:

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

Når der anmodes om `/fetch?path=/delay?ms=300&text=...`, går V8 gennem `fetchSummary` ind i Wasm og kalder `host_fetch`, som rammer den `Suspending`-importerede funktion og suspenderer den aktuelle stakramme. Når `upstream.js` besvarer anmodningen og returnerer, genoptager V8 stakrammen, fortsætter med at eksekvere `summarize` og opfylder til sidst `Promise`.

### Trin 4: Native TCP (`cloudflare:sockets`)

Udgående TCP genbruger den samme JSPI-mekanisme. `src/tcp/tcp.mbt` deklarerer `host_tcp`-importen og returnerer et resumé ved at afkorte de første 64 tegn:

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

`src/worker/tcp.js` kalder Cloudflare Workers' `connect()` for at etablere en forbindelse og læse/skrive strømdata. Den maksimale læsemængde pr. gang er `MAX_BYTES = 65536`, og forbindelsen lukkes i `finally`-blokken ved afslutning:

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

`src/worker/wasm.js` omgiver `tcpExchange` med `try/catch`. Ved forbindelsesfejl returneres `"TCP_ERROR: <fejlmeddelelse>"` til MoonBit.

Lokal kørsel kræver, at `workerd` får adgang til både lokal loopback og netværk. `workerd.capnp` konfigurerer `internet`-tjenesten:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Den tilhørende `lib/tcp-server.js` lytter på `127.0.0.1:19999`, skriver `"echo:" + payload` tilbage ved modtagelse af data og lukker forbindelsen. Alle `/tcp`-testene gennemføres med succes i en separat lokal `workerd`-instans. Med den aktuelle testkonto returnerer `connect()` på Cloudflares produktionsmiljø `TCP_ERROR: proxy request failed`. Derfor springer `./dist.js` som standard over TCP-valideringen i produktionsmiljøet, men den kan tvinges til at køre med `CF_TEST_TCP=1 ./dist.js`.

### Trin 5: Størrelsesoptimering (`moon-wasm-opt`)

Efter `release`-kompileringen kalder `lib/build.js` MoonBit-værktøjssættets indbyggede `moon-wasm-opt` (Binaryen 125) til en andenoptimering:

| Trin | Størrelse |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (reduceret med 2,2 KB, en nedgang på 35,9 %) |
| Efter Brotli-komprimering | `1.8 KB` |

De anvendte kommandoer er som følger:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Parametrene er opdelt i tre grupper efter funktion:

- `--enable-gc --enable-reference-types --enable-multivalue`: Aktiverer WasmGC, referencetyper og multiple return values.
- `-O4 --converge`: Anvender det højeste optimeringsniveau og itererer, indtil størrelsen ikke længere ændrer sig.
- `--strip-debug --strip-producers --strip-target-features`: Fjerner fejlfindingoplysninger og metadata, der ikke er nødvendige ved kørsel.

Der findes to typer passes, som ikke må aktiveres: `--gto` / `--remove-unused-types` / `--type-merging` kræver antagelsen `--closed-world` og vil ødelægge biblioteksmoduler med host-`imports`; `--minify-imports` ændrer importnavne og ødelægger `workerd`-konventionerne for modul- og indbyggede bindingsnavne.

### Trin 6: Routing, test og udgivelse

#### HTTP-routing

| Metode | Sti | Beskrivelse |
| --- | --- | --- |
| `GET` | `/` | Oplysninger om runtime, wasm-exports og JSPI-understøttelse |
| `GET` | `/hello?name=World` | En streng sendes til MoonBit, som sammensætter en hilsen og returnerer den |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16-længde, antal kodetal, første tegn, de første 3 tegn og det omvendte resultat |
| `POST` | `/echo` | Anmodningens krop sendes frem og tilbage (andre metoder end POST returnerer `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit kalder via JSPI upstream-tjenestens `UPSTREAM.fetch` |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit kalder via JSPI `cloudflare:sockets` |
| Andre | Andre stier | Returnerer `404` `{ error: "not_found" }` |

#### Automatiseret test og udgivelse

`./test.js` gennemfører tre valideringstrin i rækkefølge: Bygning og kontrol af størrelsesreduktionen, statisk kontrol af de fem `wasm:js-string`-exports og konstanterne i `wasm:js/string-constants` samt opstart af `workerd` og den lokale TCP-echo-tjeneste for at køre alle HTTP/JSPI/TCP-testtilfældene i `lib/cases.js`.

Produktionssatsningen udføres direkte af `./dist.js` og `lib/cloudflare.js` ved at kalde Cloudflare Workers REST API v4, uden behov for at installere `wrangler`. Før satsningen eksporteres `CF_ID` og `CF_TOKEN` fra `~/.config/token/cf.js` (eller fra den sti, der angives via `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API-token med redigeringsadgang til Workers";
```

Når `./dist.js` er kørt, vil skriptet genkompilere og optimere `.wasm`, uploade `mooncf-upstream` og `mooncf-app`, koble `UPSTREAM` til, aktivere `workers.dev`-subdomænerne for begge og derefter køre `onlineCases`-validering mod de online adresser.

#### Almindelige kommandoer

| Kommando | Beskrivelse |
| --- | --- |
| `bun install` | Installer afhængigheder (inkl. `workerd`) |
| `./build.js` | Byg, optimér og vis størrelsen af `.wasm` og Brotli |
| `./test.js` | Kør bygning, statiske imports og lokale integrationstests |
| `./dev.js` | Start lokal `workerd` (`127.0.0.1:8787`) og TCP-echoservice (`127.0.0.1:19999`) |
| `./dist.js` | Udgiv til Cloudflare og kør onlinevalidering |
| `CF_TEST_TCP=1 ./dist.js` | Udgiv og tving online TCP-validering |

## 5. Fremtidige planer

Projektet har nu valideret samspillet mellem `wasm-gc`, JS String Builtins, JSPI og `cloudflare:sockets`. Fremover planlægger vi at udvide funktionaliteten til selvstændige klientbiblioteker til PostgreSQL og Redis:

1. **Bytestrømslag (`mooncf/socket`)**: Omdan den nuværende enkeltstående tekstforespørgsel til en bro, der læser og skriver binære bytestrømme (`Bytes` / `Uint8Array`) over en langvarig forbindelse. Understøt `secureTransport: "off" | "on" | "starttls"`, opgradering med `socket.startTls()` samt timeouthåndtering.
2. **Redis-klient (`mooncf/redis`)**: Implementér strømmende parsing og kodning af RESP2 / RESP3 udelukkende i MoonBit. Understøt `AUTH` / `HELLO`, almindelige KV/Hash/List/ZSet-kommandoer, Pipeline samt `MULTI` / `EXEC`.
3. **PostgreSQL-klient (`mooncf/pg`)**: Implementér Wire Protocol v3 udelukkende i MoonBit, herunder `SSLRequest`, `StartupMessage`, autentisering med Cleartext / MD5 / SCRAM-SHA-256, parametriserede forespørgsler (Simple/Extended Query), transaktioner og afkodning af almindelige datatyper.

## 6. Referencer

- [MoonBits officielle blog: Beskrivelse af understøttelse af JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBits officielle dokumentation](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC-forslagets repository](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins-forslag](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI)-forslag](https://github.com/WebAssembly/js-promise-integration)
- [V8s officielle blog: Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Cloudflare workerds open source-repository](https://github.com/cloudflare/workerd)
- [Cloudflare Workers-dokumentation: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers-dokumentation: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf online demo-adresse](https://mooncf-app.5kk.workers.dev/)
