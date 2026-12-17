# mooncf

Minimalny projekt praktyczny łączący MoonBit `wasm-gc` z niezależnym `workerd`. Obecnie działają: routowanie HTTP, bezkopiowe ciągi znaków JS String Builtins, asynchroniczny `fetch` przez JSPI oraz połączenia TCP za pomocą `cloudflare:sockets`. Po optymalizacji rozmiar `.wasm` wynosi 4.0 KB (1.8 KB po kompresji Brotli).

Na tej podstawie kolejnym krokiem projektu będzie stworzenie natywnych bibliotek połączeń z PostgreSQL (Wire Protocol v3) i Redis (RESP2 / RESP3) dla MoonBit `wasm-gc`, opakowanych na bazie Cloudflare `connect()`.

## 1. Tło

Cloudflare Workers oraz jego open-source'owy silnik `workerd` działają w izolowanych środowiskach V8, z rygorystycznymi limitami dotyczącymi rozmiaru pakietu skryptu i czasu zimnego startu. Wprowadzanie języków innych niż JavaScript w takim środowisku dotychczas napotykało głównie na trzy problemy:

- **Rozmiar środowiska wykonawczego**: języki z odśmiecaniem pamięci (np. Go) zazwyczaj wymagają wkomplikowania zarówno runtime'u, jak i GC do `.wasm`, co często prowadzi do rozmiaru rzędu kilku MB. Chociaż Rust ma niewielki rozmiar, w logice biznesowej trzeba radzić sobie z własnością oraz kodem łączącym `wasm-bindgen`.
- **Narzut kodowania i dekodowania ciągów znaków**: tradycyjne Wasm nie posiada natywnego typu ciągu znaków, więc przy każdym przekazywaniu ciągu między JS a Wasm konieczna jest konwersja UTF-8 / UTF-16 oraz kopiowanie danych w pamięci liniowej.
- **Adaptacja asynchronicznego I/O**: logika brzegowa w dużym stopniu opiera się na `fetch` i połączeniach sieciowych. Tradycyjne synchroniczne Wasm nie może bezpośrednio oczekiwać na `Promise` z JS, a zastosowanie instrumentacji Asyncify dodatkowo zwiększa rozmiar produktu końcowego.

MoonBit wraz z trzema funkcjonalnościami WebAssembly rozwiązuje wszystkie te trzy problemy:

- **WasmGC**: układ obiektów i odśmiecanie pamięci są w całości zarządzane przez hostujący silnik V8, dzięki czemu nie trzeba pakować runtime'u do `.wasm`.
- **JS String Builtins**: dzięki `wasm:js-string` i `wasm:js/string-constants` typ `String` w MoonBit jest bezpośrednio mapowany na obiekty ciągów znaków JS w V8, co umożliwia przekazywanie i zwracanie wartości bez kopiowania.
- **JSPI (JavaScript Promise Integration)**: za pomocą `WebAssembly.Suspending` i `WebAssembly.promising` silnik V8 wstrzymuje i wznawia stos wywołań Wasm, co pozwala pisać w MoonBit zwykły synchroniczny kod wywołujący asynchroniczne API hosta.

Wcześniejsze wersje `workerd` podczas ładowania statycznych modułów `.wasm` nie przekazywały opcji kompilacji wymaganych przez JS String Builtins, co powodowało niepowodzenie instancjonowania modułów z `wasm:js-string`. Nowa wersja `workerd` (wersja zweryfikowana w tym tekście: `workerd@1.20261216.1` / V8 `16.0.141.12`) wprowadziła flagę kompatybilności `wasm_esm_integration_builtins` oraz natywne wsparcie JSPI, dzięki czemu całe rozwiązanie działa poprawnie zarówno lokalnie, jak i w produkcji.

## 2. Cele

1. Udostępnienie minimalnego szablonu projektu MoonBit `wasm-gc` + `workerd`, który można bezpośrednio rozdzielić i ponownie wykorzystać.
2. Zweryfikowanie bezkopiowej interoperacyjności `JS String Builtins` dla znaków ASCII, chińskich oraz par zastępczych emoji.
3. Zweryfikowanie asynchronicznego `fetch` oraz wychodzących połączeń TCP za pomocą `cloudflare:sockets` z mostkiem JSPI.
4. Przedstawienie parametrów `moon-wasm-opt` do redukcji rozmiaru, lokalnych testów zautomatyzowanych oraz skryptu publikowania przez Cloudflare API, co stanowi solidną podstawę do późniejszego opakowania bibliotek połączeń z PostgreSQL / Redis.

