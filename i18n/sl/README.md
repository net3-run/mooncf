# mooncf

MoonBit `wasm-gc` v samostojni `workerd` – minimalen praktični projekt. Trenutno so že uspešno izvedeni HTTP-rutiranje, nizov brez kopiranja z JS String Builtins, asinhroni `fetch` prek JSPI ter TCP-povezave prek `cloudflare:sockets`. Po optimizaciji znaša velikost datoteke `.wasm` 4,0 KB (1,8 KB po stiskanju z Brotli).

Na tej osnovi bo projekt v naslednjem koraku na podlagi Cloudflare `connect()` ustvaril izvorne knjižnice za neposredne povezave s PostgreSQL (Wire Protocol v3) in Redis (RESP2 / RESP3), namenjene uporabi z MoonBit `wasm-gc`.

## 1. Ozadje

Cloudflare Workers in njihova odprtokodna izvedba `workerd` delujeta v izolatih V8, zato imata stroge omejitve glede velikosti skriptov in časa hladnega zagona. V takšnem okolju je uvedba jezikov, ki niso JavaScript, doslej predvsem trkala na tri težave:

- **Velikost runtimea**: jeziki z odvzemom smeti (na primer Go) običajno morajo runtime in GC vključiti v datoteko `.wasm`, zaradi česar njena velikost pogosto doseže več MB; Rust je sicer manjši, v poslovni logiki pa je treba obravnavati lastništvo in povezovalno kodo `wasm-bindgen`.
- **Stroški kodiranja in dekodiranja nizov**: tradicionalni Wasm nima izvornega tipa nizov, zato je treba ob vsakem prenosu nizov med JS in Wasm v linearnem pomnilniku izvesti pretvorbo med UTF-8 in UTF-16 ter kopiranje pomnilnika.
- **Prilagoditev asinhronega I/O**: robna logika v veliki meri uporablja `fetch` in omrežne povezave, tradicionalni sinhroni Wasm pa ne more neposredno čakati na JS `Promise`. Uporaba instrumentacije Asyncify obenem poveča velikost končnega izdelka.

MoonBit s hkratno uporabo treh funkcionalnosti WebAssembly rešuje vse tri vrste težav:

- **WasmGC**: razporeditev objektov in odvzem smeti prepustita gostujočemu mehanizmu V8, zato runtime ni treba vključevati v datoteko `.wasm`.
- **JS String Builtins**: prek `wasm:js-string` in `wasm:js/string-constants` se MoonBit `String` neposredno ujema z objekti JS String v V8, kar omogoča prenos parametrov in vračanje vrednosti brez kopiranja.
- **JSPI (JavaScript Promise Integration)**: prek `WebAssembly.Suspending` in `WebAssembly.promising` V8 začasno ustavi in nadaljuje klicno zgoščenko Wasm, zato lahko MoonBit z običajno sinhrono sintakso kliče asinhrone API-je gostujočega okolja.

Prejšnje različice `workerd` pri nalaganju statičnih modulov `.wasm` niso posredovale prevajalskih možnosti, potrebnih za JS String Builtins, zato se je inicializacija modulov z `wasm:js-string` neuspešno končala. Nova različica `workerd` (v tem dokumentu preverjena različica `workerd@1.20261216.1` / V8 `16.0.141.12`) dodaja oznako združljivosti `wasm_esm_integration_builtins` in izvorno podpira JSPI, zaradi česar je ta kombinacija v celoti izvedljiva tako lokalno kot v proizvodnem okolju.

## 2. Cilji

1. Zagotoviti minimalen predlog projekta MoonBit `wasm-gc` + `workerd`, ki ga je mogoče neposredno razčleniti in ponovno uporabiti.
2. Preveriti delovanje brez kopiranja pri JS String Builtins v ASCII, kitajskih znakih in nadom
3. Preverjanje uspešnega asinhronega `fetch` prek mostu JSPI ter odhodnih TCP povezav prek `cloudflare:sockets`.
4. Navedeni so parametri za zmanjšanje velikosti s `moon-wasm-opt`, lokalno avtomatizirano testiranje ter skripte za objavo prek Cloudflare API, kar postavi temelje za poznejše zapakiranje knjižnic za povezave s PostgreSQL / Redis.

