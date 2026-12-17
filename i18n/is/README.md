# mooncf

Lágmarksverkefni fyrir MoonBit `wasm-gc` og sjálfstætt `workerd`. Nú þegar hefur verið keyrt HTTP-rásir, JS String Builtins með núllafritunarstrengjum, JSPI ósamhliða `fetch` og `cloudflare:sockets` TCP-tengingar. Eftir fínstillingar er `.wasm`-skráin 4,0 KB (1,8 KB eftir Brotli-þjöppun).

Á þessum grunni verður næsta skref verkefnisins að umbúða upprunaleg tengslasöfn fyrir PostgreSQL (Wire Protocol v3) og Redis (RESP2 / RESP3) sem MoonBit `wasm-gc` getur notað, byggð á Cloudflare `connect()`.

## I. Bakgrunnur

Cloudflare Workers og opna keyrsluumhverfið `workerd` keyra á V8 Isolates, með strangar takmarkanir á stærð skriftupakka og kuldastarttíma. Þegar ekki-JavaScript-mál hafa verið innleidd í slíkt umhverfi, hafa aðalhindranirnar áður verið þrír:

- **Stærð keyrsluumhverfisins**: Mál með ruslsöfnun (t.d. Go) þurfa yfirleitt að fella keyrsluumhverfið og ruslsöfnunina inn í `.wasm`, sem leiðir oft til skráa á nokkra MB; Rust skilar minni skrár, en viðskiptaröksemdin þarf að meðhöndla eignarhald og `wasm-bindgen`-límbúnað.
- **Aukakostnaður við afkóðun og kóðun strengja**: Hefðbundið Wasm hefur ekki upprunalega strengjatýpu; í hvert skipti sem JS og Wasm miðla strengjum þarf að umbreyta UTF-8 / UTF-16 og afrita minnið í línulegri minni.
- **Aðlögun ósamhliða I/O**: Jaðarforritun byggist mikið á `fetch` og nettengingum; hefðbundið samstillt Wasm getur ekki beint beðið eftir JS `Promise`, en notkun Asyncify-athugunarpunkta eykur aftur úttaksstærð.

MoonBit leysir þessar þrjá tegundir vandamála samtímis með þremur WebAssembly-eiginleikum:

- **WasmGC**: V8-vélin sem hýsir forritið sér um uppsetningu hluta og ruslsöfnun, svo keyrsluumhverfið þarf ekki að vera innifalið í `.wasm`.
- **JS String Builtins**: Með `wasm:js-string` og `wasm:js/string-constants` samsvarar `String` í MoonBit beint JS-strengjarökrum í V8, sem gerir núllafritun við miðlun argúmenta og skila gilda.
- **JSPI (JavaScript Promise Integration)**: Með `WebAssembly.Suspending` og `WebAssembly.promising` hæfir V8 Wasm-kallastakknum og endurræður honum, svo MoonBit getur kallað ósamhliða API hýsisforritsins með venjulegri samstilltri forritun.

Fyrri útgáfur af `workerd` sendu ekki þær þýðingareiginleika sem JS String Builtins þurfa þegar hún hleypir inn föstu `.wasm`-einingum, sem olli því að einingar með `wasm:js-string` mistókust við stofnun. Ný útgáfa af `workerd` (staðfest útgáfa í þessari grein: `workerd@1.20261216.1` / V8 `16.0.141.12`) hefur bætt við samhæfniheitinu `wasm_esm_integration_builtins` og býður jafnframt innbyggða JSPI, sem gerir þessa samsetningu kleift að keyra heilt bæði staðbundið og á netþjóni.

## II. Markmið

1. Útbúa lágmarksverkefnisfyrirmynd fyrir MoonBit `wasm-gc` + `workerd` sem hægt er að greina í hluta og endurnýta beint.
2. Staðfesta núllafritunarsamskipti `JS String Builtins` með ASCII, kínverskum stöfum og Emoji-umboðstegundum.
3. Staðfesta ósamhliða `fetch` og útgangandi TCP-tengingar með `cloudflare:sockets` sem tengd eru með JSPI.
4. Útbúa stillingar fyrir stærðarskeringu með `moon-wasm-opt`, staðbundna sjálfvirkni-prófun og útgáfuhandrit fyrir Cloudflare API til að leggja grunninn að síðari umbúðum tengslasafna fyrir PostgreSQL / Redis.

