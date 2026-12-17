# mooncf

Minimaal praktisch project voor MoonBit `wasm-gc` met standalone `workerd`. Momenteel zijn HTTP-routing, JS String Builtins zero-copy strings, JSPI asynchrone `fetch` en `cloudflare:sockets` TCP-verbindingen doorlopend geverifieerd. Na optimalisatie is de `.wasm`-grootte 4,0 KB (1,8 KB na Brotli-compressie).

Op dit fundament bouwt het project in de volgende fase, op basis van Cloudflare `connect()`, native verbindingsbibliotheken voor PostgreSQL (Wire Protocol v3) en Redis (RESP2 / RESP3) die bedoeld zijn voor MoonBit `wasm-gc`.

## I. Achtergrond

Cloudflare Workers en haar open-source runtime `workerd` draaien op V8 Isolates met strikte beperkingen op pakketgrootte en koud-starttijd. Het introduceren van niet-JavaScript-talen in zo'n omgeving stuitte historisch op drie knelpunten:

- **Runtimegrootte**: talen met garbage collection (bijv. Go) moeten de runtime en de GC in de `.wasm` bundelen, wat vaak tot enkele MB leidt; Rust is kleiner, maar de bedrijfslogica vereist het behandelen van eigendom en `wasm-bindgen`-glue.
- **String-codeer-/decodeerkosten**: traditionele Wasm kent geen native stringtype; elke string-overdracht tussen JS en Wasm vereist UTF-8 / UTF-16-conversie en geheugenkopie in lineair geheugen.
- **Asynchrone I/O-adaptatie**: edge-logica steunt zwaar op `fetch` en netwerkvérbindingen; traditionele synchrone Wasm kan niet direct op een JS-`Promise` wachten, en het gebruik van Asyncify-instrumentatie verhoogt de productiegrootte.

MoonBit en drie WebAssembly-functies lossen deze drie categorieën problemen tegelijk op:

- **WasmGC**: objectindeling en garbage collection worden rechtstreeks overgelaten aan de host-V8-engine; er is geen runtime in de `.wasm` nodig.
- **JS String Builtins**: via `wasm:js-string` en `wasm:js/string-constants` correspondeert MoonBit `String` rechtstreeks met JS-stringobjecten in V8, wat zero-copy parameters en terugkeerwaarden mogelijk maakt.
- **JSPI (JavaScript Promise Integration)**: via `WebAssembly.Suspending` en `WebAssembly.promising` suspendt en herstelt V8 de Wasm-callstack, waardoor MoonBit de asynchrone host-API's met gewone synchrone notatie kan aanroepen.

Vroegere versies van `workerd` doorgeven bij het laden van statische `.wasm`-modules de compilatie-opties niet die JS String Builtins vereisen, waardoor instantiëring van modules met `wasm:js-string` mislukte. De nieuwere `workerd` (in dit artikel geverifieerd versie `workerd@1.20261216.1` / V8 `16.0.141.12`) introduceert de `wasm_esm_integration_builtins`-compatibiliteitsvlag en biedt JSPI oorspronkelijk, waardoor deze combinatie lokaal en in productie volledig kan draaien.

## II. Doelstelling

1. Een direct ontvouwbaar en herbruikbaar minimaal projecttemplate voor MoonBit `wasm-gc` + `workerd` bieden.
2. Zero-copy interoperabiliteit van `JS String Builtins` verifiëren voor ASCII, Chinese karakters en Emoji-surrogate-pairs.
3. Verifiëren dat asynchrone `fetch` en `cloudflare:sockets` outbound TCP-verbindingen via JSPI worden gebrugged.
4. Graag `moon-wasm-opt`-groottebesparingsparameters, lokale geautomatiseerde tests en Cloudflare API-publicatiescripts aanbieden, als fundament voor het opnemen van PostgreSQL- / Redis-verbibliotheken.

## III. Structuur en toolchain

### Anroeprelaties

