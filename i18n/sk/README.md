# mooncf

Minimálny praktický projekt s MoonBit `wasm-gc` a samostatným `workerd`. Momentálne fungujú HTTP routovanie, bezkopírovacie reťazce cez JS String Builtins, asynchrónny `fetch` cez JSPI a TCP pripojenia cez `cloudflare:sockets`. Po optimalizácii má `.wasm` veľkosť 4,0 KB (1,8 KB po kompresii Brotli).

Na tomto základe bude projekt ďalej vyvíjať natívne knižnice pripojenia k PostgreSQL (Wire Protocol v3) a Redis (RESP2 / RESP3) pre MoonBit `wasm-gc`, zabalené cez Cloudflare `connect()`.

## I. Kontext

Cloudflare Workers a ich open-source runtime `workerd` bežia na V8 Isolates a kladú prísne obmedzenia na veľkosť skriptov aj čas chladného štartu. Zavedenie jazykov iných než JavaScript do takéhoto prostredia sa v minulosti stretávalo najmä s tromi problémami:

- **Veľkosť runtime**: Jazyky s garbage collection (napr. Go) zvyčajne musia do `.wasm` zabaliť celý runtime aj GC, čo často vedie k veľkosti niekoľkých MB. Rust síce má menšiu veľkosť, no v aplikačnej logike je potrebné riešiť vlastníctvo a spojovací kód `wasm-bindgen`.
- **Náklady na kódovanie a dekódovanie reťazcov**: Bežné Wasm nemá natívny typ reťazca, preto sa pri každom prenosu reťazca medzi JS a Wasm musí v lineárnej pamäti vykonávať konverzia medzi UTF-8 a UTF-16 aj kopírovanie pamäte.
- **Adaptácia asynchrónneho I/O**: Okrajová logika vo veľkej miere využíva `fetch` a sieťové pripojenia. Bežné synchronné Wasm nedokáže priamo čakať na JS `Promise`, zatiaľ čo použitie Asyncify na vloženie instrumentácie zvyšuje veľkosť výsledného súboru.

MoonBit spolu s tromi funkciami WebAssembly tieto tri kategórie problémov vyriešil:

- **WasmGC**: Umiestnenie objektov a garbage collection preberá priamo hostiteľský V8 engine, takže do `.wasm` nie je potrebné zabaliť runtime.
- **JS String Builtins**: Pomocou `wasm:js-string` a `wasm:js/string-constants` sa MoonBit `String` priamo mapuje na objekt JS reťazca vo V8, čo umožňuje prenášať argumenty aj výsledky bez kopírovania.
- **JSPI (JavaScript Promise Integration)**: Pomocou `WebAssembly.Suspending` a `WebAssembly.promising` V8 pozastavuje a obnovuje zásobník Wasm, takže MoonBit môže bežným synchronným spôsobom volať asynchrónne API hostiteľa.

Staršie verzie `workerd` pri načítavaní statických modulov `.wasm` nepredávali kompilačné možnosti potrebné pre JS String Builtins, čo spôsobovalo zlyhanie inštalácie modulov s `wasm:js-string`. Nová verzia `workerd` (v tomto texte overená verzia `workerd@1.20261216.1` / V8 `16.0.141.12`) pridáva kompatibilitný príznak `wasm_esm_integration_builtins` a zároveň natívne poskytuje JSPI, vďaka čomu táto kombinácia funguje lokálne aj v prevádzke.

## II. Ciele

1. Poskytnúť minimálnu šablónu projektu MoonBit `wasm-gc` + `workerd`, ktorú možno priamo rozobrať a opätovne použiť.
2. Overiť bezkopírovaciu interoperabilitu `JS String Builtins` pre ASCII, čínštinu a emoji surrogáty.
3. Overiť prepojenie asynchrónneho `fetch` a vychádzajúcich TCP pripojení cez `cloudflare:sockets` pomocou JSPI.
4. Ukázať parametre na zmenšenie veľkosti `moon-wasm-opt`, lokálne automatizované testy a skript na nasadenie cez Cloudflare API, čím sa vytvoria základy pre neskoršie zabalenie knižníc pripojenia k PostgreSQL / Redis.

