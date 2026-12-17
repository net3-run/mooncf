# mooncf

Minimal-Praxisprojekt mit MoonBit `wasm-gc` und eigenständigem `workerd`. Derzeit sind HTTP-Routing, JS-String-Builtins mit null-Copy-Strings, asynchrone `fetch`-Aufrufe über JSPI sowie `cloudflare:sockets`-TCP-Verbindungen funktionsfähig. Die optimierte `.wasm`-Datei beträgt 4,0 KB (1,8 KB nach Brotli-Kompression).

Auf dieser Basis plant das Projekt als nächsten Schritt, nativen PostgreSQL-(Wire-Protocol-v3)- und Redis-(RESP2/RESP3)-Verbindungsbibliotheken für MoonBit `wasm-gc` zu kapseln, die auf der Cloudflare-`connect()`-API aufbauen.

## I. Hintergrund

Cloudflare Workers und dessen quelloffene Runtime `workerd` laufen auf V8-Isolaten und unterliegen strengen Einschränkungen hinsichtlich der Skript-Paketgröße und der Kaltstartzeit. Nicht-JavaScript-Sprachen in einem solchen Umfeld einzubetten stieß in der Vergangenheit vor allem auf drei Probleme:

- **Runtime-Größe:** Sprachen mit Garbage Collection (z. B. Go) müssen in der Regel die Runtime und den GC gemeinsam in die `.wasm`-Datei einbinden, was häufig zu Größen von mehreren MB führt; Rust ist zwar kleiner, erfordert aber die Behandlung von Ownership und `wasm-bindgen`-Glue-Code in der Geschäftslogik.
- **Overhead bei String-Kodierung/-dekodierung:** Konventionelle Wasm verfügt über keinen nativen String-Typ. Jeder String-Austausch zwischen JS und Wasm erfordert UTF-8/UTF-16-Umwandlung und Speicherkopien im linearen Speicher.
- **Anpassung asynchroner I/O:** Edge-Logik stützt sich

MoonBit und drei WebAssembly-Features lösen diese drei Problemtypen gleichzeitig:

- **WasmGC**: Objektlayout und Garbage Collection werden direkt der Host-V8-Engine überlassen; es muss keine Runtime in der `.wasm` eingebettet werden.
- **JS String Builtins**: Über `wasm:js-string` und `wasm:js/string-constants` wird der MoonBit-`String` direkt mit JS-String-Objekten in V8 verknüpft, was eine Zero-Kopie-Parameterübergabe und -rückgabe ermöglicht.
- **JSPI (JavaScript Promise Integration)**: Mittels `WebAssembly.Suspending` und `WebAssembly.promising` suspendiert V8 den Wasm-Aufrufstack und stellt ihn wieder her, sodass MoonBit asynchrone Host-APIs mit gewöhnlicher synchroner Syntax aufrufen kann.

Frühzeitige Versionen von `workerd` übernahmen bei der Ladung statischer `.wasm`-Module nicht die für JS String Builtins erforderlichen Compiler-Optionen, wodurch die Instanziierung von Modulen mit `wasm:js-string` fehlschlug. Neue `workerd`-Versionen (im vorliegenden Artikel getestet: `workerd@1.20261216.1` / V8 `16.0.141.12`) führen den Kompatibilitätsflag `wasm_esm_integration_builtins` ein und stellen JSPI nativ bereit, sodass diese Kombination sowohl lokal als auch in der Produktion vollständig funktioniert.

## II. Ziele

1. Ein minimales, direkt zerlegbares und wiederverwendbares MoonBit-`wasm-gc`- + `workerd`-Projekt-Template bereitstellen.
2. Die Zero-Kopie-Interoperabilität von `JS String Builtins` für ASCII, Chinesisch und Emoji-Surrogatpaare verifizieren.
3. Die JSPI-basierte Brücke für asynchrones `fetch` und ausgehende TCP-Verbindungen über `cloudflare:sockets` verifizieren.
4. Optimierungsparameter für `moon-wasm-opt`, lokale Automatisierungstests und Cloudflare-API-Deployment-Skripte liefern, um eine Grundlage für die spätere Kapselung von PostgreSQL-/Redis-Verbindungsbibliotheken zu schaffen.