```mermaid
flowchart TD
    Client["HTTP Client (curl / browser)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP-routing"]
        WasmJS["src/worker/wasm.js — JSPI-wrapper (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"aangeroepen exportfuncties"| WasmJS
        WasmJS <-->|"zero-copy String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI suspend/resume)"| Upstream
        Wasm -.->|"env.tcp (JSPI suspend/resume)"| TcpJS
    end

    TcpJS -->|"connect() outbound TCP"| TcpSrv["TCP-service (127.0.0.1:19999 / open internet)"]
```

`index.js` ontvangt verzoeken en verdeelt de routing; `wasm.js` instantieert de `.wasm` en bruggt asynchrone mogelijkheden via JSPI; stringverwerking en resultaatsamenstelling vinden plaats in `_build/mooncf.wasm`.

### Mappenoverzicht

**MoonBit broncode (`src/`)**

- `src/moon.pkg`: hoofdconfiguratie van het pakket, declareert `foreign_library`-types en `wasm-gc`-linkopties
- `src/app.mbt`: exporteert `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` en `moon.pkg`, stringconcatenatie en Unicode-analyse
- `src/fetch/`: `fetch.mbt` en `moon.pkg`, importeert `env.fetch` en retourneert een antwoordsamenvatting
- `src/tcp/`: `tcp.mbt` en `moon.pkg`, importeert `env.tcp` en geeft een samenvatting van de TCP-respons terug

**Worker-hostlaag (`src/worker/`)**

- `src/worker/index.js`: instappunt voor `workerd` en HTTP-routing
- `src/worker/wasm.js`: instantiateert wasm en omhult `fetch` / `tcp` met JSPI
- `src/worker/tcp.js`: implementatie van `connect()` en lees-/schrijfoperaties voor `cloudflare:sockets`
- `src/worker/upstream.js`: upstream-Worker met vertraging via `scheduler.wait()`

**Configuratie en scripts (rootmap en `lib/`)**

- `workerd.capnp`: lokale, onafhankelijke configuratie voor `workerd`
- `moon.mod`, `package.json`: MoonBit-module- en Bun-afhankelijkhedenlijst
- `build.js` / `lib/build.js`: MoonBit compileren, `moon-wasm-opt`-compressie en Brotli-volumestatistiek
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: statische imports-controle en `workerd`-integratietests
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: lokale `workerd` en TCP echo
- `dist.js` / `lib/cloudflare.js`: Worker uploaden via de Cloudflare API en online verificatie uitvoeren

### Toolchainversies

| Tool | Versie |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12`（`workerd@1.20261216.1`） |
| Bun | `1.4.5` |

## Vier, stap voor stap aan de slag

### Stap 1: Eerst draaiend krijgen

Installeer de dependencies en voer `./test.js` uit om te bevestigen dat lokale MoonBit, Bun en `workerd` allemaal correct samenwerken:

```sh
bun install
./test.js
```

Na een geslaagde test wordt het volgende weergegeven:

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

Als u handmatig de verschillende routes wilt aanroepen, voert u `./dev.js` uit om de lokale service te starten. Dit script luistert gelijktijdig op `127.0.0.1:8787` (HTTP) en `127.0.0.1:19999` (TCP echo):

```sh
./dev.js
```

Vervolgens kunt u de interfaces met `curl` verifiëren:

```sh
# Status van de runtime, geëxporteerde functies en JSPI-ondersteuning
curl http://127.0.0.1:8787/

# Chinese parameters doorgeven en een groet-tekst terugkrijgen
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Stringanalyse met een mix van ASCII, Chinees en emoji's
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# Meerdere regels tekst via POST heen en weer sturen
curl -X POST --data-binary 'line1
Hallo 👋' http://127.0.0.1:8787/echo

# Asynchrone aanvraag naar een upstream-interface met vertraging via JSPI
curl 'http://127.0.0.1:8787/fetch'

