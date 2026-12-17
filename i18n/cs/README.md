# mooncf

Minimální praktický projekt MoonBit `wasm-gc` se samostatným `workerd`. V současnosti již fungují HTTP směrování, bezkopírovací řetězce pomocí JS String Builtins, asynchronní `fetch` prostřednictvím JSPI i TCP spojení s `cloudflare:sockets`. Po optimalizaci má `.wasm` velikost 4,0 KB (1,8 KB po kompresi Brotli).

Na tomto základě bude projekt v další fázi implementovat nativní knihovny pro připojení k PostgreSQL (Wire Protocol v3) a Redis (RESP2 / RESP3), které MoonBit `wasm-gc` využije prostřednictvím Cloudflare `connect()`.

## I. Kontext

Cloudflare Workers a jejich open-source runtime `workerd` běží na V8 Isolates a mají přísná omezení velikosti skriptového balíčku i doby studeného startu. Zařazení jazyků jiných než JavaScript do takového prostředí dříve naráželo především na tři problémy:

- **Velikost runtime**: Jazyky s garbage collection (například Go) obvykle musí do `.wasm` zabudovat celý runtime i GC, což často vede k velikosti několika MB. Rust má sice menší velikost, ale obchodní logika musí řešit ownership a spojovací kód `wasm-bindgen`.
- **Náklady na kódování a dekódování řetězců**: Standardní Wasm nemá nativní typ řetězce, takže při každém předání řetězce mezi JS a Wasm je nutné v lineární paměti převádět mezi UTF-8 a UTF-16 a kopírovat data.
- **Přizpůsobení asynchronnímu I/O**: Okrajová logika ve velké míře využívá `fetch` a síťová spojení. Standardní synchronní Wasm nemůže přímo čekat na JS `Promise`, zatímco instrumentace pomocí Asyncify zase zvyšuje velikost výstupního souboru.

MoonBit spolu se třemi funkcemi WebAssembly tyto tři problémy současně vyřešil:

- **WasmGC**: Uspořádání objektů a garbage collection jsou zcela svěřeny hostitelskému enginu V8, takže není nutné zabudovat runtime do `.wasm`.
- **JS String Builtins**: Díky `wasm:js-string` a `wasm:js/string-constants` odpovídá `String` v MoonBit přímo objektu JS String ve V8, což umožňuje předávání a vracení hodnot bez kopírování.
- **JSPI (JavaScript Promise Integration)**: Pomocí `WebAssembly.Suspending` a `WebAssembly.promising` V8 pozastavuje a obnovuje zásobník Wasm, takže MoonBit může běžným synchronním způsobem volat asynchronní API hostitele.

Původní `workerd` při načítání statických modulů `.wasm` nepředával kompilační možnosti potřebné pro JS String Builtins, což způsobovalo selhání při vytváření instancí modulů s `wasm:js-string`. Nová verze `workerd` (v tomto článku ověřená verze `workerd@1.20261216.1` / V8 `16.0.141.12`) přidala kompatibilitní příznak `wasm_esm_integration_builtins` a zároveň nativně poskytuje JSPI, takže lze tuto kombinaci plně spouštět lokálně i v produkčním prostředí.

## II. Cíle

1. Poskytnout přímo použitelnou a rozdělitelnou minimální šablonu projektu MoonBit `wasm-gc` + `workerd`.
2. Ověřit bezkopírovací interoperabilitu pomocí `JS String Builtins` pro ASCII, čínštinu i emoji v rámci surrogate párů.
3. Ověřit propojení asynchronního `fetch` a odchozích TCP spojení pomocí `cloudflare:sockets` prostřednictvím JSPI.
4. Uvést parametry pro zmenšení velikosti pomocí `moon-wasm-opt`, lokální automatizované testy a skript pro nasazení přes Cloudflare API, čímž se vytvoří základ pro následné zabalení knihoven pro připojení k PostgreSQL / Redis.

## III. Struktura a nástrojový řetězec

### Vztahy volání

```mermaid
flowchart TD
    Client["HTTP klient (curl / prohlížeč)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP směrování"]
        WasmJS["src/worker/wasm.js — obálka pro JSPI (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4,0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"volá exportovanou funkci"| WasmJS
        WasmJS <-->|"řetězce bez kopírování (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI pozastavení/obnovení)"| Upstream
        Wasm -.->|"env.tcp (JSPI pozastavení/obnovení)"| TcpJS
    end

    TcpJS -->|"connect() odchozí TCP"| TcpSrv["služba TCP (127.0.0.1:19999 / veřejná síť)"]
```

`index.js` zajišťuje příjem požadavků a směrování, `wasm.js` vytváří instanci `.wasm` a pomocí JSPI propojuje asynchronní funkce, zpracování řetězců a sestavování výsledků probíhá v `_build/mooncf.wasm`.

