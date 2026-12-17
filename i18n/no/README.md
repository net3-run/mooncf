# mooncf

Minimalt praktisk prosjekt med MoonBit `wasm-gc` og uavhengig `workerd`. For øyeblikket er HTTP-rute, JS String Builtins med null-avkopling, JSPI-async `fetch` og `cloudflare:sockets` TCP-forbindelser implementert. Optimalisert `.wasm`-størrelse er 4,0 KB (1,8 KB etter Brotli-komprimering).

På denne basen skal prosjektet neste steg opprette innkapslede PostgreSQL (Wire Protocol v3) og Redis (RESP2 / RESP3) native tilkoblingsbiblioteker for MoonBit `wasm-gc` basert på Cloudflare `connect()`.

## 1. Bakgrunn

Cloudflare Workers og dens open source-runtime `workerd` kjører på V8 Isolate med strenge begrensninger for skriptstørrelse og kald start. Innføring av ikke-JavaScript-språk i et slikt miljø var tradisjonelt begrenset av tre ting:

- **Runtime-størrelse**: Språk med avfallsinnsamling (f.eks. Go) må vanligvis pakke runtime og GC inn i `.wasm`, noe som ofte gir flere MB; Rust er mindre, men krever håndtering av eierskap og `wasm-bindgen`-lim i forretningslogikk.
- **Streng-kode/dekoding-omkostning**: Tradisjonell Wasm har ingen innebygd strengtype; hver gang JS og Wasm utveksler strenger må UTF-8/UTF-16-konvertering og minnekopiering skje i lineær minne.
- **Asynkron I/O-tilpasning**: Kantlogikk er i stor grad avhengig av `fetch` og nettverkstilkoblinger. Tradisjonell synkron Wasm kan ikke direkte vente på JS `Promise`, og bruk av Asyncify-instrumentering øker artefaktstørrelsen ytterligere.

MoonBit og tre WebAssembly-funksjoner løser samtidig disse tre problemene:

- **WasmGC**: Objektlayout og avfallsinnsamling overlates direkte til vertsen V8-motor, uten behov for å pakke runtime inn i `.wasm`.
- **JS String Builtins**: Gjennom `wasm:js-string` og `wasm:js/string-constants` svarer MoonBit `String` direkte til JS-strengobjekter i V8, og muliggjør null-avkopling for argumenter og returverdier.
- **JSPI (JavaScript Promise Integration)**: Gjennom `WebAssembly.Suspending` og `WebAssembly.promising` pauser og gjenopptar V8 Wasm-kallestakken, slik at MoonBit kan kalle vertens asynkrone API med vanlig synkron syntaks.

Tidlige versjoner av `workerd` overførte ikke de nødvendige kompileringsoptioner for JS String Builtins ved lastning av statiske `.wasm`-moduler, noe som førte til at moduler med `wasm:js-string` ikke kunne instansieres. Nyere versjon av `workerd` (verifisert versjon i denne artikkelen: `workerd@1.20261216.1` / V8 `16.0.141.12`) inkluderer kompatibilitetsflagget `wasm_esm_integration_builtins` og tilbyr JSPI innebygd, slik at denne kombinasjonen fungerer fullt ut både lokalt og i produksjon.

## 2. Mål

1. Gi et minimalt, direkte dekomponerbart og gjenbrukbart MoonBit `wasm-gc` + `workerd` prosjektmal.
2. Verifisere null-avkopling med `JS String Builtins` for ASCII, kinesisk og Emoji surrogatpar.
3. Verifisere brofeste av asynkron `fetch` og `cloudflare:sockets` utgående TCP-forbindelser via JSPI.
4. Oppgi `moon-wasm-opt`-reduseringsparametre, lokal automatisert testing og Cloudflare API-utgivelsesskript for å legge grunnlag for senere innkapsling av PostgreSQL/Redis-tilkoblingsbiblioteker.

## 3. Struktur og verktøykjede

### Kallelsesforhold

```mermaid
flowchart TD
    Client["HTTP-klient (curl / nettleser)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP-rute"]
        WasmJS["src/worker/wasm.js — JSPI-innkapsling (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"kalte eksporterte funksjoner"| WasmJS
        WasmJS <-->|"Null-avkopling String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI pause/gjenopptak)"| Upstream
        Wasm -.->|"env.tcp (JSPI pause/gjenopptak)"| TcpJS
    end

    TcpJS -->|"connect() utgående TCP"| TcpSrv["TCP-tjeneste (127.0.0.1:19999 / offentlig nett)"]
```

`index.js` mottar_requests og fordeler ruter, `wasm.js` instansierer `.wasm` og bruker JSPI til å brofeste asynkrone evner; strengbehandling og resultatmontasje kjøres i `_build/mooncf.wasm`.