# Lokale TCP echo-service op poort 19999 aanvragen via JSPI en connect()
curl 'http://127.0.0.1:8787/tcp'

# Ruwe HTTP/1.0-aanvraag via TCP naar example.com:8
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

De repositorycode is ook al geïmplementeerd op <https://mooncf-app.5kk.workers.dev/>. Vervang `http://127.0.0.1:8787` in de bovenstaande opdracht door het online adres om direct toegang te krijgen (zie stap 4 voor de beperkingen van online TCP).

### Stap 2: String zero-copy (JS String Builtins)

Zonder JS String Builtins moeten strings die tussen JS en Wasm worden uitgewisseld, via lineair geheugen worden gecodeerd, omgezet en gekopieerd. Wanneer deze functie is ingeschakeld, komt de `String` van MoonBit rechtstreeks overeen met een referentie naar een native JS-string in V8. Bij het doorgeven van parameters, retourneren en samenvoegen van strings wordt lineair geheugen niet langer gekopieerd.

De configuratie van het rootpakket `src/moon.pkg` ziet er als volgt uit:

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

`foreign_library` geeft aan dat het rootpakket wordt gecompileerd tot een bibliotheekmodule die door de host kan worden aangeroepen. De subpakketten `src/text/moon.pkg`, `src/fetch/moon.pkg` en `src/tcp/moon.pkg` zijn gedeclareerd als `pkgtype(kind: "library")` en hebben dezelfde `wasm-gc`-linkerinstellingen.

`src/app.mbt` gebruikt `#export_name(...)` om de entry-functie te exporteren, terwijl `src/text/text.mbt` direct standaard stringmethoden gebruikt:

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

Wanneer `"Hello 世界 👋"` wordt doorgegeven, retourneert `/analyze` `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Het emoji `👋` neemt 2 UTF-16-code-eenheden in beslag, dus is `length()` gelijk aan `11`, terwijl `char_length()`, die op basis van Unicode-codepunten telt, `10` is. `rev()` zal de surrogate pair bovendien niet beschadigen.

Aan de hostzijde moet het compatibiliteitsvlag in `workerd.capnp` worden ingeschakeld:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Als dit vlag ontbreekt, zal `workerd` `wasm:js-string` als een gewone import beschouwen en opzoeken, wat leidt tot een mislukte instantiatie.

Met `lib/wasm.js` kan `_build/mooncf.wasm` worden geanalyseerd om alle statische imports te bekijken:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 stringconstanten global
```

Wanneer echter tijdens de runtime van `workerd` `GET /` wordt aangeroepen, retourneert `WebAssembly.Module.imports()` alleen `env`, omdat de builtins en stringconstanten al rechtstreeks door de embedder worden geleverd.

### Stap 3: Asynchrone `fetch` (JSPI)

`moonbitlang/core/async` heeft momenteel geen `wasm-gc`-implementatie voor de event loop. Een directe aanroep van `@async.sleep` resulteert in de foutmelding `sleep() is unimplemented on WASM backend`. Dit project maakt gebruik van JSPI om asynchrone I/O aan te sluiten: aan de MoonBit-kant blijven de functies synchroon geschreven, terwijl V8 tijdens de wachttijd de Wasm-callstack pauzeert en hervat.

Declareer eerst in `src/fetch/fetch.mbt` de host-importfunctie `env.fetch` volgens de synchrone signatuur:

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

Voeg vervolgens in `src/worker/wasm.js` de JSPI-omhulling toe aan beide zijden: asynchrone imports worden ingepakt met `WebAssembly.Suspending`, asynchrone entreepunten worden geëxporteerd via `WebAssembly.promising` als functies die een `Promise` retourneren:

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

Om het opschorten en hervatten te verifiëren, gebruikt `src/worker/upstream.js` `await scheduler.wait(ms)` om een echte asynchrone vertraging te simuleren:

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

