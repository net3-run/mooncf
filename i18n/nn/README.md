# mooncf

MoonBit `wasm-gc` med ein sjølvstendig `workerd` – eit minste praktisk prosjekt. HTTP-ruting, nullkopiering av JS String Builtins-strengar, asynkron `fetch` med JSPI og TCP-tilkoplingar med `cloudflare:sockets` er køyrde. Etter optimalisering er `.wasm`-filen på 4,0 KB (1,8 KB med Brotli-komprimering).

På dette grunnlaget skal prosjektet neste steg pakke inn native tilkoplingsbibliotek for PostgreSQL (Wire Protocol v3) og Redis (RESP2 / RESP3) til bruk med MoonBit `wasm-gc`, basert på Cloudflare `connect()`.

## 1. Bakgrunn

Cloudflare Workers og den opne kjeldekoda køyretida `workerd` køyrer på V8-isolarar og har strenge avgrensingar på skriptpakkestorleik og kaldstarttid. Å innføre språk som ikkje er JavaScript i slike miljø har tidlegare hovudsakleg vore hindra av tre ting:

- **Køyretidsstorleik**: Språk med søppelsanking (t.d. Go) må vanlegvis pakke inn både køyretida og GC i `.wasm`, noko som ofte gjev fleire MB. Rust er mindre, men forretningslogikken krev at ein handterer eigarskap og `wasm-bindgen`-limkode.
- **Overhead ved strengkoding og -dekoding**: Tradisjonell Wasm har ingen innfødd strengtype. Kvart gong ein streng skal sendast mellom JS og Wasm, må ein gjere UTF-8 / UTF-16-konvertering og minnekopiering i lineært minne.
- **Tilpassing av asynkron I/O**: Kantlogikk er i stor grad avhengig av `fetch` og nettverkstilkoplingar. Tradisjonell synkron Wasm kan ikkje vente direkte på JS `Promise`, medan Asyncify-instrumentering aukar produktstorleiken.

MoonBit og tre WebAssembly-funksjonar løyser alle desse tre typene problem:

- **WasmGC**: Objektutforming og søppelsanking blir overlatt direkte til V8-motoren i vertsmiljøet, så køyretida treng ikkje pakkast inn i `.wasm`.
- **JS String Builtins**: Gjennom `wasm:js-string` og `wasm:js/string-constants` blir MoonBit `String` knytt direkte til JS-strengobjekt i V8, noko som gjev nullkopiering ved overføring av parametrar og returverdiar.
- **JSPI (JavaScript Promise Integration)**: Gjennom `WebAssembly.Suspending` og `WebAssembly.promising` kan V8 stanse og gjenoppta Wasm-anropsstakken, slik at MoonBit kan kalle asynkrone vert-API-ar med vanleg synkron kode.

Tidlegare versjonar av `workerd` sende ikkje med kompileringstilvala som JS String Builtins treng når dei lasta statiske `.wasm`-modular, noko som fekk modular med `wasm:js-string` til å mislykkast ved instansiering. Nyare `workerd` (versjonen testa i denne artikkelen: `workerd@1.20261216.1` / V8 `16.0.141.12`) har eit nytt kompatibilitetsflagg `wasm_esm_integration_builtins` og opphavleg JSPI-støtte, slik at kombinasjonen kan køyre fullt ut både lokalt og i produksjon.

## 2. Mål

1. Gi ein minste prosjektmal med MoonBit `wasm-gc` + `workerd` som kan delast opp og gjenbrukast direkte.
2. Verifisere nullkopiert samhandling med `JS String Builtins` for ASCII, kinesisk tekst og emoji-surrogatpar.
3. Verifisere asynkron `fetch` og utgåande TCP-tilkoplingar med `cloudflare:sockets` via JSPI-broa.
4. Gi parametrar for storleiksreduksjon med `moon-wasm-opt`, automatiserte lokale testar og eit publiseringsskript for Cloudflare API, for å legge grunnlaget for seinare pakking av PostgreSQL / Redis-tilkoplingsbibliotek.

## 3. Struktur og verktøykjede

### Anropsforhold

```mermaid
flowchart TD
    Client["HTTP-klient (curl / nettlesar)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP-ruting"]
        WasmJS["src/worker/wasm.js — JSPI-omslag (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4,0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"kallar eksporterte funksjonar"| WasmJS
        WasmJS <-->|"nullkopierte String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI-stansing/gjenoppretting)"| Upstream
        Wasm -.->|"env.tcp (JSPI-stansing/gjenoppretting)"| TcpJS
    end

    TcpJS -->|"connect() utgåande TCP"| TcpSrv["TCP-teneste (127.0.0.1:19999 / offentleg nett)"]
```