### Fylliste

**MoonBit kildekode (`src/`)**

- `src/moon.pkg`: Rotpakkekonfigurasjon, deklarerer `foreign_library`-type og `wasm-gc`-lenkevalg
- `src/app.mbt`: Eksporterer `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` og `moon.pkg`, strengkonkatenasjon og Unicode-analyse
- `src/fetch/`: `fetch.mbt` og `moon.pkg`, importerer `env.fetch` og returnerer responsoppsummering
- `src/tcp/`: `tcp.mbt` og `moon.pkg`, importerer `env.tcp` og returnerer en oppsummering av TCP-respons

**Worker-vertslag (`src/worker/`)**

- `src/worker/index.js`: `workerd`-inngang og HTTP-ruter
- `src/worker/wasm.js`: Instansierer wasm og pakker inn `fetch`/`tcp` med JSPI
- `src/worker/tcp.js`: Les/skriv-implementasjon for `cloudflare:sockets` `connect()`
- `src/worker/upstream.js`: Oppstrøms Worker med `scheduler.wait()`-forsinkelse

**Konfigurasjon og skript (rotdir og `lib/`)**

- `workerd.capnp`: Lokal, selvstendig `workerd`-konfigurasjon
- `moon.mod`, `package.json`: MoonBit-modul og Bun-avhengighetsliste
- `build.js` / `lib/build.js`: Kompilerer MoonBit, `moon-wasm-opt`-komprimering og Brotli-størrelsesstatistikk
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: Statisk import-sjekk og `workerd`-integrasjonstester
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: Starter lokal `workerd` og TCP-ekkotjeneste
- `dist.js` / `lib/cloudflare.js`: Last opp Worker via Cloudflare API og utfør online-verifisering

### Verktøykjedeversjoner

| Verktøy | Versjon |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## 4. Steg for steg i praksis

### Steg 1: Få det til å kjøre

Etter å ha installert avhengighetene, kjører du `./test.js` for å bekrefte at MoonBit, Bun og `workerd` samarbeider korrekt lokalt:

```sh
bun install
./test.js
```

Ved bestått test vises følgende utdata:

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

Vil du manuelt forespørre ruter, kan du kjøre `./dev.js` for å starte en lokal tjeneste. Skriptet lytter samtidig på `127.0.0.1:8787` (HTTP) og `127.0.0.1:19999` (TCP-ekko):

```sh
./dev.js
```

Deretter kan du verifisere grensesnittet med `curl`:

```sh
# Kjørstid, eksporterte funksjoner og JSPI-støtte
curl http://127.0.0.1:8787/

# Sender kinesiske parametre, returnerer hilsningsstreng
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Strenganalyse med blanding av ASCII, kinesisk og Emoji
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST med flernlinjete tekst runde tur
curl -X POST --data-binary 'line1
Hei 👋' http://127.0.0.1:8787/echo

# Asynkron forespørsel til oppstrømsforsinkelsestjeneste via JSPI
curl 'http://127.0.0.1:8787/fetch'

# TCP-ekkotjeneste på lokal port 19999 via JSPI og connect()
curl 'http://127.0.0.1:8787/tcp'

# Send rå HTTP/1.0-forespørsel til example.com:80 via TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Kodelageret er også deployet til <https://mooncf-app.5kk.workers.dev/>. Bytt ut `http://127.0.0.1:8787` i kommandoene over med produksjonsadressen for direkte tilgang (begrensninger for online TCP beskrives i steg 4).

### Steg 2: Nullkopiering av strenger (JS String Builtins)

Uten JS String Builtins må JS og Wasm utveksle strenger via lineært minne med kodingsoverføring og kopiering. Når funksjonen er aktivert, svarer MoonBites `String` direkte til V8s native JS-strengreferanser, og funksjonsparametre, returverdi og strengkonkaterering kopierer lenger ikke lineært minne.

Rotmots konfigurasjonsfil `src/moon.pkg` er følgende:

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

`foreign_library` betyr at rotmott kompileres som et bibliotekmodul for vertskalling. Undermottene `src/text/moon.pkg`, `src/fetch/moon.pkg` og `src/tcp/moon.pkg` er erklært som `pkgtype(kind: "library")` med de samme `wasm-gc`-lenkevalgene.

`src/app.mbt` bruker `#export_name(...)` for å eksportere inngangsfunksjonen, mens `src/text/text.mbt` bruker standard strengmetoder direkte:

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

