# mooncf

MoonBit `wasm-gc` és önálló `workerd` alapú minimális gyakorlati projekt. Jelenleg már működik az HTTP-kiszolgálás, a JS String Builtins nullakopásos karakterlánc-kezelése, a JSPI-alapú aszinkronos `fetch` és a `cloudflare:sockets` TCP-kapcsolata; optimalizálás után a `.wasm` mérete 4,0 KB (Brotli-val tömörítve 1,8 KB).

Ezen az alapon a projekt következő lépése a Cloudflare `connect()` szolgáltatására építve MoonBit `wasm-gc` számára használható natív PostgreSQL- (Wire Protocol v3) és Redis- (RESP2 / RESP3) kapcsolati könyvtárak megvalósítása.

## I. Háttér

A Cloudflare Workers és nyílt forráskódú futtatórendszere, a `workerd` V8-izolátumokban fut, ezért szigorú korlátokat szab a szkriptcsomag méretének és a hidegindítás idejének. Ilyen környezetben a nem JavaScript nyelv bevezetését korábban főként három tényező nehezítette:

- **Futtatókönyvtár mérete**: Gyűjtőcsatornás nyelvek (például Go) esetén általában a futtatókönyvtárat és a gyűjtőcsatornát együtt kell beépíteni a `.wasm` fájlba, ami gyakran több MB méretet eredményez; a Rust mérete ugyan kisebb, de az üzleti logikában kezelni kell a tulajdonjogokat és a `wasm-bindgen` összekötőkódját.
- **Karakterlánc-kódolás és -dekódolás terhe**: A hagyományos Wasm nem rendelkezik natív karakterlánc-típussal, ezért minden JS és Wasm közötti karakterlánc-átadás során UTF-8 / UTF-16 konverziót és memóriamásolást kell végezni a lineáris memóriában.
- **Aszinkron I/O-illesztés**: A peremhálózati logika nagymértékben támaszkodik a `fetch` szolgáltatásra és a hálózati kapcsolatokra; a hagyományos szinkronos Wasm nem tudja közvetlenül várni a JS `Promise`-jét, az Asyncify-beágyazás pedig növeli a végtermék méretét.

A MoonBit három WebAssembly-funkcióval egyszerre oldotta meg ezt a három problémát:

- **WasmGC**: Az objektumok elrendezését és a gyűjtőcsatornát közvetlenül a gazda V8-motor kezeli, így a futtatókönyvtárat nem kell beépíteni a `.wasm` fájlba.
- **JS String Builtins**: A `wasm:js-string` és a `wasm:js/string-constants` segítségével a MoonBit `String` típusa közvetlenül a V8-beli JS-karakterlánc-objektumoknak felel meg, így a paraméterek és a visszatérési értékek nullakopásos módon továbbíthatók.
- **JSPI (JavaScript Promise Integration)**: A `WebAssembly.Suspending` és a `WebAssembly.promising` segítségével a V8 felfüggeszti és folytatja a Wasm-hívásütegét, így a MoonBit hagyományos szinkronos kóddal hívhatja meg a gazda aszinkronos API-jait.

A korábbi `workerd` verziók a statikus `.wasm` modulok betöltésekor nem adták át a JS String Builtins-hez szükséges fordítási beállításokat, ezért a `wasm:js-string` funkciót használó modulok példányosítása sikertelen volt. Az új `workerd` verzió (az itt ellenőrzött `workerd@1.20261216.1` / V8 `16.0.141.12`) hozzáadta a `wasm_esm_integration_builtins` kompatibilitási jelzőt, és natívan biztosítja a JSPI-t is, így ez a kombináció helyben és éles környezetben is teljeskörűen működik.

## II. Célok

1. Egy közvetlenül szétszedhető és újrahasznosítható MoonBit `wasm-gc` + `workerd` minimális projektsablon biztosítása.
2. A `JS String Builtins` nullakopásos interoperabilitásának ellenőrzése ASCII, kínai karakterek és emoji-kódcsere esetén.
3. A JSPI-n keresztüli aszinkronos `fetch` és a `cloudflare:sockets` kimenő TCP-kapcsolat összekapcsolásának ellenőrzése.
4. A `moon-wasm-opt` méretcsökkentő paramétereinek, a helyi automatizált teszteknek és a Cloudflare API-n keresztüli közzétételi szkriptnek a megadása, hogy megalapozzák a későbbi PostgreSQL- és Redis-kapcsolati könyvtárak megvalósítását.

