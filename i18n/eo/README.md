# mooncf

Minimuma praktika projekto de MoonBit `wasm-gc` kun aŭtonoma `workerd`. Nuntempe funkcias HTTP-vojoj, JS String Builtins sen-kopiaj ŝnuroj, JSPI asinkrona `fetch` kaj `cloudflare:sockets` TCP-konektoj; post optimigo la `.wasm`-grandeco estas 4.0 KB (1.8 KB post Brotli-ĉesigo).

Sur tiu bazo, la sekva paŝo de la projekto enkapsulos por MoonBit `wasm-gc` origena konekta biblioteko por PostgreSQL (Wire Protocol v3) kaj Redis (RESP2 / RESP3), bazita sur Cloudflare `connect()`.

## Unu, Fono

Cloudflare Workers kaj ĝia malfermkodeca rulumtempo `workerd` rulas sur V8 Isolates, kun striktaj limoj por skript-pakgrandeco kaj malvarma-ektempo. En tia medio, enkonduko de ne-JavaScripta lingvo antaŭe ĉeje tri barojn:

- **Rulumtempa grandeco**: Lingvoj kun rub-aktualigilo (ekz. Go) normale devas enmeti la rulumtempon kaj GC en la `.wasm`-dosieron, kun grandeco ofte pluraj MB; Rust havas malgrandan grandecon, sed negoca logiko postulas pritrati posedon kaj `wasm-bindgen`-gluan.
- **Ŝnura enkodada/denkodada kosto**: Tradicia Wasm ne havas naturan ŝnuran tipon; ĉiufoje kiam JS kaj Wasm interŝanĝas ŝnurojn, UTF-8 / UTF-16-konversio kaj memorkopio neceszas en lineara memoro.
- **Asinkrona I/O adaptado**: Rand-logiko grave dependas de `fetch` kaj reta konektado; tradicia sinkrona Wasm ne povas rekte atendi JS `Promise`, kaj ŝanĝo al Asyncify-instrumentado denove pligrandigus la produktaĵan grandecon.

MoonBit kun tri WebAssembly-trajtoj samtempe solvas tiujn tri tipojn da problemoj:

- **WasmGC**: Objekta disponeco kaj rub-aktualigo estas rekte prizorgataj de la gastuma V8-motoro, sen neceso pakigi rulumtempon en `.wasm`.
- **JS String Builtins**: Tra `wasm:js-string` kaj `wasm:js/string-constants`, MoonBit `String` rekte korespondas al JS-ŝnuraj objektoj en V8, atingante sen-kopian argumentan transdonon kaj revenon.
- **JSPI (JavaScript Promise Integration)**: Tra `WebAssembly.Suspending` kaj `WebAssembly.promising`, V8 suspendas kaj rekuperas la Wasm-apelstakon, per kio MoonBit povas uzi ordinaran sinkronan skribmanieron por alvoki gastuman asinkronan API-n.

Frue `workerd` ne transmisis la kompilajn opciojn necesajn por JS String Builtins ĉe ŝargado de statikaj `.wasm`-moduloj, pro kio instancao de moduloj kun `wasm:js-string` malsukcesis. Nova versio de `workerd` (ĉi tiu artikolo verifis `workerd@1.20261216.1` / V8 `16.0.141.12`) aldonis kongruan flagon `wasm_esm_integration_builtins` kaj samtempe indigene provizas JSPI, per kio tiu kombino povas plene ruli loke kaj linie.

## Du, Celoj

1. Provi minimuman projektempleton de MoonBit `wasm-gc` + `workerd`, kiu estas rekte malkonstruebla kaj reuzebla.
2. Verifi sen-kopian interagemon de `JS String Builtins` por ASCII, ĉina lingvo kaj Emoji-surroga parao.
3. Verifi ponton tra JSPI por asinkrona `fetch` kaj elira TCP-konekto per `cloudflare:sockets`.
4. Doni grandecan tranĉadajn parametrojn de `moon-wasm-opt`, lokan aŭtomatigitan teston kaj Cloudflare API-eldonan skriptron, por fundi sekvan enkapsuladon de PostgreSQL / Redis-konektaj bibliotekoj.