Bij een verzoek naar `/fetch?path=/delay?ms=300&text=...` gaat V8 via `fetchSummary` Wasm binnen en roept `host_fetch` aan. Nadat de `Suspending`-import is geraakt, wordt het huidige stackframe opgeschort. Zodra `upstream.js` een respons teruglevert, hervat V8 het stackframe, zet `summarize` door en lost uiteindelijk de `Promise` in.

### Stap 4: Native TCP (`cloudflare:sockets`)

Voor uitgaande TCP wordt hetzelfde JSPI-mechanisme hergebruikt. `src/tcp/tcp.mbt` declareert de `host_tcp`-import en retourneert een samenvatting van de eerste 64 tekens:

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

`src/worker/tcp.js` roept `connect()` van Cloudflare Workers aan om een verbinding tot stand te brengen en stroomgegevens te lezen/schrijven. De limiet per leesactie is `MAX_BYTES = 65536`. Aan het einde wordt de socket in `finally` gesloten:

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

`src/worker/wasm.js` omringt `tcpExchange` met `try/catch`. Bij een verbindingsfout wordt `"TCP_ERROR: <foutmelding>"` naar MoonBit geretourneerd.

Voor lokale uitvoering moet `workerd` toegang krijgen tot de lokale loopback en het netwerk. In `workerd.capnp` is de `internet`-dienst geconfigureerd:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

De bijbehorende `lib/tcp-server.js` luistert op `127.0.0.1:19999` en schrijft na ontvangst `"echo:" + payload` terug en sluit de verbinding. Onder een lokaal, onafhankelijk `workerd` slagen alle `/tcp`-tests. Met het huidige testaccount retourneert `connect()` op Cloudflare in productie `TCP_ERROR: proxy request failed`. Daarom slaat `./dist.js` de online TCP-verificatie standaard over; forceer deze met `CF_TEST_TCP=1 ./dist.js`.

### Stap 5: Volumereductie (`moon-wasm-opt`)

Na de `release`-compilatie roept `lib/build.js` de bij de MoonBit-toolchain behorende `moon-wasm-opt` (Binaryen 125) aan voor een tweede optimalisatie:

| Fase | Grootte |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| `release` + `moon-wasm-opt` | `4.0 KB` (vermindering van 2.2 KB, 35.9% lichter) |
| Na Brotli-compressie | `1.8 KB` |

De gebruikte commando's zijn als volgt:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

De parameters zijn in drie groepen verdeeld:

- `--enable-gc --enable-reference-types --enable-multivalue`: schakelt WasmGC, referentietypen en ondersteuning voor meerdere retourwaarden in.
- `-O4 --converge`: hooggroepsoptimalisatie die herhaald wordt totdat de grootte niet meer verandert.
- `--strip-debug --strip-producers --strip-target-features`: verwijdert debuginformatie en niet-runtime-metadatasecties.

Twee soorten passes mogen niet worden ingeschakeld: `--gto` / `--remove-unused-types` / `--type-merging` vereisen de `--closed-world`-aanname en zouden bibliotheekmodules met host-`imports` beschadigen; `--minify-imports` hernoemt importnamen en zou de module- en ingebouwde bindingconventies van `workerd` verstoren.

### Stap 6: Routing, testen en publicatie

#### HTTP-routing