## III. Štruktúra a nástrojový reťazec

### Vzťahy volaní

```mermaid
flowchart TD
    Client["HTTP klient (curl / prehliadač)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP routovanie"]
        WasmJS["src/worker/wasm.js — obalka JSPI (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4,0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"volá exportované funkcie"| WasmJS
        WasmJS <-->|"reťazec bez kopírovania (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (pozastavenie/obnovenie JSPI)"| Upstream
        Wasm -.->|"env.tcp (pozastavenie/obnovenie JSPI)"| TcpJS
    end

    TcpJS -->|"vychádzajúce TCP cez connect()"| TcpSrv["TCP služba (127.0.0.1:19999 / verejná sieť)"]
```

`index.js` prijíma požiadavky a rozdeľuje ich podľa routovania, `wasm.js` inicializuje `.wasm` a pomocou JSPI zabezpečuje asynchrónnu interoperabilitu, pričom spracovanie reťazcov a zostavovanie výsledkov prebieha v `_build/mooncf.wasm`.

### Zoznam priečinkov

**Zdrojový kód MoonBit (`src/`)**

- `src/moon.pkg`: Konfigurácia koreňového balíka, ktorá deklaruje typ `foreign_library` a možnosti prepojenia `wasm-gc`
- `src/app.mbt`: Exportuje `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` a `moon.pkg` na spájanie reťazcov a analýzu Unicode
- `src/fetch/`: `fetch.mbt` a `moon.pkg` na import `env.fetch` a vrátenie zhrnutia odpovede
- `src/tcp/`: `tcp.mbt` a `moon.pkg`, importuje `env.tcp` a vracia súhrn TCP odpovede

**Vrstva hostiteľa Worker (`src/worker/`)**

- `src/worker/index.js`: vstupný bod `workerd`
- `src/worker/wasm.js`: Inicializácia wasm a obalenie `fetch` / `tcp` cez JSPI
- `src/worker/tcp.js`: Implementácia čítania a zápisu pre `connect()` z `cloudflare:sockets`
- `src/worker/upstream.js`: Nadradený Worker s oneskorením cez `scheduler.wait()`

**Konfigurácia a skripty (koreňový adresár a `lib/`)**

- `workerd.capnp`: Lokálna nezávislá konfigurácia `workerd`
- `moon.mod`, `package.json`: Zoznam modulov MoonBit a závislostí Bun
- `build.js` / `lib/build.js`: Kompilácia MoonBit, kompresia cez `moon-wasm-opt` a meranie veľkosti Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: Kontrola statických importov a integračné testy `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: Spustenie lokálneho `workerd` a TCP echo služby
- `dist.js` / `lib/cloudflare.js`: Nahrávanie Workeru cez Cloudflare API a online overenie

### Verzia nástrojového reťazca

# Nástroj | Verzia |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## IV. Postup krok za krokom

### Krok 1: Najprv to rozbehnite

Po nainštalovaní závislostí spustite `./test.js` a overte, že lokálne MoonBit, Bun a `workerd` správne spolupracujú:

```sh
bun install
./test.js
```

Po úspešnom prejdení testov sa zobrazí nasledujúci výstup:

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

Ak chcete ručne volať jednotlivé routy, spustite `./dev.js` naštartujte lokálne služby. Skript súčasne počúva na `127.0.0.1:8787` (HTTP) aj `127.0.0.1:19999` (TCP echo):

```sh
./dev.js
```

Následne môžete rozhrania overiť pomocou `curl`:

```sh
# Stav podpory runtime, exportovaných funkcií a JSPI
curl http://127.0.0.1:8787/

