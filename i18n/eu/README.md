# mooncf

MoonBit `wasm-gc` eta `workerd` bakandutako praktika-proiektu minimala. Une honetan HTTP bideak, JS String Builtins kopia-zeru kateak, JSPI asinkrono `fetch` eta `cloudflare:sockets` TCP konektuak exekutatuta daude; optimizazioaren ondoren `.wasm` tamaina 4,0 KB da (Brotli konprimatuta 1,8 KB).

Oinarri horren gainean, hurrengo urratsek Cloudflare `connect()` inguratuta MoonBit `wasm-gc`-rako PostgreSQL (Wire Protocol v3) eta Redis (RESP2 / RESP3) konektatze-lerro natiboak biltzea aurreratu behar du.

## Testuingurua

Cloudflare Workers eta bere kode-irudiko exekuzio-une `workerd` V8 Isolates gainean funtzionatzen dute, script-paketearen tamainari eta heste-hasieratzearen denborari murrizketa zorrotzak ezarri dizkiete. Ingurune horretan JavaScript ez den lenguailea sartzeak, orain arte, hiru arazotan zati zen:

- **Exekutze-unearen tamaina**: basura-bilketa duen lenguaileek (adibidez Go) normalean exekutzailea eta GC batera `.wasm`-an sartzen dute, eta tamaina askotan megabi batzuk iristen da; Rust-ek tamaina txikiagoa du, baina enplegu-logikan jabetasuna eta `wasm-bindgen` eglutza kudeatu behar dira.
- **Kate-kodeketa/dekodetazio kosta**: Tradicional Wasm-ek ez du kate-mota natiborik, eta JS eta Wasm artean kateak pasatzean memoria linealean UTF-8 / UTF-16 bihurketa eta memoria-kopia egin behar dira.
- **Asinkrono I/O egokipena**: ertzeko logikak `fetch` eta sare-konektuetan oinarritzen da asko, eta Wasm sinkrono tradizionalak ezin du JS `Promise` itxarona zuzenean onartu; Asyncify instramentazioa erabiltzen bada, produktuen tamaina handitu egiten da.

MoonBit eta WebAssembly-ren ezaugarri hiru batera hiru arlo horiek konpontzen dituzte:

- **WasmGC**: objektu-enplegua eta basura-bilketa zuzenean ostalariaren V8 motorra erantzun, eta ez da exekutzailea `.wasm`-an paketa behar.
- **JS String Builtins**: `wasm:js-string` eta `wasm:js/string-constants` bidez, MoonBit `String`-ak zuzenean V8-ko JS kate-objektuei dagokie, kopia-zeru argumentu eta itzulpenak lortuz.
- **JSPI (JavaScript Promise Integration)**: `WebAssembly.Suspending` eta `WebAssembly.promising` bidez, V8-k Wasm deialdu-erpinak geldiarazi eta berreskuratzen ditu, MoonBit-ek ostalariaren asinkrono APIak idazki sinkrono arritsuarekin deitu ahal izateko.

Hasierako `workerd`-k estatik `.wasm` modulua kargatzean JS String Builtins-ek behar zuten konpilazio-aukera ez zuen pasa, eta `wasm:js-string` duen modulua instantziatzeak huts egin zuen. `workerd` berriak (artikulu honetan egiaztatutako `workerd@1.20261216.1` / V8 `16.0.141.12`) `wasm_esm_integration_builtins` bateratasun-marka gehitu du, eta JSPI natiboki eskaintzen du, konbinazio hori lokal eta online osorako funtzionatzen duelako.

## Helburuak

1. Zuzenean desmuntatu eta berrerabil daitekeen MoonBit `wasm-gc` + `workerd` template minimala eskaintzea.
2. `JS String Builtins` kopia-zeru elkartrukea ASCII, txinatarra eta Emoji sorga-bikoteetan egiaztatzea.
3. JSPI bidez asinkrono `fetch` eta `cloudflare:sockets` TCP kanpoko konektuak egiaztatzea.
4. `moon-wasm-opt` tamaina-erabatze parametroak, lokal test automatizatuak eta Cloudflare API argitaratze scriptak ematea, PostgreSQL / Redis konektatze-lerroak biltzeko oinarria ezartzeko.

## Egitura eta tresna-katea

### Deialdu-harremanak

