# mooncf

Ett minimalt praktiskt projekt med MoonBit `wasm-gc` och fristående `workerd`. För närvarande har HTTP-rutning, JS String Builtins zero-copy-strängar, JSPI asynkron `fetch` och `cloudflare:sockets` TCP-anslutningar genomförts. Optimerad `.wasm`-storlek är 4,0 KB (1,8 KB efter Brotli-komprimering).

Bytill denna bas kommer projektets nästa steg att vara att kapsla in PostgreSQL (Wire Protocol v3) och Redis (RESP2 / RESP3) som nativa anslutningsbibliotek för MoonBit `wasm-gc`, baserat på Cloudflare `connect()`.

## I. Bakgrund

Cloudflare Workers och dess öppna källkods-runtime `workerd` körs på V8 Isolates med strikta begränsningar för skriptstorlek och kallstartstid. Att introducera icke-JavaScript-språk i en sådan miljö har tidigare huvudsakligen stannat vid tre saker:

- **Runtimstorlek**: Språk med skräpsamling (t.ex. Go) kräver normalt att runtimpaket och GC packas in i `.wasm`, ofta med storlekar på flera MB; Rust har en mindre storlek, men affärslogik kräver hantering av ägarskap och `wasm-bindgen`-klistrar.
- **Strängkodning/avkodningskostnad**: Traditionell Wasm saknar native strängtyp, och varje gång JS och Wasm utbyter strängar krävs UTF-8 / UTF-16-omvandling och minneskopiering i linjärt minne.
- **Asynkron I/O-adaptation**: Edge-logik är i hög grad beroende av `fetch` och nätverksanslutningar; traditionell synkron Wasm kan inte direkt vänta på JS-`Promise`, och att byta till Asyncify-instrumentering ökar artifact-storleken.

MoonBit tillsammans med tre WebAssembly-funktioner löser samtidigt dessa tre typer av problem:

- **WasmGC**: Objektlayout och skräpsamling hanteras direkt av värdens V8-motor, utan att packa in en runtime i `.wasm`.
- **JS String Builtins**: Genom `wasm:js-string` och `wasm:js/string-constants` motsvarar MoonBits `String` direkt JS-strängobjekt i V8, vilket möjliggör zero-copy-parameter och returvärden.
- **JSPI (JavaScript Promise Integration)**: Genom `WebAssembly.Suspending` och `WebAssembly.promising` pausar och återställer V8 Wasm-ankedjan, vilket gör att MoonBit kan anropa värdens asynkrona API med vanliga synkrona skrivningar.

Tidiga versioner av `workerd` tillhandahöll inte de kompileringsalternativ som krävs för JS String Builtins vid laddning av statiska `.wasm`-moduler, vilket fick instantiering av moduler med `wasm:js-string` att misslyckas. Den nya versionen av `workerd` (verifierad version i denna artikel: `workerd@1.20261216.1` / V8 `16.0.141.12`) har lagt till kompatibilitetsflaggan `wasm_esm_integration_builtins` och tillhandahåller JSPI nativt, vilket gör att kombinationen kan köras fullt ut lokalt och i produktion.

## II. Mål

1. Tillhandahålla en direkt avvecklings- och återanvändningsbar minimal projektmal för MoonBit `wasm-gc` + `workerd`.
2. Verifcera `JS String Builtins` zero-copy-berörhet för ASCII, kinesiska tecken och Emoji-surrogatepar.
3. Verifcera asynkron `fetch` och `cloudflare:sockets` utgående TCP-anslutningar via JSPI-brygga.
4. Presentera `moon-wasm-opt`-parametrar för storleksminimering, lokal automatiserad testning och Cloudflare API-publiceringskript, och lägga grunden för att därefter kapsla in PostgreSQL / Redis-anslutningsbibliotek.

## III. Struktur och verktygskedja

### Anropsrelationer

```mermaid
flowchart TD
    Client["HTTP Client (curl / webbläsare)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP-rutning"]
        WasmJS["src/worker/wasm.js — JSPI-inpakning (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"anrop av exporterade funktioner"| WasmJS
        WasmJS <-->|"zero-copy-sträng (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI paus/återställ)"| Upstream
        Wasm -.->|"env.tcp (JSPI paus/återställ)"| TcpJS
    end

    TcpJS -->|"connect() utgående TCP"| TcpSrv["TCP-tjänst (127.0.0.1:19999 / offentligt nätverk)"]
```

