# mooncf

MoonBit `wasm-gc` ir savarankiško `workerd` minimalus praktinis projektas. Šiuo metu sėkmingai veikia HTTP maršrutizavimas, JS String Builtins nulinio kopijavimo eilutės, asinchroninis JSPI `fetch` ir `cloudflare:sockets` TCP ryšys; optimizavus `.wasm` dydis siekia 4,0 KB (suglaudus Brotli – 1,8 KB).

Pagrįsdamas šią bazinę versiją, projektas toliau sukurs natyvius PostgreSQL (Wire Protocol v3) ir Redis (RESP2 / RESP3) ryšio bibliotekų modulius, skirtus MoonBit `wasm-gc` naudoti per Cloudflare `connect()`.

## I. Kontekstas

Cloudflare Workers ir jo atvirojo kodo vykdomoji aplinka `workerd` veikia V8 izoliacijose, todėl skriptų paketų dydžiui ir šalto paleidimo laikui taikomi griežti apribojimai. Įvedant kitas nei JavaScript kalbas tokioje aplinkoje anksčiau kildavo problemų dėl trijų dalykų:

- **Vykdomosios aplinkos dydis**: kalbos su atliekų surinkimu (pavyzdžiui, Go) paprastai turi į `.wasm` įtraukti ir vykdomąją aplinką, ir GC, todėl dydis dažnai siekia kelis MB; nors Rust dydis mažesnis, programinės logikos metu tenka tvarkyti nuosavybės modelį ir `wasm-bindgen` jungiamąjį kodą.
- **Eilučių kodavimo ir dekodavimo sąnaudos**: tradicinėje Wasm nėra natyvaus eilutės tipo, todėl kiekvieną kartą, kai JS ir Wasm mainosi eilutėmis, reikia atlikti UTF-8 / UTF-16 konvertavimą ir kopijuoti duomenis tiesinėje atmintyje.
- **Asinchroninio I/O pritaikymas**: krašto logika daugiausia remiasi `fetch` ir tinklo ryšiais, tačiau tradicinė sinchroninė Wasm negali tiesiogiai laukti JS `Promise`. Naudojant Asyncify instrumentavimą, produkto dydis dar padidėja.

MoonBit kartu su trimis WebAssembly funkcijomis išsprendė visas šias tris problemų grupes:

- **WasmGC**: objektų išdėstymą ir atliekų surinkimą perleidžia šeimininko V8 varikliui, todėl `.wasm` nereikia įtraukti vykdomosios aplinkos.
- **JS String Builtins**: pasitelkiant `wasm:js-string` ir `wasm:js/string-constants`, MoonBit `String` tiesiogiai atitinka V8 JS eilutės objektus, todėl argumentai ir grąžinamosios vertės perduodami be kopijavimo.
- **JSPI (JavaScript Promise Integration)**: naudojant `WebAssembly.Suspending` ir `WebAssembly.promising`, V8 sustabdo ir atnaujina Wasm kvietimų krūvą, todėl MoonBit paprastu sinchroniniu kodu gali kviesti šeimininko asinchronines API.

Ankstesnėse `workerd` versijose, įkeliant statinius `.wasm` modulius, nebuvo perduodamos kompiliavimo parinktys, reikalingos JS String Builtins, todėl moduliai su `wasm:js-string` neįsisteigdavo. Naujojoje `workerd` versijoje (čia tikrinta versija `workerd@1.20261216.1` / V8 `16.0.141.12`) pridėtas suderinamumo ženklas `wasm_esm_integration_builtins` ir natyviai įdiegtas JSPI, todėl šis derinys gali visiškai veikti tiek lokaliai, tiek gamybos aplinkoje.

## II. Tikslai

1. Pateikti tiesiogiai skaidomą ir pakartotinai naudojamą minimalų MoonBit `wasm-gc` + `workerd` projekto šabloną.
2. Patvirtinti, kad naudojant `JS String Builtins` galima be kopijavimo perduoti duomenis tarp ASCII, kinų kalbos ir emoji surrogatų porų.
3. Patvirtinti, kad per JSPI tiltą galima integruoti asinchroninį `fetch` ir išeinamuosius `cloudflare:sockets` TCP ryšius.
4. Pateikti `moon-wasm-opt` dydžio mažinimo parametrus, lokalius automatizuotus testus ir Cloudflare API paskelbimo scenarijų, kad būtų sukurtas tinkamas pagrindas tolesnėms PostgreSQL / Redis ryšio bibliotekoms kurti.