# Prejdú sa čínske parametre, vráti sa reťazec pozdravu
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Analýza reťazca so zmesou ASCII, čínš
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST viacriadkového textu tam a späť
curl -X POST --data-binary 'line1
Dobrý deň 👋' http://127.0.0.1:8787/echo

# Asynchrónna požiadavka cez JSPI na rozhranie s oneskorením postranníka (upstream)
curl 'http://127.0.0.1:8787/fetch'

# Požiadavka na lokálnu TCP echo službu na porte 19999 cez JSPI a connect()
curl 'http://127.0.0.1:8787/tcp'

# Odoslanie pôvodnej požiadavky HTTP/1.0 cez TCP na example.com:80
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Kód z úložiska je nasadený aj na <https://mooncf-app.5kk.workers.dev/> – stačí v vyššie uvedených príkazoch nahradiť `http://127.0.0.1:8787` online adresou a bude sa dávať priamy prístup (obmedzenia online TCP pozri v kroku 4).

### Krok 2: Nulové kopírovanie reťazcov (JS String Builtins)

Bez JS String Builtins musí JS a Wasm vymieňať reťazce cez lineárnu pamäť vrátane kódovania a kopírovania. Po zapnutí tejto funkcie sa `String` v MoonBit priamo mapuje na natívnu referenciu JS reťazca v V8 – prenášanie parametrov, návratové hodnoty a concatenácia reťazcov už lineárnu pamäť nekopírujú.

Konfiguračný súbor koreňového balíka `src/moon.pkg` vyzerá takto:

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

`foreign_library` označuje, že koreňový balík sa kompiluje ako modul knižnice pre hostiteľské volania. Podbalíky `src/text/moon.pkg`, `src/fetch/moon.pkg` a `src/tcp/moon.pkg` sú deklarované ako `pkgtype(kind: "library")` a majú rovnaké možnosti prepojenia `wasm-gc`.

`src/app.mbt` používa `#export_name(...)` na export vstupnej funkcie, `src/text/text.mbt` priamo využíva štandardné metódy reťazcov:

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

Po preložením `"Hello 世界 👋"` vracia `/analyze` hodnotu `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Emoji `👋` zaberá 2 kódové jednotky UTF-16, preto `length()` vráti `11`, `char_length()`, ktorá počíta podľa Unicode kódových bodov, vráti `10` a `rev()` nerozdelí dvojicu proxy.

Hostiteľská strana musí v súbore `workerd.capnp` zapnúť kompatibilný príznak:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Ak tento príznak chýba, `workerd` bude `wasm:js-string` hľadať ako bežný import, čo spôsobí zlyhanie inštalácie.

Použitím `lib/wasm.js` na analýzu `_build/mooncf.wasm` uvidíte všetky statické importy:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 globálnych reťazcových konštánt
```

Počas spustenia `workerd` pri prístupe k `GET /` však `WebAssembly.Module.imports()` vráti iba `env`, pretože builtins a reťazcové konštanty už embedder poskytol priamo.

### Krok 3: Asynchrónny `fetch` (JSPI)

`moonbitlang/core/async` zatiaľ neobsahuje implementáciu event loopu pre `wasm-gc`. Priame volanie `@async.sleep` vyvolá chybu `sleep() is unimplemented on WASM backend`. Tento projekt používa JSPI na prístup k asynchrónnemu I/O: na strane MoonBit sa zachováva synchronický zápis funkcií a počas čakania V8 pozastaví a obnoví Wasm zásobník volaní.

Najprv v `src/fetch/fetch.mbt` deklarácia hostiteľskej importovacej funkcie `env.fetch` podľa synchronnej signatúry:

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

Potom v `src/worker/wasm.js` obojstranne pripravte JSPI obal: asynchrónny import sa obalí pomocou `WebAssembly.Suspending`, asynchrónny vstupný bod sa exportuje cez `WebAssembly.promising` ako funkcia vrácajúca `Promise`:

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

Na overenie procesu zavesenia a obnovenia `src/worker/upstream.js` používa `await scheduler.wait(ms)` na vytvorenie skutočného asynchrónneho meškania:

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