`index.js` ansvarar för att ta emot förfrågningar och distribuera rutning, `wasm.js` ansvarar för att instantiera `.wasm` och brygga asynkrona funktioner via JSPI, medan strängbearbetning och sammansättning av resultat utförs i `_build/mooncf.wasm`.

### Katalogöversikt

**MoonBit-källkod (`src/`)**

- `src/moon.pkg`: Rotpaketkonfiguration, deklarerar `foreign_library`-typ och `wasm-gc`-länkalternativ
- `src/app.mbt`: Exporterar `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` och `moon.pkg`, strängsammanslagning och Unicode-analys
- `src/fetch/`: `fetch.mbt` och `moon.pkg`, importerar `env.fetch` och returnerar svarsdata-sammanfattning
- `src/tcp/`: `tcp.mbt` och `moon.pkg`, importerar `env.tcp` och returnerar TCP-respons sammanfattning

**Worker-värdlager (`src/worker/`)**

- `src/worker/index.js`: `workerd`-inngång och HTTP-ruttering
- `src/worker/wasm.js`: instansierar wasm och wrapperar `fetch` / `tcp` med JSPI
- `src/worker/tcp.js`: läs-/skrivimplementering för `cloudflare:sockets` `connect()`
- `src/worker/upstream.js`: upstream-Worker med `scheduler.wait()`-försening

**Konfiguration och skript (rotkatalog och `lib/`)**

- `workerd.capnp`: lokal autonom `workerd`-konfiguration
- `moon.mod`, `package.json`: MoonBit-modul och Bun-beroendelistor
- `build.js` / `lib/build.js`: kompilerar MoonBit, `moon-wasm-opt`-komprimering och Brotli-storleksstatistik
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: statiska importkontroller och `workerd`-integrationstester
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: startar lokal `workerd` och TCP echo-tjänst
- `dist.js` / `lib/cloudflare.js`: laddar upp Worker via Cloudflare API och verifierar i production

### Verktygskedjans versioner

| Verktyg | Version |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## Fyra, steg för steg

### Steg 1: Kom igång

Installera beroenden och kör `./test.js` för att bekräfta att MoonBit, Bun och `workerd` fungerar tillsammans lokalt:

```sh
bun install
./test.js
```

När testerna har lyckats ser utdatat ut så här:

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

För att manuellt anropa respektive route kan du köra `./dev.js` för att starta en lokal tjänst. Skriptet lyssnar samtidigt på `127.0.0.1:8787` (HTTP) och `127.0.0.1:19999` (TCP echo):

```sh
./dev.js
```

Därefter kan du verifiera gränssnitten med `curl`:

```sh
# Runtime, exporterade funktioner och JSPI-stödstatus
curl http://127.0.0.1:8787/

# Skicka ett kinesiskt parametervärde och få tillbaka en hälsningssträng
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Analys av sträng som blandar ASCII, kinesiska tecken och emoji
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST av flerradig text tur och retur
curl -X POST --data-binary 'line1
Hej 👋' http://127.0.0.1:8787/echo

# Asynkron anropning av upstream-fördröjningsgränssnitt via JSPI
curl 'http://127.0.0.1:8787/fetch'

# Anropa lokal TCP echo-tjänst på port 19999 via JSPI och connect()
curl 'http://127.0.0.1:8787/tcp'

# Skicka ett rå HTTP/1.0-begäran till example.com:80 via TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Kod i repositoryn är också deploymentad till <https://mooncf-app.5kk.workers.dev/>. Byt ut `http://127.0.0.1:8787` i kommandon ovan mot den produktionsadressen för att nå den direkt (begränsningar för TCP i production, se steg 4).

### Steg 2: Strängar med noll kopiering (JS String Builtins)

Utan JS String Builtins kräver strängutbyte mellan JS och Wasm kodningsskifte och kopiering via linjärt minne. När funktionen är aktiverad motsvarar MoonBits `String` direkt ett referens till V8:s inbyggda JS-sträng, och parametrar, returvärden samt strängkonkatenation kopierar inte längre linjärt minne.

Rotpaketets konfigurationsfil `src/moon.pkg` ser ut så här:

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

`foreign_library` betyder att rotpaketet kompileras som ett biblioteksmodul för värdet att anropa. Subpaketen `src/text/moon.pkg`, `src/fetch/moon.pkg` och `src/tcp/moon.pkg` är deklarerade som `pkgtype(kind: "library")` med samma `wasm-gc`-länkningsflaggor.

`src/app.mbt` exporterar inngångsfunktioner med `#export_name(...)`, och `src/text/text.mbt` använder standardsträngmetoder direkt:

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