## 3. Struktura in orodna veriga

### Razmerja med klici

```mermaid
flowchart TD
    Client["HTTP odjemalec (curl / brskalnik)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP usmerjanje"]
        WasmJS["src/worker/wasm.js — ovijanje JSPI (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4,0 KB)"]
        Upstream["src/worker/upstream.js — vezba UPSTREAM storitve"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"klic izvoženih funkcij"| WasmJS
        WasmJS <-->|"String brez kopiranja (vgrajene funkcije JS String)"| Wasm
        Wasm -.->|"env.fetch (JSPI premor/ponovna zažitev)"| Upstream
        Wasm -.->|"env.tcp (JSPI premor/ponovna zažitev)"| TcpJS
    end

    TcpJS -->|"connect() odhodni TCP"| TcpSrv["TCP storitev (127.0.0.1:19999 / javni internet)"]
```

`index.js` sprejema zahtevke in jih usmeri, `wasm.js` pa inicializira `.wasm` ter prek mostu JSPI omogoča asinhrone zmogljivosti; obdelava nizov in sestavljanje rezultatov potekata v `_build/mooncf.wasm`.

### Seznam imenikov

**Izvorna koda MoonBit (`src/`)**

- `src/moon.pkg`: korenska konfiguracija paketa, ki določi vrsto `foreign_library` in možnosti povezovanja `wasm-gc`
- `src/app.mbt`: izvoz funkcij `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` in `moon.pkg`, združevanje nizov in analiza Unicode
- `src/fetch/`: `fetch.mbt` in `moon.pkg`, uvoz `env.fetch` in vrnitev povzetka odziva
- `src/tcp/`: `tcp.mbt` in `moon.pkg`, uvozi `env.tcp` in vrne povzetek TCP odziva

**Gostiteljska plast delavcev (`src/worker/`)**

- `src/worker/index.js`: vstopna točka `workerd` in usmerjanje HTTP
- `src/worker/wasm.js`: inicializira wasm in z JSPI ovije `fetch` / `tcp`
- `src/worker/tcp.js`: implementacija branja in pisanja prek `connect()` za `cloudflare:sockets`
- `src/worker/upstream.js`: delavec zgornje povezave z zakasnitvijo `scheduler.wait()`

**Konfiguracije in skripte (korenski imenik in `lib/`)**

- `workerd.capnp`: lokalna samostojna konfiguracija `workerd`
- `moon.mod`, `package.json`: moduli MoonBit in seznam odvisnosti Bun
- `build.js` / `lib/build.js`: kompilacija MoonBit, stiskanje z `moon-wasm-opt` in statistika velikosti z Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: preverjanje statičnih uvozov in integracijski testi `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: zagon lokalnega `workerd` in TCP-odmevne storitve
- `dist.js` / `lib/cloudflare.js`: naložitev delavca prek Cloudflare API in spletna preverba

### Različice orodne verige

| Orodje | Različica |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## IV. Korak za korakom

### 1. korak: Najprej zagon

Po namestitvi odvisnosti zaženite `./test.js` in preverite, ali MoonBit, Bun in `workerd` na vaši napravi pravilno sodelujejo:

```sh
bun install
./test.js
```

Ko test uspe, se izpiše naslednje:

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

Če želite ročno poslati zahteve posameznim usmeritvam, zaženite `./dev.js` in zagnajte lokalni strežnik. Ta skripta hkrati posluša `127.0.0.1:8787` (HTTP) in `127.0.0.1:19999` (TCP-odmev):

```sh
./dev.js
```

Nato lahko vmesnik preverite s `curl`:

```sh
# Stanje časa izvrševanja, izvoženih funkcij in podpore JSPI
curl http://127.0.0.1:8787/

# Prejme kitajski parameter in vrne pozdravno besedilo
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Analiza niza, ki združuje ASCII, kitajščino in emoji
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# Dvosmerno pošiljanje večvrstičnega besedila prek POST
curl -X POST --data-binary 'line1
Pozdravljeni 👋' http://127.0.0.1:8787/echo