## III. Struktur und Toolchain

### Aufruferbeziehungen

```mermaid
flowchart TD
    Client["HTTP-Client (curl / Browser)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP-Router"]
        WasmJS["src/worker/wasm.js — JSPI-Wrapper (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4,0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"exportierte Funktionen aufrufen"| WasmJS
        WasmJS <-->|"Zero-Kopie-String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI Suspend/Resume)"| Upstream
        Wasm -.->|"env.tcp (JSPI Suspend/Resume)"| TcpJS
    end

    TcpJS -->|"connect() ausgehende TCP"| TcpSrv["TCP-Server (127.0.0.1:19999 / öffentliches Internet)"]
```

`index.js` nimmt Anfragen entgegen und verteilt sie an die jeweiligen Routen, während `wasm.js` die `.wasm`-Datei instanziiert und mithilfe von JSPI asynchrone Funktionen anbindet. Die Stringverarbeitung und das Zusammenstellen der Ergebnisse erfolgen in `_build/mooncf.wasm`.

### Verzeichnisübersicht

**MoonBit-Quellcode (`src/`)**

- `src/moon.pkg`: Konfiguration des Stammpakets; deklariert den Typ `foreign_library` und die Linkeroptionen für `wasm-gc`
- `src/app.mbt`: Exportiert `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` und `moon.pkg` für Stringverkettung und Unicode-Analyse
- `src/fetch/`: `fetch.mbt` und `moon.pkg` importieren `env.fetch` und geben eine Antwortzusammenfassung zurück.
- `src/tcp/`: `tcp.mbt` und `moon.pkg`, importiert `env.tcp` und gibt eine Zusammenfassung der TCP-Antwort zurück

**Worker-Host-Schicht (`src/worker/`)**

- `src/worker/index.js`: Einstiegspunkt von `workerd` und HTTP-Routing
- `src/worker/wasm.js`: Instanziert WebAssembly und kapselt `fetch`/`tcp` mit JSPI
- `src/worker/tcp.js`: Implementiert `connect()` sowie Lese- und Schreibvorgänge für `cloudflare:sockets`
- `src/worker/upstream.js`: Upstream-Worker mit Verzögerung durch `scheduler.wait()`

**Konfiguration und Skripte (Stammverzeichnis und `lib/`)**

- `workerd.capnp`: Lokale, eigenständige Konfiguration für `workerd`
- `moon.mod`, `package.json`: Modulliste für MoonBit und Abhängigkeiten für Bun
- `build.js` / `lib/build.js`: Kompiliert MoonBit, komprimiert mit
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: Statische Import-Prüfung und `workerd`-Integrationstests
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: Start des lokalen `workerd` und TCP-Echo-Dienstes
- `dist.js` / `lib/cloudflare.js`: Worker-Upload über die Cloudflare-API und Online-Verifizierung

### Toolchain-Versionen

| Tool | Version |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## 4. Schritt für Schritt

### Schritt 1: Zuerst zum Laufen bringen

Nach der Installation der Abhängigkeiten `./test.js` ausführen und sicherstellen, dass MoonBit, Bun und `workerd` lokal zusammenarbeiten:

```sh
bun install
./test.js
```

Nach erfolgreichem Test wird Folgendes ausgegeben:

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

Falls einzelne Routen manuell abgefragt werden sollen, kann `./dev.js` ausgeführt werden, um den lokalen Dienst zu starten. Das Skript lauscht gleichzeitig auf `127.0.0.1:8787` (HTTP) und `127.0.0.1:19999` (TCP-Echo):

```sh
./dev.js
```

Anschließend lassen sich die Endpunkte mit `curl` überprüfen:

```sh
# Status von Laufzeit, exportierten Funktionen und JSPI-Unterstützung
curl http://127.0.0.1:8787/

# Chinesische Parameter übergeben, Begrüßungszeichenkette zurückgeben
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Zeichenkettenanalyse mit gemischtem ASCII, Chinesisch und Emoji
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# Mehrzeiliger Text per POST hin- und her
curl -X POST --data-binary 'line1
Hallo 👋' http://127.0.0.1:8787/echo

# Asynchrone Anfrage an verzögerte Upstream-Endpunkte über JSPI
curl 'http://127.0.0.1:8787/fetch'

# TCP-Echo-Dienst auf lokalem Port 19999 über JSPI und connect() anfragen
curl 'http://127.0.0.1:8787/tcp'

# Rohe HTTP/1.0-Anfrage über TCP an example.com:80 senden
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Der Repository-Code wurde ebenfalls unter <https://mooncf-app.5kk.workers.dev/> bereitgestellt. Ersetzt einfach `http://127.0.0.1:8787` in den obigen Befehlen durch die Online-URL, um direkt darauf zuzugreifen (Einschränkungen des Online-TCP-Dienstes siehe Schritt 4).

### Schritt 2: Zero-Copy von Zeichenketten (JS String Builtins)

Ohne JS String Builtins müssen beim Austausch von Zeichenketten zwischen JS und Wasm Kodierungskonvertierungen und Kopiervorgänge über den linearen Speicher erfolgen. Nach Aktivierung dieser Funktion entspricht MoonBits `String`-Typ direkt einer nativen JS-String-Referenz in V8; Funktionsparameter, Rückgabewerte und Zeichenkettenverkettung kopieren nicht mehr in den linearen Speicher.

Die Konfigurationsdatei des Root-Pakets `src/moon.pkg` lautet:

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

`foreign_library` bedeutet, dass das Root-Paket als Bibliotheksmodul kompiliert wird, das vom Host aufgerufen werden kann. Die Unterpakete `src/text/moon.pkg`, `src/fetch/moon.pkg` und `src/tcp/moon.pkg` sind als `pkgtype(kind: "library")` deklariert und verwenden dieselben `wasm-gc`-Linkoptionen.

`src/app.mbt` exportiert die Einstiegspunktfunktion mit `#export_name(...)`, während `src/text/text.mbt` direkt die Standard-String-Methoden verwendet:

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

Bei Übergabe von `"Hello 世界 👋"` gibt `/analyze` `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH` zurück. Das Emoji `👋` belegt 2 UTF-16-Code-Units, weshalb `length()` den Wert `11` hat, während `char_length()`, das nach Unicode-Codepoints zählt, den Wert `10` liefert. Auch `rev()` zerlegt Surrogatpaare nicht.

Auf der Host-Seite muss in `workerd.capnp` das Kompatibilitätsflag aktiviert werden:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Fehlt dieses Flag, interpretiert `workerd` `wasm:js-string` als gewöhnlichen Import und versucht, ihn aufzulösen, was zu einem Fehlschlag bei der Instanziierung führt.