```mermaid
flowchart TD
    Client["HTTP Bezeroa (curl / arakatzailea)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP bideak"]
        WasmJS["src/worker/wasm.js — JSPI bultza (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4,0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"esportatutako funtzioak deitu"| WasmJS
        WasmJS <-->|"kopia-zeru String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI geldiarazi/berreskuratu)"| Upstream
        Wasm -.->|"env.tcp (JSPI geldiarazi/berreskuratu)"| TcpJS
    end

    TcpJS -->|"connect() kanpoko TCP"| TcpSrv["TCP zerbitzua (127.0.0.1:19999 / publikoa)"]
```

`index.js`-k eskaerak jaso eta bideak banatzeaz arduratzen da, `wasm.js`-k `.wasm` instantziatzea eta JSPI bidez asinkrono gaitasunak zuzteaz arduratzen da, kate-prozesatzea eta emaitza-osatzea `_build/mooncf.wasm`-en exekutatzen dira.

### Direktorio-zerrenda

**MoonBit iturria (`src/`)**

- `src/moon.pkg`: oinarrizko pakete-konfigurazioa, `foreign_library` mota eta `wasm-gc` lotu-aukerak adierazten ditu
- `src/app.mbt`: `hello` / `analyze` / `fetch_summary` / `tcp_exchange` esportatzen ditu
- `src/text/`: `text.mbt` eta `moon.pkg`, kate-konbinazioa eta Unicode azterketa
- `src/fetch/`: `fetch.mbt` eta `moon.pkg`, `env.fetch` inportatzen du eta erantzun-laburpena bueltatzen du
- `src/tcp/`：`tcp.mbt` eta `moon.pkg`, `env.tcp` inportatu eta TCP erantzun-laburpena itzuli

**Workerren ostalari-geruza (`src/worker/`)**

- `src/worker/index.js`：`workerd`-ren sarrera-puntua eta HTTP bideratzea
- `src/worker/wasm.js`：wasm instantziatu, eta JSPI bidez `fetch` / `tcp` bildu
- `src/worker/tcp.js`：`cloudflare:sockets`-eko `connect()` irakurketa-idazketa inplementazioa
- `src/worker/upstream.js`：`scheduler.wait()` atzerapenarekin goi-mailako Workerra

**Konfigurazioa eta eskuizkribuak (goiko karpeta eta `lib/`)**

- `workerd.capnp`：`workerd`-ren konfigurazio lokal independentea
- `moon.mod`, `package.json`：MoonBit moduluen eta Bun mendekotasunen zerrendak
- `build.js` / `lib/build.js`：MoonBit konpilatu, `moon-wasm-opt` bidez konprimatu eta Brotli bolumenaren estatistikak egin
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`：inportazio estatikoen egiaztapena eta `workerd`-ren integrazio-probak
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`：`workerd` lokal eta TCP echo zerbitzua abiarazi
- `dist.js` / `lib/cloudflare.js`：Cloudflare API bidez Workerra igo eta linean egiaztatu

### Tresna-katearen bertsioak

| Tresna | Bertsioa |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## IV. Urratsez urrats, eskuak zikindu

### 1. urratsa: lehenik martxan jarri

Dekendentziak instalatu ondoren, exekutatu `./test.js` eta egiaztatu tokiko MoonBit, Bun eta `workerd` modu normalean elkarrekin aritzen direla:

```sh
bun install
./test.js
```

Probak gaindituz gero, irteera honek agertuko da:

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

Bideratzaile bakoitza eskuz eskatzeko, exekutatu `./dev.js` zerbitzu lokalak abiarazteko. Eskuizkribu honek `127.0.0.1:8787` (HTTP) eta `127.0.0.1:19999` (TCP echo) atzemanduko ditu:

```sh
./dev.js
```

Ondoren, `curl` bidez egiaztatu daiteke interfazea:

```sh
# Exekuzio-denborakoa, esportatutako funtzioak eta JSPIren euskarriaren egoera
curl http://127.0.0.1:8787/

# Txinerazko parametroa igorrita, agur-kate bat itzultzen du
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# ASCII, txinera eta Emojiak nahasten dituen kate baten analisia
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST bidez hainbat lerroko testuaren joan-etorria
curl -X POST --data-binary 'line1
Kaixo 👋' http://127.0.0.1:8787/echo

# JSPI bidez goi-mailako atzerapen-interfazea asinkronoki eskatu
curl 'http://127.0.0.1:8787/fetch'

# JSPI eta connect() bidez tokiko 19999 atabaleko TCP echo zerbitzua eskatu
curl 'http://127.0.0.1:8787/tcp'

# TCP bidez HTTP/1.0 eskaera jatorra example.com:80 helbidera bidali
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Errepositorioko kodea <https://mooncf-app.5kk.workers.dev/> helbidean ere deskargatu dago; aurreko komandoetako `http://127.0.0.1:8787` lineako helbidearekin ordezkatuz zuzenean sar daiteke (lineako TCPren mugak 4. urratsean azaltzen dira).

### 2. urratsa: kateen zero-kopia (JS String Builtins)

JS String Builtins gabe, JSak eta Wasm-ek kateak trukatzean memoria lineal bidez kodeketako trukea eta kopiatzea egitea beharrezkoa da. Ezaugarri hau aktibatuta, MoonBit-eko `String`-ek zuzenean V8ko JS kate natiboen erreferentziei dagozkie; funtzioetako parametroak, itzulpenak eta kateen konkatena egitean ez da memoria lineala kopiatzen.

Goiko karpetaetako konfigurazio-fitxategia, `src/moon.pkg`, honako hau da:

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

`foreign_library`-k adierazten du goiko karpeta ostalariak deitzeko liburutegi-modulu gisa konpilatuko dela. `src/text/moon.pkg`, `src/fetch/moon.pkg` eta `src/tcp/moon.pkg` azpigerriak `pkgtype(kind: "library")` gisa deklaratu dira, eta `wasm-gc` estekatzeko aukera berak konfiguratu zaizkie.

`src/app.mbt`-k `#export_name(...)` erabiltzen du sarrera-funtzioa esportatzeko, eta `src/text/text.mbt`-k kateen metodo estandarrak erabiltzen ditu zuzenean:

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

`"Hello 世界 👋"` igorrita, `/analyze`-k honako hau itzultzen du: `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. `👋` Emojik 2 UTF-16 kode-unitate hartzen ditu; beraz, `length()`-ek `11` itzultzen du, eta Unicode kode-puntuen arabera zenbatzen duen `char_length()`-ek `10`. `rev()`-ek ere ez du proxy-pare hausten.

Ostalari-aldeak konpatibilitate-bandera aktibatu behar du `workerd.capnp`-n:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Bandera hori gabe, `workerd`-k `wasm:js-string` inportazio arrunt gisa bilatuko du, eta instantziazioak huts egingo du.

`lib/wasm.js` bidez `_build/mooncf.wasm` deskonpilatuta, inportazio estatiko guztiak ikus daitezke:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 kate-konstante global
```

Alabaina, `workerd` exekutatzean `GET /` eskatuz gero, `WebAssembly.Module.imports()`-ek `env` baino ez du itzuliko, embedder-ak builtins-ak eta kate-konstanteak zuzenean eskaini baititu.

### 3. urratsa: `fetch` asinkronoa (JSPI)

`moonbitlang/core/async`-ek ez du oraindik `wasm-gc`-ren gertaldi-birmaren inplementaziorik; beraz, `@async.sleep` zuzenean deitzeak `sleep() is unimplemented on WASM backend` errorea ematen du. Proiektu honek JSPI erabiltzen du I/O asinkronora konektatzeko: MoonBit aldean funtzio sinkronoen sintaxia mantentzen da, eta itxaronaldian V8k Wasm-en deialdi-estaka pausatu eta berreskuratzen du.

Lehen, `src/fetch/fetch.mbt`-n ostalari import funtzioa `env.fetch` zenbakitzaile sinadura sinkronoarekin adierazi:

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

Ondoren, `src/worker/wasm.js` bi aldeetan JSPI envoltadurak egon daitezten: asinkro importak `WebAssembly.Suspending`-ekin envoltatu, asinkro sarrera-puntua `WebAssembly.promising` bidez `Promise` bat itzultzen duen funtzio gisa esportatu:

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

Eten eta berreskuratze prozesua balioztatzeko, `src/worker/upstream.js`-k `await scheduler.wait(ms)` erabiltzen du benetako asinkro atzerapena eraikitzeko:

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