# Asinhrona zahteva prek JSPI do zakasnjene vmesne točke zgornje povezave
curl 'http://127.0.0.1:8787/fetch'

# Zahteva prek JSPI in connect() do lokalne TCP-odmevne storitve na vratu 19999
curl 'http://127.0.0.1:8787/tcp'

# Pošiljanje izvorne zahteve HTTP/1.0 prek TCP do example.com:80
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Koda iz skladišča je prav tako objavljena na <https://mooncf-app.5kk.workers.dev/>. V zgornjih ukazih `http://127.0.0.1:8787` nadomestite s spletnim naslovom in boste imeli neposreden dostop (omejitve spletnega TCP so opisane v 4. koraku).

### 2. korak: Brezkopiranje nizov (JS String Builtins)

Brez JS String Builtins morata JS in Wasm pri izmenjavi nizov uporabiti linearno pomnilniško območje za kodiranje, pretvorbo in kopiranje. Ko je ta funkcionalnost omogočena, MoonBitov `String` neposredno ustreza izvornemu referenčnemu nizu V8, zato pri prenosu parametrov funkcij, vračanju vrednosti in združevanju nizov ni več treba kopirati linearne pomnilniške mase.

Konfiguracijska datoteka korenskega paketa `src/moon.pkg` je naslednja:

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

`foreign_library` pomeni, da se korenski paket prevede v knjižnični modul za klic s strani gostitelja. Podpaketi `src/text/moon.pkg`, `src/fetch/moon.pkg` in `src/tcp/moon.pkg` so označeni kot `pkgtype(kind: "library")` in imajo konfigurirano enako možnost povezovanja `wasm-gc`.

`src/app.mbt` z `#export_name(...)` izvozi vhodno funkcijo, `src/text/text.mbt` pa neposredno uporablja standardne metode za nize:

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

Ob vhodu `"Hello 世界 👋"` vrne `/analyze` `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Emoji `👋` zavzema 2 kodni enoti UTF-16, zato je `length()` enak `11`, `char_length()`, ki šteje po unifikodnih točkah, pa je `10`; funkcija `rev()` prav tako ne razbije surrogate para.

Na strani gostitelja je treba v `workerd.capnp` vklopiti znak združljivosti:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Če tega znaka ni, bo `workerd` `wasm:js-string` obravnaval kot običajen uvoz in ga poiskal, kar bo povzročilo neuspešno inicializacijo.

Z `lib/wasm.js` lahko razčlenite `_build/mooncf.wasm` in si ogledate vse statične uvoze:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 globalnih konstantnih nizov
```

Ob dostopu do `GET /` med izvrševanjem `workerd` pa bo `WebAssembly.Module.imports()` vrnil samo `env`, ker sta vgrajene funkcije in konstantni nizi že neposredno zagotovljena z vdelovalcem.

### 3. korak: Asinhroni `fetch` (JSPI)

`moonbitlang/core/async` trenutno nima implementacije cikla dogodkov za `wasm-gc`, zato bo neposredni klic `@async.sleep` vrnil napako `sleep() is unimplemented on WASM backend`. Ta projekt za asinhroni vhodno-izhodni dostop uporablja JSPI: na strani MoonBit se funkcije še vedno pišejo sinhrono, med čakanjem pa V8 začasno ustavi in nato obnovi klicni sklop Wasm.

Najprej v `src/fetch/fetch.mbt` po sinhroni signaturi izrecite gostovško importno funkcijo `env.fetch`:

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

Nato v `src/worker/wasm.js` na obeh straneh pripravi JSPI ovojanje: asinhroni uvozi se ovijejo s `WebAssembly.Suspending`, asinhroni vhodi pa se izvozijo s `WebAssembly.promising` kot funkcija, ki vrne `Promise`:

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

Za preverjanje procesa zaustavitve in nadaljevanja `src/worker/upstream.js` uporablja `await scheduler.wait(ms)` za ustvarjanje pravega asinhronega zamika:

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