## Tri, Strukturo kaj Ilumaro

### Apel-rilatoj

```mermaid
flowchart TD
    Client["HTTP Klienanto (curl / retfoliumilo)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP-vojoj"]
        WasmJS["src/worker/wasm.js — JSPI-ĉirkaŭaĵo (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Servica Ligo"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"alvoki eksportitajn funkciojn"| WasmJS
        WasmJS <-->|"sen-kopia String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI suspendo/rekupero)"| Upstream
        Wasm -.->|"env.tcp (JSPI suspendo/rekupero)"| TcpJS
    end

    TcpJS -->|"connect() elira TCP"| TcpSrv["TCP-servo (127.0.0.1:19999 / publika reto)"]
```

`index.js` respondecas pri pet-ricevo kaj voĵo-distribuo; `wasm.js` respondecas pri instancao de `.wasm` kaj JSPI-ponto por asinkronaj kapabloj; ŝnura prilaboro kaj rezulto-kunigo rulas en `_build/mooncf.wasm`.

### Dosieruma listo

**MoonBit fontkodo (`src/`)**

- `src/moon.pkg`: radika pak-ago, deklaras `foreign_library`-tipon kaj `wasm-gc`-ligopciojn
- `src/app.mbt`: eksportas `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` kaj `moon.pkg`, ŝnura kunigo kaj Unicode-analizo
- `src/fetch/`: `fetch.mbt` kaj `moon.pkg`, importas `env.fetch` kaj revenas responcan resumon
- `src/tcp/`: `tcp.mbt` kaj `moon.pkg`, importas `env.tcp` kaj redonas rezuman raporton pri TCP-respondo

**Hosta tavolo de Worker（`src/worker/`）**

- `src/worker/index.js`: enirejo de `workerd` kaj HTTP-itineroj
- `src/worker/wasm.js`: instancigas Wasm kaj per JSPI envolvigas `fetch` / `tcp`
- `src/worker/tcp.js`: realigo de legado kaj skribo per `cloudflare:sockets` `connect()`
- `src/worker/upstream.js`: supra Worker kun prokrasto per `scheduler.wait()`

**Agordoj kaj skriptoj（radika katalogo kaj `lib/`）**

- `workerd.capnp`: loka sendependa agordo por `workerd`
- `moon.mod`, `package.json`: MoonBit-moduloj kaj Bun-dependaĵlistoj
- `build.js` / `lib/build.js`: kompilo de MoonBit, `moon-wasm-opt`-kunpremo kaj Brotli-voluma statistiko
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: kontrolado de statikaj importoj kaj integraj testoj de `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: lanĉo de loka `workerd` kaj TCP-ekoservo
- `dist.js` / `lib/cloudflare.js`: ŝarĝo de Worker per la Cloudflare-API kaj reta kontrolado

### Versioj de la ilaro

| ilo | versio |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12`（`workerd@1.20261216.1`） |
| Bun | `1.4.5` |

## Kvar. Paŝon post paŝo praktike

### Paŝo 1: unue ekfunkciigu ĝin

Post instalado de la dependaĵoj, rulu `./test.js` por konfirmi, ke la loka MoonBit, Bun kaj `workerd` ĉiuj povas normale kunlabori:

```sh
bun install
./test.js
```

Post sukcesa testo aperos jena eligo:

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

Se necesas permane peti ĉiujn itinerojn, rulu `./dev.js` por lanĉi la lokan servon. Ĉi tiu skripto samtempe aŭskultas `127.0.0.1:8787`（HTTP）kaj `127.0.0.1:19999`（TCP-eko）:

```sh
./dev.js
```

Poste oni povas uzi `curl` por kontroli la interfacojn:

```sh
# Rultempo, eksportitaj funkcioj kaj JSPI-apoga statuso
curl http://127.0.0.1:8787/

# Transdonu ĉinan parametron kaj ricevu gratulan ĉenon
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Analizo de ĉeno miksanta ASCII, ĉinan tekston kaj Emojion
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST: plurlinia teksto retropaŝte
curl -X POST --data-binary 'line1
Saluton 👋' http://127.0.0.1:8787/echo

# Asincrona peto de la prokrastita supra interfacon per JSPI
curl 'http://127.0.0.1:8787/fetch'

# Peto de la loka TCP-ekoservo ĉe haveno 19999 per JSPI kaj connect()
curl 'http://127.0.0.1:8787/tcp'

# Sendu originan HTTP/1.0-peton al example.com:80 per TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

La kodo de la deponejo ankaŭ estas deplojita ĉe <https://mooncf-app.5kk.workers.dev/>. Anstataŭigu `http://127.0.0.1:8787` en la supraj komandoj per la reta adreso por rekte aliri ĝin（la limigoj de reta TCP estas klarigitaj en paŝo 4）.

### Paŝo 2: senkopia interŝanĝo de ĉenoj（JS String Builtins）

Sen JS String Builtins, la interŝanĝo de ĉenoj inter JS kaj Wasm postulas kodadon, konvertadon kaj kopiadon per lineara memoro. Post aktivigo de ĉi tiu trajto, la `String` de MoonBit rekte respondas al la natura JS-stringreferenco de V8; do funkciparametroj, revenaj valoroj kaj kunligado de ĉenoj ne plu kopias linearan memoron.

La agordodosiero de la radika paketo `src/moon.pkg` estas jena:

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

`foreign_library` indikas, ke la radika paketo estas kompilita kiel bibliotekmodulo por esti alvokata de la hosto. La subpaketoj `src/text/moon.pkg`, `src/fetch/moon.pkg` kaj `src/tcp/moon.pkg` estas deklaritaj kiel `pkgtype(kind: "library")` kaj havas la samajn `wasm-gc`-ligajn opciojn.

`src/app.mbt` uzas `#export_name(...)` por eksporti la enirejan funkcion, dum `src/text/text.mbt` rekte uzas standardajn ĉenmetodojn:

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

Kiam oni transdonas `"Hello 世界 👋"`, `/analyze` redonas `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. La Emojo `👋` okupas 2 UTF-16-kodunuojn, do `length()` donas `11`, dum `char_length()`, kiu kalkulas laŭ Unicode-kodpunktoj, donas `10`; ankaŭ `rev()` ne rompas la paron de anstataŭaj signoj.

La hosta flanko devas aktivigi la kongruecan flagon en `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Se ĉi tiu flago mankas, `workerd` traktos `wasm:js-string` kiel ordinaran importon por serĉi, kio kaŭzos malsukceson dum instancigo.

