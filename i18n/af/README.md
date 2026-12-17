# mooncf

'n Minimale praktiese projek met MoonBit `wasm-gc` en 'n onafhanklike `workerd`. Tans werk HTTP-routering, JS String Builtins met nul-kopie-strings, JSPI-asinkroniese `fetch` en `cloudflare:sockets` TCP-verbindings; die geoptimeerde `.wasm`-grootte is 4.0 KB (1.8 KB na Brotli-kompressie).

Op hierdie basis sal die projek se volgende stap 'n inheemse verbindingsbibliotheek vir PostgreSQL (Wire Protocol v3) en Redis (RESP2 / RESP3) wees, gekapsel op Cloudflare se `connect()` vir gebruik met MoonBit `wasm-gc`.

## Een, Agtergrond

Cloudflare Workers en sy oopbronne-runtime `workerd` werk op V8 Isolates, met strikte beperkings op skrip-pakgrootte en koue-start-latensie. Om nie-JavaScript-tale in sulke omgewings in te bring, was daar voorheen drie hoofknelpunte:

- **Runtime-grootte**: Tale met afvalopsammlung (bv. Go) moet die runtime en GC gewoonlik in die `.wasm` inpak, met groottes wat dikwels tot verskeie MB bereik; Rust se grootte is kleiner, maar besigheidslogika vereis hantering van eienaarskap en `wasm-bindgen`-klee.
- **String-enkodeer/dekodeer-oorhede**: Tradisionele Wasm het geen inheemse string-tipe nie; elke keer dat JS en Wasm strings oordra, moet UTF-8 / UTF-16-omskakeling en geheue-kopieë in lineêre geheue gedoen word.
- **Asinkroniese I/O-aansluiting**: Randlogika is swaar op `fetch` en netwerkverbindings gebou; tradisionele sinkroniese Wasm kan nie direk vir 'n JS `Promise` wag nie, en Asyncify-ontleding vergroot die artikelgrootte.

MoonBit en drie WebAssembly-funksies los hierdie drie tipes probleme gelyk op:

- **WasmGC**: Objetbelegging en afvalopsammlung word direk aan die gasheer V8-enjin opgedra; daar is geen runtime in die `.wasm` nodig nie.
- **JS String Builtins**: Deur `wasm:js-string` en `wasm:js/string-constants` te gebruik, word MoonBit se `String` direk aan JS-stringobjekte in V8 gekoppel, wat nul-kopie argument-oordraag en terugkeerwaarde moontlik maak.
- **JSPI (JavaScript Promise Integration)**: Deur `WebAssembly.Suspending` en `WebAssembly.promising` te gebruik, skons V8 die Wasm-aanroepstapel en herstel dit, sodat MoonBit 'n gewone sinkroniese skryfstyl kan gebruik om die gasheer se asinkroniese API's aan te roep.

Vroeë `workerd`-weergawes het nie die kompiliopties vir JS String Builtins oorgedra toe statiese `.wasm`-module gelaai is nie, wat veroorsaak het dat modules met `wasm:js-string` nie geïnstansieer kon word nie. Nuwe `workerd` (hier geverifieerde weergawe `workerd@1.20261216.1` / V8 `16.0.141.12`) voeg 'n `wasm_esm_integration_builtins`-kompatibiliteitsvlag by en bied inheems JSPI, wat hierdie kombinasie lokal en aanlyn laat werk.

## Twee, Doele

1. Verskaf 'n MoonBit `wasm-gc` + `workerd`-minimale projeksjabloon wat direk ontleed en hergebruik kan word.
2. Verifieer nul-kopie-interoperasie van `JS String Builtins` vir ASCII, Chinese en Emoji-vervangpaare.
3. Verifieer asinkroniese `fetch` en `cloudflare:sockets` uitgaande TCP-verbindings via JSPI-voering.
4. Lever `moon-wasm-opt`-grootteverkleinpaares, plaaslike outomatiese toetse en Cloudflare API-ontleedskripte om 'n fondament te lê vir die latere inkapseling van PostgreSQL / Redis-verbindingsbibliotekes.