Ob zahtevi `/fetch?path=/delay?ms=300&text=...` V8 prek `fetchSummary` vstopi v Wasm, klic `host_fetch` zadane `Suspending` uvoz in zaustavi trenutni klicni steber; ko se odziv `upstream.js` vrne, V8 obnovi klicni steber, nadaljuje izvajanje `summarize` in končno izpolni `Promise`.

### 4. korak: izvorni TCP (`cloudflare:sockets`)

Odhodni TCP reuporabi isti JSPI mehanizem. `src/tcp/tcp.mbt` izreče uvoz `host_tcp` in vrne povzetek prvih 64 znakov:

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

`src/worker/tcp.js` pokliče `connect()` Cloudflare Workers za vzpostavitev povezave in branje/zapisovanje podatkov toka, z omejitvijo enkratnega branja `MAX_BYTES = 65536`, ob koncu pa v `finally` zapre socket:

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

`src/worker/wasm.js` za `tcpExchange` doda `try/catch`; ob izjemi povezave se MoonBit vrne `"TCP_ERROR: <napačno sporočilo>"`.

Lokalno zagon zahteva dovoljenje dostopa `workerd` do lokalne zanke in omrežja. `workerd.capnp` konfigurira storitev `internet`:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Pritožen `lib/tcp-server.js` posluša `127.0.0.1:19999`, ob prejetih podatkih vrne `"echo:" + payload` in zapre povezavo. V samostojnem lokalnem `workerd` so bili preizkusi `/tcp` vsi uspešni; trenutni testni račun pri izvedbi `connect()` v Cloudflare produkcijskem okolju vrne `TCP_ERROR: proxy request failed`, zato `./dist.js` privzeto preskoči produkcijski TCP preizkus, kar pa lahko prisilno zaženete z `CF_TEST_TCP=1 ./dist.js`.

### 5. korak: optimizacija velikosti (`moon-wasm-opt`)

`lib/build.js` po `release` kompilaciji pokliče vgrajeno orodje `moon-wasm-opt` (Binaryen 125) iz MoonBit orodjske verige za sekundarno optimizacijo:

| Faza | Velikost |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (zmanjšanje 2.2 KB, upad 35,9 %) |
| Po Brotli stiskanju | `1.8 KB` |

Uporabljen ukaz je naslednji:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Učinki parametrov so razdeljeni v tri skupine:

- `--enable-gc --enable-reference-types --enable-multivalue`: omogoči podporo WasmGC, referenčnim tipom in večvratnim vrednostim.
- `-O4 --converge`: najvišja stopnja optimizacije s iteracijo, dokler se velikost ne spremeni več.
- `--strip-debug --strip-producers --strip-target-features`: odstrani krmilne podatke in metapodatkovne odseke, ki niso del izvajanja.

Dve vrsti prehodov ni mogoče omogočiti: `--gto` / `--remove-unused-types` / `--type-merging` zahtevata predpostavko `--closed-world`, kar bi uničilo knjižnične module z gostovskimi `imports`; `--minify-imports` bi preimenovala importna imena in uničila pogodbena vezanja modulov in vgrajenih storitev v `workerd`.

### 6. korak: usmerjanje, preizkušanje in objava

#### HTTP usmerjanje