## III. Gerð og verkfærakeðja

### Kallatengsl

```mermaid
flowchart TD
    Client["HTTP-áskorandi (curl / vafri)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP-rásir"]
        WasmJS["src/worker/wasm.js — JSPI-umbúðir (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4,0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"kallar útflutt fall"| WasmJS
        WasmJS <-->|"núllafritunarstrengur (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI-hlé/endurræsing)"| Upstream
        Wasm -.->|"env.tcp (JSPI-hlé/endurræsing)"| TcpJS
    end

    TcpJS -->|"connect() útgangandi TCP"| TcpSrv["TCP-þjónn (127.0.0.1:19999 / almennt net)"]
```

`index.js` sér um að taka við fyrirspurnum og dreifa þeim eftir rásum, en `wasm.js` sér um að stofna `.wasm`-eininguna og tengja ósamhliða getu með JSPI. Strengjavinnsla og samansetning útkomu fara fram í `_build/mooncf.wasm`.

### Yfirlit yfir möppur

**MoonBit-frumkóði (`src/`)**

- `src/moon.pkg`: Rótarpakkastillingar, sem lýsa `foreign_library`-gerðinni og `wasm-gc`-tengingareiginleikum
- `src/app.mbt`: Flýtir út `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` og `moon.pkg`, fyrir samsetningu strengja og Unicode-greiningu
- `src/fetch/`: `fetch.mbt` og `moon.pkg`, sem innleiða `env.fetch` og skila yfirliti yfir svar
- `src/tcp/`: `tcp.mbt` og `moon.pkg`, innleiðir `env.tcp` og skilar yfirliti yfir TCP-svar

**Worker-hýslislagið（`src/worker/`）**

- `src/worker/index.js`: inngangur `workerd` og HTTP-rásir
- `src/worker/wasm.js`: stofnar wasm og vefur `fetch` / `tcp` með JSPI
- `src/worker/tcp.js`: útfærsla á `connect()` og lestri/skrifti fyrir `cloudflare:sockets`
- `src/worker/upstream.js`: upphlepps-Worker með töf frá `scheduler.wait()`

**Stillingar og skrift (rótarskrá og `lib/`)**

- `workerd.capnp`: staðbundin, sjálfstæð stilling fyrir `workerd`
- `moon.mod`, `package.json`: MoonBit-einingar og yfirlit yfir Bun-undanhaldsefni
- `build.js` / `lib/build.js`: þýðir MoonBit, þjappar með `moon-wasm-opt` og reiknar Brotli-stærð
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: athugun á föstum innleiðingum og samþættingarpróf fyrir `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: ræður staðbundinn `workerd` og TCP-echo-þjón
- `dist.js` / `lib/cloudflare.js`: hleður Worker upp með Cloudflare API og framkvæmir staðfestingu á netinu

### Útgáfur verkfærakeðjunnar

| Verkfæri | Útgáfa |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12`（`workerd@1.20261216.1`） |
| Bun | `1.4.5` |

## Fjórði hluti: Skref fyrir skref

### 1. skref: Fáðu þetta fyrst til að keyra

Eftir að hafa sett inn undanhaldsefni skaltu keyra `./test.js` og staðfesta að MoonBit, Bun og `workerd` geti samstarfað eðlilega á vélinni:

```sh
bun install
./test.js
```

Eftir að prófið gengur upp birtist eftirfarandi:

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

Ef þú þarft að senda fyrirspurnir handvirkt til hvers rásar geturðu keyrt `./dev.js` til að ræða staðbundna þjóninn. Skriftan hlustar jafnframt á `127.0.0.1:8787`（HTTP）og `127.0.0.1:19999`（TCP echo）:

```sh
./dev.js
```

Því næst má nota `curl` til að sannreyna viðmótið:

```sh
# Staða keyrslu, útfluttra fallanna og JSPI-stuðnings
curl http://127.0.0.1:8787/

# Sendir kínverskt inntaksgildi og skilar kveðjustreng
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Greining á streng með blöndu af ASCII, kínversku og emoji
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST-fyrirspurn með fleiralínutexta í gegnum
curl -X POST --data-binary 'line1
Halló 👋' http://127.0.0.1:8787/echo

# Asynkron fyrirspurn með JSPI til töfandi upphleppsviðmóts
curl 'http://127.0.0.1:8787/fetch'

# Fyrirspurn með JSPI og connect() til staðbundins TCP-echo-þjóns á hlið 19999
curl 'http://127.0.0.1:8787/tcp'

# Sendir upprunalega HTTP/1.0-fyrirspurn með TCP til example.com:80
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Kóðinn í geymslunni hefur einnig verið settur á netið á <https://mooncf-app.5kk.workers.dev/>. Ef þú skiptir út `http://127.0.0.1:8787` í fyrirspurnunum hér að ofan fyrir netfangið geturðu fengið beinan aðgang（sjá 4. skref fyrir takmarkanir TCP á netinu）.

### 2. skref: Strengjaskipti án afritunar（JS String Builtins）

Án JS String Builtins þarf JS að kóða, umbreyta og afrita strengi þegar þeir eru sendir milli JS og Wasm. Þegar þessi eiginleiki er virkjaður samsvarar `String` í MoonBit beint tilvísun í innfæðan JS-streng í V8, þannig að engin afritun í línulegt minni fer fram við fallaparametra, skil og samsetningu strengja.

Stillingarskrá rótareiningarinnar, `src/moon.pkg`, er sem hér segir:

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

`foreign_library` merkir að rótareiningin sé þýdd sem bókasafnseining sem hýslirinn getur kallað. Undireiningarnar `src/text/moon.pkg`, `src/fetch/moon.pkg` og `src/tcp/moon.pkg` eru skilgreindar sem `pkgtype(kind: "library")` og hafa sömu `wasm-gc`-tengingareiginleika.

`src/app.mbt` notar `#export_name(...)` til að flytja út inngangsfallið en `src/text/text.mbt` notar einfaldlega staðlaðar strengjaaðferðir:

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

Þegar `"Hello 世界 👋"` er sent skilar `/analyze` `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Emoji-táknið `👋` tekur upp 2 UTF-16-kóðaeiningar, þannig að `length()` er `11` en `char_length()`, sem telur eftir Unicode-kóðapunktum, er `10`. `rev()` mun heldur ekki rjúfa par af umboðstáknum.

Á hýslisbæli verður samhæfniáritunin virkjuð í `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Ef áritunin vantar mun `workerd` leita að `wasm:js-string` sem venjulegri innleiðingu, sem leiðir til þess að stofnunin mistekst.

Með því að greina `_build/mooncf.wasm` með `lib/wasm.js` má sjá allar föstu innleiðingarnar:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 globalir strengjafastir
```

Þegar farið er á `GET /` í `workerd`-keyrslu skilar `WebAssembly.Module.imports()` hins vegar aðeins `env`, því embedderinn hefur þegar veitt builtins og strengjafasta beint.

### 3. skref: Asynkron `fetch`（JSPI）

`moonbitlang/core/async` býr enn ekki yfir `wasm-gc`-útfærslu á viðburðarhring. Ef `@async.sleep` er kallað beint birtist villan `sleep() is unimplemented on WASM backend`. Þetta verkefni notar JSPI til að tengjast asynkron I/O: á MoonBit-bæli haldast föllin samstillt en V8 stöðvar og endurræsir Wasm-kallastakkinn á meðan beðið er.

Fyrst skilgreinirðu innflutningsfallið fyrir gestgjafann `env.fetch` í `src/fetch/fetch.mbt` í samræmi við samstillta undirskrift:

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

Þá setja við upp JSPI-umbúðir á báðum hliðum `src/worker/wasm.js`: ósamstilltur innflutningur er umbúðaður með `WebAssembly.Suspending` en ósamstilltur aðgangspunktur er útfluttur með `WebAssembly.promising` sem fall sem skilar `Promise`:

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

Til að sannreyna hættu- og endurræsingarferlið notar `src/worker/upstream.js` `await scheduler.wait(ms)` til að mynda raunverulega ósamstillta töf:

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

Þegar beiðni er send á `/fetch?path=/delay?ms=300&text=...` fer V8 inn í Wasm í gegnum `fetchSummary`, kallar á `host_fetch` sem hittir innflutninginn `Suspending` og hættir núverandi stakaflet; þegar `upstream.js` bregst við og skilar svari endurræsir V8 stakaflið, heldur áfram að keyra `summarize` og uppfyllir að lokum `Promise`.

### Skref 4: Innfætt TCP (`cloudflare:sockets`)

Útgöngu-TCP notar sama JSPI-kerfið. `src/tcp/tcp.mbt` skilgreinir innflutninginn `host_tcp` og skilar dæmigerðum texta með því að taka fyrstu 64 stafina:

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

`src/worker/tcp.js` kallar á `connect()` hjá Cloudflare Workers til að koma á sambandi og lesa/skrifa streymisgögn. Hámarksmagn sem lesið er í einu er `MAX_BYTES = 65536` og socketið er lokað í `finally`-hluta þegar á þetta er búið:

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

`src/worker/wasm.js` umlykur `tcpExchange` með `try/catch`; við sambandsvilla er `\"TCP_ERROR: <villaupplýsingar>\"` skilað til MoonBit.