## Drie, Struktuur en gereedskatting

### Aanroepverhoudings

```mermaid
flowchart TD
    Client["HTTP Klieënt (curl / blaaier)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP-routering"]
        WasmJS["src/worker/wasm.js — JSPI-inkapseling (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"roep geëksporteerde funksies aan"| WasmJS
        WasmJS <-->|"nul-kopie String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI skons/herstel)"| Upstream
        Wasm -.->|"env.tcp (JSPI skons/herstel)"| TcpJS
    end

    TcpJS -->|"connect() uitgaande TCP"| TcpSrv["TCP-bediening (127.0.0.1:19999 / publiek)"]
```

`index.js` is verantwoordelik vir versoek-ontvanging en rotering, `wasm.js` is verantwoordelik vir `.wasm`-instansiasie en gebruik JSPI om asinkroniese funksies te oordra; string-bewerking en resultaat-aansameling word in `_build/mooncf.wasm` uitgevoer.

### Gidslys

**MoonBit-bronkode (`src/`)**

- `src/moon.pkg`: wortelpakkonfigurasie, verklaar `foreign_library`-tipes en `wasm-gc`-koppelopsies
- `src/app.mbt`: eksporteer `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` en `moon.pkg`, string-koppel en Unicode-analise
- `src/fetch/`: `fetch.mbt` en `moon.pkg`, importeer `env.fetch` en retour 'n responsopsomming
- `src/tcp/`: `tcp.mbt` en `moon.pkg`, importeer `env.tcp` en gee 'n TCP-responsopsomming terug

**Werker-gasheerlaag (`src/worker/`)**

- `src/worker/index.js`: `workerd`-ingangspunt en HTTP-rotasies
- `src/worker/wasm.js`: instantieer wasm en verpak `fetch` / `tcp` met JSPI
- `src/worker/tcp.js`: `cloudflare:sockets` `connect()` lees-en-skryfimplementasie
- `src/worker/upstream.js`: stroomop-werker met `scheduler.wait()`-vertraag

**Konfigurasie en skripte (wortelgig en `lib/`)**

- `workerd.capnp`: plaaslike onafhanklike `workerd`-konfigurasie
- `moon.mod`, `package.json`: MoonBit-moduul en Bun-afhanklikhede-lys
- `build.js` / `lib/build.js`: MoonBit-kompilering, `moon-wasm-opt`-kompressie en Brotli-groottelestatistiek
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: statiese import-toetse en `workerd`-integratietoetse
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: begin plaaslike `workerd` en TCP echo-diens
- `dist.js` / `lib/cloudflare.js`: laai werker via Cloudflare API op en doen aanlyn-verifikasie

### Gereedkaskette-weergawes

| Gereedskap | Weergawe |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## 4. Stap-vir-stap begin

### Stap 1: Laat dit eers loop

Na die afhanklikhede geïnstalleer, draai `./test.js` om te bevestig dat plaaslike MoonBit, Bun en `workerd` almal korrek saamwerk:

```sh
bun install
./test.js
```

Na die toetse geslaag, verskyn die volgende uitvoer:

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

Om handmatig na elke roteringspad te vra, kan `./dev.js` gedraai word om die plaaslike diens te begin. Hierdie skrip luister gelyktydig na `127.0.0.1:8787` (HTTP) en `127.0.0.1:19999` (TCP echo):

```sh
./dev.js
```

Gebruik dan `curl` om die koppelvlak te verifieer:

```sh
# Tyingoed, geëksporteerde funksies en JSPI-ondersteuningsstatus
curl http://127.0.0.1:8787/

# Chinese parameter in, groetstring terug
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# String-analise wat ASCII, Chinese en Emoji meng
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST veelregeltekst rondtrip
curl -X POST --data-binary 'line1
Hallo 👋' http://127.0.0.1:8787/echo

# Asinchrone stroomop-vertraagde koppelvlak-aandvraag via JSPI
curl 'http://127.0.0.1:8787/fetch'

# Vra die plaaslike 19999-poort TCP echo-diens aan via JSPI en connect()
curl 'http://127.0.0.1:8787/tcp'

# Stuur 'n ruwe HTTP/1.0-aandvraag na example.com:80 via TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Die hawelskool-kodering is ook op <https://mooncf-app.5kk.workers.dev/> versprei; vervang `http://127.0.0.1:8787` in die bo-aangeduide opdragte met die aanlyn adres om direk toegang te kry (die aanlyn TCP-beperkings word in Stap 4 bespreek).

### Stap 2: String nul-kopie (JS String Builtins)

Sonder JS String Builtins moet strings wat tussen JS en Wasm uitgeruil word via lineêre geheue gekodeer en gekopieer word. Met hierdie funksie geaktiveer, stem MoonBit se `String` direk ooreen met V8 se inheems JS-stringverwysing, en funksie-argumente, terugkeerwaardes en stringkonkatsiasie kopieer nie meer lineêre geheue nie.

Die wortelpakkonfigurasiebestand `src/moon.pkg` is soos volg:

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

`foreign_library` dui aan dat die wortelpak as 'n moduul vir die gasheer om te roep gekompileer word. Die subpakke `src/text/moon.pkg`, `src/fetch/moon.pkg` en `src/tcp/moon.pkg` word as `pkgtype(kind: "library")` verklaar, en dieselfde `wasm-gc`-koppelopsies is ingestel.

`src/app.mbt` gebruik `#export_name(...)` om die ingangsfunksie te eksporteer; `src/text/text.mbt` gebruik standaard string-metodes direk:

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

Met `"Hello 世界 👋"` as invoer, gee `/analyze` terug `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Die Emoji `👋` beslaan 2 UTF-16-kode-eenhede, dus is `length()` gelyk aan `11`; die `char_length()` wat Unicode-kodepunte tel, is `10`, en `rev()` breek nie vervangingsparings nie.

Die gasheerkant moet die kompatibiliteitsvlag in `workerd.capnp` oopmaak:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Sonder hierdie vlag sal `workerd` `wasm:js-string` as 'n gewone import soek, wat tot 'n mislukte instantiasie lei.

Met `lib/wasm.js` om `_build/mooncf.wasm` te ontleed, sien jy al die statiese imports:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 stringkonstante global
```

Terwyl jy in die `workerd`-tyingoed `GET /` besoek, gee `WebAssembly.Module.imports()` slegs `env` terug, aangesien builtins en stringkonstantes direk deur die embedder verskaf word.

### Stap 3: Asinchrone `fetch` (JSPI)

`moonbitlang/core/async` het tans geen `wasm-gc`-gebeurtenisloop-implementasie nie; 'n direkte roep na `@async.sleep` sal `sleep() is unimplemented on WASM backend` rapporteer. Hierdie projek gebruik JSPI om asinchrone I/O te hanteer: aan die MoonBit-kant word die funksies sinchronies geskryf, en tydens die wagtyd word die Wasm-roepstapel deur V8 opgehalt en hervat.

Eers in `src/fetch/fetch.mbt` die host se invoerfunksie `env.fetch` volgens die geligte handtekening verklaar:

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

Vervolgens in `src/worker/wasm.js` aan albei kante die JSPI-omhulsel regmaak: asinchrone invoere word met `WebAssembly.Suspending` omhul, asinchrone instappunte word met `WebAssembly.promising` geëksporteer as 'n funksie wat 'n `Promise` teruggee:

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

Om die opskorting- en herstelproses te verifieer, gebruik `src/worker/upstream.js` `await scheduler.wait(ms)` om 'n werklike asinchrone vertraging te konstrueer:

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