### Seznam adresářů

**Zdrojový kód MoonBit (`src/`)**

- `src/moon.pkg`: konfigurace kořenového balíčku, deklaruje typ `foreign_library` a propojovací možnosti `wasm-gc`
- `src/app.mbt`: exportuje `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` a `moon.pkg`, spojování řetězců a analýza Unicode
- `src/fetch/`: `fetch.mbt` a `moon.pkg`, importuje `env.fetch` a vrací souhrn odpovědi
- `src/tcp/`: `tcp.mbt` a `moon.pkg`, importují `env.tcp` a vracejí souhrn odpovědí TCP

**Vrstva hostitele Workerů (`src/worker/`)**

- `src/worker/index.js`: vstupní bod `workerd` a směrování HTTP
- `src/worker/wasm.js`: inicializace wasm a obalení `fetch` / `tcp` pomocí JSPI
- `src/worker/tcp.js`: implementace `connect()` a čtení/zápisu pro `cloudflare:sockets`
- `src/worker/upstream.js`: upstreamový Worker se zpožděním pomocí `scheduler.wait()`

**Konfigurace a skripty (kořenový adresář a `lib/`)**

- `workerd.capnp`: lokální nezávislá konfigurace `workerd`
- `moon.mod`, `package.json`: seznam modulů MoonBit a závislostí Bun
- `build.js` / `lib/build.js`: kompilace MoonBit, komprese `moon-wasm-opt` a statistiky velikosti Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: kontrola statických importů a integrační testy `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: spuštění místního `workerd` a TCP echo služby
- `dist.js` / `lib/cloudflare.js`: nahrání Workeru přes Cloudflare API a online ověření

### Verze nástrojového řetězce

| Nástroj | Verze |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## IV. Postupná implementace

### Krok 1: Nejdříve vše spustit

Po nainstalování závislostí spusťte `./test.js` a ověřte, že MoonBit, Bun i `workerd` na vašem stroji správně spolupracují:

```sh
bun install
./test.js
```

Po úspěšném testu se zobrazí následující výstup:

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

Pokud chcete jednotlivé směrovače otestovat ručně, spusťte `./dev.js`, který aktivuje místní služby. Tento skript bude současně naslouchat na `127.0.0.1:8787` (HTTP) a `127.0.0.1:19999` (TCP echo):

```sh
./dev.js
```

Následně můžete rozhraní ověřit pomocí `curl`:

```sh
# Stav běhu, exportovaných funkcí a podpory JSPI
curl http://127.0.0.1:8787/

# Předání čínského parametru, vrácení pozdravného řetězce
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Analýza řetězce obsahujícího ASCII, čínštinu a emoji
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# Obousměrné odeslání víceřádkového textu pomocí POST
curl -X POST --data-binary 'line1
Ahoj 👋' http://127.0.0.1:8787/echo

# Asynchronní požadavek na zpožděné upstreamové rozhraní prostřednictvím JSPI
curl 'http://127.0.0.1:8787/fetch'

# Požadavek na místní TCP echo službu na portu 19999 prostřednictvím JSPI a connect()
curl 'http://127.0.0.1:8787/tcp'

# Odeslání původního požadavku HTTP/1.0 na example.com:80 prostřednictvím TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Kód úložiště je rovněž nasazen na <https://mooncf-app.5kk.workers.dev/>. Stačí v uvedených příkazech nahradit `http://127.0.0.1:8787` online adresou a můžete přímo přistupovat (omezení online TCP jsou popsána v kroku 4).

### Krok 2: Nulová kopie řetězců (JS String Builtins)

Bez JS String Builtins vyžaduje výměna řetězců mezi JS a Wasm kódování a kopírování přes lineární paměť. Po zapnutí této funkce odpovídá `String` v MoonBit přímo nativní referenci na JS řetězec v V8 – předávání argumentů, vracení hodnot i spajování řetězců už nekopíruje přes lineární paměť.

Konfigurační soubor kořenového balíčku `src/moon.pkg` má následující podobu:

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

`foreign_library` označuje, že kořenový balíček se kompiluje do knihovního modulu pro volání hostitelem. Podbalíčky `src/text/moon.pkg`, `src/fetch/moon.pkg` a `src/tcp/moon.pkg` jsou deklarované jako `pkgtype(kind: "library")` a mají nakonfigurovány stejné možnosti propojování `wasm-gc`.

`src/app.mbt` exportuje vstupní funkci pomocí `#export_name(...)`, zatímco `src/text/text.mbt` používá přímo standardní metody řetězců:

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

