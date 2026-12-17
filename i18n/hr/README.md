# mooncf

Minimalni praktični projekt s MoonBit `wasm-gc` i zasebnim `workerd`. Trenutno je provjeren HTTP usmjeravanje, nula-kopiranje niza znakova putem JS String Builtins, asinkroni `fetch` kroz JSPI te `cloudflare:sockets` TCP povezivanje; nakon optimizacije veličina `.wasm` iznosi 4,0 KB (1,8 KB nakon Brotli kompresije).

Na temelju ove osnovne verzije, sljedeći korak projekta jest omotavanje izvornih knjižnica za PostgreSQL (Wire Protocol v3) i Redis (RESP2 / RESP3) na temelju Cloudflare `connect()` za upotrebu s MoonBit `wasm-gc`.

## 1. Pozadina

Cloudflare Workers i njegov otvorenokodni runtime `workerd` rade na V8 izolata s rigoroznim ograničenjima za veličinu skripti i vrijeme hladnog pokretanja. Uvođenje ne-JavaScript jezika u takvo okruženje dosada se sudarilo s tri glavna problema:

- **Veličina runtime okoline**: Jezici s upravljanjem memorijom (npr. Go) obično zahtijevaju upakovati runtime i GC u `.wasm`, pri čemu veličina često doseže nekoliko MB; Rust je manji, ali poslovna logika zahtijeva rukovanje vlasništvom i `wasm-bindgen` ljepilo.
- **Trošak kodiranja i dekodiranja niza znakova**: Tradicionalni Wasm nema ugrađeni tip niza znakova, pa svaki prijenos niza znakova između JS i Wasm zahtijeva UTF-8 / UTF-16 pretvorbu i kopiranje u linearnoj memoriji.
- **Prilagodba asinkronog I/O-a**: Rubna logika velikovisno ovisi o `fetch` i mrežnim povezivanjima, tradicionalni sinkroni Wasm ne može izravno čekati JS `Promise`, a upotreba Asyncify instrumentacije povećava veličinu finalnog proizvoda.

MoonBit i tri WebAssembly značajke istovremeno rješavaju sva tri ova problema:

- **WasmGC**: Raspored objekata i upravljanje memorijom prepuštene su izravno domaćem V8 engineu, bez potrebe za upakiravanjem runtime u `.wasm`.
- **JS String Builtins**: Kroz `wasm:js-string` i `wasm:js/string-constants`, MoonBit `String` izravno odgovara JS objektu niza znakova u V8, omogućujući nula-kopiranje prijenosa parametara i povratnih vrijednosti.
- **JSPI (JavaScript Promise Integracija)**: Kroz `WebAssembly.Suspending` i `WebAssembly.promising`, V8 obustavlja i obnavlja Wasm pozivni stog, čime MoonBit može pozivati asinkrone API-je domaćeg okruženja običnim sinkronim stilom.

Rani `workerd` pri učitavanju statičkih `.wasm` modula nije proslijedio kompilacijske opcije potrebne za JS String Builtins, čime je instancijacija modula s `wasm:js-string` neuspjela. Novi `workerd` (verificirana verzija: `workerd@1.20261216.1` / V8 `16.0.141.12`) dodao je kompatibilnostnu zastavicu `wasm_esm_integration_builtins` i ugrađenu JSPI podršku, omogućujući ovoj kombinaciji potpuno funkcioniranje lokalno i u produkciji.

## 2. Ciljevi

1. Pružiti minimalni predložak MoonBit `wasm-gc` + `workerd` projekta koji se može izravno raspakirati i ponovno iskoristiti.
2. Potvrditi nula-kopiranje međusobnu komunikaciju `JS String Builtins` s ASCII, kineskim pismom i Emoji surrogate parovima.
3. Potvrditi premošćavanje asinkronog `fetch` i `cloudflare:sockets` izlaznih TCP povezivanja putem JSPI.
4. Navesti parametre smanjivanja veličine za `moon-wasm-opt`, lokalne automatizirane testove i Cloudflare API skripte za objavu, čime se polaže temelj za daljnje omotavanje PostgreSQL / Redis knjižnica za povezivanje.