## 3. Struktura i narzędzia

### Relacje wywołań

```mermaid
flowchart TD
    Client["Klient HTTP (curl / przeglądarka)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — routowanie HTTP"]
        WasmJS["src/worker/wasm.js — opakowanie JSPI (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — powiązanie usługi UPSTREAM"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"wywołuje eksportowaną funkcję"| WasmJS
        WasmJS <-->|"ciąg znaków bez kopiowania (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (wstrzymanie/wznowienie JSPI)"| Upstream
        Wasm -.->|"env.tcp (wstrzymanie/wznowienie JSPI)"| TcpJS
    end

    TcpJS -->|"connect() — wychodzące TCP"| TcpSrv["Usługa TCP (127.0.0.1:19999 / sieć publiczna)"]
```

`index.js` odpowiada za odbieranie żądań i dystrybucję do odpowiednich tras, `wasm.js` za instancjonowanie `.wasm` oraz mostkowanie możliwości asynchronicznych za pomocą JSPI, natomiast przetwarzanie ciągów znaków i składanie wyników odbywa się w `_build/mooncf.wasm`.

### Spis katalogów

**Kod źródłowy MoonBit (`src/`)**

- `src/moon.pkg`: konfiguracja pakietu głównego, deklarująca typ `foreign_library` oraz opcje linkowania `wasm-gc`
- `src/app.mbt`: eksportuje `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` i `moon.pkg` — łączenie ciągów znaków oraz analiza Unicode
- `src/fetch/`: `fetch.mbt` i `moon.pkg` — import `env.fetch` i zwracanie podsumowania odpowiedzi
- `src/tcp/`: `tcp.mbt` i `moon.pkg`, importują `env.tcp` i zwracają podsumowanie odpowiedzi TCP

**Warstwa hosta Worker (`src/worker/`)**

- `src/worker/index.js`: punkt wejściowy `workerd` i routery HTTP
- `src/worker/wasm.js`: instancjonuje WebAssembly i opakowuje `fetch` / `tcp` za pomocą JSPI
- `src/worker/tcp.js`: implementacja odczytu i zapisu dla `connect()` z `cloudflare:sockets`
- `src/worker/upstream.js`: Worker upstream z opóźnieniem `scheduler.wait()`

**Konfiguracja i skrypty (katalog główny i `lib/`)**

- `workerd.capnp`: lokalna, niezależna konfiguracja `workerd`
- `moon.mod`, `package.json`: lista modułów MoonBit i zależności Bun
- `build.js` / `lib/build.js`: kompilacja MoonBit, kompresja `moon-wasm-opt` i statystyki rozmiaru z Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: sprawdzanie statycznych importów i testy integracyjne `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: uruchomienie lokalnego `workerd` i serwera echo TCP
- `dist.js` / `lib/cloudflare.js`: przesyłanie Workera przez API Cloudflare i weryfikacja online

### Wersje narzędzi

| Narzędzie | Wersja |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## IV. Krok po kroku w praktyce

### Krok 1: Uruchomienie

Po zainstalowaniu zależności uruchom `./test.js`, aby upewnić się, że lokalne MoonBit, Bun i `workerd` współpracują poprawnie:

```sh
bun install
./test.js
```

Po pomyślnym teście wyświetli się następujący komunikat:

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

Jeśli chcesz ręcznie wywołać poszczególne routery, uruchom `./dev.js`, aby uruchomić lokalny serwer. Skrypt ten nasłuchuje jednocześnie na `127.0.0.1:8787` (HTTP) i `127.0.0.1:19999` (echo TCP):

```sh
./dev.js
```

Następnie można zweryfikować interfejs za pomocą `curl`:

```sh
# Status czasu wykonania, eksportowanych funkcji i obsługi JSPI
curl http://127.0.0.1:8787/

# Przekazanie parametru po chińsku, zwrot powitalnego ciągu znaków
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Analiza ciągu znaków mieszającego ASCII, chiński i emoji
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# Wielowierszowy tekst wysłany i odebrany metodą POST
curl -X POST --data-binary 'line1
Cześć 👋' http://127.0.0.1:8787/echo