Při zadání `"Hello 世界 👋"` vrací `/analyze` výsledek `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Emoji `👋` zabírá 2 UTF-16 kódové jednotky, proto `length()` vrací `11`, `char_length()` počítající podle Unicode kódových bodů vrací `10` a `rev()` nepoškodí surrogatní páry.

Na straně hostitele je třeba v `workerd.capnp` zapnout kompat

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Pokud chybí tento přepínač, `workerd` bude `wasm:js-string` vyhledávat jako běžný import, což způsobí selhání inicializace.

Analýzou `_build/mooncf.wasm` pomocí `lib/wasm.js` lze zobrazit všechny statické importy:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 globálních řetězcových konstant
```

Při přístupu k `GET /` za běhu `workerd` však `WebAssembly.Module.imports()` vrátí pouze `env`, protože builtins i řetězcové konstanty přímo poskytuje embedder.

### Krok 3: Asynchronní `fetch` (JSPI)

`moonbitlang/core/async` v současnosti neobsahuje implementaci event loopu pro `wasm-gc`. Přímé volání `@async.sleep` vyvolá chybu `sleep() is unimplemented on WASM backend`. Tento projekt využívá JSPI pro napojení asynchronního I/O: na straně MoonBit se zachovává synchronní zápis funkcí, během čekání pak V8 pozastavuje a obnovuje zásobník volání Wasm.

Nejprve v `src/fetch/fetch.mbt` deklarujte podle synchronního podpisu hostitelskou importovanou funkci `env.fetch`:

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

Následně v `src/worker/wasm.js` obalte obě strany pomocí JSPI: asynchronní import zabalte do `WebAssembly.Suspending`, asynchronní vstupní bod exportujte pomocí `WebAssembly.promising` jako funkci vracející `Promise`:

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

Pro ověření procesu pozastavení a obnovení používá `src/worker/upstream.js` konstrukci `await scheduler.wait(ms)` k vybudování skutečného asynchronního zpoždění:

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

Při požadavku na `/fetch?path=/delay?ms=300&text=...` V8 prostřednictvím `fetchSummary` vstoupí do Wasm, zavolá `host_fetch` a při zásahu importu `Suspending` pozastaví aktuální rámec zásobníku; jakmile `upstream.js` vrátí odpověď, V8 obnoví rámec, pokračuje v provádění `summarize` a nakonec splní `Promise`.

### Krok 4: Nativní TCP (`cloudflare:sockets`)

Odchozí TCP využívá stejný mechanismus JSPI. `src/tcp/tcp.mbt` deklaruje import `host_tcp` a ořízne prvních 64 znaků pro vrácení souhrnu:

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

`src/worker/tcp.js` volá `connect()` Cloudflare Workers pro navázání spojení a čtení/zápis datového proudu; horní hranice jednoho čtení je `MAX_BYTES = 65536` a po skončení se socket uzavře v bloku `finally`:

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

`src/worker/wasm.js` obaluje `tcpExchange` do `try/catch`; při výjimce spojení vrátí MoonBit `"TCP_ERROR: <zpráva o chybě>"`.

Pro místní spuštění je nutné povolit `workerd` přístup k místní smyčce a síti. Konfigurace `workerd.capnp` nastavuje službu `internet`:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Doprovodný `lib/tcp-server.js` naslouchá na `127.0.0.1:19999`, po přijetí dat odešle zpět `"echo:" + payload` a uzavře spojení. Při místním samostatném spuštění `workerd` projdou všechny testy `/tcp`; aktuální testovací účet v produkčním prostředí Cloudflare při volání `connect()` vrací `TCP_ERROR: proxy request failed`, proto `./dist.js` výchoze přeskočí ověření TCP v produkci. Vynutit jej lze příkazem `CF_TEST_TCP=1 ./dist.js`.

### Krok 5: Optimalizace velikosti (`moon-wasm-opt`)

`lib/build.js` po kompilaci `release` zavolá `moon-wasm-opt` (Binaryen 125) ze toolchainu MoonBit pro sekundární optimalizaci:

| Fáze | Velikost |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (snížení o 2.2 KB, pokles 35.9 %) |
| Po kompresi Brotli | `1.8 KB` |

Použité příkazy jsou následující:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Parametry lze rozdělit do tří skupin:

- `--enable-gc --enable-reference-types --enable-multivalue`: zapíná podporu WasmGC, referenčních typů a více návratových hodnot.
- `-O4 --converge`: optimalizace na nejvyšší úrovni s iteracemi do stabilizace velikosti.
- `--strip-debug --strip-producers --strip-target-features`: odstraňuje ladící informace a nespouštěcí metadatové sekce.

Dvě kategorie passů nelze povolit: `--gto` / `--remove-unused-types` / `--type-merging` vyžadují předpoklad `--closed-world` a naruší knihovnové moduly s hostitelskými `imports`; `--minify-imports` přejmenuje importy a poruší konvence o modulech a vestavěných vazbách v `workerd`.