## 3. Struktura i alatni lanac

### Pozivni odnosi

```mermaid
flowchart TD
    Client["HTTP klijent (curl / preglednik)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP usmjeravanje"]
        WasmJS["src/worker/wasm.js — JSPI omotač (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4,0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"poziv izvezenih funkcija"| WasmJS
        WasmJS <-->|"nula-kopiranje String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI obustava/pokretanje)"| Upstream
        Wasm -.->|"env.tcp (JSPI obustava/pokretanje)"| TcpJS
    end

    TcpJS -->|"connect() izlazni TCP"| TcpSrv["TCP usluga (127.0.0.1:19999 / javna mreža)"]
```

`index.js` prima zahtjeve i distribuira rute, `wasm.js` instancira `.wasm` i premošćuje asinkrone sposobnosti putem JSPI-ja, obrada niza znakova i sastavljanje rezultata izvršava se u `_build/mooncf.wasm`.

### Popis direktorija

**MoonBit izvorni kod (`src/`)**

- `src/moon.pkg`: Konfiguracija korijenske pakete, deklarira `foreign_library` tip i `wasm-gc` opcije povezivanja
- `src/app.mbt`: Izvodi `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` i `moon.pkg`, spajanje niza znakova i Unicode analiza
- `src/fetch/`: `fetch.mbt` i `moon.pkg`, uvozi `env.fetch` i vraća sažetak odgovora
- `src/tcp/`: `tcp.mbt` i `moon.pkg`, uvozi `env.tcp` i vraća sažetak TCP odgovora

**Sloj domaćina Workera (`src/worker/`)**

- `src/worker/index.js`: ulazna točka `workerd`-a i HTTP usmjeravanje
- `src/worker/wasm.js`: instanciranje wasm-a te JSPI omotač za `fetch` / `tcp`
- `src/worker/tcp.js`: implementacija čitanja i pisanja za `cloudflare:sockets` `connect()`
- `src/worker/upstream.js`: uzvodni Worker s odgodom putem `scheduler.wait()`

**Postavke i skripte (korijenski direktorij i `lib/`)**

- `workerd.capnp`: lokalna samostalna postavka za `workerd`
- `moon.mod`, `package.json`: MoonBit modul i popis ovisnosti za Bun
- `build.js` / `lib/build.js`: kompilacija MoonBit-a, `moon-wasm-opt` kompresija i statistika veličine u Brotli formatu
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: provjera statičkih import-a i integracijsko testiranje `workerd`-a
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: pokretanje lokalnog `workerd`-a i TCP echo usluge
- `dist.js` / `lib/cloudflare.js`: učitavanje Workera putem Cloudflare API-ja i provjera u produkciji

### Verzije alatnog lanca

| Alat | Verzija |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## Četiri, korak po korak

### Korak 1: prvo pokreni

Nakon instalacije ovisnosti pokrenite `./test.js` i potvrdite da MoonBit, Bun i `workerd` ispravno surađuju na vašem stroju:

```sh
bun install
./test.js
```

Nakon uspješnog testiranja izlaz izgleda ovako:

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

Za ručno pozivanje pojedinih ruta pokrenite `./dev.js` za lokalnu uslugu. Ta skripta istovremeno sluša na `127.0.0.1:8787` (HTTP) i `127.0.0.1:19999` (TCP echo):

```sh
./dev.js
```

Zatim možete koristiti `curl` za provjeru sučelja:

```sh
# Stanje izvršnog okruženja, izvoženih funkcija i JSPI podrške
curl http://127.0.0.1:8787/

# Proslijedite kineski parametar, vraća pozdravni string
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Analiza stringa miješanog ASCII-ja, kineskog teksta i Emojija
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST višeredni tekst tamo-ovamo
curl -X POST --data-binary 'line1
Bok 👋' http://127.0.0.1:8787/echo

# Asinhroni zahtjev uzvodno kašnjenom sučelju putem JSPI-ja
curl 'http://127.0.0.1:8787/fetch'

# Zahtjev lokalnoj TCP echo usluzi na portu 19999 putem JSPI-ja i connect()
curl 'http://127.0.0.1:8787/tcp'

# Slanje sirovog HTTP/1.0 zahtjeva na example.com:80 putem TCP-ja
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Kôd iz rezistorija također je razvijen na <https://mooncf-app.5kk.workers.dev/>, zamijenite `http://127.0.0.1:8787` u navedenim naredbama s adresom u produkciji za izravan pristup (ograničenja TCP-a u produkciji vidi Korak 4).

### Korak 2: nulto kopiranje stringova (JS String Builtins)

Bez JS String Builtina, razmjena stringova između JS-a i Wasm-a zahtijeva kodnu konverziju i kopiranje kroz linearnu memoriju. Nakon uključivanja ove značajke, MoonBitov `String` izravno odgovara V8-inoj nativnoj JS referenci na string, pa parametre funkcija, povratne vrijednosti i spajanje stringova više ne kopira kroz linearnu memoriju.

Postavke korijenskog paketa `src/moon.pkg` su sljedeće:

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

`foreign_library` označava da se korijenski paket kompajlira kao modul biblioteke za pozivanje iz domaćina. Podpaketi `src/text/moon.pkg`, `src/fetch/moon.pkg` i `src/tcp/moon.pkg` deklarirani su kao `pkgtype(kind: "library")` s istim opcijama veze `wasm-gc`.

`src/app.mbt` koristi `#export_name(...)` za izvoz ulaznih funkcija, `src/text/text.mbt` izravno koristi standardne metode za stringove:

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

Korištenjem `"Hello 世界 👋"`, `/analyze` vraća `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Emoji `👋` zauzima 2 UTF-16 kodna jedinica, pa je `length()` `11`, `char_length()` koja broji prema Unicode kodnim točkama iznosi `10`, a `rev()` ne razara surrogatske pare.

Na strani domaćina u `workerd.capnp` morate uključiti zastavicu kompatibilnosti:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Ako ta zastavica nedostaje, `workerd` će `wasm:js-string` tretirati kao običan import i tražiti ga, što dovodi do neuspješnog instanciranja.

Parsiranjem `_build/mooncf.wasm` putem `lib/wasm.js` možete vidjeti sve statičke import-e:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 globalnih konstanti stringova
```

Prilikom pristupa `GET /` u `workerd` runtime-u, `WebAssembly.Module.imports()` vraća samo `env`, jer builtins i konstante stringova izravno osigurava embedder.

### Korak 3: asinhroni `fetch` (JSPI)

`moonbitlang/core/async` trenutačno nema implementaciju event loopa za `wasm-gc`, izravno pozivanje `@async.sleep` vraća `sleep() is unimplemented on WASM backend`. Ovaj projekt koristi JSPI za asinhrone I/O: MoonBit strana zadržava sinkroni zapis funkcija, a tijekom čekanja V8 suspendira i obnovi Wasm pozivni stog.

Prvo, u `src/fetch/fetch.mbt` deklarirajte host funkciju uvoza `env.fetch` prema sinkronu potpisu:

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

Zatim u `src/worker/wasm.js` pripremite JSPI omotače s obje strane: asinkronske uvoze omotajte s `WebAssembly.Suspending`, asinkronske ulazne točke izvozite putem `WebAssembly.promising` kao funkcije koje vraćaju `Promise`:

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

Kako bi se potvrdio proces suspenzije i obnove, `src/worker/upstream.js` koristi `await scheduler.wait(ms)` za stvaranje stvarne asinkrone odgode:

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