`index.js` tek imot førespurnader og fordelar rutinga, `wasm.js` instansierer `.wasm` og brukar JSPI til å bro over asynkron funksjonalitet, medan strenghandsaming og samanstilling av resultatet skjer i `_build/mooncf.wasm`.

### Katalogoversikt

**MoonBit-kjeldekode (`src/`)**

- `src/moon.pkg`: Konfigurasjon for rotapakken, med deklarasjon av `foreign_library`-type og lenkingstilval for `wasm-gc`
- `src/app.mbt`: Eksporterer `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` og `moon.pkg` for strengsamanslåing og Unicode-analyse
- `src/fetch/`: `fetch.mbt` og `moon.pkg` for import av `env.fetch` og returvei av eit samandrag av svaret
- `src/tcp/`: `tcp.mbt` og `moon.pkg`, importerer `env.tcp` og returnerer eit samandrag av TCP-svaret

**Vertsloget for Worker (`src/worker/`)**

- `src/worker/index.js`: inningspunktet for `workerd` og HTTP-ruting
- `src/worker/wasm.js`: instanserer wasm og pakkar `fetch` / `tcp` med JSPI
- `src/worker/tcp.js`: les- og skriveimplementasjon for `connect()` i `cloudflare:sockets`
- `src/worker/upstream.js`: upstream-Worker med forseinking via `scheduler.wait()`

**Konfigurasjon og skript (rotkatalogen og `lib/`)**

- `workerd.capnp`: lokal, sjølvstendig konfigurasjon for `workerd`
- `moon.mod` og `package.json`: liste over MoonBit-modular og Bun-avhengigheiter
- `build.js` / `lib/build.js`: kompilerer MoonBit, komprimerer med `moon-wasm-opt` og tel Brotli-storleik
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: kontroll av statiske imports og integrasjonstestar for `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: startar lokal `workerd` og ein TCP-ekkoteneste
- `dist.js` / `lib/cloudflare.js`: lastar opp Worker via Cloudflare API og gjer verifisering på nett

### Versjonar i verktøykjeda

| Verktøy | Versjon |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12`（`workerd@1.20261216.1`） |
| Bun | `1.4.5` |

## Fire. I gang steg for steg

### Steg 1: Få det til å køyre

Etter å ha installert avhengnadene, køyr `./test.js` for å stadfeste at MoonBit, Bun og `workerd` sam spelar normalt på maskina di:

```sh
bun install
./test.js
```

Når testen går gjennom, ser utdataet slik ut:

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

Dersom du ønskjer å be kvar rute manuelt, kan du køyre `./dev.js` for å starte den lokale tenesta. Skriptet lyttar samstundes på `127.0.0.1:8787` (HTTP) og `127.0.0.1:19999` (TCP echo):

```sh
./dev.js
```

Deretter kan du bruke `curl` til å verifisere grensesnittet:

```sh
# Køyretid, eksporterte funksjonar og JSPI-støtte
curl http://127.0.0.1:8787/

# Send inn kinesiske parametrar og mottar ei helsingstekst
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Analyse av ein tekststreng med blanding av ASCII, kinesisk og emoji
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST med fleirlinjestekst og attendesvar
curl -X POST --data-binary 'line1
Hei 👋' http://127.0.0.1:8787/echo

# Asynkront JSPI-krav mot eit forsinka oppstraums-grensesnitt
curl 'http://127.0.0.1:8787/fetch'

# Krav via JSPI og connect() mot den lokale TCP-echo-tenesta på port 19999
curl 'http://127.0.0.1:8787/tcp'

# Send ein rå HTTP/1.0-forespurnad via TCP til example.com:80
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Repositoriekoden er òg distribuert til <https://mooncf-app.5kk.workers.dev/>. Byt ut `http://127.0.0.1:8787` i kommandoane ovanfor med den pålinje-adressa for å få direkte tilgang (avgrensingane for TCP på linja finn du i steg 4).

### Steg 2: Nullkopiering av tekststrengar (JS String Builtins)

Utan JS String Builtins må JS og Wasm kode og kopiere tekststrengar via lineært minne når dei utvekslar dei. Når denne funksjonen er aktivert, svarar `String` i MoonBit direkte til ei referanse til ein opphavleg JS-tekststreng i V8. Funksjonsparametrar, returverdiar og samanføying av tekststrengar krev då ikkje lenger kopiering av lineært minne.

Konfigurasjonsfila for rot-pakka `src/moon.pkg` ser slik ut:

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

`foreign_library` tyder at rot-pakka blir kompilert til ein bibliotekmodul som vertssystemet kan kalle. Underpakka `src/text/moon.pkg`, `src/fetch/moon.pkg` og `src/tcp/moon.pkg` er deklarerte som `pkgtype(kind: "library")` og har fått dei same `wasm-gc`-lengingsalternativa.

`src/app.mbt` bruker `#export_name(...)` til å eksportere inngangsfunksjonen, medan `src/text/text.mbt` nyttar standardmetodar for tekststrengar direkte:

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