| Methode | Pad | Beschrijving |
| --- | --- | --- |
| `GET` | `/` | Informatie over de runtime, wasm-exports en JSPI-ondersteuning |
| `GET` | `/hello?name=World` | De string wordt naar MoonBit doorgegeven, waarna een begroeting wordt samengesteld en geretourneerd |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16-lengte, aantal codepunten, eerste teken, eerste 3 tekens en omgekeerd resultaat |
| `POST` | `/echo` | De requestbody-string wordt retour gestuurd (niet-POST retourneert `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit roept via JSPI de upstream `UPSTREAM.fetch` aan |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit roept via JSPI `cloudflare:sockets` aan |
| Overig | Andere paden | Retourneert `404` `{ error: "not_found" }` |

#### Geautomatiseerd testen en publicatie

`./test.js` voert achtereenvolgens drie verificatiestappen uit: bouwt en controleert de volumereductie, verifieert statisch de 5 `wasm:js-string`-exports en de constanten van `wasm:js/string-constants`, en start `workerd` samen met de lokale TCP-echo-service om alle HTTP/JSPI/TCP-gevallen uit `lib/cases.js` uit te voeren.

De productie-implementatie wordt rechtstreeks uitgevoerd door `./dist.js` en `lib/cloudflare.js` via de Cloudflare Workers REST API v4, zonder dat `wrangler` geïnstalleerd hoeft te worden. Exporteer vóór de implementatie `CF_ID` en `CF_TOKEN` in `~/.config/token/cf.js` (of via het met `CF_CONFIG` gespecificeerde pad):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API-token met bewerkingstoegang voor Workers";
```

Nadat `./dist.js` is uitgevoerd, compileert en optimaliseert het script de `.wasm` opnieuw, uploadt `mooncf-upstream` en `mooncf-app` en bindt `UPSTREAM`, activeert de `workers.dev`-subdomeinen voor beide en voert vervolgens `onlineCases`-validaties uit op de live-adressen.

#### Veelgebruikte commando's

| Commando | Omschrijving |
| --- | --- |
| `bun install` | Installeer afhankelijkheden (inclusief `workerd`) |
| `./build.js` | Bouw, optimaliseer en geef de `.wasm`- en Brotli-groottes weer |
| `./test.js` | Voer build-, statische-import- en lokale integratietests uit |
| `./dev.js` | Start de lokale `workerd` (`127.0.0.1:8787`) en de TCP-echo-service (`127.0.0.1:19999`) |
| `./dist.js` | Publiceer naar Cloudflare en voer online validaties uit |
| `CF_TEST_TCP=1 ./dist.js` | Publiceer en dwing online TCP-validaties af |

## Vijf. Volgende stappen

Het huidige project heeft de samenwerking tussen `wasm-gc`, JS String Builtins, JSPI en `cloudflare:sockets` al gevalideerd. Het plan is om op basis hiervan de functionaliteit uit te breiden tot onafhankelijke PostgreSQL- en Redis-clientbibliotheken:

1. **Byte-streamlaag (`mooncf/socket`)**: Verbouw de huidige eenmalige tekstverzoeken tot een langlopende, binaire byte-streambrug voor lezen en schrijven (`Bytes` / `Uint8Array`), met ondersteuning voor `secureTransport: "off" | "on" | "starttls"`, `socket.startTls()`-upgrades en timeoutafhandeling.
2. **Redis-client (`mooncf/redis`)**: Implementeer RESP2 / RESP3-streamingparsing en -codering volledig in MoonBit, met ondersteuning voor `AUTH` / `HELLO`, veelgebruikte KV/Hash/List/ZSet-commando's, Pipeline en `MULTI` / `EXEC`.
3. **PostgreSQL-client (`mooncf/pg`)**: Implementeer het Wire Protocol v3 volledig in MoonBit, inclusief `SSLRequest`, `StartupMessage`, authenticatie via Cleartext / MD5 / SCRAM-SHA-256, geparametriseerde Simple/Extended Query-queries, transacties en decodering van veelgebruikte typen.

## Zes. Referenties

- [MoonBit-officiële blog: Uitleg over de ondersteuning voor JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit-officiële documentatie](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC-voorstel: repository](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins-voorstel](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI)-voorstel](https://github.com/WebAssembly/js-promise-integration)
- [V8-officiële blog: Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Cloudflare workerd open-source repository](https://github.com/cloudflare/workerd)
- [Cloudflare Workers-documentatie: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers-documentatie: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Live demonstratieadres van mooncf](https://mooncf-app.5kk.workers.dev/)