`/fetch?path=/delay?ms=300&text=...` eskaturik, V8 `fetchSummary` bidez sartzen da Wasm-ra, `host_fetch` deitu eta `Suspending` import-a ukituz uneko stack markoa eteten du; `upstream.js`-ren erantzuna iristera arte, V8 stack markoa berreskuratzen du `summarize`-ra jarraitzen duela eta azkenik `Promise` betetzen duela.

### 4. urratsa: TCP natiboa (`cloudflare:sockets`)

Kanpo-aldetik TCP-k JSPI mekanismo bera erabiltzen du. `src/tcp/tcp.mbt`-k `host_tcp` import-a adierazten du, lehen 64 karaktere moztuz laburpena itzuli ahal izateko:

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

`src/worker/tcp.js`-k Cloudflare Workers-en `connect()` deitu du konektatzen eta fluxu-datuak irakurtzeko/idazteko, irakurketa bakarraren muga `MAX_BYTES = 65536` izanik, amaieran `finally`-n sokea itxiz:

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

`src/worker/wasm.js`-k `tcpExchange` inguruan `try/catch` gehitu du; konektatze-akatsik badago, MoonBit-i `"TCP_ERROR: <errorearen mezuak>"` itzultzen dio.

Tokiko exekuziorako `workerd`-ri tokiko loopback eta saretzako sarbidea uzten behar zaio. `workerd.capnp`-k `internet` zerbitzua konfiguratzen du:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Laguntzaile den `lib/tcp-server.js`-k `127.0.0.1:19999`-n entzuten du, datuak jaso eta `"echo:" + payload` idozten du, eta konektorea ixten du. Tokiko `workerd` bakarrean `/tcp` probak guztiak pasatzen dira; uneko kontu probak Cloudflare online-ean `connect()` exekutatzean `TCP_ERROR: proxy request failed` itzultzen duenez, `./dist.js` lehenetsita online TCP egiaztapena saltzatzen da; `CF_TEST_TCP=1 ./dist.js` bidez behartuta exekuta daiteke.

### 5. urratsa: Tamainaren optimizazioa (`moon-wasm-opt`)

`lib/build.js`-k `release` konpilazioaren ondoren MoonBit lan-katearen `moon-wasm-opt` (Binaryen 125) deitzen du bigarren murrizketarako:

| Fasea | Tamaina |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (2.2 KB txikiago, %35.9 jaitsiera) |
| Brotli konpresioaren ondoren | `1.8 KB` |

Erabilitako komandoak hauek dira:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Parametroen funtzioak hiru taletan banatzen dira:

- `--enable-gc --enable-reference-types --enable-multivalue`: WasmGC, erreferentzia motak eta balio anitzeko itzulpenak gaitzen ditu.
- `-O4 --converge`: maila maximoa optimizazioa, iteratzen tamaina ez aldatzen den arte.
- `--strip-debug --strip-producers --strip-target-features`: debug informazioa eta exekuzio-une metadatu-sekzioak kentzen ditu.

Bi pasataitz gaitu gabe utzi behar dira: `--gto` / `--remove-unused-types` / `--type-merging` `--closed-world` hipotesia behar du, eta ostalari `imports`-ak dituzten liburutegi-modulua hautsi dezake; `--minify-imports` import izenak berriz idazten ditu, `workerd`-ren modulu- eta barneko lotura-hitzarmenak hautsiz.

### 6. urratsa: Bideak, probak eta argitalpena

#### HTTP bideak

| Metodoa | Bidea | Azalpena |
| --- | --- | --- |
| `GET` | `/` | Exekuzio-unearen, wasm export-en eta JSPI euskarriaren informazioa |
| `GET` | `/hello?name=World` | Katea MoonBit-ri pasatuz agurra konbinatu eta itzuli |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 luzeera, kode-puntu kopurua, lehen karakterea, lehen 3 karaktereak, alderantzi emaitza |
| `POST` | `/echo` | Eskaera gorputzeko katea bira-itzulena (POST ez bada `405` itzultzen da) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit JSPI bidez goiko-une `UPSTREAM.fetch` deitu |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit JSPI bidez `cloudflare:sockets` deitu |
| Bestea | Beste bideak | `404` itzultzen du `{ error: "not_found" }` |