Når du sender inn `"Hello 世界 👋"`, returnerer `/analyze` `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Emoji-en `👋` tek opp to UTF-16-kodeeiningar, så `length()` er `11`, medan `char_length()`, som tel Unicode-kodepunkt, er `10`. `rev()` vil heller ikkje øydeleggje surrogateparet.

Vertssida må aktivere kompatibilitetsmerket i `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Utan dette merket vil `workerd` leite etter `wasm:js-string` som ei vanleg import, noko som fører til at instanseringa mislykkast.

Ved å analysere `_build/mooncf.wasm` med `lib/wasm.js` kan du sjå alle statiske importar:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 globale tekststrengkonstantar
```

Når du sender ein `GET /`-forespurnad i `workerd`, returnerer `WebAssembly.Module.imports()` berre `env`, fordi builtins og tekststrengkonstantane allereie er levert direkte av embedderen.

### Steg 3: Asynkron `fetch` (JSPI)

`moonbitlang/core/async` har førebels ingen `wasm-gc`-implementasjon av hendingsslynga. Dersom du kallar `@async.sleep` direkte, får du feilmeldinga `sleep() is unimplemented on WASM backend`. Dette prosjektet nyttar JSPI for å kople opp mot asynkron I/O: MoonBit-sida held fram med synkron funksjonsskriving, medan V8 pauserer og gjenopptar Wasm-anropsstakken i ventetida.

Først deklarerer du den synkrone vertsinportfunksjonen `env.fetch` i `src/fetch/fetch.mbt`:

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

Deretter set du opp JSPI-omslaget på begge sider i `src/worker/wasm.js`: Asynkron import blir pakka inn med `WebAssembly.Suspending`, medan det asynkrona inngangspunktet blir eksportert med `WebAssembly.promising` som ei funksjon som returnerer ein `Promise`:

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

For å verifisere suspendering og gjenopptaking bruker `src/worker/upstream.js` `await scheduler.wait(ms)` for å skape ein reell asynkron forseinking:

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

Når du sender ein førespurnad til `/fetch?path=/delay?ms=300&text=...`, går V8 inn i Wasm via `fetchSummary`, kallar `host_fetch`, og når den suspenderande importen treffer, suspenderast den aktuelle stakken. Når svaret frå `upstream.js` kjem tilbake, gjenopptar V8 stakken, held fram med å køyre `summarize` og innfrir til slutt `Promise`.

### Trinn 4: Nativ TCP (`cloudflare:sockets`)

Utgåande TCP gjer bruk av same JSPI-mekanisme. `src/tcp/tcp.mbt` deklarerer `host_tcp`-import og tek ut dei fyrste 64 teikna som samandrag:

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

`src/worker/tcp.js` kallar `connect()` i Cloudflare Workers for å opprette tilknytting og lese/skrive straumdata. Maksimal lesing per gang er `MAX_BYTES = 65536`, og socketen vert lukka i `finally` ved avslutting:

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

`src/worker/wasm.js` har lagt til `try/catch` rundt `tcpExchange`, og ved tilknytningsfeil vert `"TCP_ERROR: <feilmelding>"` returnert til MoonBit.

Lokal kjøring krev at `workerd` får tilgang til lokal loopback og nettverk. `workerd.capnp` konfigurerer `internet`-tjenesten:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Den medfølgjande `lib/tcp-server.js` lytter på `127.0.0.1:19999`, svarer med `"echo:" + payload` ved mottatt data og lukkar tilknyttinga. I ein lokal isolert `workerd` passar alle `/tcp`-testar; det gjeldande testkontoet gjev `TCP_ERROR: proxy request failed` ved `connect()` i Cloudflare prod, og difor hopp `./dist.js` over prod-TCP-verifisering som standard – kan tvingast med `CF_TEST_TCP=1 ./dist.js`.

### Trinn 5: Støyrdsopptimalisering (`moon-wasm-opt`)

`lib/build.js` kallar `moon-wasm-opt` (Binaryen 125) frå MoonBit-verktøjskjemaet for sekundær optimalisering etter `release`-kompilering:

| Fase | Størleik |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (minka med 2.2 KB, reduksjon 35,9%) |
| Etter Brotli-komprimering | `1.8 KB` |

Dei brukte kommandoane er som følgjer:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Funksjonen til parametrane er delt inn i tre grupper:

- `--enable-gc --enable-reference-types --enable-multivalue`: Aktiverer WasmGC, referansetypar og støtte for fleire returverdiar.
- `-O4 --converge`: Høgaste optimaliseringsnivå, itererer til storleiken ikkje endrar seg meir.
- `--strip-debug --strip-producers --strip-target-features`: Fjernar feilsøkingsinformasjon og metadata-seksjonar som ikkje trengst ved køyring.

Det finst to typar pass som ikkje kan aktiverast: `--gto` / `--remove-unused-types` / `--type-merging` krev føresetnaden `--closed-world` og vil øydeleggje bibliotekmodular med vertsbaserte `imports`; `--minify-imports` endrar namna på importar og bryt konvensjonane for moduler og innbygde bindingar i `workerd`.

### Trinn 6: Rutering, test og publisering

#### HTTP-rutering

| Metode | Sti | Skildring |
| --- | --- | --- |
| `GET` | `/` | Informasjon om kjørerid, wasm-eksportar og JSPI-støtte |
| `GET` | `/hello?name=World` | Strengen blir send inn til MoonBit, som set saman ei hilsen og sender han tilbake |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16-lengd, tal på kodepunkt, første teikn, dei 3 første teikna og omvendt resultat |
| `POST` | `/echo` | Strengen i førespurnadsbodyen blir send rett tilbake (ikkje-POST gir `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit kallar opp `UPSTREAM.fetch` via JSPI |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit kallar `cloudflare:sockets` via JSPI |
| Annan | Andre stiar | Returnerer `404` `{ error: "not_found" }` |