Staðbundin keyrsla krefst þess að leyft sé fyrir `workerd` að ná í staðbundna hringrás og net. `workerd.capnp` stillir `internet`-þjónustuna:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Fylgjufílið `lib/tcp-server.js` hlustar á `127.0.0.1:19999`, skrifar `"echo:" + payload` aftur þegar gögn berast og lokar tengingunni. Undir staðbundnum sjálfstæðum `workerd` ganga allar `/tcp`-prófanir; núverandi prófunaraðgangur skilar `TCP_ERROR: proxy request failed` þegar `connect()` er keyrt á Cloudflare-netþjóni. Þess vegna sleppir `./dist.js` staðfræðilegri TCP-staðfestingu sem staðalatriði, en hægt er að neyða hana til með `CF_TEST_TCP=1 ./dist.js`.

### Skref 5: Stærðarhagræðing (`moon-wasm-opt`)

`lib/build.js` kallar á `moon-wasm-opt` (Binaryen 125) úr MoonBit-verkfærakeðjunni eftir `release`-samsetningu til annarrar hagræðingar:

| Fasi | Stærð |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (minnkað um 2,2 KB, eða 35,9%) |
| Eftir Brotli-þjöppun | `1.8 KB` |

Notuð skipan er eftirfarandi:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Virkni stillinga má skipta í þrjá hópa:

- `--enable-gc --enable-reference-types --enable-multivalue`: Virkjar WasmGC, tilvísunargerðir og stuðning við margar afkastagerðir.
- `-O4 --converge`: Hámarksstig hagræðingar, endurtekið þar til stærðin hættir að breytast.
- `--strip-debug --strip-producers --strip-target-features`: Fjarlægir aflitunarupplýsingar og upplýsingahluta sem ekki eru rúntímagögn.

Tveir flokkar passa má ekki virkja: `--gto` / `--remove-unused-types` / `--type-merging` krefjast `--closed-world`-forsendur og eyðileggja þar með bókasafnseiningar með hýsis-`imports`; `--minify-imports` endurskrifar innflutningsnöfn og eyðileggur samkomulög `workerd` um einingar og innbyggðar bindingar.

### Skref 6: Leiðbeining, prófun og útgáfa

#### HTTP-leiðbeining

| Aðferð | Slóð | Lýsing |
| --- | --- | --- |
| `GET` | `/` | Upplýsingar um keyrsluþjót, wasm-afkast og JSPI-stuðning |
| `GET` | `/hello?name=World` | Strengurinn er sendur til MoonBit, sem sameinar kveðju við hann og skilar henni
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16-lengd, fjöldi kóðaeininga, fyrsti stafur, fyrstu 3 stafir, öfugt niðurstaða
| `POST` | `/echo` | Strengur í beiðnirúmi sendur fram og aftur (ef ekki POST er `405` skilað)
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit kallar á `UPSTREAM.fetch` í gegnum JSPI
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit kallar á `cloudflare:sockets` í gegnum JSPI
| Annað | Aðrar slóðir | Skilar `404` `{ error: "not_found" }`