Požiadosť `/fetch?path=/delay?ms=300&text=...` – V8 cez `fetchSummary` vstúpi do Wasm, vyvolanie `host_fetch` naráži na import `Suspending` a pozastaví aktuálny rám stohu; keď sa vráti odpoveď z `upstream.js`, V8 obnoví rám stohu, pokračuje v spustení `summarize` a nakoniec splní `Promise`.

### Krok 4: Natívne TCP (`cloudflare:sockets`)

Odchádzajúce TCP opäť využíva rovnaký mechanizmus JSPI. `src/tcp/tcp.mbt` deklaruje import `host_tcp` a vráti zhrnutie prvých 64 znakov:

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

`src/worker/tcp.js` volá `connect()` Cloudflare Workers na vytvorenie spojenia a čítanie/zápis prúdových dát, limit na jedno čítanie je `MAX_BYTES = 65536`, na konci sa v `finally` uzavrie socket:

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

`src/worker/wasm.js` má pre `tcpExchange` obal `try/catch`; pri výjimke spojenia vráti MoonBit `"TCP_ERROR: <správa o chybe>"`.

Lokálne spustenie vyžaduje povolený prístup k `workerd` na lokálnu slučku a sieť. `workerd.capnp` konfiguruje službu `internet`:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Kompletné `lib/tcp-server.js` počúva na `127.0.0.1:19999`, po prijatí dát zapíše späť `"echo:" + payload` a uzavrie spojenie. V lokálnom samostatnom `workerd` prechádzajú všetky testy `/tcp`; aktuálny testovacieho účtu na Cloudflare v produkcii pri spustení `connect()` vracia `TCP_ERROR: proxy request failed`, preto `./dist.js` predvolene preskočí produkčné TCP overovanie; vynútené spustenie je možné cez `CF_TEST_TCP=1 ./dist.js`.

### Krok 5: Optimalizácia veľkosti (`moon-wasm-opt`)

`lib/build.js` po kompilácii `release` spustí `moon-wasm-opt` (Binaryen 125) z MoonBit nástrojového reťazca na sekundárnu optimalizáciu:

| Fáza | Veľkosť |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4,0 KB` (zníženie o 2,2 KB, pokles 35,9 %) |
| Po Brotli kompresii | `1,8 KB` |

Použitý príkaz:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Parametre sú rozdelené do troch skupín:

- `--enable-gc --enable-reference-types --enable-multivalue`: Povoľuje podporu WasmGC, odkazových typov a viacerých vrátených hodnôt.
- `-O4 --converge`: Najvyššia úroveň optimalizácie s iteráciou do bodu, kedy sa veľkosť už nezmení.
- `--strip-debug --strip-producers --strip-target-features`: Odstráni odlažobacie informácie a metadátové segmenty, ktoré nie sú potrebné v runtime.

Dva typy pasí sa nedajú povoliť: `--gto` / `--remove-unused-types` / `--type-merging` vyžadujú predpoklad `--closed-world` a poškodili by knižničné moduly s hostiteľskými `imports`; `--minify-imports` prepíše mená importov, čím poruší zmluvu o moduloch a vestavenej väzbe `workerd`.

### Krok 6: Routing, testovanie a publikovanie

#### HTTP routing

| Metóda | Cesta | Popis |
| --- | --- | --- |
| `GET` | `/` | Informácie o runtime, wasm exportoch a podpore JSPI |
| `GET` | `/hello?name=World` | Reťazec sa preloží do MoonBit, spojí sa do pozdravu a vráti sa |
| `GET` | `/analyze?text=Hello%20世界%20👋` | Dĺžka UTF-16, počet kódových bodov, prvý znak, prvé 3 znaky, obrátený výsledok |
| `POST` | `/echo` | Reťazec z tela požiadavky sa vráti späť (iné metódy vracajú `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit volá horný prís `UPSTREAM.fetch` cez JSPI |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit volá `cloudflare:sockets` cez JSPI |
| Iné | Iné cesty | Vrátia `404` `{ error: "not_found" }` |