Pri zahtjevu `/fetch?path=/delay?ms=300&text=...`, V8 ulazi u Wasm putem `fetchSummary`, pozove `host_fetch` i nakon što pogodi `Suspending` uvoz suspendira trenutni okvir poziva; kada odgovor iz `upstream.js` stigne, V8 obnavlja okvir poziva, nastavlja izvođenje `summarize` i na kraju ostvari `Promise`.

### Korak 4: Nativni TCP (`cloudflare:sockets`)

Izlazni TCP koristi isti set JSPI mehanizama. `src/tcp/tcp.mbt` deklarira `host_tcp` uvoz i vraća sažetak prvih 64 znakova:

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

`src/worker/tcp.js` poziva `connect()` Cloudflare Workers za uspostavu veze i čitanje/pisanje toka podataka, s gornjom granicom `MAX_BYTES = 65536` po čitanju, a na kraju zatvara socket u `finally`:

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

`src/worker/wasm.js` dodao je `try/catch` za `tcpExchange`, pa kod veznih iznimaka vraća MoonBitu `"TCP_ERROR: <poruka_o_grešci>"`.

Lokalno pokretanje zahtijeva dopuštenje za `workerd` za pristup lokalnom petnom krugu i mreži. `workerd.capnp` konfigurira `internet` uslugu:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Prateći `lib/tcp-server.js` sluša na `127.0.0.1:19999`, nakon primanja podataka vraća `"echo:" + payload` i zatvara vezu. Lokalni nezavisni `workerd` prolazi sva `/tcp` testiranja; trenutačni testni račun na Cloudflareovoj produkciji vraća `TCP_ERROR: proxy request failed` kod izvođenja `connect()`, pa `./dist.js` po zadani preskače produkcijsku TCP provjeru; prisilno pokretanje moguće je s `CF_TEST_TCP=1 ./dist.js`.

### Korak 5: Optimizacija veličine (`moon-wasm-opt`)

`lib/build.js` nakon `release` kompilacije poziva `moon-wasm-opt` (Binaryen 125) koji dolazi s MoonBit alatnim lancem za drugu fazu optimizacije:

| Faza | Veličina |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (smanjenje 2,2 KB, pad 35,9 %) |
| Nakon Brotli kompresije | `1.8 KB` |

Komande su sljedeće:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Parametri su podijeljeni u tri skupine:

- `--enable-gc --enable-reference-types --enable-multivalue`: uključuje WasmGC, referentne tipe i podršku za višestruke vrijednosti povratka.
- `-O4 --converge`: optimizacija najviše razine s iteracijama dok se veličina više ne mijenja.
- `--strip-debug --strip-producers --strip-target-features`: uklanja debug informacije i segmente metapodataka izvan runtime-a.

Dvije vrste pass ne smiju se uključiti: `--gto` / `--remove-unused-types` / `--type-merging` zahtijevaju `--closed-world` pretpostavku i narušili bi bibliotekarske module s host `imports`; `--minify-imports` mijenja nazive uvoza i narušava ugovore o modulima i ugrađenim vezama u `workerd`.

### Korak 6: Routing, testiranje i objava

#### HTTP rutiranje