Wanneer `/fetch?path=/delay?ms=300&text=...` aangevra word, betree V8 Wasm deur `fetchSummary`, roep `host_fetch` aan en skort die huidige stapelraam op nadat die `Suspending`-invoer getref is; wanneer `upstream.js` antwoord, herstel V8 die stapelraam, voer `summarize` voort en voldoen uiteindelik aan die `Promise`.

### Stap 4: Inheemse TCP (`cloudflare:sockets`)

Uitgaande TCP hergebruik dieselfde JSPI-meganisme. `src/tcp/tcp.mbt` verklaar die `host_tcp`-invoer en sny die eerste 64 karakters af om ’n opsomming terug te gee:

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

`src/worker/tcp.js` roep Cloudflare Workers se `connect()` aan om ’n verbinding op te stel en stroomdata te lees en te skryf, met ’n enkele-leesgrens van `MAX_BYTES = 65536`; die sokket word in `finally` gesluit:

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

`src/worker/wasm.js` omsluit `tcpExchange` met `try/catch`; by verbindingsonreëlmatighede word `"TCP_ERROR: <foutinligting>"` na MoonBit teruggegee.

Plaaslike uitvoering vereis dat `workerd` toegang tot die plaaslike teruglussenetwerk en die algemene netwerk toegelaat word. `workerd.capnp` konfigureer die `internet`-diens:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Die bykomende `lib/tcp-server.js` luister na `127.0.0.1:19999`, skryf `"echo:" + payload` terug by data-onvangst en sluit die verbinding. Alle `/tcp`-toetse slaag onder ’n plaaslike, onafhanklike `workerd`; die huidige toetsrekening gee `TCP_ERROR: proxy request failed` terug wanneer `connect()` op Cloudflare se lewende omgewing uitgevoer word, dus slaan `./dist.js` die aanlyn-TCP-verifikasie standaard oor; dit kan geforseer word met `CF_TEST_TCP=1 ./dist.js`.

### Stap 5: Grootte-optimalisering (`moon-wasm-opt`)

`lib/build.js` roep na die `release`-kompilering die in MoonBit se boukette ingesluitte `moon-wasm-opt` (Binaryen 125) aan vir ’n tweede-ronde-optimalisering:

| Fase | Grootte |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (2.2 KB minder, afname 35,9%) |
| Na Brotli-kompressie | `1.8 KB` |

Die opdragte is soos volg:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Die parameteraksies word in drie groepe verdeel:

- `--enable-gc --enable-reference-types --enable-multivalue`: Skakel WasmGC, verwysingstipes en ondersteuning vir veelvuldige terugkeervaro’s in.
- `-O4 --converge`: Optimalisering op die hoogste vlak, herhaal totdat die grootte nie meer verander nie.
- `--strip-debug --strip-producers --strip-target-features`: Verwyder ontpoeiersinligting en nie-tydhewende-metadata-seksies.

Daar is twee soorte passes wat nie ingeskakel kan word nie: `--gto` / `--remove-unused-types` / `--type-merging` vereis die `--closed-world`-aannames en sal biblioteekmodules met gasheer-`imports` beseer; `--minify-imports` herskryf invoernaam wat `workerd` se konvensies vir module- en ingeboude bindinge beseer.

### Stap 6: Routering, toetse en bekendstelling

#### HTTP-routering

| Metode | Pad | Beskrywing |
| --- | --- | --- |
| `GET` | `/` | Inligting oor die runtime, wasm-eksporteerings en JSPI-ondersteuning |
| `GET` | `/hello?name=World` | String word na MoonBit oorgedra, ’n groet word gevorm en teruggegee |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16-lengte, aantal kodepunte, eerste karakter, eerste 3 karakters, omgekeerde resultaat |
| `POST` | `/echo` | Versoekliggaam-string heen en weer (nie-POST gee `405` terug) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit roep `UPSTREAM.fetch` bo-aanstroom via JSPI aan |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit roep `cloudflare:sockets` via JSPI aan |
| Ander | Ander paaie | Gee `404` `{ error: "not_found" }` terug |