#### Automatisert testing og publisering

`./test.js` gjennomfører tre valideringstrinn etter tur: byggjer og kontrollerer at storleiken har minka, utfører statisk kontroll av dei fem eksportane i `wasm:js-string` og konstantane i `wasm:js/string-constants`, og startar `workerd` og ein lokal TCP-echo-teneste for å køyre alle HTTP/JSPI/TCP-testtilfella i `lib/cases.js`.

Publisering til produksjon blir utført av `./dist.js` og `lib/cloudflare.js` ved å kalle Cloudflare Workers REST API v4 direkte, utan at `wrangler` treng installerast. Før publisering må `CF_ID` og `CF_TOKEN` eksporterast i `~/.config/token/cf.js` (eller i ein sti oppgjeven via `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API-Token med redigeringsrettar i Workers";
```

Etter å ha køyrde `./dist.js`, vil skriptet omkompilere og optimalisere `.wasm`, laste opp `mooncf-upstream` og `mooncf-app`, knytte `UPSTREAM`, slå på `workers.dev`-subdomene for begge, og deretter køyre `onlineCases`-validering mot den online adressa.

#### Vanlege kommandoar

| Kommando | Forklaring |
| --- | --- |
| `bun install` | Installer avhengigheiter (inkludert `workerd`) |
| `./build.js` | Bygg, optimaliser og skriv ut `.wasm` og Brotli-storleik |
| `./test.js` | Køyr bygg, statiske imports og lokale integrasjonstester |
| `./dev.js` | Start lokalt `workerd` (`127.0.0.1:8787`) og TCP echo-tjeneste (`127.0.0.1:19999`) |
| `./dist.js` | Publiser til Cloudflare og køyr online-verifisering |
| `CF_TEST_TCP=1 ./dist.js` | Publiser og tvinga til kjøring av online TCP-verifisering |

## V, Nærmaste steg

Dette prosjektet har allereie verifisert samhandlinga mellom `wasm-gc`, JS String Builtins, JSPI og `cloudflare:sockets`. Planen framover er å utvide kapasiteten til eigenstendige PostgreSQL- og Redis-klientbibliotek:

1. **Bytestraums-overføringslag (`mooncf/socket`)**: Omforme den noverande einaste tekstforespurnaden til ein langvarig binær bytestraum (`Bytes` / `Uint8Array`) les/skrive-bro, med støtte for `secureTransport: "off" | "on" | "starttls"`, `socket.startTls()`-oppgradering og tidsavbrotshandtering.
2. **Redis-klient (`mooncf/redis`)**: Implementere RESP2 / RESP3-strømpars og -koder i rein MoonBit, med støtte for `AUTH` / `HELLO`, vanlege KV/Hash/List/ZSet-kommandoar, Pipeline og `MULTI` / `EXEC`.
3. **PostgreSQL-klient (`mooncf/pg`)**: Implementere Wire Protocol v3 i rein MoonBit, inkludert `SSLRequest`, `StartupMessage`, Cleartext / MD5 / SCRAM-SHA-256-autentisering, Simple/Extended Query-parametriserte spuringar, transaksjonar og dekodering vanlege typear.

## VI, Referansar

- [MoonBit-offleg blogg: Forklaring om støtte for JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit-offleg dokumentasjon](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC-forslagsrepositorium](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins-forslag](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI)-forslag](https://github.com/WebAssembly/js-promise-integration)
- [V8-offleg blogg: Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Cloudflare workerd open source-repositorium](https://github.com/cloudflare/workerd)
- [Cloudflare Workers-dokumentasjon: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers-dokumentasjon: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf online demo-adresse](https://mooncf-app.5kk.workers.dev/)