När `"Hello 世界 👋"` skickas in returnerar `/analyze` `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Emoji `👋` upptar 2 UTF-16-kodeenheter, därför är `length()` `11`, `char_length()` räknat i Unicode-kodepunkter är `10`, och `rev()` bryter inte surrogate-par.

På värdet måste kompatibilitetsflaggan aktiveras i `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Utan flaggan kommer `workerd` att behandla `wasm:js-string` som en vanlig import-uppslagning, vilket leder till misslyckad instansiering.

Med `lib/wasm.js` att parsa `_build/mooncf.wasm` kan man se alla statiska import:ar:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 strängkonstanter som globaler
```

När `GET /` anropas i `workerd`-runtime returnerar `WebAssembly.Module.imports()` endast `env`, eftersom builtins och strängkonstanter redan tillhandahålles direkt av embeddern.

### Steg 3: Asynkron `fetch` (JSPI)

`moonbitlang/core/async` saknar för närvarande en `wasm-gc`-händelselöopsimplementering; direkt anrop av `@async.sleep` ger felet `sleep() is unimplemented on WASM backend`. Detta projekt använder JSPI för asynkron I/O: MoonBit-sidan behåller synkron funktionsstil, medan V8 pausar och återställer Wasm-anropsstacken under väntan.

Först, deklarera i `src/fetch/fetch.mbt` den värdimporterade funktionen `env.fetch` med synkron signatur:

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

Därefter, lägg till JSPI-omslutning på båda sidor i `src/worker/wasm.js`: asynkron import omsluts med `WebAssembly.Suspending`, och den asynkrona ingångspunkten exporteras med `WebAssembly.promising` som en funktion som returnerar en `Promise`:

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

För att verifiera pausnings- och återupptagningsprocessen använder `src/worker/upstream.js` `await scheduler.wait(ms)` för att skapa en verklig asynkron fördröjning:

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

Vid begäran om `/fetch?path=/delay?ms=300&text=...` går V8 in i Wasm via `fetchSummary` och anropar `host_fetch`. När `Suspending`-importen träffas pausas den aktuella stackramen. När `upstream.js` svarat återupptar V8 stackramen, fortsätter exekvera `summarize` och uppfyller slutligen `Promise`.

### Steg 4: Nativ TCP (`cloudflare:sockets`)

Utgående TCP återanvänder samma JSPI-mekanism. `src/tcp/tcp.mbt` deklarerar importen `host_tcp` och returnerar en sammanfattning av de första 64 tecknen:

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

`src/worker/tcp.js` anropar Cloudflare Workers `connect()` för att etablera en anslutning samt läsa och skriva strömdaten. Maximal läsmängd per tillfälle är `MAX_BYTES = 65536`, och socketen stängs i `finally`-blocket när operationen är klar:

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

`src/worker/wasm.js` har läggit `try/catch` runt `tcpExchange`. Vid anslutningsfel returneras `"TCP_ERROR: <felmeddelande>"` till MoonBit.

För lokal körning måste `workerd` tillåtas att komma åt lokal loopback och nätverk. `workerd.capnp` konfigurerar `internet`-tjänsten:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Den tillhörande `lib/tcp-server.js` lyssnar på `127.0.0.1:19999` och skriver tillbaka `"echo:" + payload` samt stänger anslutningen efter mottagen data. I en lokal, oberoende `workerd` klaras alla `/tcp`-tester. Med det nuvarande testkontot returnerar `connect()` på

### Steg 5: Volymoptimering (`moon-wasm-opt`)

`lib/build.js` anropar efter `release`-kompileringen det medföljande MoonBit-verktyget `moon-wasm-opt` (Binaryen 125) för en andra optimeringsomgång:

| Steg | Storlek |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (minskat med 2,2 KB, 35,9 %) |
| Brotli-komprimerat | `1.8 KB` |

Kommandona är följande:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Parametrarna delas in i tre grupper efter funktion:

- `--enable-gc --enable-reference-types --enable-multivalue`: aktiverar WasmGC, referenstyper och stöd för flera returvärden.
- `-O4 --converge`: högsta optimeringsnivå, itererar tills volymen inte längre ändras.
- `--strip-debug --strip-producers --strip-target-features`: tar bort felsökningsinformation och metadatasegment som inte behövs vid körning.

Två typer av pass kan inte aktiveras: `--gto` / `--remove-unused-types` / `--type-merging` kräver antagandet `--closed-world` och skulle förstöra biblioteksmoduler med värdstyrda `imports`; `--minify-imports` förändrar importnamn och skulle bryta `workerd`-modulernas och inbyggda bindningars konventioner.

### Steg 6: Routing, testning och publicering

#### HTTP-routing

| Metod | Sökväg | Beskrivning |
| --- | --- | --- |
| `GET` | `/` | Information om körtid, wasm-exports och JSPI-stöd |
| `GET` | `/hello?name=World` | Strängen skickas till MoonBit som slår samman den med en hälsning och returnerar resultatet |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16-längd, antal kodpunkter, första tecknet, de första 3 tecknen och omvänd text |
| `POST` | `/echo` | Returnerar begäran kropp som sträng (icke-POST-anrop returnerar `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit anropar via JSPI den övre länkens `UPSTREAM.fetch` |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit anropar via JSPI `cloudflare:sockets` |
| Övrigt | Andra sökvägar | Returnerar `404` `{ error: "not_found" }` |