Når `"Hello 世界 👋"` sendes inn, returnerer `/analyze` `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Emoji `👋` opptar 2 UTF-16-kodeenheter, så `length()` er `11`, `char_length()` som teller i Unicode-kodepunkter er `10`, og `rev()` splitter ikke sønder surrogatepar.

Vertssiden må aktivere kompatibilitetsflagget i `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Mangler flagget, behandler `workerd` `wasm:js-string` som et vanlig importoppslag, noe som gir en instansieringsfeil.

Bruk av `lib/wasm.js` til å analysere `_build/mooncf.wasm` viser alle statiske imports:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 strengkonstanter som global
```

Når du tilgår `GET /` i `workerd`-kjørstid, returnerer `WebAssembly.Module.imports()` kun `env`, fordi builtins og strengkonstanter allerede leveres direkte av embedderen.

### Steg 3: Asynkron `fetch` (JSPI)

`moonbitlang/core/async` har foreløpig ingen `wasm-gc`-hendselsløkke-implementasjon. Direkte kall av `@async.sleep` gir feilen `sleep() is unimplemented on WASM backend`. Dette prosjektet bruker JSPI for asynkron I/O: MoonBit-siden beholder synkron funksjonskriving, mens V8 suspenderer og gjenopptar Wasm-kallstaden under venting.

Først deklarerer du vertens importfunksjon `env.fetch` i `src/fetch/fetch.mbt` i henhold til den synkroniserte signaturen:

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

Deretter setter du opp JSPI-omslag på begge sider i `src/worker/wasm.js`: Asynkron import pakkes inn i `WebAssembly.Suspending`, mens det asynkrone inngangspunktet eksporteres via `WebAssembly.promising` som en funksjon som returnerer en `Promise`:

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

For å verifisere prosessen for suspensjon og gjenopptakelse bruker `src/worker/upstream.js` `await scheduler.wait(ms)` til å skape en reell asynkron forsinkelse:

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

Når du ber om `/fetch?path=/delay?ms=300&text=...`, går V8 inn i Wasm via `fetchSummary` og kaller `host_fetch`. Når den suspenderende importen treffes, suspenderes den aktuelle stabelramma. Når `upstream.js` svarer, gjenopptar V8 stabelramma, fortsetter med å kjøre `summarize` og oppfyller til slutt `Promise`.

### Trinn 4: Nativ TCP (`cloudflare:sockets`)

Utgående TCP gjenbruker den samme JSPI-mekanismen. `src/tcp/tcp.mbt` deklarerer importen `host_tcp` og returnerer et sammendrag av de første 64 tegnene:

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

`src/worker/tcp.js` kaller Cloudflare Workers sin `connect()` for å opprette en tilkobling og lese/skrive strømdata. Maks lesetid per operasjon er `MAX_BYTES = 65536`, og sokkelen lukkes i `finally` ved avslutning:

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

`src/worker/wasm.js` omgir `tcpExchange` med `try/catch`; ved en tilkoblingsunntak returneres `"TCP_ERROR: <feilmelding>"` til MoonBit.

Lokal kjøringer krever at `workerd` får tilgang til lokal loopback og nettverk. `workerd.capnp` konfigurerer `internet`-tjenesten:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Den tilhørende `lib/tcp-server.js` lytter på `127.0.0.1:19999`, skriver tilbake `"echo:" + payload` ved mottatt data og lukker deretter tilkoblingen. Alle `/tcp`-testene går gjennom under en uavhengig lokal `workerd`; den aktuelle testkontoen returnerer `TCP_ERROR: proxy request failed` ved eksekvering av `connect()` på Cloudflare prod, derfor hopper `./dist.js` over online TCP-verifisering som standard, men du kan tvinge kjørings med `CF_TEST_TCP=1 ./dist.js`.

### Trinn 5: Størrelsesoptimalisering (`moon-wasm-opt`)

`lib/build.js` kaller `moon-wasm-opt` (Binaryen 125) som følger med MoonBit-verktøykjeden for sekundæroptimalisering etter `release`-kompilering:

| Trinn | Størrelse |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (reduksjon på 2.2 KB, nedgang på 35.9 %) |
| Etter Brotli-komprimering | `1.8 KB` |

Kommandoene som brukes er som følger:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Parametrene kan deles inn i tre grupper:

- `--enable-gc --enable-reference-types --enable-multivalue`: Aktiverer WasmGC, referansetyper og støtte for flere returverdier.
- `-O4 --converge`: Høyeste optimaliseringsnivå med iterasjon til volumet ikke lenger endres.
- `--strip-debug --strip-producers --strip-target-features`: Fjerner feilsøkinginformasjon og metadataseksjoner som ikke er nødvendige ved kjøring.

To kategorier med pass kan ikke aktiveres: `--gto` / `--remove-unused-types` / `--type-merging` krever antakelsen `--closed-world` og vil ødelegge bibliotekmoduler med vertsbaserte `imports`; `--minify-imports` endrer importnavn og ødelegger konvensjonene for moduler og innebygde bindinger i `workerd`.

### Trinn 6: Routing, testing og publisering

#### HTTP-routing

| Metode | Sti | Beskrivelse |
| --- | --- | --- |
| `GET` | `/` | Informasjon om kjøreomgivelser, wasm-eksporter og JSPI-støtte |
| `GET` | `/hello?name=World` | Strengen sendes til MoonBit for å sette sammen en hilsen som returneres
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16-lengde, antall kodepunkter, første tegn, de tre første tegnene og resultat ved inverting |
| `POST` | `/echo` | Forespørselsinnholdet sendes frem og tilbake som streng (metoder andre enn POST returnerer `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit kaller oppstrøms `UPSTREAM.fetch` via JSPI |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit kaller `cloudflare:sockets` via JSPI |
| Annet | Andre stier | Returnerer `404` `{ error: "not_found" }` |