| Metoda | Putanja | Opis |
| --- | --- | --- |
| `GET` | `/` | Informacije o runtime-u, wasm izvozima i JSPI podršci |
| `GET` | `/hello?name=World` | Niz se proslijeđuje MoonBitu za sastavljanje pozdrava, pa se vraća |
| `GET` | `/analyze?text=Hello%20世界%20👋` | Duljina UTF-16, broj kodnih točaka, prvi znak, prvih 3 znaka, rezultat obrtanja |
| `POST` | `/echo` | Povratni put niza tijela zahtjeva (ne-POST vraća `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit poziva upstream `UPSTREAM.fetch` putem JSPI |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit poziva `cloudflare:sockets` putem JSPI |
| Ostalo | Ostale putanje | Vraća `404` `{ error: "not_found" }` |

#### Automatsko testiranje i objava

`./test.js` završava tri koraka provjere: izgradnja i provjera smanjenja veličine, statička provjera 5 izvoza `wasm:js-string` i konstanti `wasm:js/string-constants`, pokretanje `workerd` i lokalne TCP echo usluge te izvođenje svih HTTP/JSPI/TCP testnih slučajeva iz `lib/cases.js`.

Produkcijska objava izvođa se putem `./dist.js` i `lib/cloudflare.js` koji direktno pozivaju Cloudflare Workers REST API v4, bez potrebe za instaliranjem `wrangler`. Prije objave, u `~/.config/token/cf.js` (ili putanju navedenom preko `CF_CONFIG`) exportirajte `CF_ID` i `CF_TOKEN`:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API Token s uređivačkim ovlastima za Workere";
```

Nakon izvršavanja `./dist.js`, skripta ponovno kompajlira i optimizira `.wasm`, uploada `mooncf-upstream` i `mooncf-app` te vezuje `UPSTREAM`, aktivira `workers.dev` poddomene za oba, zatim izvršava validaciju `onlineCases` na produkcijskoj adresi.

#### Česte naredbe

| Naredba | Opis |
| --- | --- |
| `bun install` | Instaliranje ovisnosti (uključujući `workerd`) |
| `./build.js` | Izgradnja, optimizacija i ispis `.wasm` te veličine nakon Brotli kompresije |
| `./test.js` | Pokretanje izgradnje, statičkih imports i lokalnih integracijskih testova |
| `./dev.js` | Pokretanje lokalnog `workerd` (`127.0.0.1:8787`) i TCP echo poslužitelja (`127.0.0.1:19999`) |
| `./dist.js` | Objavljivanje na Cloudflare i pokretanje produkcijske validacije |
| `CF_TEST_TCP=1 ./dist.js` | Objavljivanje i prisilno pokretanje produkcijske TCP validacije |

## 5. Sljedeći koraci

Trenutačni projekt već je potvrdio način suradnje `wasm-gc`, JS String Builtins, JSPI i `cloudflare:sockets`. Budući plan na temelju toga proširiti te mogućnosti u samostalne PostgreSQL i Redis klijentske biblioteke:

1. **Sloj prijenosa byteskih tokova (`mooncf/socket`)**: Pretvorba trenutne jednokratne tekstualne poruke u most za čitanje i pisanje perzistentnog binarnog byteskog toka (`Bytes` / `Uint8Array`), s podrškom za `secureTransport: "off" | "on" | "starttls"`, nadogradnju `socket.startTls()` te obradu isteka vremena.
2. **Redis klijent (`mooncf/redis`)**: Implementacija strujnog dekodiranja i kodiranja RESP2 / RESP3 u čistem MoonBitu, s podrškom za `AUTH` / `HELLO`, uobičajene KV/Hash/List/ZSet naredbe, Pipeline te `MULTI` / `EXEC`.
3. **PostgreSQL klijent (`mooncf/pg`)**: Implementacija Wire Protocol v3 u čistem MoonBitu, uključujući `SSLRequest`, `StartupMessage`, Cleartext / MD5 / SCRAM-SHA-256 autentikaciju, Simple/Extended Query parametarske upite, transakcije te dekodiranje uobičajenih tipova.

## 6. Referentni materijali

- [Službeni MoonBit blog: Objašnjenje podrške za JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Službena MoonBit dokumentacija](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC prijedlog – repozitorij](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins prijedlog](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) prijedlog](https://github.com/WebAssembly/js-promise-integration)
- [V8 službeni blog: Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Cloudflare workerd – repozitorij otvorenog koda](https://github.com/cloudflare/workerd)
- [Cloudflare Workers dokumentacija: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers dokumentacija: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf – produkcijska demonstracijska adresa](https://mooncf-app.5kk.workers.dev/)