#### Probak automatizatuak eta argitalpena

`./test.js` hiru pausoko balioztapena betetzen du: eraikitzea eta tamaina txikitzea egiaztatzea, `wasm:js-string`-en 5 export eta `wasm:js/string-constants` konstanteen azterketa estatikoa, eta `workerd` eta tokiko TCP echo zerbitzua abiarazita `lib/cases.js`-ko HTTP/JSPI/TCP kasu guztiak exekutatzea.

Lineako deployamendua `./dist.js` eta `lib/cloudflare.js`-k Cloudflare Workers REST API v4 modu zuzenean deituz betetzen da, `wrangler` ez da behar. Deployamendua aurretik `~/.config/token/cf.js`-n (edo `CF_CONFIG` bidez bidea zehaztuz) `CF_ID` eta `CF_TOKEN` esportatu behar dira:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "Workers-en editatzeko baimena duen API Tokena";
```

`./dist.js` exekutatzean, eskuizkribuak `.wasm` berridatzi eta optimizatuko du, `mooncf-upstream` eta `mooncf-app` igo, `UPSTREAM`-ari lotu, biendako `workers.dev` azpidomeinua aktibatu, eta ondoren lineako helbidean `onlineCases` egiaztapena egingo du.

#### Ohiko komandoak

| Komandoa | Deskribapena |
| --- | --- |
| `bun install` | Mendekotasunak instalatu (`workerd` barne) |
| `./build.js` | Eraiki, optimizatu eta atera `.wasm`-aren eta Brotli-ren tamaina |
| `./test.js` | Exekutatu eraikuntza, inportazio estatikoak eta tokiko integrazio-probak |
| `./dev.js` | Abiarazi tokiko `workerd` (`127.0.0.1:8787`) eta TCP echo zerbitzua (`127.0.0.1:19999`) |
| `./dist.js` | Argitaratu Cloudflare-n eta exekutatu lineako egiaztapena |
| `CF_TEST_TCP=1 ./dist.js` | Argitaratu eta behartu lineako TCP egiaztapena exekutatzea |

## Bost. Hurrengo urratsak

Proiektuak dagoeneko baliozkotu ditu `wasm-gc`, JS String Builtins, JSPI eta `cloudflare:sockets` elkarrekin erabiltzeko moduak. Aurrerago, horietan oinarrituta, gaitasunak PostgreSQL eta Redis bezero-liburutegi independente bihurtzeko zabaltzea aurreikusten da:

1. **Byte-fluxuaren transferentzia-geruza (`mooncf/socket`)**: Une honetako testu-eskaera bakarra konexio iraunkorreko byte-fluxu binarioetara (`Bytes` / `Uint8Array`) irakurketa- eta idazketa-sarbide bihurtu; `secureTransport: "off" | "on" | "starttls"`, `socket.startTls()`-en eguneratzea eta denbora-mugaren kudeaketa onartu.
2. **Redis bezeroa (`mooncf/redis`)**: MoonBit hutsez RESP2 / RESP3 fluxuaren analisia eta kodetzea inplementatu; `AUTH` / `HELLO`, ohiko KV/Hash/List/ZSet komandoak, Pipeline eta `MULTI` / `EXEC` onartu.
3. **PostgreSQL bezeroa (`mooncf/pg`)**: MoonBit hutsez Wire Protocol v3 inplementatu, `SSLRequest`, `StartupMessage`, Cleartext / MD5 / SCRAM-SHA-256 autentifikazioa, Simple/Extended Query parametrodun kontsultak, transakzioak eta ohiko moten deskodetzea barne.

## Seis. Erreferentziak

- [MoonBit-en blog ofiziala: JS String Builtins-en euskarriari buruzko azalpena](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit-en dokumentazio ofiziala](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC proposamenaren biltegia](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins proposamena](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) proposamena](https://github.com/WebAssembly/js-promise-integration)
- [V8-en blog ofiziala: WebAssembly JSPI API-a aurkezten](https://v8.dev/blog/jspi)
- [Cloudflare workerd-en kode irekiko biltegia](https://github.com/cloudflare/workerd)
- [Cloudflare Workers dokumentazioa: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers dokumentazioa: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf erakustaldi onlinearen helbidea](https://mooncf-app.5kk.workers.dev/)