## III. Struktúra és eszközkészlet

### Hívási kapcsolatok

```mermaid
flowchart TD
    Client["HTTP-kliens (curl / böngésző)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP-kiszolgálás"]
        WasmJS["src/worker/wasm.js — JSPI-burkolat (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4,0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM-szolgáltatás-bekötés"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"exportált függvény hívása"| WasmJS
        WasmJS <-->|"nullakopásos String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI-felfüggesztés/folytatás)"| Upstream
        Wasm -.->|"env.tcp (JSPI-felfüggesztés/folytatás)"| TcpJS
    end

    TcpJS -->|"connect() kimenő TCP"| TcpSrv["TCP-szolgáltatás (127.0.0.1:19999 / nyilvános hálózat)"]
```

A `index.js` felelős a kérések fogadásáért és a kiszolgálások irányításáért, a `wasm.js` pedig a `.wasm` példányosításáért, valamint az aszinkronos képességek JSPI-n keresztüli összekapcsolásáért; a karakterlánc-feldolgozás és az eredmények összeállítása a `_build/mooncf.wasm` fájlban történik.

### Könyvtárstruktúra

**MoonBit-forráskód (`src/`)**

- `src/moon.pkg`: Gyökércsomag-konfiguráció, amely deklarálja a `foreign_library` típust és a `wasm-gc` linkelési beállításait
- `src/app.mbt`: Exportálja a `hello` / `analyze` / `fetch_summary` / `tcp_exchange` függvényeket
- `src/text/`: `text.mbt` és `moon.pkg`, karakterlánc-illesztéshez és Unicode-elemzéshez
- `src/fetch/`: `fetch.mbt` és `moon.pkg`, amely importálja az `env.fetch` függvényt, és visszaadja a válasz összefoglalását
- `src/tcp/`: `tcp.mbt` és `moon.pkg`, importálja az `env.tcp`-et, és visszaadja a TCP-válasz összefoglalását

**Worker-gazdarendszer (`src/worker/`)**

- `src/worker/index.js`: a `workerd` belépési pontja és az HTTP-útvonalak
- `src/worker/wasm.js`: inicializálja a WASM-t, és a JSPI segítségével becsomagolja a `fetch`-et / `tcp`-t
- `src/worker/tcp.js`: a `cloudflare:sockets` `connect()` olvasási és írási megvalósítása
- `src/worker/upstream.js`: `scheduler.wait()` késleltetéssel rendelkező upstream Worker

**Konfigurációk és szkriptek (gyökérkönyvtár és `lib/`)**

- `workerd.capnp`: a helyi, önálló `workerd` konfigurációja
- `moon.mod`, `package.json`: a MoonBit-modulok és a Bun-függőségek listája
- `build.js` / `lib/build.js`: a MoonBit fordítása, a `moon-wasm-opt` tömörítése és a Brotli-méret statisztikája
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: statikus importok ellenőrzése és `workerd`-integrációs tesztek
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: helyi `workerd` és TCP echo szolgáltatás indítása
- `dist.js` / `lib/cloudflare.js`: Worker feltöltése a Cloudflare API-n keresztül és online érvényesítés

### Eszközlánc-verziók

| Eszköz | Verzió |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## IV. Lépésről lépésre a gyakorlatban

### 1. lépés: Először elindítjuk

A függőségek telepítése után futtassuk a `./test.js`-t, és ellenőrizzük, hogy a MoonBit, a Bun és a `workerd` helyi példányok helyesen működnek együtt:

```sh
bun install
./test.js
```

A teszt sikeres lefutásánál a kimenet a következő:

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

Ha kézzel szeretnénk megkeresni az egyes útvonalakat, futtathatjuk a `./dev.js`-t a helyi szolgáltatás indításához. A szkript egyszerre figyel `127.0.0.1:8787`-en (HTTP) és `127.0.0.1:19999`-en (TCP echo):

```sh
./dev.js
```

Ezután a `curl`-lal ellenőrizhetjük a végpontokat:

```sh
# Futásidő, exportált függvények és JSPI-támogatás állapota
curl http://127.0.0.1:8787/

# Kínai nyelvű paraméter beadása, üdvözlő sztring visszaküldése
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# ASCII, kínai karakterek és emoji kevert sztring elemzése
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST több soros szöveg oda-vissza
curl -X POST --data-binary 'line1
Szia 👋' http://127.0.0.1:8787/echo

# JSPI-n keresztül aszinkron kérés az upstream késleltető végponthoz
curl 'http://127.0.0.1:8787/fetch'

# JSPI és connect() segítségével a helyi 19999-es porton futó TCP echo szolgáltatás kérdezése
curl 'http://127.0.0.1:8787/tcp'

# Nyers HTTP/1.0 kérés küldése TCP-n keresztül az example.com:80 címre
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

A tároló kódja szintén telepítve van ide: <https://mooncf-app.5kk.workers.dev/>, a fenti parancsokban az `http://127.0.0.1:8787`-et cseréljük ki az online címre, így közvetlenül elérhető (az online TCP korlátjairól lásd a 4. lépést).

### 2. lépés: Másolás nélküli sztringek (JS String Builtins)

JS String Builtins nélkül a JS és a Wasm közötti sztringcsere lineáris memén keresztül történő kód-converziót és másolást igényel. Ennek a funkció engedélyezése után a MoonBit `String`-je közvetlenül a V8 natív JS sztring-referenciájához tartozik, így függvényhívásnál, visszaküldéskor és sztringösszefűzésnél már nem történik lineáris memória másolása.

A gyökér csomag konfigfájla, a `src/moon.pkg`, a következő:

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

A `foreign_library` azt jelzi, hogy a gyökér csomag a host hívásához szánt könyvtármódulként fordítódik. Az `src/text/moon.pkg`, `src/fetch/moon.pkg` és `src/tcp/moon.pkg` alcsoportok `pkgtype(kind: "library")` deklarációval rendelkeznek, és ugyanazokat a `wasm-gc` linkeelési opciókat használják.

Az `src/app.mbt` a `#export_name(...)` segítségével exportálja a belépési függvényt, az `src/text/text.mbt` pedig közvetlenül a szabványos sztringmódszereket használja:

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

Ha `"Hello 世界 👋"`-t adunk át, az `/analyze` a következőt adja vissza: `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Az emoji `👋` 2 UTF-16 kódértéket foglal el, ezért a `length()` `11`, az Unicode kódértékek szerint számoló `char_length()` `10`, és a `rev()` sem töri meg a surrogátpárokat.

A host oldalon be kell kapcsolni a kompatibilitási jelzőt a `workerd.capnp`-ban:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Ha ez a jelző nincs meg, a `workerd` a `wasm:js-string`-et rendes importként keresi, ami a példányosítási hibához vezet.

A `lib/wasm.js`-sal a `_build/mooncf.wasm` elemzésekor minden statikus import látható:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 sztring-constans globális
```

A `workerd` futásidőben a `GET /` hozzáféréskor a `WebAssembly.Module.imports()` csak az `env`-t adja vissza, mivel a beépített függvényeket és a sztringkonstansokat az embedder közvetlenül biztosítja.

### 3. lépés: Aszinkron `fetch` (JSPI)

A `moonbitlang/core/async` jelenleg nem rendelkezik `wasm-gc` eseményköri implementációval, a `@async.sleep` közvetlen meghívása `sleep() is unimplemented on WASM backend` hibát dob. A projekt JSPI-t használ az aszinkron I/O-hez: a MoonBit oldalon szinkron függvénystílust alkalmazunk, a várakozás idején pedig a V8 szünetelteti és visszaállítja a Wasm hívási-stack-ét.

Először a `src/fetch/fetch.mbt` fájlban szinkron aláírás szerint deklálandó a host import függvény `env.fetch`:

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

Ezután a `src/worker/wasm.js` mindkét oldalán elkészítve a JSPI burkolatot: az aszinkron importot `WebAssembly.Suspending`-gel, az aszinkron belépési pontot pedig `WebAssembly.promising`-gel exportálva olyan függvényként, amely `Promise`-t ad vissza:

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