#### Automatisert testing og publisering

`./test.js` utfører tre valideringstrinn i rekkefølge: bygge og bekrefte at volumet er redusert, statisk kontroll av de fem eksportene i `wasm:js-string` og konstantene i `wasm:js/string-constants`, samt starte `workerd` og en lokal TCP-echo-tjeneste for å kjøre alle HTTP/JSPI/TCP-testtilfellene i `lib/cases.js`.

Produsjonspublisering utføres av `./dist.js` og `lib/cloudflare.js` som direkte kaller Cloudflare Workers REST API v4, uten at `wrangler` må installeres. Før publisering eksporterer du `CF_ID` og `CF_TOKEN` i `~/.config/token/cf.js` (eller angir en sti via `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API-token med redigeringsrettigheter for Workers";
```

Når `./dist.js` er kjørt, vil skriptet kompilere og optimalisere `.wasm` på nytt, laste opp `mooncf-upstream` og `mooncf-app`, knytte `UPSTREAM`, aktivere `workers.dev`-subdomener for begge og deretter kjøre `onlineCases`-validering mot de pågående nettadressene.

#### Vanlige kommandoer

| Kommando | Beskrivelse |
| --- | --- |
| `bun install` | Installer avhengigheter (inkludert `workerd`) |
| `./build.js` | Bygg, optimaliser og skriv ut `.wasm`- og Brotli-størrelser |
| `./test.js` | Kjør bygging, statiske imports og lokale integrasjonstester |
| `./dev.js` | Starter lokal `workerd` (`127.0.0.1:8787`) og en TCP-ekkotjeneste (`127.0.0.1:19999`) |
| `./dist.js` | Publisere til Cloudflare og kjøre nettverifisering |
| `CF_TEST_TCP=1 ./dist.js` | Publisere og tvinge frem nettverifisering med TCP |

## Fem. Videre planer

Prosjektet har nå validert hvordan `wasm-gc`, JS String Builtins, JSPI og `cloudflare:sockets` samvirker. Videre planlegges det å bygge videre på dette for å utvikle uavhengige klientbiblioteker for PostgreSQL og Redis:

1. **Byteflyttransportlag (`mooncf/socket`)**: Endre dagens enkelttekstforespørsler til en langvarig binær byteflyt (`Bytes` / `Uint8Array`) for lesing og skriving, med støtte for `secureTransport: "off" | "on" | "starttls"`, oppgradering med `socket.startTls()` og timeouthåndtering.
2. **Redis-klient (`mooncf/redis`)**: Implementere strømbasert parsing og koding av RESP2 / RESP3 i ren MoonBit, med støtte for `AUTH` / `HELLO`, vanlige KV-/Hash-/List-/ZSet-kommandoer, Pipeline samt `MULTI` / `EXEC`.
3. **PostgreSQL-klient (`mooncf/pg`)**: Implementere Wire Protocol v3 i ren MoonBit, inkludert `SSLRequest`, `StartupMessage`, autentisering med Cleartext / MD5 / SCRAM-SHA-256, parametriserte spørringer med Simple/Extended Query, transaksjoner og dekoding av vanlige typer.

## Seks. Referanser

- [MoonBit-bloggen: Informasjon om støtte for JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit-dokumentasjon](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC-utkastrepo](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins-utkast](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI)-utkast](https://github.com/WebAssembly/js-promise-integration)
- [V8-bloggen: Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Cloudflare workerd-åpen kildekodelag](https://github.com/cloudflare/workerd)
- [Cloudflare Workers-dokumentasjon: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers-dokumentasjon: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Nettadresse til mooncf-demonstrasjon](https://mooncf-app.5kk.workers.dev/)