# Asynchroniczne żądanie do interfejsu upstream z opóźnieniem za pomocą JSPI
curl 'http://127.0.0.1:8787/fetch'

# Żądanie do lokalnego serwera echo TCP na porcie 19999 za pomocą JSPI i `connect()`
curl 'http://127.0.0.1:8787/tcp'

# Wysłanie surowego żądania HTTP/1.0 do example.com:80 przez TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Kod z repozytorium został również wdrożony pod adresem <https://mooncf-app.5kk.workers.dev/>. Wystarczy zastąpić `http://127.0.0.1:8787` w powyższych poleceniach adresem online, aby uzyskać bezpośredni dostęp (ograniczenia TCP w wersji online opisano w kroku 4).

### Krok 2: Zero-kopiowanie ciągów znaków (JS String Builtins)

Bez JS String Builtins wymiana ciągów znaków między JS a WebAssembly wymaga kodowania i kopiowania w pamięci liniowej. Po włączeniu tej funkcji `String` w MoonBit bezpośrednio odpowiada referencji do natywnego ciągu znaków JS w V8, dzięki czemu przekazywanie parametrów, zwracanie wartości i konkatenacja nie wymagają już kopiowania w pamięci liniowej.

Plik konfiguracyjny pakietu głównego `src/moon.pkg` wygląda następująco:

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

`foreign_library` oznacza, że pakiet główny jest kompilowany jako moduł biblioteki wywoływany przez hosta. Podpakiety `src/text/moon.pkg`, `src/fetch/moon.pkg` i `src/tcp/moon.pkg` są zadeklarowane jako `pkgtype(kind: "library")` i mają skonfigurowane te same opcje linkowania `wasm-gc`.

`src/app.mbt` używa `#export_name(...)` do eksportu funkcji wejściowej, a `src/text/text.mbt` bezpośrednio korzysta ze standardowych metod obsługi ciągów znaków:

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

Po przekazaniu `"Hello 世界 👋"` interfejs `/analyze` zwraca `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Emoji `👋` zajmuje 2 jednostki kodowe UTF-16, dlatego `length()` zwraca `11`, a `char_length()`, licząca punkty kodowe Unicode, zwraca `10`. Funkcja `rev()` nie uszkadza również par zastępczych.

Po stronie hosta w pliku `workerd.capnp` należy włączyć flagę kompatybilności:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Bez tej flagi `workerd` potraktuje `wasm:js-string` jako zwykły import i spróbuje go znaleźć, co spowoduje błąd instancjonowania.

Analizując `_build/mooncf.wasm` za pomocą `lib/wasm.js`, można zobaczyć wszystkie statyczne importy:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 globalnych stałych tekstowych
```

Natomiast podczas uruchamiania `workerd` żądanie `GET /` sprawi, że `WebAssembly.Module.imports()` zwróci tylko `env`, ponieważ wbudowane funkcje i stałe tekstowe zostały już dostarczone bezpośrednio przez osadzającego.

### Krok 3: Asynchroniczny `fetch` (JSPI)

`moonbitlang/core/async` nie posiada obecnie implementacji pętli zdarzeń `wasm-gc`, dlatego bezpośrednie wywołanie `@async.sleep` spowoduje błąd `sleep() is unimplemented on WASM backend`. W tym projekcie do obsługi asynchronicznego I/O wykorzystano JSPI: po stronie MoonBit kod pozostaje napisany jako synchroniczny, a podczas oczekiwania V8 wstrzymuje i wznawia stos wywołań WebAssembly.

Pierw w `src/fetch/fetch.mbt` zadeklaruj funkcję importowaną przez host `env.fetch` zgodnie z synchroniczną sygnaturą:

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

Następnie w `src/worker/wasm.js` po obu stronach przygotuj opakowanie JSPI: asynchroniczne importy opakuj w `WebAssembly.Suspending`, a asynchroniczne punkty wejścia wyeksportuj przez `WebAssembly.promising` jako funkcje zwracające `Promise`:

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

Aby zweryfikować proces wstrzymania i wznowienia, `src/worker/upstream.js` używa `await scheduler.wait(ms)` do wytworzenia rzeczywistego asynchronicznego opóźnienia:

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