A felfüggesztés és folytatás ellenőrzéséhez a `src/worker/upstream.js` valós aszinkron késleltetést hoz létre `await scheduler.wait(ms)` segítségével:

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

A `/fetch?path=/delay?ms=300&text=...` kérésnél a V8 a `fetchSummary`-n keresztül belép a Wasm-ba, meghívja a `host_fetch`-et, amely a `Suspending` importon felfüggeszti az aktuális stack-keretet; amikor a `upstream.js` válasza visszaérkezik, a V8 visszaállítja a stack-keretet, folytatja a `summarize` futtatását, és végül teljesíti a `Promise`-t.

### 4. lépés: natív TCP (`cloudflare:sockets`)

A kimenő TCP ugyanazt a JSPI mechanizmust használja újra. A `src/tcp/tcp.mbt` deklarációja a `host_tcp` importot, és az első 64 karaktert vágja ki mint összefoglalót:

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

A `src/worker/tcp.js` a Cloudflare Workers `connect()` függvényét hívja meg a kapcsolat létrehozására és az adatfolyam írás-olvasására; az egyszeri olvasás maximális mérete `MAX_BYTES = 65536`, a végén a `finally` blokkban lezárja a socket-et:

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

A `src/worker/wasm.js` a `tcpExchange`-re `try/catch`-t tett rá; ha kapcsolati hiba következik be, a MoonBit felé `"TCP_ERROR: <hibajelzés>"` értéket ad vissza.

A helyi futtatásnál engedélyezni kell, hogy a `workerd` hozzáférjen a helyi loopback-hoz és a hálózathoz. A `workerd.capnp` az `internet` szolgáltatást konfigurálja:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

A társuló `lib/tcp-server.js` figyel a `127.0.0.1:19999`-en, adat érkezése után `"echo:" + payload`-t ír vissza, és lezárja a kapcsolatot. A helyi, önálló `workerd`-en az összes `/tcp` teszt sikeresen lefut; az aktuális teszt-fiók a Cloudflare éles környezetben a `connect()` hívásra `TCP_ERROR: proxy request failed`-t ad vissza, ezért a `./dist.js` alapértelmezés szerint kihagyja az éles TCP ellenőrzést, de a `CF_TEST_TCP=1 ./dist.js` paranccsal kényszerítve futtatható.

### 5. lépés: méretoptimalizálás (`moon-wasm-opt`)

A `lib/build.js` a `release` fordítás után a MoonBit toolchainbe beépített `moon-wasm-opt` (Binaryen 125) hívásával második körben optimalizál:

| Szakasz | Méret |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (2.2 KB csökkentés, 35.9% csökkenés) |
| Brotli tömörítés után | `1.8 KB` |

A használt parancs a következő:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

A paraméterek hatása három csoportba sorolható:

- `--enable-gc --enable-reference-types --enable-multivalue`: WasmGC, referencia-típusok és többértékű visszatérés támogatásának engedélyezése.
- `-O4 --converge`: a legmagasabb szintű optimalizálás, iterálással, amíg a méret nem változik tovább.
- `--strip-debug --strip-producers --strip-target-features`: a debug-információk és a nem futásidejű metaadat-szakaszok eltávolítása.

Két fajta passz nem használható: a `--gto` / `--remove-unused-types` / `--type-merging` a `--closed-world` feltételt igényli, ami megrongálná a host `imports`-szal rendelkező könyvtármódulákat; a `--minify-imports` megátírja az import neveket, megsértve a `workerd` modul- és beépített kötési konvencióit.

### 6. lépés: útválasztás, tesztelés és kiadás

#### HTTP útválasztás

| Módszer | Útvonal | Leírás |
| --- | --- | --- |
| `GET` | `/` | futóidő, wasm exportok és JSPI támogatás információt |
| `GET` | `/hello?name=World` | szöveg átadása MoonBit-ben üdvözlő mondat összetételére, majd visszaküldése |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 hossz, kódpontok száma, első karakter, első 3 karakter, fordított eredmény |
| `POST` | `/echo` | kérelemtest-szöveg oda-vissza (nem POST esetén `405`-t ad vissza) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit JSPI-n keresztül hívja az upstream `UPSTREAM.fetch`-et |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit JSPI-n keresztül hívja a `cloudflare:sockets`-t |
| Egyéb | Egyéb útvonalak | `404`-t ad vissza `{ error: "not_found" }` |

