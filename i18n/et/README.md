# mooncf

MoonBit `wasm-gc` ja iseseisva `workerd` minimaalne praktikaprojekt. Praegu on edukalt töötanud HTTP-ruuter, JS String Builtins nullkoopieeritud stringid, JSPI asünkroonne `fetch` ning `cloudflare:sockets` TCP-ühendused; pärast optimeerimist on `.wasm` maht 4,0 KB (Brotli-kompressiooniga 1,8 KB).

Sel alusel järgmine samm on projekti jaoks Cloudflare `connect()` põhjal MoonBit `wasm-gc` jaoks pakitud PostgreSQL (Wire Protocol v3) ja Redis (RESP2 / RESP3) kohalikud ühendusraamatukogud.

## I. Taust

Cloudflare Workers ja selle avatud lähtekoodiga tööaeg `workerd` töötavad V8 Isolates'itel ning neil on ranget piirangud skriptipakendi suurusele ja külmlaadimisele. Sellises keskkonnas on teiste kui JavaScripti keelte kasutuselevõtt varem peamiselt kolme probleemiga kokku puutunud:

- **Tööaja suurus**: mälu koristamisega keeled (näiteks Go) peavad tavaliselt tööaja ja GC koos `.wasm`-i pakendama, mistõttu ulatub maht sageli mitme megabaidini; Rust on küll väiksem, kuid ärilogikas tuleb käsitleda omandiõigust ja `wasm-bindgen`-i liimkoodi.
- **Stringide kodeerimise ja dekodeerimise kulu**: traditsioonilisel Wasm'il puudub kohalik stringitüüp ning iga kord, kui JS ja Wasm stringe vahetavad, tuleb lineaarses mälus teha UTF-8 / UTF-16 teisendused ja mälukopeerimine.
- **Asünkroonse I/O kohandamine**: servalogika sõltub suuresti `fetch`-ist ja võrguühendustest; traditsiooniline sünkroonne Wasm ei saa otse JS `Promise`-i oodata ning Asyncify instrumendi kasutamine suurendab jälle toodangu mahtu.

MoonBit lahendab need kolm probleemi korraga kolme WebAssembly omaduse abil:

- **WasmGC**: objektide paigutus ja mälu koristamine antakse otse V8-mootorile, mistõttu pole vaja `.wasm`-i tööaega pakendada.
- **JS String Builtins**: `wasm:js-string` ja `wasm:js/string-constants` abil vastab MoonBit `String` otse V8 JS-stringi objektile, võimaldades nullkoopieeritud argumendiedastust ja tagastamist.
- **JSPI (JavaScript Promise Integration)**: `WebAssembly.Suspending` ja `WebAssembly.promising` abil peatab V8 Wasm-i kõnestaki ning jätkab seda, mistõttu saab MoonBit tavapärase sünkroonse kirjutamisviisiga kutsuda üles peremeeskeskkonna asünkroonseid API-sid.

Varasemates `workerd`-i versioonides ei edastatud staatilisi `.wasm`-mooduleid laadides JS String Builtins'i jaoks vajalikke kompilaatorivalikuid, mistõttu `wasm:js-string`-iga moodulite instantsioneerimine ebaõnnestus. Uus `workerd` (siin kontrollitud versioon `workerd@1.20261216.1` / V8 `16.0.141.12`) lisas `wasm_esm_integration_builtins`-i ühilduvusmärgi ning pakub samuti kohalikku JSPI-t, mistõttu saab kogu lahendust kasutada nii kohapealselt kui ka tootmiskeskkonnas.

## II. Eesmärgid

1. Tagada MoonBit `wasm-gc` + `workerd` minimaalne projektimall, mida saab otse lahata ja taaskasutada.
2. Kinnitada `JS String Builtins`-i nullkoopieeritud ühilduvust ASCII, hiina keele ja emoji proksipaaridega.
3. Kinnitada asünkroonse `fetch` ja `cloudflare:sockets` väljuva TCP-ühenduse ühendamist JSPI kaudu.
4. Esitada `moon-wasm-opt`-i mahu kärpimisparameetrid, kohalikud automaatsed testid ja Cloudflare API avaldamisskriptid, et luua alus PostgreSQL / Redis ühendusraamatukogude edasiseks pakendamiseks.