#### Geoutomatiseerde toetse en bekendstelling

`./test.js` voltooi agtereenvolgens drie verifikasietappe: bou en bevestig die groottevermindering, stasiese kontrole van die 5 eksporteerings van `wasm:js-string` en die konstantes van `wasm:js/string-constants`, en laat `workerd` en die plaaslike TCP-echo-diens loop om alle HTTP/JSPI/TCP-gevalle in `lib/cases.js` uit te voer.

Aanlyn-uitsaai word regstreeks deur `./dist.js` en `lib/cloudflare.js` verrig deur Cloudflare Workers se REST API v4 aan te roep; `wrangler` hoef nie geïnstalleer te word nie. Voor uitsaai moet `CF_ID` en `CF_TOKEN` in `~/.config/token/cf.js` (of via `CF_CONFIG` om die pad op te gee) geëksporteer word:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API-Token met Workers-redigeerregte";
```

Ná uitvoering van `./dist.js` herkompilee en optymeer die skrip die `.wasm`, laai `mooncf-upstream` en `mooncf-app` op en koppel `UPSTREAM`, aktiveer die `workers.dev`-subdomeine vir beide, en voer daarna die `onlineCases`-verifikasie op die produksie-URL uit.

#### Gangbare opdragte

| Opdrag | Beskrywing |
| --- | --- |
| `bun install` | Installeer afhanklikhede (insluitend `workerd`) |
| `./build.js` | Bou, optimaliseer en gee die `.wasm`- en Brotli-grootte uit |
| `./test.js` | Voer bou, statiese imports en plaaslike integrasieteste uit |
| `./dev.js` | Begin plaaslike `workerd` (`127.0.0.1:8787`) en TCP-echo-diensting (`127.0.0.1:19999`) |
| `./dist.js` | Publiceer na Cloudflare en voer produksieverifikasie uit |
| `CF_TEST_TCP=1 ./dist.js` | Publiceer en dwang die produksie-TCP-verifikasie aan |

## V. Nookomste planne

Die huidige projek het die samewerkingsmanier van `wasm-gc`, JS String Builtins, JSPI en `cloudflare:sockets` reeds geverifieer; die volgende plan is om hierdie vermoëns te uitbrei tot onafhanklike PostgreSQL- en Redis-kliëntbiblioteke:

1. **Byte-stroom-oordraglaag (`mooncf/socket`)**: Herskep die huidige enkele teksaanvraag na 'n langaansluiting-binêre byte-stroom (`Bytes` / `Uint8Array`) lees-skrif-brug, met ondersteuning vir `secureTransport: "off" | "on" | "starttls"`, `socket.startTls()`-opgradering en stuiptydafhandeling.
2. **Redis-kliënt (`mooncf/redis`)**: Implementeer RESP2 / RESP3 stroomontleding en -kodering in puur MoonBit, met ondersteuning vir `AUTH` / `HELLO`, gangbare KV/Hash/List/ZSet-opdragte, Pipeline en `MULTI` / `EXEC`.
3. **PostgreSQL-kliënt (`mooncf/pg`)**: Implementeer Wire Protocol v3 in puur MoonBit, insluitend `SSLRequest`, `StartupMessage`, Cleartext / MD5 / SCRAM-SHA-256-authentifikasie, Simple/Extended Query-geparameteriseerde navrae, transaksies en algemene tipe-ontkodering.

## VI. Verwysmateriaal

- [MoonBit amptelike blog: JS String Builtins-ondersteuningsopsomming](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit amptelike dokumentasie](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC-voorstel-repositorium](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins-voorstel](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI)-voorstel](https://github.com/WebAssembly/js-promise-integration)
- [V8 amptelike blog: Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Cloudflare workerd-oopbron-repositorium](https://github.com/cloudflare/workerd)
- [Cloudflare Workers-dokumentasie: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers-dokumentasie: Kompatibiliteitsvlaggetjies](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf produksiedemo-URL](https://mooncf-app.5kk.workers.dev/)