Mit `lib/wasm.js` lässt sich `_build/mooncf.wasm` analysieren, um alle statischen Imports einsehen:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 globale String-Konstanten
```

Bei einem Zugriff auf `GET /` zur Laufzeit von `workerd` gibt `WebAssembly.Module.imports()` lediglich `env` zurück, da Builtins und String-Konstanten bereits direkt vom Embedder bereitgestellt werden.

### Schritt 3: Asynchroner `fetch` (JSPI)

`moonbitlang/core/async` verfügt derzeit über keine `wasm-gc`-Event-Loop-Implementierung; ein direkter Aufruf von `@async.sleep` liefert die Meldung `sleep() is unimplemented on WASM backend`. Dieses Projekt nutzt JSPI für asynchrones I/O: Auf der MoonBit-Seite bleiben die Funktionen synchron geschrieben, während V8 den Wasm-Aufrufstapel in der Wartezeit suspendiert und wiederherstellt.

Zuerst wird in `src/fetch/fetch.mbt` die Host-Import-Funktion `env.fetch` mit synchroner Signatur deklariert:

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

Anschließend werden in `src/worker/wasm.js` auf beiden Seiten die JSPI-Wrapper eingerichtet: Der asynchrone Import wird mit `WebAssembly.Suspending` gekapselt, der asynchrone Einstiegspunkt wird über `WebAssembly.promising` als Funktion exportiert, die ein `Promise` zurückgibt:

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

Um den Auspenden- und Wiederaufnahmeprozess zu überprüfen, erzeugt `src/worker/upstream.js` über `await scheduler.wait(ms)` eine echte asynchrone Verzögerung:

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

Bei einer Anfrage an `/fetch?path=/delay?ms=300&text=...` tritt V8 über `fetchSummary` in das Wasm-Modul ein, ruft `host_fetch` auf und trifft auf den `Suspending`-Import, woraufhin der aktuelle Stackframe abgebrochen wird. Sobald `upstream.js` eine Antwort liefert, stellt V8 den Stackframe wieder her, setzt die Ausführung von `summarize` fort und löst schließlich das `Promise` ein.

### Schritt 4: Native TCP (`cloudflare:sockets`)

Der ausgehende TCP-Verkehr nutzt denselben JSPI-Mechanismus. `src/tcp/tcp.mbt` deklariert den `host_tcp`-Import und liefert die ersten 64 Zeichen als Zusammenfassung zurück:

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

`src/worker/tcp.js` ruft `connect()` von Cloudflare Workers auf, um eine Verbindung herzustellen und Stream-Daten zu lesen und zu schreiben. Die Obergrenze pro Lesevorgang beträgt `MAX_BYTES = 65536`, und der Socket wird am Ende in einem `finally`-Block geschlossen:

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

In `src/worker/wasm.js` ist für `tcpExchange` ein `try/catch` ergänzt; bei Verbindungsfehlern wird an MoonBit die Zeichenfolge `"TCP_ERROR: <Fehlermeldung>"` zurückgegeben.

Für den lokalen Betrieb muss `workerd` Zugriff auf den Loopback-Adapter und das Netzwerk erteilt werden. In `workerd.capnp` ist der `internet`-Dienst konfiguriert:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Das zugehörige `lib/tcp-server.js` lauscht auf `127.0.0.1:19999`, gibt bei eingehenden Daten `"echo:" + payload` zurück und schließt die Verbindung. Im isolierten lokalen `workerd`-Setup bestehen alle `/tcp`-Tests; im aktuellen Testkonto liefert Cloudflare online bei `connect()` `TCP_ERROR: proxy request failed` zurück. Daher überspringt `./dist.js` die Online-TCP-Prüfung standardmäßig – sie kann mit `CF_TEST_TCP=1 ./dist.js` erzwungen werden.

### Schritt 5: Größenoptimierung (`moon-wasm-opt`)

`lib/build.js` ruft nach der `release`-Kompilation `moon-wasm-opt` (Binaryen 125) aus dem mitgelieferten MoonBit-Toolchain-Bündel für eine Sekundäroptimierung auf:

| Phase | Größe |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (2.2 KB reduziert, 35.9 % kleiner) |
| Nach Brotli-Kompression | `1.8 KB` |

Der verwendete Befehl lautet:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Die Parameter sind in drei Gruppen unterteilt:

- `--enable-gc --enable-reference-types --enable-multivalue`: Aktiviert WasmGC, Referenztypen und die Unterstützung für Multi-Return-Werte.
- `-O4 --converge`: Höchste Optimierungsstufe; wird iteriert, bis sich die Größe nicht mehr ändert.
- `--strip-debug --strip-producers --strip-target-features`: Entfernt Debug-Informationen und nicht zur Laufzeit benötigte Metadaten-Abschnitte.

Zwei Pass-Kategorien können nicht aktiviert werden: `--gto` / `--remove-unused-types` / `--type-merging` setzen eine `--closed-world`-Annahme voraus und würden die Modulstruktur mit Host-`imports` beschädigen; `--minify-imports` ändert Importnamen und würde die Modul- und Built-in-Bindungskonventionen von `workerd` verletzen.

### Schritt 6: Routen, Tests und Veröffentlichung

#### HTTP-Routen

| Methode | Pfad | Beschreibung |
| --- | --- | --- |
| `GET` | `/` | Laufzeitumgebung, Wasm-Exports und JSPI-Unterstützungsinformationen |
| `GET` | `/hello?name=World` | Zeichenfolge wird in MoonBit übergeben, Gruß wird zusammengeführt und zurückgegeben |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16-Länge, Anzahl der Codepoints, erstes Zeichen, erste 3 Zeichen, umgekehrtes Ergebnis |
| `POST` | `/echo` | Request-Body als Zeichenfolge hin- und zurück (bei anderer Methode `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit ruft über JSPI `UPSTREAM.fetch` auf |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit ruft über JSPI `cloudflare:sockets` auf |
| Sonstige | Sonstige Pfade | Liefert `404` `{ error: "not_found" }` zurück |