Per `lib/wasm.js` oni povas analizi `_build/mooncf.wasm` kaj vidi ĉiujn statikajn importojn:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 globalaj ĉenkonstantoj
```

Dum rultempo de `workerd`, kiam oni aliras `GET /`, `WebAssembly.Module.imports()` redonas nur `env`, ĉar la enkonstruitaj funkcioj kaj ĉenkonstantoj jam estas rekte provizitaj de la enmetanto.

### Paŝo 3: asincrona `fetch`（JSPI）

`moonbitlang/core/async` nuntempe ne havas realigon de eventociklo por `wasm-gc`; rekta alvoko de `@async.sleep` raportas `sleep() is unimplemented on WASM backend`. Ĉi tiu projekto uzas JSPI por aliri asincronan I/O: sur la MoonBit-flanko oni konservu sinkronan funkciostilon, dum V8 suspendas kaj reakiras la Wasm-vokstakon dum la atendado.

Unue, en `src/fetch/fetch.mbt`, deklaru la gastoman importan funkcion `env.fetch` per sankrona subskribo:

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

Poste, en `src/worker/wasm.js`, enkapsulu ambaŭ flankojn per JSPI: asinkronaj importoj enkapsulas per `WebAssembly.Suspending`, kaj asinkronaj enirejoj eksportu per `WebAssembly.promising` kiel funkcioj revenigantaj `Promise`:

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

Por certigi la suspendon kaj restarigon, `src/worker/upstream.js` uzas `await scheduler.wait(ms)` por konstrui veran asinkronan malfruiĝon:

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

Kiam oni petas `/fetch?path=/delay?ms=300&text=...`, V8 eniras Wasm tra `fetchSummary`, vokas `host_fetch` kiu trafas la `Suspending`-importon kaj suspendas la nunan stokan kadron; kiam la respondo de `upstream.js` revenas, V8 restarigas la stokan kadron, daŭrigas ekzekuton de `summarize` kaj fine plenumas la `Promise`.

### 4-a paŝo: Natura TCP (`cloudflare:sockets`)

Eliranta TCP reuzas la saman JSPI-mekanikon. `src/tcp/tcp.mbt` deklaras la `host_tcp`-importon kaj prenas la unuajn 64 signojn por revenigi rezumon:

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

`src/worker/tcp.js` vokas `connect()` de Cloudflare Workers por krei konekton kaj legi/skribi fludatenojn; la supro por unuopa legado estas `MAX_BYTES = 65536`, kaj en la fino la soketo fermiĝas en `finally`:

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

`src/worker/wasm.js` aldonas `try/catch` ĉirkaŭ `tcpExchange`; ĉe konekta eraro, ĝi revenigas `"TCP_ERROR: <erara-mesaĝo>"` al MoonBit.

Loka ekzekuto bezonas permeson, ke `workerd` aliru lokan ĉirkaŭiron kaj reton. En `workerd.capnp` konfiguras la `internet`-servo:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

La kunteksteca `lib/tcp-server.js` aŭskultas `127.0.0.1:19999`; ricevivante datenojn, ĝi revenskribas `"echo:" + payload` kaj fermas la konekton. Sub loka memstara `workerd`, ĉiuj `/tcp`-provoj sukcesas; la nuna provkonto, kiu ekzekutas `connect()` rete en Cloudflare, revenigas `TCP_ERROR: proxy request failed`, do `./dist.js` laŭdefaŭte saltas retajn TCP-kontrolojn; oni povas forci ekzekution per `CF_TEST_TCP=1 ./dist.js`.

### 5-a paŝo: Voluma optimumo (`moon-wasm-opt`)

`lib/build.js` post `release`-kompilado vokas la al la MoonBit-ilaro apartenanta `moon-wasm-opt` (Binaryen 125) por duafoja optimumado:

| Etapo | Grando |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (malpligrigo de 2.2 KB, 35.9% malpligrado) |
| Post Brotli-ĉasigado | `1.8 KB` |

La uzata komando estas:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

La parametroj dividiĝas en tri grupojn:

- `--enable-gc --enable-reference-types --enable-multivalue`: aktivigas WasmGC, referencotipojn kaj multvaloran subtenon.
- `-O4 --converge`: plej alta optimuma nivelo kaj iterado ĝis la grando ne plu ŝanĝiĝas.
- `--strip-debug --strip-producers --strip-target-features`: forigas debugajn informojn kaj ne-runtime metadatsekcojn.

Oni ne povas aktivigi du tipojn da pasoj: `--gto` / `--remove-unused-types` / `--type-merging` bezonas la supozon `--closed-world` kaj rompus bibliotekajn modulojn kun gastaj `imports`; `--minify-imports` reskribas importajn nomojn kaj rompas la modulajn kaj enkonstruitajn ligajn konvenciojn de `workerd`.

### 6-a paŝo: Vojeigo, provoj kaj publikigo

#### HTTP-vojeigo

| Metodo | Vojo | Priskribo |
| --- | --- | --- |
| `GET` | `/` | Runtime-informoj, wasm-eksportaĵoj kaj informo pri JSPI-subteno |
| `GET` | `/hello?name=World` | Tekstero eniras MoonBit, kombiniĝas kun saluteto kaj revenas |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16-longo, nombro da kodpuntoj, unua signo, unuaj 3 signoj, inversigita rezulto |
| `POST` | `/echo` | Petkorpo-texto iras kaj revenas (ne-POST respondo: `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit vokas supran `UPSTREAM.fetch` tra JSPI |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit vokas `cloudflare:sockets` tra JSPI |
| Aliaj | Aliaj vojoj | Revenas `404` `{ error: "not_found" }` |