## III. Struktuur ja tööriistakett

### Kõnestruktuur

```mermaid
flowchart TD
    Client["HTTP-klient (curl / brauser)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP-ruuter"]
        WasmJS["src/worker/wasm.js — JSPI-ümbris (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4,0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM-i teenuse sidumine"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"kutsub eksporditud funktsiooni"| WasmJS
        WasmJS <-->|"nullkoopieeritud String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI peatamine/jätkamine)"| Upstream
        Wasm -.->|"env.tcp (JSPI peatamine/jätkamine)"| TcpJS
    end

    TcpJS -->|"connect() väljuv TCP"| TcpSrv["TCP-teenus (127.0.0.1:19999 / avalik internet)"]
```

`index.js` vastutab päringute vastuvõtmise ja ruuterimise eest, `wasm.js` vastutab `.wasm`-i instantsioneerimise ning asünkroonse võime JSPI kaudu ühendamise eest; stringide töötlemine ja tulemuste kokkupanek toimub failis `_build/mooncf.wasm`.

### Katalooginimekiri

**MoonBit-i lähtekood (`src/`)**

- `src/moon.pkg`: juurpaketi konfiguratsioon, mis deklareerib `foreign_library` tüübi ja `wasm-gc` lingimisvalikud
- `src/app.mbt`: ekspordib `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` ja `moon.pkg`, stringide liitmine ja Unicode'i analüüs
- `src/fetch/`: `fetch.mbt` ja `moon.pkg`, impordib `env.fetch` ja tagastab vastuse kokkuvõtte
- `src/tcp/`: `tcp.mbt` ja `moon.pkg`, impordib `env.tcp` ja tagastab TCP-vastuse kokkuvõtte

**Töötaja hostikiht (`src/worker/`)**

- `src/worker/index.js`: `workerd` sisenemispunkt ja HTTP-ruuter
- `src/worker/wasm.js`: WebAssembly'i instantsimine ja JSPI abil `fetch` / `tcp` pakendamine
- `src/worker/tcp.js`: `cloudflare:sockets` `connect()` lugemis- ja kirjutamisteostus
- `src/worker/upstream.js`: `scheduler.wait()` viivitusega ülemvoolu töötaja

**Konfiguratsioonid ja skriptid (juurkataloog ja `lib/`)**

- `workerd.capnp`: kohalik iseseisev `workerd` konfiguratsioon
- `moon.mod`, `package.json`: MoonBiti moodulid ja Buni sõltuvuste loend
- `build.js` / `lib/build.js`: MoonBiti kompileerimine, `moon-wasm-opt`-i tihendamine ja Brotli suuruse statistika
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: staatiliste importide kontroll ja `workerd` integratsioonitestid
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: kohaliku `workerd` ja TCP echo-teenuse käivitamine
- `dist.js` / `lib/cloudflare.js`: Workeri üleslaadimine Cloudflare API kaudu ja veebipõhine kontroll

### Tööriistaketi versioonid

| Tööriist | Versioon |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## IV. Samm-sammult praktikas

### 1. samm: esmalt käivitamine

Pärast sõltuvuste installimist käivitage `./test.js`, et veenduda, et kohalik MoonBit, Bun ja `workerd` suudavad normaalselt koostööd teha:

```sh
bun install
./test.js
```

Kui test läbib, kuvatakse järgmine väljund:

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

Kui soovite käsitsi iga ruuteri päringut teha, käivitage `./dev.js` kohaliku teenuse käivitamiseks. See skript kuulab korraga `127.0.0.1:8787` (HTTP) ja `127.0.0.1:19999` (TCP echo):

```sh
./dev.js
```

Seejärel saate liideseid `curl`-iga kontrollida:

```sh
# Käitusajal, eksportitud funktsioonid ja JSPI toetuse olek
curl http://127.0.0.1:8787/

# Hiina parameetri sisestamisel tagastatakse tervitusstring
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# ASCII, hiina ja emojide segastringi analüüs
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# Mitmeridaise teksti POST-päring edasi-tagasi
curl -X POST --data-binary 'line1
Tere 👋' http://127.0.0.1:8787/echo

# JSPI kaudu asünkroonne päring ülemvoolu viivitusliidesesse
curl 'http://127.0.0.1:8787/fetch'

# JSPI ja connect() kaudu päring kohalikule 19999 TCP echo-teenusele
curl 'http://127.0.0.1:8787/tcp'

# TCP kaudu algse HTTP/1.0 päringu saatmine aadressile example.com:80
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Töökoha kood on samuti paigutatud aadressile <https://mooncf-app.5kk.workers.dev/>. Asendage ülaltoodud käskudes `http://127.0.0.1:8787` veebiaadressiga, et pääseda otse ligi (veebipõhise TCP piirangud vt 4. sammust).

### 2. samm: stringide nullkopeerimine (JS String Builtins)

Ilma JS String Builtinsita peavad JS ja WebAssembly stringide vahetamisel kasutama lineaarset mälu kodeerimiseks ja kopeerimiseks. Pärast selle funktsiooni lubamist vastab MoonBiti `String` otse V8 algsele JS-stringi viitele ning funktsioonide parameetrite edastamisel, tagastamisel ja stringide liitmisel lineaarset mälu enam ei kopeerita.

Juurpaketi konfiguurifail `src/moon.pkg` on järgmine:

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

`foreign_library` tähendab, et juurpakett kompileeritakse hosti poolt väljakutsutavaks raamatukogumooduliks. Alampaketid `src/text/moon.pkg`, `src/fetch/moon.pkg` ja `src/tcp/moon.pkg` on deklareeritud kui `pkgtype(kind: "library")` ning neile on konfigureeritud samad `wasm-gc` lingimisvalikud.

`src/app.mbt` kasutab `#export_name(...)` sisenemise funktsiooni eksportimiseks, `src/text/text.mbt` aga otse standardseid stringimeetodeid:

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

Sisestades `"Hello 世界 👋"`, tagastab `/analyze` väärtuse `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Emoji `👋` hõivab 2 UTF-16 koodiühikut, mistõttu on `length()` väärtus `11` ja Unicode'i koodipunktide järgi arvutatud `char_length()` väärtus `10`. `rev()` ei riku samuti proxy-paari.

Hostipoolses `workerd.capnp`-s tuleb ühilduvusmärge kindlasti lubada:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Kui see märge puudub, käsitleb `workerd` `wasm:js-string`-i tavalise importina ja otsib seda, mis põhjustab instantsimise ebaõnnestumise.

Faili `_build/mooncf.wasm` analüüsimisel `lib/wasm.js` abil on näha kõik staatilised importid:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 stringikonstanti global
```

Kui aga `workerd` käivitamisel küsida `GET /`, tagastab `WebAssembly.Module.imports()` ainult `env`, sest builtinsid ja stringikonstandid on embedderi poolt juba otse kättesaadavaks tehtud.

### 3. samm: asünkroonne `fetch` (JSPI)

`moonbitlang/core/async` ei sisalda praegu `wasm-gc` sündmustetsükli teostust ning `@async.sleep`-i otsekutsel tekib viga `sleep() is unimplemented on WASM backend`. Selles projektis kasutatakse asünkroonse I/O jaoks JSPI-d: MoonBiti poolel säilitatakse sünkroonse funktsiooni kirjutusviis ning ootamise ajal peatab ja taastab V8 WebAssembly kõnestaki.

Esiteks deklareerige failis `src/fetch/fetch.mbt` sünkroonse allkirjaga võõrustaja impordifunktsioon `env.fetch`:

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

Seejärel lisage faili `src/worker/wasm.js` mõlemale poolele JSPI-ümbrised: asünkroonne import ümbristage `WebAssembly.Suspending`-iga ning asünkroonne sisendpunkt ekspordige `WebAssembly.promising`-iga `Promise`-t tagastavaks funktsiooniks:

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

Peatamise ja jätkamise protsessi kontrollimiseks kasutab `src/worker/upstream.js` `await scheduler.wait(ms)`-i reaalse asünkroonse viivituse loomiseks:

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