#### Sjálfvirk prófun og útgáfa

`./test.js` framkvæmir þrjár staðfestingar í röð: bygging og staðfesting á stærðarminnkun, kyrrstæð athugun á 5 afköstum `wasm:js-string` og fastum í `wasm:js/string-constants`, og ræsir `workerd` ásamt staðbundinni TCP-echo-þjónustu til að keyra allar HTTP/JSPI/TCP-prófunartilvik í `lib/cases.js`.

Netútgáfa er framkvæmd af `./dist.js` og `lib/cloudflare.js` með beinum köll á Cloudflare Workers REST API v4, án þess að þurfa að setja upp `wrangler`. Áður en útgáfu skal vista `CF_ID` og `CF_TOKEN` í `~/.config/token/cf.js` (eða tilgreina slóð með `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API-lykill með réttindum til að breyta Workers";
```

Eftir að keyra `./dist.js` mun skriftin endurþýða og fínstilla `.wasm`, hlaða upp `mooncf-upstream` og `mooncf-app`, binda `UPSTREAM` og virkja `workers.dev`-undirdómenein fyrir bæði. Síðan er `onlineCases`-prófun keyrð á netfangunum.

#### Algengar skipanir

| Skipun | Lýsing |
| --- | --- |
| `bun install` | Setja inn fæðingar (þar á meðal `workerd`) |
| `./build.js` | Smíða, fínstilla og sýna stærð `.wasm` og Brotli |
| `./test.js` | Keyra smíði, kyrrstæðar innleiðingar og staðbundnar samþættingarprófanir |
| `./dev.js` | Ræsa staðbundinn `workerd` (`127.0.0.1:8787`) og TCP-echo-þjónustu (`127.0.0.1:19999`) |
| `./dist.js` | Birta á Cloudflare og keyra prófanir á netinu |
| `CF_TEST_TCP=1 ./dist.js` | Birta og neyða TCP-prófun á netinu |

## Fimm: Næstu skref

Verkefnið hefur nú sannreynt hvernig `wasm-gc`, JS String Builtins, JSPI og `cloudflare:sockets` vinna saman. Í framhaldinu er stefnt að því að byggja á þessu og útbreiða getunni í sjálfstæðar PostgreSQL- og Redis-þjónustubókmenntir:

1. **Bætlustreymuflæðislag (`mooncf/socket`)**: Umbreyta núverandi einu textafyrirspurn í brú fyrir lestur og skrift með tvíhliða, langtengdum binærum bætustreymum (`Bytes` / `Uint8Array`). Styðja `secureTransport: "off" | "on" | "starttls"`, uppfærslu með `socket.startTls()` og meðhöndlun tímatakmarka.
2. **Redis-þjónustubók (`mooncf/redis`)**: Útfæra streymisgreiningu og -kóðun fyrir RESP2 / RESP3 með hreinu MoonBit, og styðja `AUTH` / `HELLO`, algengar KV/Hash/List/ZSet-skipanir, Pipeline og `MULTI` / `EXEC`.
3. **PostgreSQL-þjónustubók (`mooncf/pg`)**: Útfæra Wire Protocol v3 með hreinu MoonBit, þar á meðal `SSLRequest`, `StartupMessage`, auðkenningu með Cleartext / MD5 / SCRAM-SHA-256, einfaldar og útvíklaðar spurningar með stiklum, viðskipti og afkóðun algengra tegunda.

## Sex: Tilvísunir

- [Opinber MoonBit-bloggi: Lýsing á stuðningi við JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Opinber MoonBit-skjöl](https://docs.moonbitlang.com/en/latest/index.html)
- [Gagnagrunnur fyrir WebAssembly GC-tillögu](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins-tillaga](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) -tillaga](https://github.com/WebAssembly/js-promise-integration)
- [Opinber V8-bloggi: Kynning á WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Opinn gagnagrunnur Cloudflare workerd](https://github.com/cloudflare/workerd)
- [Cloudflare Workers skjöl: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers skjöl: Samkvæmnisbendlar](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf netfang fyrir sýningu](https://mooncf-app.5kk.workers.dev/)