## III. Struktūra ir įrankių grandinė

### Kvietimų ryšiai

```mermaid
flowchart TD
    Client["HTTP klientas (curl / naršyklė)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP maršrutizavimas"]
        WasmJS["src/worker/wasm.js — JSPI apvalkalas (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4,0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM paslaugų susiejimas"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"kviečia eksportuojamą funkciją"| WasmJS
        WasmJS <-->|"nulinio kopijavimo String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI sustabdymas / atnaujinimas)"| Upstream
        Wasm -.->|"env.tcp (JSPI sustabdymas / atnaujinimas)"| TcpJS
    end

    TcpJS -->|"connect() išeinamasis TCP"| TcpSrv["TCP paslauga (127.0.0.1:19999 / viešasis internetas)"]
```

`index.js` priima užklausas ir paskirsto jas pagal maršrutus, `wasm.js` inicijuoja `.wasm` instanciją bei per JSPI integruoja asinchronines galimybes, o eilučių apdorojimas ir rezultatų formavimas vykdomas `_build/mooncf.wasm`.

### Katalogų sąrašas

**MoonBit šaltinis (`src/`)**

- `src/moon.pkg`: pagrindinio paketo konfigūracija, deklaruoja `foreign_library` tipą ir `wasm-gc` nuorodų parinktis
- `src/app.mbt`: eksportuoja `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` ir `moon.pkg`, eilučių sujungimas ir Unicode analizė
- `src/fetch/`: `fetch.mbt` ir `moon.pkg`, importuoja `env.fetch` ir grąžina atsakymo santrauką
- `src/tcp/`: `tcp.mbt` ir `moon.pkg`, importuoja `env.tcp` ir grąžina TCP atsakymo santrauką

**Darbuotojo prieglobos sluoksnis (`src/worker/`)**

- `src/worker/index.js`: `workerd` įėjimo taškas ir HTTP maršrutai
- `src/worker/wasm.js`: inicijuoja wasm ir su JS
- `src/worker/tcp.js`: `cloudflare:sockets` `connect()` skaitymo/rašymo įgyvendinimas
- `src/worker/upstream.js`: viršutinio lygio Worker su `scheduler.wait()` vėliniu

**Konfiguracija ir skriptai (šakninis katalogas ir `lib/`)**

- `workerd.capnp`: lokali atskira `workerd` konfigūracija
- `moon.mod`, `package.json`: MoonBit modulis ir Bun priklausomybių sąrašas
- `build.js` / `lib/build.js`: MoonBit kompiiravimas, `moon-wasm-opt` suspaudimas ir Brotli dydžio statistika
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: statinis importų patikrinimas ir `workerd` integraciniai testai
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: vietinės `workerd` ir TCP echo paslaugos paleidimas
- `dist.js` / `lib/cloudflare.js`: Worker įkėlimas per Cloudflare API ir tiesioginė validacija

### Įrankių grandinės versijos

| Įrankis | Versija |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## 4. Žingsnis po žingsnio praktiškai

### 1 žingsnis: pirmiausia paleiskite

Įdiegus priklausomybes, vykdykite `./test.js`, kad patikrintumėte, ar vietinis MoonBit, Bun ir `workerd` veikia kartu:

```sh
bun install
./test.js
```

Testams praėjus, išvestis yra tokia:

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

Jei norite rankiniu būdu kreiptis į maršrutus, vykdykite `./dev.js`, kad paleistumėte vietinę paslaugą. Šis skriptas vienu metu klausosi `127.0.0.1:8787` (HTTP) ir `127.0.0.1:19999` (TCP echo):

```sh
./dev.js
```

Po to galite naudoti `curl`, kad patikrintumėte sąsajas:

```sh
# Runtime, eksportuojamos funkcijos ir JSPI palaikymo būsena
curl http://127.0.0.1:8787/

# Perduota kinų kalbos parametrus, grąžinama pasisveikinimo eilutė
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Eilučių analizė, maišant ASCII, kinų kalbą ir Emoji
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST daugiaeilio teksto grįžimas
curl -X POST --data-binary 'line1
Sveiki 👋' http://127.0.0.1:8787/echo

# Asinchroninis viršutinio lygio uždelsto maršruto užklausimas per JSPI
curl 'http://127.0.0.1:8787/fetch'

# Vietinės TCP echo paslaugos 19999 prievakuose užklausimas per JSPI ir connect()
curl 'http://127.0.0.1:8787/tcp'

# Žalos HTTP/1.0 užklausos siuntimas į example.com:80 per TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Sandėlio kodas taip pat išdėstytas adresu <https://mooncf-app.5kk.workers.dev/> – pakeiskite `http://127.0.0.1:8787` aukščiau esančiose komandose tiesioginiu adresu, kad galėtumėte kreiptis tiesiai (tiesioginio TCP apribojimus žr. 4 žingsnį).

### 2 žingsnis: eilučių nulinis kopijavimas (JS String Builtins)

Be JS String Builtins, eilučių keitimas tarp JS ir Wasm reikalauja kodavimo konversijos ir kopijavimo per linijinę atmintį. Įjungus šią funkciją, MoonBit `String` tiesiogiai atitinka V8 natyvų JS eilutės referencą, todėl funkcijų argumentai, grąžinamos reikšmės ir eilučių sujungimas daugiau nekopijuoja linijinės atminties.

Šakninės pakuotės konfigūracijos failas `src/moon.pkg` yra toks:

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

`foreign_library` reiškia, kad šakninė pakuotė kompiiruojama kaip bibliotekos modulis, skirtas host aplinkai. Podpakuotės `src/text/moon.pkg`, `src/fetch/moon.pkg` ir `src/tcp/moon.pkg` deklaravimo kaip `pkgtype(kind: "library")` su tais pačiais `wasm-gc` jungties parametrais.

`src/app.mbt` naudoja `#export_name(...)`, kad eksportuotų įėjimo funkcijas, o `src/text/text.mbt` tiesiogiai naudoja standartinis eilučių metodus:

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

Perdavus `"Hello 世界 👋"`, `/analyze` grąžina `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Emoji `👋` užima 2 UTF-16 kodų vienetus, todėl `length()` yra `11`, o pagal Unicode kodinių taškų skaičiavimą `char_length()` yra `10`; `rev()` nepažeis surrogate porų.

Host pusė privalo `workerd.capnp` įjungti suderinamumo ženkliuką:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Jei šis ženkliukas trūksta, `workerd` traktuos `wasm:js-string` kaip paprastą importo paiešką, kas sukelia instanciavimo klaidą.

Naudojant `lib/wasm.js` `_build/mooncf.wasm` analizei, matomi visi statiniai importai:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 eilučių konstantų global
```

Kai per `workerd` runtime kreipiamasi į `GET /`, `WebAssembly.Module.imports()` grąžina tik `env`, nes builtins ir eilučių konstantos jau tieiamos tiesiogiai iš embedder.

### 3 žingsnis: asinchroninis `fetch` (JSPI)

`moonbitlang/core/async` kol kas neturi `wasm-gc` įvykių ciklo įgyvendinimo; tiesioginis `@async.sleep` kvietimas sukelia `sleep() is unimplemented on WASM backend` klaidą. Šis projektas naudoja JSPI asinchroniniam I/O prieigai: MoonBit pusėje išlaikomas sinchroninių funkcijų stilius, o laukimo metu V8 sustabdo ir atnauja Wasm kvietimų staką.

Pirmiausia `src/fetch/fetch.mbt` sinchroninio požymio raide apibrėškite prieglobos importavimo funkciją `env.fetch`:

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

Tada abiejose `src/worker/wasm.js` pusėse paruoškite JSPI apvalkalus: asinchroninius importus apgaubkite `WebAssembly.Suspending`, o asinchroninius įėjimo taškus eksportuokite per `WebAssembly.promising` kaip funkcijas, grąžinančias `Promise`:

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

Norint patikrinti sustabdymo ir atkūrimo procesą, `src/worker/upstream.js` naudoja `await scheduler.wait(ms)`, kad sukurtų realų asinchroninį delsą:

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

Atsiunčius užklausą `/fetch?path=/delay?ms=300&text=...`, V8 per `fetchSummary` patenka į Wasm, iškviečia `host_fetch` ir, aptikusi `Suspending` importą, sustabdo dabartinį krūvos kadrą; kai `upstream.js` atsako ir grąžina rezultatą, V8 atkuria krūvos kadrą, tęsia `summarize` vykdymą ir galiausiai įvykdo `Promise`.