Kui esitatakse päring `/fetch?path=/delay?ms=300&text=...`, siseneb V8 `fetchSummary` kaudu Wasm-i, kutsub `host_fetch`-i, mis tabab `Suspending`-impordi ja peatab praeguse virnaraami; kui `upstream.js` vastus saabub, jätkab V8 virnaraami täitmist, käivitab `summarize` ja lõpuks täidab `Promise`-i.

### 4. samm: kohalik TCP (`cloudflare:sockets`)

Väljuv TCP kasutab sama JSPI-mehhanismi. Failis `src/tcp/tcp.mbt` deklareeritakse `host_tcp`-i import ning tagastatakse kokkuvõte esimestest 64 märgist:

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

`src/worker/tcp.js` kutsub Cloudflare Workersi `connect()`-i ühenduse loomiseks ning loeb ja kirjutab voogu, ühe lugemise maksimaalne maht on `MAX_BYTES = 65536` ning lõpus suletakse soket `finally`-blokis:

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

`src/worker/wasm.js` ümbritseb `tcpExchange`-i `try/catch`-ga ning ühendusevea korral tagastab MoonBitile `"TCP_ERROR: <veateade>"`.

Kohalikul käivitamisel tuleb lubada `workerd`-il juurdepääs kohalikule tagasiringlusele ja võrgule. `workerd.capnp` konfigureerib `internet`-teenuse:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Kaasnev `lib/tcp-server.js` kuulab aadressil `127.0.0.1:19999` ja saadud andmete puhul kirjutab tagasi `"echo:" + payload` ning sulgeb ühenduse. Kohalikus eraldiseisvas `workerd` keskkonnas läbivad kõik `/tcp` testid; praeguse testikonto puhul tagastab Cloudflare'i tootmiskeskkonnas `connect()` vea `TCP_ERROR: proxy request failed`, mistõttu `./dist.js` jätab tootmiskeskkonna TCP-kontrolli vaikimisi vahele. Sündi saab käivitada sunniviisiliselt käsureaga `CF_TEST_TCP=1 ./dist.js`.

### 5. samm: suuruse optimeerimine (`moon-wasm-opt`)

`lib/build.js` kutsub pärast `release`-kompilatsiooni MoonBiti tööriistakomplekti kaasat `moon-wasm-opt`-i (Binaryen 125), et teha teistjärguline optimeerimine:

| Etapp | Suurus |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (vähenes 2.2 KB, ehk 35,9%) |
| Pärast Brotli-kompressiooni | `1.8 KB` |

Kasutatav käsk on järgmine:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Parameetrite mõju on jaotatud kolme rühma:

- `--enable-gc --enable-reference-types --enable-multivalue`: lubab WasmGC, viitetyüübid ja mitme tagastusväärtuse toe.
- `-O4 --converge`: rakendab kõrgeima taseme optimeerimist ja kordab seda, kuni suurus enam ei muutu.
- `--strip-debug --strip-producers --strip-target-features`: eemaldab debugimisandmed ning mitte-söötmiseajalised metateaveseosed.

Kahte passide liiki ei saa lubada: `--gto` / `--remove-unused-types` / `--type-merging` eeldavad `--closed-world` eeldust ning rikuvad võrgustiku `imports`-e kasutavaid raamatukogumooduleid; `--minify-imports` muudab importide nimesid ning rikub `workerd` moodulite ja sisseehitatud sidumiste kokkuleppeid.

### 6. samm: ruuterimine, testimine ja käivitamine

#### HTTP-ruuterimine