#### Automatiserad testning och publicering

`./test.js` utför tre verifieringar i följordning: bygger och kontrollerar att volymen minskat, gör en statisk kontroll av de 5 exporterna i `wasm:js-string` samt konstanterna i `wasm:js/string-constants`, och startar `workerd` tillsammans med en lokal TCP echo-tjänst för att köra samtliga HTTP/JSPI/TCP-testfall i `lib/cases.js`.

Deployment sköts av `./dist.js` och `lib/cloudflare.js` som direkt anropar Cloudflare Workers REST API v4, utan att `wrangler` behöver installeras. Innan deployment exporteras `CF_ID` och `CF_TOKEN` i `~/.config/token/cf.js` (eller via sökvägen angiven med `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API Token med redigeringsbehörighet för Workers";
```

När `./dist.js` har körts rekompilerar och optimerar skriptet `.wasm`, laddar upp `mooncf-upstream` och `mooncf-app` samt binder `UPSTREAM`, aktiverar `workers.dev`-subdomänerna för båda och kör sedan `onlineCases`-validering mot live-adressen.

#### Vanliga kommandon

| Kommando | Beskrivning |
| --- | --- |
| `bun install` | Installera beroenden (inklusive `workerd`) |
| `./build.js` | Bygga, optimera och visa storleken på `.wasm` och Brotli |
| `./test.js` | Köra bygg, statiska imports och lokala integrationstester |
| `./dev.js` | Starta lokal `workerd` (`127.0.0.1:8787`) och TCP-echotjänst (`127.0.0.1:19999`) |
| `./dist.js` | Publicera till Cloudflare och köra livevalidering |
| `CF_TEST_TCP=1 ./dist.js` | Publicera och tvinga köra live TCP-validering |

## 5. Kommande planer

Projektet har verifierat samarbetsmönstret mellan `wasm-gc`, JS String Builtins, JSPI och `cloudflare:sockets`. Den framtida planen är att utöka funktionerna till fristående PostgreSQL- och Redis-klientbibliotek baserat på detta:

1. **Byteströms transportlager (`mooncf/socket`)**: Omvandla den nuvarande enskilda textanfrågan till en långlivad binär byteström (`Bytes` / `Uint8Array`) med läs/skriv-brygga, med stöd för `secureTransport: "off" | "on" | "starttls"`, uppgradering via `socket.startTls()` samt tidsgränshantering.
2. **Redis-klient (`mooncf/redis`)**: Implementera strömvis analys och kodning av RESP2 / RESP3 i ren MoonBit, med stöd för `AUTH` / `HELLO`, vanliga KV/Hash/List/ZSet-kommandon, Pipeline samt `MULTI` / `EXEC`.
3. **PostgreSQL-klient (`mooncf/pg`)**: Implementera Wire Protocol v3 i ren MoonBit, inklusive `SSLRequest`, `StartupMessage`, autenticering via Cleartext / MD5 / SCRAM-SHA-256, parametrerade frågor via Simple/Extended

## Sex. Referenser

- [MoonBits officiella blogg: beskrivning av stöd för JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBits officiella dokumentation](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC-förslagets kodbas](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins-förslag](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI)-förslag](https://github.com/WebAssembly/js-promise-integration)
- [V8:s officiella blogg: Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Cloudflare workerds öppna kodbas](https://github.com/cloudflare/workerd)
- [Cloudflare Workers-dokumentation: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers-dokumentation: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf online-demonstration](https://mooncf-app.5kk.workers.dev/)