### Krok 6: Směrování, testování a nasazení

#### Směrování HTTP

| Metoda | Cesta | Popis |
| --- | --- | --- |
| `GET` | `/` | Informace o runtime, Wasm exportech a podpoře JSPI |
| `GET` | `/hello?name=World` | Řetězec se předá do MoonBitu, který ho spojí s pozdravem a vrátí výsledek |
| `GET` | `/analyze?text=Hello%20世界%20👋` | Délka v UTF-16, počet kódových bodů, první znak, prvních 3 znaky, výsledek reverze |
| `POST` | `/echo` | Přejímka a vrácení řetězce z těla požadavku (jiná metoda než POST vrátí `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit přes JSPI volá upstream `UPSTREAM.fetch` |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit přes JSPI volá `cloudflare:sockets` |
| Ostatní | Jiné cesty | Vrátí `404` `{ error: "not_found" }` |

#### Automatizované testování a nasazení

`./test.js` postupně provede tři ověřovací kroky: sestavení a kontrolu snížení velikosti, statickou kontrolu 5 exportů `wasm:js-string` a konstant `wasm:js/string-constants`, a spuštění `workerd` s lokální TCP echo službou pro provedení všech HTTP/JSPI/TCP případů v `lib/cases.js`.

Nasazení do produkce zajišťují `./dist.js` a `lib/cloudflare.js` přímým voláním Cloudflare Workers REST API v4, není nutné instalovat `wrangler`. Před nasazením exportujte `CF_ID` a `CF_TOKEN` v `~/.config/token/cf.js` (nebo uveďte cestu pomocí `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API Token s oprávněním k úpravám ve službě Workers";
```

Při spuštění `./dist.js` skript znovu přeloží a optimalizuje soubor `.wasm`, nahraje `mooncf-upstream` a `mooncf-app`, propojí je s `UPSTREAM`, zapne jejich subdomény `workers.dev` a následně ověří online adresy pomocí `onlineCases`.

#### Běžné příkazy

| Příkaz | Popis |
| --- | --- |
| `bun install` | Nainstaluje závislosti (včetně `workerd`) |
| `./build.js` | Sestaví, optimalizuje a vypíše velikosti souborů `.wasm` a Brotli |
| `./test.js` | Spustí testy sestavení, statických importů a lokální integrace |
| `./dev.js` | Spustí lokální `workerd` (`127.0.0.1:8787`) a TCP echo službu (`127.0.0.1:19999`) |
| `./dist.js` | Nasadí do Cloudflare a spustí online ověření |
| `CF_TEST_TCP=1 ./dist.js` | Nasadí a vynutí spuštění online TCP ověření |

## Pět. Plány do budoucna

V současnosti již projekt ověřil spolupráci mezi `wasm-gc`, JS String Builtins, JSPI a `cloudflare:sockets`. V budoucnu plánujeme na tomto základě rozšířit funkčnost o samostatné klienty pro PostgreSQL a Redis:

1. **Vrstva pro přenos datových toků (`mooncf/socket`)**: Současné jednorázové textové požadavky převede na můstek pro čtení a zápis binárních datových toků (`Bytes` / `Uint8Array`) přes dlouhodobé spojení. Podporuje `secureTransport: "off" | "on" | "starttls"`, upgrade pomocí `socket.startTls()` a zpracování překročení časového limitu.
2. **Klient Redis (`mooncf/redis`)**: Čistě v MoonBitu implementuje streamové zpracování a kódování protokolů RESP2 / RESP3. Podporuje `AUTH` / `HELLO`, běžné příkazy pro KV/Hash/List/ZSet, Pipeline i `MULTI` / `EXEC`.
3. **Klient PostgreSQL (`mooncf/pg`)**: Čistě v MoonBitu implementuje Wire Protocol v3 včetně `SSLRequest`, `StartupMessage`, autentizace Cleartext / MD5 / SCRAM-SHA-256, parametrizovaných dotazů v režimu Simple/Extended Query, transakcí a dekódování běžných typů.

## Šest. Reference

- [Blog MoonBit: Podpora JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Oficiální dokumentace MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Úložiště návrhu WebAssembly GC](https://github.com/WebAssembly/gc)
- [Návrh WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [Návrh WebAssembly JavaScript Promise Integration (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [Blog V8: Představujeme WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Otevřené úložiště Cloudflare workerd](https://github.com/cloudflare/workerd)
- [Dokumentace Cloudflare Workers: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Dokumentace Cloudflare Workers: Kompatibilnostní příznaky](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Online ukázka mooncf](https://mooncf-app.5kk.workers.dev/)