| Meetod | Tee | Kirjeldus |
| --- | --- | --- |
| `GET` | `/` | Teave tööajakeskkonna, Wasm-eksportide ja JSPI toe kohta |
| `GET` | `/hello?name=World` | String edastatakse MoonBitile, mis ühendab selle tervitusega ja tagastab tulemuse |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 pikkus, koodipunktide arv, esimene märk, esimesed 3 märki ja pööratud tulemus |
| `POST` | `/echo` | Päringukeha string tagastatakse muutmata (mitte-POST päringul tagastatakse `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit kutsub JSPI kaudu ülemise taseme `UPSTREAM.fetch`-i |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit kutsub JSPI kaudu `cloudflare:sockets`-i |
| Muud | Muud teed | Tagastatakse `404` `{ error: "not_found" }` |

#### Automatiseeritud testimine ja käivitamine

`./test.js` täidab järjest kolm kontrolli: ehitab projekti ja kontrollib suuruse vähenemist, teeb staatilise kontrolli `wasm:js-string` 5 ekspordi ning `wasm:js/string-constants` konstantide üle, käivitab `workerd`-i ja kohaliku TCP echo-teenuse ning teostab kõik `lib/cases.js`-is olevad HTTP/JSPI/TCP testjuhud.

Tootmiskeskkonda käivitamine toimub `./dist.js` ja `lib/cloudflare.js` kaudu, mis kutsuvad otse Cloudflare Workers REST API v4-d; `wrangler`-i pole vaja installida. Enne käivitamist eksportige `CF_ID` ja `CF_TOKEN` failist `~/.config/token/cf.js` (või määrake tee parameetriga `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API Token, millel on Workersi redigeerimisõigused";
```

Pärast `./dist.js` käivitamist taastekitab skript optimeeritult `.wasm`, laeb üles `mooncf-upstream` ja `mooncf-app`, seob `UPSTREAM`-i, lülitab mõlema `workers.dev` alamdomeenid sisse ning teeb veebiala aadressile `onlineCases` kontrolli.

#### Tavalised käsud

| Käsk | Selgitus |
| --- | --- |
| `bun install` | Sõltuvuste paigaldamine (sh `workerd`) |
| `./build.js` | Ehitab, optimeerib ja väljastab `.wasm` ning Brotli suuruse |
| `./test.js` | Käivitab ehituse, staatilised importid ja lokaalsed integreerimistestid |
| `./dev.js` | Käivitab lokaalse `workerd` (`127.0.0.1:8787`) ja TCP echo teenuse (`127.0.0.1:19999`) |
| `./dist.js` | Levitab Cloudflare'le ja teostab veebiala kontrolli |
| `CF_TEST_TCP=1 ./dist.js` | Levitab ja sunnib veebiala TCP kontrolli teostama |

## Viis. Järgmised plaanid

Praegune projekt on juba kinnitanud `wasm-gc`, JS String Builtins, JSPI ja `cloudflare:sockets` koostööviisi; edaspidised plaanid hõlmavad sellest lähtuvalt võimekuse laiendamist eraldiseisvateks PostgreSQLi ja Redisi klienditeekideks:

1. **Baidvoog edastamiskiht (`mooncf/socket`)**: praeguse ühekordse tekstipäringu muundamine pikaühenduse binaarse baidvoogu (`Bytes` / `Uint8Array`) lugemise- ja kirjutussilliks, toetades `secureTransport: "off" | "on" | "starttls"`, `socket.startTls()` uuendust ning aegumise käitlemist.
2. **Redisi klient (`mooncf/redis`)**: puhta MoonBitiga loodud RESP2 / RESP3 vooguliseks dekodeerimiseks ja kodeerimiseks, toetades `AUTH` / `HELLO`, tavalisi KV/Hash/List/ZSet käske, Pipeline'i ning `MULTI` / `EXEC`.
3. **PostgreSQLi klient (`mooncf/pg`)**: puhta MoonBitiga loodud Wire Protocol v3, sealhulgas `SSLRequest`, `StartupMessage`, Cleartext / MD5 / SCRAM-SHA-256 autentimine, Simple/Extended Query parameetriline päring, tehingud ning tavaliste tüüpide dekodeerimine.

## Kuus. Viitematerjalid

- [MoonBit ametlik blogi: JS String Builtins toeta ja kirjelendus](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit ametlikud dokumendid](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC ettepaneku repoo](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins ettepanek](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) ettepanek](https://github.com/WebAssembly/js-promise-integration)
- [V8 ametlik blogi: WebAssembly JSPI API tutvustus](https://v8.dev/blog/jspi)
- [Cloudflare workerd avatud lähtekoodi repoo](https://github.com/cloudflare/workerd)
- [Cloudflare Workers dokumendid: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers dokumendid: Ühilduvuslipud](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf veebiala demoaadress](https://mooncf-app.5kk.workers.dev/)