#### Aŭtomataj provoj kaj publikigo

`./test.js` sekve kompletigas tri paŝojn da certigado: konstrui kaj kontroli voluman malpligradon, fari statikan kontrolon de `wasm:js-string` 5 eksportaĵoj kaj `wasm:js/string-constants` konstantoj, startigi `workerd` kaj lokan TCP-echo servon por ekzekuti ĉiujn HTTP/JSPI/TCP kazojn en `lib/cases.js`.

Reta deployo estas farata per `./dist.js` kaj `lib/cloudflare.js`, kiuj rekte vokas Cloudflare Workers REST API v4, sen bezono instali `wrangler`. Antaŭ deployo, en `~/.config/token/cf.js` (aŭ per `CF_CONFIG` indikita vojo), eksportu `CF_ID` kaj `CF_TOKEN`:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API-token kun permeso redakti Workers";
```

Post plenumo de `./dist.js`, la skripto re-kompilas kaj optimumigas la `.wasm`-fajlon, alŝutas `mooncf-upstream` kaj `mooncf-app` kaj lumas ilin al `UPSTREAM`, aktivigas iliajn subdomajnojn ĉe `workers.dev`, kaj poste rulas la validigon `onlineCases` je la retaj adresoj.

#### Oftaj komandoj

| Komando | Priskribo |
| --- | --- |
| `bun install` | Instalas dependaĵojn (inkluzive de `workerd`) |
| `./build.js` | Konstruas, optimumigas kaj raportas la grandojn de `.wasm` kaj Brotli |
| `./test.js` | Rulas testojn pri konstruado, statikaj enportoj kaj loka integriĝo |
| `./dev.js` | Lanĉas lokan `workerd` (`127.0.0.1:8787`) kaj TCP-ekoservon (`127.0.0.1:19999`) |
| `./dist.js` | Publikigas al Cloudflare kaj rulas retan validigon |
| `CF_TEST_TCP=1 ./dist.js` | Publikigas kaj devige rulas retan TCP-validigon |

## 5. Sekvaj planoj

La nuna projekto jam validigis la kunlaborajn manierojn de `wasm-gc`, JS String Builtins, JSPI kaj `cloudflare:sockets`. Poste oni planas surbaze de tio vastigi la kapablojn al sendependaj klientaj bibliotekoj por PostgreSQL kaj Redis:

1. **Bajtaflua tavolo (`mooncf/socket`)**: Transformas la nunan unufojan tekstan peton en ponton por legado kaj skribado de longa konekto binara bajtafluo (`Bytes` / `Uint8Array`), subtenante `secureTransport: "off" | "on" | "starttls"`, pligradigon per `socket.startTls()` kaj traktadon de tempolimoj.
2. **Redis-kliento (`mooncf/redis`)**: Per pura MoonBit realigas fluigan analizon kaj kodadon de RESP2 / RESP3, subtenante `AUTH` / `HELLO`, oftajn komandojn por KV/Hash/List/ZSet, Pipeline kaj `MULTI` / `EXEC`.
3. **PostgreSQL-kliento (`mooncf/pg`)**: Per pura MoonBit realigas Wire Protocol v3, inkluzive de `SSLRequest`, `StartupMessage`, aŭtentigo per Cleartext / MD5 / SCRAM-SHA-256, parametrigitaj demandoj per Simple/Extended Query, transakcioj kaj malkodado de oftaj datumtipoj.

## 6. Referencmaterialoj

- [Oficiala blogo de MoonBit: klarigo pri subteno de JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Oficiala dokumentaro de MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Retejo de la propono pri WebAssembly GC](https://github.com/WebAssembly/gc)
- [Propono pri WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [Propono pri WebAssembly JavaScript Promise Integration (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [Oficiala blogo de V8: Presentado de la WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Malfermfonta retejo de Cloudflare workerd](https://github.com/cloudflare/workerd)
- [Dokumentaro de Cloudflare Workers: TCP-socketoj (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Dokumentaro de Cloudflare Workers: Kongruecflagoj](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Retadreso de la reta demonstraĵo de mooncf](https://mooncf-app.5kk.workers.dev/)