### 4 žingsnis: natyvieji TCP (`cloudflare:sockets`)

Išeinantiesiems TCP ryšiams naudojamas tas pats JSPI mechanizmas. `src/tcp/tcp.mbt` deklaruoja `host_tcp` importą ir, nuskaitę pirmuosius 64 simbolius, grąžina santrauką:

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

`src/worker/tcp.js` iškviečia Cloudflare Workers `connect()` ryšiui užmegzti ir srauto duomenims skaityti bei rašyti; vieno skaitymo dydžio viršutinė riba – `MAX_BYTES = 65536`, o pabaigoje `finally` bloke uždaromas lizdas:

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

`src/worker/wasm.js` modulyje `tcpExchange` pridėta `try/catch` – susidarius ryšio išimčiai, MoonBit grąžinama `"TCP_ERROR: <klaidos informacija>"`.

Vietiniam paleidimui reikia leisti `workerd` prieiti prie vietinio loopback ir tinklo. `workerd.capnp` konfiguruoja `internet` paslaugą:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Priedinis `lib/tcp-server.js` laukia `127.0.0.1:19999` – gavęs duomenis, atsiunčia `"echo:" + payload` ir uždaro ryšį. Vietiniame nepriklausomame `workerd` visi `/tcp` testai praeina; dabartinis testavimo paskyrė Cloudflare produkcijoje vykdydama `connect()` gauna `TCP_ERROR: proxy request failed`, todėl `./dist.js` numatytai praleidžia produkcinį TCP patikrinimą; galima priversti vykdyti per `CF_TEST_TCP=1 ./dist.js`.

### 5 žingsnis: dydžio optimizavimas (`moon-wasm-opt`)

`lib/build.js` po `release` kompiliacijos iškvičia su MoonBit įrankių grandinėte pateiktą `moon-wasm-opt` (Binaryen 125) antrajam optimizavimui:

| Etapas | Dydis |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (sumažintas 2.2 KB, sumažėjimas 35.9 %)
| Suspaudus Brotli | `1.8 KB`

Naudojama komanda:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Parametrų paskirstymas suskirstomas į tris grupes:

- `--enable-gc --enable-reference-types --enable-multivalue`: įjungiamas WasmGC, nuorodų tipų ir daugiau reikšmių grąžinimo palaikymas.
- `-O4 --converge`: aukščiausio lygio optimizavimas, kartojamas, kol dydis nebekeičiasi.
- `--strip-debug --strip-producers --strip-target-features`: pašalinamos derinimo informacijos ir neturinčios veikimo laiko metaduomenų sekcijos.

Du perėjimai negali būti įjungti: `--gto` / `--remove-unused-types` / `--type-merging` reikalauja `--closed-world` prielaidos, kuri pažeidžia bibliotekos modulių, turinčių host `imports`; `--minify-imports` perrašo importų pavadinimus, pažeisdamas `workerd` modulio ir įsiterpimų susiejančių konvencijas.

### 6 žingsnis: maršrutizavimas, testavimas ir išleidimas

#### HTTP maršrutizavimas