| Metoda | Pot | Opis |
| --- | --- | --- |
| `GET` | `/` | Podatki o delovanju, wasm izvozih in podpori JSPI |
| `GET` | `/hello?name=World` | Niz se prenese v MoonBit, kjer se sestavi pozdrav in vrne |
| `GET` | `/analyze?text=Hello%20世界%20👋` | Dolžina v UTF-16, število kodnih točk, prvi znak, prvih 3 znakov, obrnjena vsebina |
| `POST` | `/echo` | Ponavljanje nizov telesa zahteve (ne-POST vrne `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit prek JSPI pokliče zgornji `UPSTREAM.fetch` |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit prek JSPI pokliče `cloudflare:sockets` |
| Drugo | Druge poti | Vrne `404` `{ error: "not_found" }` |

#### Avtomatsko preizkušanje in objava

`./test.js` zaporedoma izvede tri preizkuse: gradnja in preverjanje zmanjšanja velikosti, statična preverjanja 5 izvozov `wasm:js-string` in konstant `wasm:js/string-constants`, zagon `workerd` in lokalne TCP echo storitve ter izvedba vseh HTTP/JSPI/TCP primerov iz `lib/cases.js`.

Produkcijsko razpolagovanje izvedejo `./dist.js` in `lib/cloudflare.js` s samim klicem REST API v4 za Cloudflare Workers, namestitev `wrangler` ni potrebna. Pred razpolagovanjem v `~/.config/token/cf.js` (ali pot, določeno z `CF_CONFIG`) izvozite `CF_ID` in `CF_TOKEN`:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API Token z dovoljenjem za urejanje Workers";
```

Po izvedbi `./dist.js` bo skript znova prevedel in optimiziral `.wasm`, naložil `mooncf-upstream` in `mooncf-app`, ju povezal z `UPSTREAM` ter omogočil njuni poddomeni `workers.dev`, nato pa na spletnih naslovih izvedel preverjanje `onlineCases`.

#### Pogosto uporabljene ukaze

| Ukaz | Opis |
| --- | --- |
| `bun install` | Namesti odvisnosti (vključno z `workerd`) |
| `./build.js` | Zgradi, optimizira in prikaže velikosti `.wasm` in Brotli |
| `./test.js` | Izvede preizkose zgraditve, statičnih uvozov in lokalne integracijske preizkose |
| `./dev.js` | Zažene lokalni `workerd` (`127.0.0.1:8787`) in TCP-echo storitev (`127.0.0.1:19999`) |
| `./dist.js` | Objavi na Cloudflare in izvede spletno preverjanje |
| `CF_TEST_TCP=1 ./dist.js` | Objavi in prisilno izvede spletno TCP-preverjanje |

## V. Načrt za nadaljnje korake

Projekt je trenutno že preveril sodelovanje med `wasm-gc`, JS String Builtins, JSPI in `cloudflare:sockets`. V nadaljevanju bomo na tej osnovi razširili zmogljivosti v samostojni odjemalski knjižnici za PostgreSQL in Redis:

1. **Prehodni sloj za pretok bajtov (`mooncf/socket`)**: trenutno enkratno besedilno zahtevo bomo spremenili v most za branje in pisanje binarnih pretokov bajtov (`Bytes` / `Uint8Array`) prek dolgotrajne povezave, ki bo podpiral `secureTransport: "off" | "on" | "starttls"`, nadgradnjo s `socket.startTls()` ter obravnavo časovnih omejitev.
2. **Odjemalec Redis (`mooncf/redis`)**: v čistem MoonBitu bomo izvedli pretokovno razčlenjevanje in kodiranje RESP2 / RESP3 ter podprli `AUTH` / `HELLO`, pogoste ukaze za KV/Hash/List/ZSet, Pipeline in `MULTI` / `EXEC`.
3. **Odjemalec PostgreSQL (`mooncf/pg`)**: v čistem MoonBitu bomo izvedli Wire Protocol v3, vključno z `SSLRequest`, `StartupMessage`, avtentikacijo Cleartext / MD5 / SCRAM-SHA-256, parametriziranimi poizvedbami v načinih Simple/Extended Query, transakcijami in razčlenjevanjem pogostih tipov.

## VI. Referenčni materiali

- [Uradni blog MoonBit: podpora za JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Uradna dokumentacija MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Skladišče predloga za WebAssembly GC](https://github.com/WebAssembly/gc)
- [Predlog WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [Predlog WebAssembly JavaScript Promise Integration (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [Uradni blog V8: Uvajanje API-ja WebAssembly JSPI](https://v8.dev/blog/jspi)
- [Odprtokodni repozitorij Cloudflare workerd](https://github.com/cloudflare/workerd)
- [Dokumentacija Cloudflare Workers: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Dokumentacija Cloudflare Workers: Zastavice združljivosti](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Naslov spletne demonstracije mooncf](https://mooncf-app.5kk.workers.dev/)