#### Automatisierte Tests und Veröffentlichung

`./test.js` führt drei Prüfungen nacheinander durch: Bau und Größenprüfung, statische Validierung der 5 `wasm:js-string`-Exports und der `wasm:js/string-constants`-Konstanten, sowie Start von `workerd` und des lokalen TCP-Echo-Dienstes zur Ausführung aller HTTP/JSPI/TCP-Testfälle aus `lib/cases.js`.

Die Online-Veröffentlichung wird über `./dist.js` und `lib/cloudflare.js` direkt über die Cloudflare Workers REST API v4 durchgeführt – ohne Installation von `wrangler`. Vor der Bereitstellung müssen `CF_ID` und `CF_TOKEN` in `~/.config/token/cf.js` (oder über `CF_CONFIG` einen alternativen Pfad) exportiert werden:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API-Token mit Workers-Bearbeitungsberechtigung";
```

Nach Ausführung von `./dist.js` kompiliert das Skript `.wasm` neu und optimiert es, lädt `mooncf-upstream` und `mooncf-app` hoch, bindet `UPSTREAM`, aktiviert für beide die `workers.dev`-Unterdomaine und führt anschließend die `onlineCases`-Prüfung gegen die Live-Adresse aus.

#### Häufige Befehle

| Befehl | Beschreibung |
| --- | --- |
| `bun install` | Abhängigkeiten installieren (inkl. `workerd`) |
| `./build.js` | Bauen, optimieren und `.wasm`- sowie Brotli-Größe ausgeben |
| `./test.js` | Build, statische Imports und lokale Integrationstests ausführen |
| `./dev.js` | Lokalen `workerd` (`127.0.0.1:8787`) und TCP-Echo-Dienst (`127.0.0.1:19999`) starten |
| `./dist.js` | Auf Cloudflare veröffentlichen und Online-Validierung ausführen |
| `CF_TEST_TCP=1 ./dist.js` | Veröffentlichen und Online-TCP-Prüfung erzwungen ausführen |

## V. Nächste Schritte

Das aktuelle Projekt hat die Zusammenarbeit von `wasm-gc`, JS String Builtins, JSPI und `cloudflare:sockets` validiert. Geplant ist, diese Fähigkeit in eigenständige PostgreSQL- und Redis-Client-Bibliotheken auszubauen:

1. **Byte-Stream-Transportebene (`mooncf/socket`)**: Umwandlung der aktuellen einzelnen Textanfrage in eine persistent binäre Byte-Stream-Lese-/Schreibbrücke (`Bytes` / `Uint8Array`), mit Unterstützung für `secureTransport: "off" | "on" | "starttls"`, `socket.startTls()`-Upgrade und Time-out-Verarbeitung.
2. **Redis-Client (`mooncf/redis`)**: Implementierung des RESP2-/RESP3-Stream-Parsings und -Encodings in reinem MoonBit, mit Unterstützung für `AUTH` / `HELLO`, gängige KV/Hash/List/ZSet-Befehle, Pipeline sowie `MULTI` / `EXEC`.
3. **PostgreSQL-Client (`mooncf/pg`)**: Implementierung des Wire Protocol v3 in reinem MoonBit, einschließlich `SSLRequest`, `StartupMessage`, Cleartext-/MD5-/SCRAM-SHA-256-Authentifizierung, Simple-/Extended-Query-Parameterabfragen, Transaktionen und Decoding gängiger Datentypen.

## VI. Referenzen

- [MoonBit-Offizielles Blog: Beschreibung der JS String Builtins-Unterstützung](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit-Offizielle Dokumentation](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC Vorschlags-Repository](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins Vorschlag](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) Vorschlag](https://github.com/WebAssembly/js-promise-integration)
- [V8-Offizielles Blog: Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Cloudflare workerd Open-Source-Repository](https://github.com/cloudflare/workerd)
- [Cloudflare Workers-Dokumentation: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers-Dokumentation: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf Live-Demo](https://mooncf-app.5kk.workers.dev/)