#### Automatizált tesztelés és kiadás

A `./test.js` három lépéses ellenőrzést hajt végre: fordítás és mércsökkenés ellenőrzése, statikus ellenőrzés a `wasm:js-string` 5 exportján és a `wasm:js/string-constants` konstansain, majd `workerd` és helyi TCP echo szolgáltatás indítása a `lib/cases.js` összes HTTP/JSPI/TCP teszteset lefuttatására.

Az éles telepítést a `./dist.js` és a `lib/cloudflare.js` közvetlenül a Cloudflare Workers REST API v4 hívásával végzi el, `wrangler` telepítés nélkül. Telepítés előtt a `~/.config/token/cf.js`-ban (vagy a `CF_CONFIG`-gel megadott útvonalon) exportálandó a `CF_ID` és a `CF_TOKEN`:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API Token Workers szerkesztési jogosultsággal";
```

A `./dist.js` futtatása után a szkript újból fordítja és optimalizálja a `.wasm`-t, feltölti a `mooncf-upstream` és a `mooncf-app` csomagokat, összekapcsolja őket az `UPSTREAM`-mal, aktiválja mindkettő `workers.dev` altartományát, majd az online címen lefuttatja az `onlineCases` ellenőrzéseket.

#### Gyakori parancsok

| Parancs | Leírás |
| --- | --- |
| `bun install` | Függőségek telepítése (tartalmazza a `workerd`-t) |
| `./build.js` | Kompilálás, optimalizálás és `.wasm` + Brotli méret kiírása |
| `./test.js` | Kompilálás, statikus importok és helyi integrációs tesztek futtatása |
| `./dev.js` | Helyi `workerd` indítása (`127.0.0.1:8787`) és TCP echo szolgáltatás (`127.0.0.1:19999`) |
| `./dist.js` | Publikálás a Cloudflare-re és online validálás |
| `CF_TEST_TCP=1 ./dist.js` | Publikálás és online TCP ellenőrzés kényszeres futtatása |

## V. További tervezett lépések

A jelenlegi projekt már bizonyította a `wasm-gc`, a JS String Builtins, a JSPI és a `cloudflare:sockets` együttműködését; a továbbiakban ezt a képesítést önálló PostgreSQL- és Redis klienskönyvtárakká szeretnénk bővíteni:

1. **Byte-stream továbbítási réteg (`mooncf/socket`)**: Az egyszeri szöveges kérelmet hosszú kapcsolatos bináris byte-stream (`Bytes` / `Uint8Array`) olvasás-írás híddá alakítjuk, támogatva a `secureTransport: "off" | "on" | "starttls"` módot, a `socket.startTls()` TLS-emelést és a timeout-kezelést.
2. **Redis kliens (`mooncf/redis`)**: Tiszta MoonBit-ben implementált RESP2 / RESP3 streaming dekódolás és kódolás, támogatva az `AUTH` / `HELLO`-t, a gyakori KV/Hash/List/ZSet parancsokat, a Pipeline-t és a `MULTI` / `EXEC`-t.
3. **PostgreSQL kliens (`mooncf/pg`)**: Tiszta MoonBit-ben implementált Wire Protocol v3, amely tartalmazza az `SSLRequest`-et, a `StartupMessage`-t, a Cleartext / MD5 / SCRAM-SHA-256 hitelesítést, a Simple/Extended Query paraméterezett lekérdezéseket, a tranzakciókat és a gyakori típusok dekódolását.

## VI. Hivatkozások

- [MoonBit hivatalos blog: a JS String Builtins támogatásáról](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit hivatalos dokumentáció](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC javaslat tárház](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins javaslat](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) javaslat](https://github.com/WebAssembly/js-promise-integration)
- [V8 hivatalos blog: A WebAssembly JSPI API bevezetése](https://v8.dev/blog/jspi)
- [Cloudflare workerd nyílt forráskódú tárház](https://github.com/cloudflare/workerd)
- [Cloudflare Workers dokumentáció: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers dokumentáció: Kompatibilitás zászlók](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf online demó](https://mooncf-app.5kk.workers.dev/)