Przy żądaniu `/fetch?path=/delay?ms=300&text=...` V8 wchodzi do Wasm przez `fetchSummary`, wywołuje `host_fetch` i po trafieniu na import `Suspending` wstrzymuje bieżącą ramkę stosu; gdy odpowiedź z `upstream.js` wróci, V8 wznawia ramkę stosu, kontynuuje wykonanie `summarize` i ostatecznie spełnia `Promise`.

### Krok 4: natywny TCP (`cloudflare:sockets`)

Połączenia TCP outgoing wykorzystują ten sam mechanizm JSPI. `src/tcp/tcp.mbt` deklaruje import `host_tcp` i zwraca streszczenie z pierwszych 64 znaków:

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

`src/worker/tcp.js` wywołuje `connect()` Cloudflare Workers w celu nawiązania połączenia i czytania/zapisu danych strumieniowych, z limitem pojedynczego odczytu `MAX_BYTES = 65536`, a na końcu zamyka gniazdo w bloku `finally`:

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

`src/worker/wasm.js` otacza `tcpExchange` blokiem `try/catch`; w przypadku wyjątku połączenia zwraca do MoonBit `"TCP_ERROR: <komunikat o błędzie>"`.

Lokalny uruchomienie wymaga umożliwienia `workerd` dostępu do pętli lokalnej i sieci. Plik `workerd.capnp` konfiguruje usługę `internet`:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Dopasowany `lib/tcp-server.js` nasłuchuje na `127.0.0.1:19999`, po otrzymaniu danych zwraca `"echo:" + payload` i zamyka połączenie. W lokalnym, niezależnym `workerd` wszystkie testy `/tcp` przechodzą; bieżący testowy konto na Cloudflare w środowisku produkcyjnym wywołanie `connect()` zwraca `TCP_ERROR: proxy request failed`, dlatego `./dist.js` domyślnie pomija weryfikację TCP w produkcji, można jednak wymusić uruchomienie przez `CF_TEST_TCP=1 ./dist.js`.

### Krok 5: optymalizacja rozmiaru (`moon-wasm-opt`)

`lib/build.js` po kompilacji `release` wywołuje `moon-wasm-opt` (Binaryen 125) dostarczony z łańcuchem narzędzi MoonBit w celu drugiego etapu optymalizacji:

| Faza | Rozmiar |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (zmniejszenie o 2.2 KB, spadek o 35,9%) |
| Po skompresowaniu Brotli | `1.8 KB` |

Wykorzystywane polecenie:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Działanie parametrów dzieli się na trzy grupy:

- `--enable-gc --enable-reference-types --enable-multivalue`: włącza obsługę WasmGC, typów referencyjnych i wielu wartości zwracanych.
- `-O4 --converge`: optymalizacja najwyższego poziomu z iterowaniem, aż do momentu, gdy rozmiar przestaje się zmieniać.
- `--strip-debug --strip-producers --strip-target-features`: usuwa informacje debugowe oraz sekcje metadanych niezwiązane z czasem wykonania.

Istnieją dwie kategorie pasów, których nie można włączyć: `--gto` / `--remove-unused-types` / `--type-merging` wymagają założenia `--closed-world` i zniszczyłyby moduły biblioteczne z hostowymi `imports`; `--minify-imports` zmienia nazwy importów, naruszając konwencje modułów i wbudowanych wiązań w `workerd`.

### Krok 6: routowanie, testy i publikowanie

#### Routowanie HTTP