#### Automatizované testovanie a publikovanie

`./test.js` postupne dokončí tri kroky overovania: zostavenie a overenie zníženia veľkosti, statická kontrola 5 exportov `wasm:js-string` a konštánt `wasm:js/string-constants`, spustenie `workerd` s lokálnou TCP echo službou a prebežanie všetkých HTTP/JSPI/TCP prípadov v `lib/cases.js`.

Produkčné nasadenie robia `./dist.js` a `lib/cloudflare.js` priazvým volaním Cloudflare Workers REST API v4, nie je potrebné inštalovať `wrangler`. Pred nasadením exportujte v `~/.config/token/cf.js` (alebo cesta špecifikovaná cez `CF_CONFIG`) hodnoty `CF_ID` a `CF_TOKEN`:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API Token s oprávnením upravovať Workers";
```

Po spustení `./dist.js` skript znova skompiluje a optimalizuje `.wasm`, nahraje `mooncf-upstream` a `mooncf-app`, priradí im premennú `UPSTREAM`, zapne ich subdomény na `workers.dev` a následne overí online adresy pomocou `onlineCases`.

#### Bežné príkazy

| Príkaz | Popis |
| --- | --- |
| `bun install` | Nainštaluje závislosti (vrátane `workerd`) |
| `./build.js` | Vytvorí, optimalizuje a vypíše veľkosť `.wasm` a Brotli |
| `./test.js` | Spustí testy zostavenia, statických importov a lokálnej integrácie |
| `./dev.js` | Spustí lokálny `workerd` (`127.0.0.1:8787`) a TCP echo službu (`127.0.0.1:19999`) |
| `./dist.js` | Nasadí riešenie na Cloudflare a spustí online overenie |
| `CF_TEST_TCP=1 ./dist.js` | Nasadí riešenie a vynúti spustenie online TCP overenia |

## V. Ďalší plán

Tento projekt už overil spôsob spolupráce medzi `wasm-gc`, JS String Builtins, JSPI a `cloudflare:sockets`. V budúcnosti na tomto základe rozšírime možnosti o samostatné klienty pre PostgreSQL a Redis:

1. **Vrstva prenosu byteových tokov (`mooncf/socket`)**: Prevedieme súčasnú jednorazovú textovú požiadavku na dlhodobé spojenie s binárnym byteovým tokom (most pre čítanie a zápis `Bytes` / `Uint8Array`). Podporíme `secureTransport: "off" | "on" | "starttls"`, upgrade pomocou `socket.startTls()` a správu časových limitov.
2. **Klient Redis (`mooncf/redis`)**: V čistom MoonBit implementujeme streamové analyzovanie a kódovanie RESP2 / RESP3. Podporíme `AUTH` / `HELLO`, bežné príkazy pre KV/Hash/List/ZSet, Pipeline aj `MULTI` / `EXEC`.
3. **Klient PostgreSQL (`mooncf/pg`)**: V čistom MoonBit implementujeme Wire Protocol v3 vrátane `SSLRequest`, `StartupMessage`, autentifikácie Cleartext / MD5 / SCRAM-SHA-256, parametrizovaných dotazov v režime Simple/Extended, transakcií a dekódovania bežných typov.

## VI. Referencie

- [Oficiálny blog MoonBit: Podpora JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Oficiálna dokumentácia MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Úložisko návrhu WebAssembly GC](https://github.com/WebAssembly/gc)
- [Návrh WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [Návrh WebAssembly JavaScript Promise Integration (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [Oficiálny blog V8: Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Open-source úložisko Cloudflare workerd](https://github.com/cloudflare/workerd)
- [Dokumentácia Cloudflare Workers: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Dokumentácia Cloudflare Workers: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Online ukážka mooncf](https://mooncf-app.5kk.workers.dev/)