| Metodas | Kelias | Aprašymas |
| --- | --- | --- |
| `GET` | `/` | Runtime, wasm eksportų ir JSPI palaikymo informacija |
| `GET` | `/hello?name=World` | Tekstinė eilutė perduodama į MoonBit, sudaroma sveikinimo frazė ir grąžinama |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 ilgis, simbolių skaičius, pirmasis simbolis, pirmieji 3 simboliai, apversta eilutė |
| `POST` | `/echo` | Užklausos kūno tekstinė eilutė grąžinama nekintama (ne POST grąžina `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit per JSPI kviečia viršutinio lygmens `UPSTREAM.fetch` |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit per JSPI kviečia `cloudflare:sockets` |
| Kiti | Kitos keliai | Grąžina `404` `{ error: "not_found" }` |

#### Automatinis testavimas ir išleidimas

`./test.js` iš eilės atlieka trijų etapų validaciją: surašymą ir apimties sumažinimo patikrinimą, statinį `wasm:js-string` 5 eksportų ir `wasm:js/string-constants` konstantų patikrinimą, bei `workerd` ir vietinio TCP echo tarnybos paleidimą norint paleisti visus `lib/cases.js` HTTP/JSPI/TCP testavimo atvejus.

Produkcijos diegimas atliekamas tiesiogiai kreipiantis į Cloudflare Workers REST API v4 per `./dist.js` ir `lib/cloudflare.js`, nereikia įdiegti `wrangler`. Prieš diegimą `~/.config/token/cf.js` (arba per `CF_CONFIG` nurodytą kelią) eksportuojami `CF_ID` ir `CF_TOKEN`:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API žetonas, suteikiantis leidimą redaguoti „Workers“";
```

Paleidus `./dist.js`, skriptas iš naujo kompiliuos ir optimizuos `.wasm`, įkels `mooncf-upstream` ir `mooncf-app`, susiejuos su `UPSTREAM`, įjungsių abiejų `workers.dev` podomenus, o tada internetiniuose adresuose atliks `onlineCases` patikrą.

#### Dažniausiai naudojamos komandos

| Komanda | Aprašymas |
| --- | --- |
| `bun install` | Įdiegia priklausomybes (įskaitant `workerd`) |
| `./build.js` | Sukuria, optimizuoja ir išveda `.wasm` bei Brotli dydį |
| `./test.js` | Paleidžia statybą, statinius importus ir vietinius integracinius testus |
| `./dev.js` | Paleidžia vietinį `workerd` (`127.0.0.1:8787`) ir TCP echo paslaugą (`127.0.0.1:19999`) |
| `./dist.js` | Skelbia į „Cloudflare" ir paleidžia internetinę patikrą |
| `CF_TEST_TCP=1 ./dist.js` | Skelbia ir priverstinai paleidžia internetinę TCP patikrą |

## V. Tolesni planai

Dabartiniame projekte jau patikrintas `wasm-gc`, JS String Builtins, JSPI ir `cloudflare:sockets` bendradarbiavimo būdas. Toliau planuojama, remiantis tuo, išplėsti galimybes ir sukurti atskiras „PostgreSQL" bei „Redis" klientų bibliotekas:

1. **Baitų srautų perdavimo sluoksnis (`mooncf/socket`)**: dabartinį vienkartinį tekstinį užklausų procesą pakeis ilgalaikio ryšio dvejetainių baitų srautų (`Bytes` / `Uint8Array`) skaitymo ir rašymo tiltas, palaikantis `secureTransport: "off" | "on" | "starttls"`, `socket.startTls()` atnaujinimą ir laukimo laiko apdorojimą.
2. **„Redis" klientas (`mooncf/redis`)**: naudojant grynąjį „MoonBit" bus įgyvendintas RESP2 / RESP3 srautinis analizavimas ir kodavimas, palaikantys `AUTH` / `HELLO`, dažniausiai naudojamas KV/Hash/List/ZSet komandas, „Pipeline" bei `MULTI` / `EXEC`.
3. **„PostgreSQL" klientas (`mooncf/pg`)**: naudojant grynąjį „MoonBit" bus įgyvendintas „Wire Protocol v3", apimantis `SSLRequest`, `StartupMessage`, Cleartext / MD5 / SCRAM-SHA-256 autentifikaciją, paprastas ir išplėstas parametrizuotas užklausas, transakcijas bei dažniausiai naudojamų tipų dekodavimą.

## VI. Nuorodos

- [„MoonBit" oficialus tinklaraštis: JS String Builtins palaikymo paaiškinimas](https://www.moonbitlang.com/blog/js-string-builtins)
- [„MoonBit" oficiali dokumentacija](https://docs.moonbitlang.com/en/latest/index.html)
- [„WebAssembly GC" pasiūlymo saugykla](https://github.com/WebAssembly/gc)
- [„WebAssembly JS String Builtins" pasiūlymas](https://github.com/WebAssembly/js-string-builtins)
- [„WebAssembly JavaScript Promise Integration (JSPI)" pasiūlymas](https://github.com/WebAssembly/js-promise-integration)
- [„V8" oficialus tinklaraštis: pristatomas „WebAssembly JSPI API"](https://v8.dev/blog/jspi)
- [„Cloudflare workerd" atvirojo kodo saugykla](https://github.com/cloudflare/workerd)
- [„Cloudflare Workers" dokumentacija: TCP lizdai (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [„Cloudflare Workers" dokumentacija: suderinamumo žymos](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [„mooncf" internetinė demonstracinė adresas](https://mooncf-app.5kk.workers.dev/)