| Metoda | Ścieżka | Opis |
| --- | --- | --- |
| `GET` | `/` | Informacje o środowisku wykonawczym, eksportach wasm i obsłudze JSPI |
| `GET` | `/hello?name=World` | Zwraca pozdrowienie skomponowane z łańcucha przekazanego do MoonBit |
| `GET` | `/analyze?text=Hello%20世界%20👋` | Długość UTF-16, liczba kodów, pierwszy znak, pierwsze 3 znaki, wynik odwrócenia |
| `POST` | `/echo` | Echowanie łańcucha z ciała żądania (metoda inna niż POST zwraca `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit wywołuje `UPSTREAM.fetch` po stronie wyżej przez JSPI |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit wywołuje `cloudflare:sockets` przez JSPI |
| Inne | Inne ścieżki | Zwraca `404` `{ error: "not_found" }` |

#### Testy automatyczne i publikowanie

`./test.js` kolejno wykonuje trzy etapy weryfikacji: kompilacja i sprawdzenie zmniejszenia rozmiaru, statyczna analiza 5 eksportów `wasm:js-string` oraz stałych `wasm:js/string-constants`, uruchomienie `workerd` i lokalnej usługi TCP echo oraz wykonanie wszystkich testów HTTP/JSPI/TCP z `lib/cases.js`.

Wdrożenie produkcyjne realizują `./dist.js` i `lib/cloudflare.js`, bezpośrednio wywołując Cloudflare Workers REST API v4, bez konieczności instalacji `wrangler`. Przed wdrożeniem eksportuj `CF_ID` i `CF_TOKEN` w `~/.config/token/cf.js` (lub ścieżce określonej przez `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "Token API z uprawnieniami do edycji w Workers";
```

Po uruchomieniu `./dist.js` skrypt ponownie skompiluje i zoptymalizuje plik `.wasm`, wgra `mooncf-upstream` oraz `mooncf-app`, powiąże je z `UPSTREAM`, włączy subdomeny `workers.dev` dla obu, a następnie przeprowadzi walidację `onlineCases` na adresach produkcyjnych.

#### Polecane polecenia

| Polecenie | Opis |
| --- | --- |
| `bun install` | Instalacja zależności (w tym `workerd`) |
| `./build.js` | Budowanie, optymalizacja i wyświetlanie rozmiaru `.wasm` oraz wersji Brotli |
| `./test.js` | Uruchomienie testów budowania, statycznych importów oraz lokalnych testów integracyjnych |
| `./dev.js` | Uruchomienie lokalnego `workerd` (`127.0.0.1:8787`) oraz usługi echo TCP (`127.0.0.1:19999`) |
| `./dist.js` | Wdrożenie do Cloudflare i uruchomienie walidacji produkcyjnej |
| `CF_TEST_TCP=1 ./dist.js` | Wdrożenie i wymuszenie uruchomienia walidacji TCP na produkcji |

## V. Dalsze plany

Obecny projekt zweryfikował już współdziałanie `wasm-gc`, JS String Builtins, JSPI oraz `cloudflare:sockets`; w kolejnych etapach planujemy na tej podstawie rozszerzyć te możliwości o samodzielne biblioteki klienckie dla PostgreSQL i Redis:

1. **Warstwa transmisji strumienia bajtów (`mooncf/socket`)**: przekształcenie obecnych pojedynczych żądań tekstowych w most odczytu i zapisu binarnych strumieni bajtów (`Bytes` / `Uint8Array`) przez długotrwałe połączenie, z obsługą `secureTransport: "off" | "on" | "starttls"`, aktualizacji przez `socket.startTls()` oraz obsługi przekroczeń czasu.
2. **Klient Redis (`mooncf/redis`)**: implementacja w czystym MoonBit strumieniowego parsowania i kodowania RESP2 / RESP3, z obsługą `AUTH` / `HELLO`, popularnych poleceń KV/Hash/List/ZSet, Pipeline oraz `MULTI` / `EXEC`.
3. **Klient PostgreSQL (`mooncf/pg`)**: implementacja w czystym MoonBit protokołu Wire Protocol v3, obejmująca `SSLRequest`, `StartupMessage`, uwierzytelnianie Cleartext / MD5 / SCRAM-SHA-256, zapytania parametryzowane Simple/Extended Query, transakcje oraz dekodowanie popularnych typów.

## VI. Materiały referencyjne

- [Oficjalny blog MoonBit: informacje o obsłudze JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Oficjalna dokumentacja MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Repozytorium propozycji WebAssembly GC](https://github.com/WebAssembly/gc)
- [Propozycja WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [Propozycja WebAssembly JavaScript Promise Integration (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [Oficjalny blog V8: Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Otwarte repozytorium Cloudflare workerd](https://github.com/cloudflare/workerd)
- [Dokumentacja Cloudflare Workers: gniazda TCP (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Dokumentacja Cloudflare Workers: flagi kompatybilności](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Adres demonstracji online mooncf](https://mooncf-app.5kk.workers.dev/)
