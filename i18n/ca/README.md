# mooncf

Projecte mínim pràctic de MoonBit `wasm-gc` amb `workerd` independent. Actualment s'ha implementat amb èxit el roteig HTTP, les cadenes de caràcters amb zero còpia de JS String Builtins, `fetch` asíncron amb JSPI i connexions TCP de `cloudflare:sockets`; després de l'optimització, la mida del `.wasm` és de 4,0 KB (1,8 KB amb compressió Brotli).

A partir d'aquesta línia de base, el proper pas del projecte serà encapsular biblioteques natives de connexió per a MoonBit `wasm-gc`, basades en `connect()` de Cloudflare, per a PostgreSQL (Wire Protocol v3) i Redis (RESP2 / RESP3).

## 1. Context

Cloudflare Workers i el seu runtime obert `workerd` s'executen sobre aïllaments V8, amb limitacions estrictes de mida del paquet de script i de temps d'inici en fred. Introduir llenguatges no JavaScript en aquest entorn, anteriorment s'atopava principalment en tres aspectes:

- **Mida del runtime**: Els llenguatges amb recollida de residus (per exemple Go) solen empaquetar el runtime i el GC dins del `.wasm`, amb mides que sovint arriben a diversos MB; Rust, tot i ser més lleuger, requereix gestionar la propietat i el codi de connector de `wasm-bindgen` a la lògica de negoci.
- **Cost de codificació/descodificació de cadenes**: El Wasm tradicional no té un tipus natiu de cadena; cada vegada que JS i Wasm intercanvien cadenes cal fer la conversió UTF-8 / UTF-16 i la còpia de memòria a la memòria lineal.
- **Adaptació d'E/S asíncrona**: La lògica d'extrem depèn en gran mesura de `fetch` i connexions de xarxa; el Wasm síncron tradicional no pot esperar directament una `Promise` de JS, i emprar la instrumentació Asyncify augmenta la mida del producte.

MoonBit, juntament amb tres característiques de WebAssembly, resol simultàniament aquests tres tipus de problemes:

- **WasmGC**: La disposició d
- **JS String Builtins**: mitjançant `wasm:js-string` i `wasm:js/string-constants`, el tipus `String` de MoonBit correspon directament als objectes de cadenes de JS de V8, cosa que permet passar i retornar paràmetres sense còpia.
- **JSPI (Integració de promeses de JavaScript)**: mitjançant `WebAssembly.Suspending` i `WebAssembly.promising`, V8 pausa i reprèn l'apilament de crides de Wasm, de manera que MoonBit pot cridar API asincròniques de l'entorn host amb una sintaxi síncrona normal.

En les versions anteriors de `workerd`, en carregar mòduls estàtics `.wasm`, no s'hi passaven les opcions de compilació necessàries per a JS String Builtins, de manera que la instanciació de mòduls amb `wasm:js-string` fallava. Les versions noves de `workerd` (versió validada en aquest article: `workerd@1.20261216.1` / V8 `16.0.141.12`) afegeixen el senyalador de compatibilitat `wasm_esm_integration_builtins` i proporcionen JSPI de manera nativa, de manera que aquesta combinació pot funcionar completament tant en local com en línia.

## II. Objectius

1. Proporcionar una plantilla mínima d'enginy de MoonBit amb `wasm-gc` + `workerd` que es pugui descompondre i reutilitzar directament.
2. Validar la interoperabilitat sense còpia de `JS String Builtins` amb ASCII, xinès i parelles de substitució d'emojis.
3. Validar el pont mitjançant JSPI entre `fetch` asincrònic i les connexions TCP sortints de `cloudflare:sockets`.
4. Mostrar els paràmetres de retall de mida de `moon-wasm-opt`, les proves automatitzades en local i l'script de publicació mitjançant l'API de Cloudflare, per posar les bases per encapsular posteriorment les biblioteques de connexió a PostgreSQL / Redis.

## III. Estructura i cadena d'eines

### Relacions de crida

```mermaid
flowchart TD
    Client["Client HTTP (curl / navegador)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — encaminament HTTP"]
        WasmJS["src/worker/wasm.js — envoltura JSPI (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4,0 KB)"]
        Upstream["src/worker/upstream.js — vinculació de servei UPSTREAM"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"crida a funcions exportades"| WasmJS
        WasmJS <-->|"cadenes sense còpia (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (pausa/reinici amb JSPI)"| Upstream
        Wasm -.->|"env.tcp (pausa/reinici amb JSPI)"| TcpJS
    end

    TcpJS -->|"connect() TCP sortint"| TcpSrv["Servei TCP (127.0.0.1:19999 / xarxa pública)"]
```

`index.js` s'encarrega de rebre les sol·licituds i d'encaminar-les; `wasm.js` s'encarrega d'instanciar el fitxer `.wasm` i de connectar les capacitats asincròniques mitjançant JSPI; el processament de cadenes i la construcció dels resultats s'executen a `_build/mooncf.wasm`.

### Llista de directoris

**Codi font de MoonBit (`src/`)**

- `src/moon.pkg`: configuració del paquet arrel, que declara el tipus `foreign_library` i les opcions d'enllaç de `wasm-gc`
- `src/app.mbt`: exporta `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` i `moon.pkg`, per a la concatenació de cadenes i l'anàlisi Unicode
- `src/fetch/`: `fetch.mbt` i `moon.pkg`, per importar `env.fetch` i retornar un resum de la resposta
- `src/tcp/`：`tcp.mbt` i `moon.pkg`, importen `env.tcp` i retornen un resum de les respostes TCP

**Capa d'allotjament del Worker (`src/worker/`)**

- `src/worker/index.js`：punt d'entrada de `workerd` i encaminament HTTP
- `src/worker/wasm.js`：instancien el wasm i empaqueten `fetch` / `tcp` amb JSPI
- `src/worker/tcp.js`：implementació de lectura i escriptura de `connect()` de `cloudflare:sockets`
- `src/worker/upstream.js`：Worker de cap amunt amb retard mitjançant `scheduler.wait()`

**Configuració i scripts (directori arrel i `lib/`)**

- `workerd.capnp`：configuració local independent de `workerd`
- `moon.mod` i `package.json`：llista de mòduls de MoonBit i dependències de Bun
- `build.js` / `lib/build.js`：compilació de MoonBit, compressió amb `moon-wasm-opt` i estadístiques de mida amb Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`：comprovació d'imports estàtics i proves d'integració de `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`：inici de `workerd` local i del servei d'eco TCP
- `dist.js` / `lib/cloudflare.js`：pujada del Worker mitjançant l'API de Cloudflare i verificació en línia

### Versions de la cadena d'eines

| Eina | Versió |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## IV. Pas a pas, a les mans

### Pas 1: fer-ho funcionar primer

Després d'instal·lar les dependències, executeu `./test.js` per confirmar que MoonBit, Bun i `workerd` poden treballar correctament junts a la màquina local:

```sh
bun install
./test.js
```

Si les proves s'aproven, es mostrarà el següent:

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

Si cal fer peticions manuals a cada ruta, podeu executar `./dev.js` per iniciar el servei local. Aquest script escoltarà simultàniament a `127.0.0.1:8787` (HTTP) i a `127.0.0.1:19999` (eco TCP):

```sh
./dev.js
```

A continuació, podeu verificar les interfícies amb `curl`:

```sh
# Estat d'execució, funcions exportades i compatibilitat amb JSPI
curl http://127.0.0.1:8787/

# Es passa un paràmetre en xinès i es retorna una cadena de salutació
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Anàlisi d'una cadena que combina ASCII, xinès i emojis
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# Anada i tornada de text multilínia mitjançant POST
curl -X POST --data-binary 'line1
Hola 👋' http://127.0.0.1:8787/echo

# Petició asíncrona a la interfície amb retard de cap amunt mitjançant JSPI
curl 'http://127.0.0.1:8787/fetch'

# Petició al servei d'eco TCP del port local 19999 mitjançant JSPI i connect()
curl 'http://127.0.0.1:8787/tcp'

# Enviament d'una petició HTTP/1.0 en brut a example.com:80 mitjançant TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

El codi del repositori també està desplegat a <https://mooncf-app.5kk.workers.dev/>; només cal substituir `http://127.0.0.1:8787` per l'adreça en línia dins dels comandaments anteriors per accedir-hi directament (consulteu el pas 4 per conèixer les restriccions del TCP en línia).

### Pas 2: zero còpies de cadenes (JS String Builtins)

Sense JS String Builtins, l'intercanvi de cadenes entre JS i Wasm requereix codificació, conversió i còpia a través de la memòria lineal. Un cop activada aquesta funció, el `String` de MoonBit correspon directament a una referència de cadena nativa de JS de V8; per tant, ja no es copien dades de la memòria lineal en passar arguments, retornar resultats ni concatenar cadenes.

El fitxer de configuració del paquet arrel, `src/moon.pkg`, és el següent:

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

`foreign_library` indica que el paquet arrel es compila com un mòdul de biblioteca que pot ser invocat per l'allotjador. Els subpaquets `src/text/moon.pkg`, `src/fetch/moon.pkg` i `src/tcp/moon.pkg` es declaren com `pkgtype(kind: "library")` i configuren les mateixes opcions d'enllaç de `wasm-gc`.

`src/app.mbt` utilitza `#export_name(...)` per exportar la funció d'entrada, mentre que `src/text/text.mbt` fa servir directament els mètodes estàndard de cadenes:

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

Quan es passa `"Hello 世界 👋"`, `/analyze` retorna `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. L'emoji `👋` ocupa 2 unitats de codi UTF-16; per això, `length()` retorna `11`, mentre que `char_length()`, que compta els punts de codi Unicode, retorna `10`. `rev()` tampoc no trenca els parells de substitució.

La part de l'allotjador ha d'activar el bit de compatibilitat a `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Si falta aquest bit, `workerd` tractarà `wasm:js-string` com una importació normal i el cercarà, cosa que farà fallar la instanciació.

En analitzar `_build/mooncf.wasm` amb `lib/wasm.js`, es poden veure tots els imports estàtics:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 constants de cadena globals
```

En canvi, quan s'accedeix a `GET /` durant l'execució de `workerd`, `WebAssembly.Module.imports()` només retorna `env`, perquè l'embedder ja proporciona directament els builtins i les constants de cadena.

### Pas 3: `fetch` asíncron (JSPI)

`moonbitlang/core/async` encara no disposa d'una implementació del bucle d'esdeveniments amb `wasm-gc`; si es crida directament `@async.sleep`, es produeix l'error `sleep() is unimplemented on WASM backend`. Aquest projecte utilitza JSPI per accedir a la E/S asíncrona: la part de MoonBit manté una escriptura de funcions síncrones, mentre que V8 pausa i reprèn la pila d'execució de Wasm durant l'espera.

Primer, declara la funció d'importació de l'host `env.fetch` amb signatura síncrona a `src/fetch/fetch.mbt`:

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

Després, prepara l'embalatge JSPI als dos costats de `src/worker/wasm.js`: les imports asíncrides s'embalquen amb `WebAssembly.Suspending` i les entrades asíncrides s'exporten amb `WebAssembly.promising` com a funcions que retornen `Promise`:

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

Per verificar el procés de suspensió i recuperació, `src/worker/upstream.js` utilitza `await scheduler.wait(ms)` per construir un retard asíncric real:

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

En sol·licitar `/fetch?path=/delay?ms=300&text=...`, el V8 entra al Wasm a través de `fetchSummary`, crida `host_fetch`, i quan xoca amb la import `Suspending`, suspendre el marc de pila actual; quan la resposta d'`upstream.js` torna, el V8 recupera el marc de pila, continua executant `summarize` i finalment compleix el `Promise`.

### Pas 4: TCP natiu (`cloudflare:sockets`)

El TCP sortint reutilitza el mateix mecanisme JSPI. `src/tcp/tcp.mbt` declara la import `host_tcp` i retalla els primers 64 caràcters per tornar un resum:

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

`src/worker/tcp.js` crida el `connect()` de Cloudflare Workers per establir la connexió i llegir/escriure dades de flux; el límit de lectura per operació és `MAX_BYTES = 65536`, i al final es tanca el socket en un `finally`:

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

`src/worker/wasm.js` ha afegit `try/catch` a `tcpExchange`; en cas d'una excepció de connexió, retorna a MoonBit `"TCP_ERROR: <missatge d'error>"`.

Per executar-lo localment, cal permetre que `workerd` tingui accés al bucle local i a la xarxa. `workerd.capnp` configura el servei `internet`:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

El fitxer complementari `lib/tcp-server.js` escolta a `127.0.0.1:19999`; en rebre dades, hi escriu `"echo:" + payload` i tanca la connexió. Amb un `workerd` local independent, totes les proves de `/tcp` superen l'execució; en canvi, quan el compte de prova actual executa `connect()` en producció a Cloudflare, obté `TCP_ERROR: proxy request failed`, de manera que `./dist.js` omet per defecte la validació TCP en línia; es pot forçar l'execució mitjançant `CF_TEST_TCP=1 ./dist.js`.

### Pas 5: optimització de mida (`moon-wasm-opt`)

`lib/build.js` invoca, després de la compilació en mode `release`, `moon-wasm-opt` (Binaryen 125), inclòs a la cadena d'eines de MoonBit, per fer una segona optimització:

| Fase | Mida |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (reducció de 2.2 KB, descens del 35.9 %)
| Després de la compressió amb Brotli | `1.8 KB`

Els comandaments utilitzats són els següents:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

La funció dels paràmetres es divideix en tres grups:

- `--enable-gc --enable-reference-types --enable-multivalue`: activa el suport per a WasmGC, els tipus de referència i els múltiples valors de retorn.
- `-O4 --converge`: optimització de màxim nivell, iterant fins que la mida deixi de canviar.
- `--strip-debug --strip-producers --strip-target-features`: elimina la informació de depuració i les seccions de metadades no necessàries en temps d'execució.

Hi ha dos tipus de pass que no es poden activar: `--gto` / `--remove-unused-types` / `--type-merging` requereixen la suposició `--closed-world` i trencarien els mòduls de biblioteca amb `imports` de l'host; `--minify-imports` reescriuria els noms d'importació i trencaria les convencions de vinculació de mòduls i integracions internes de `workerd`.

### Pas 6: enrutament, proves i publicació

#### Enrutament HTTP

| Mètode | Camí | Descripció |
| --- | --- | --- |
| `GET` | `/` | Informació sobre el runtime, les exportacions de Wasm i el suport a JSPI
| `GET` | `/hello?name=World` | La cadena es passa a MoonBit, que concatena un missatge de benvinguda i el retorna
| `GET` | `/analyze?text=Hello%20世界%20👋` | Longitud UTF-16, nombre de punts de codi, primer caràcter, primers 3 caràcters i resultat invertit
| `POST` | `/echo` | Es retorna la cadena del cos de la sol·licitud (si no és POST, retorna `405`)
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit crida el servei amunt `UPSTREAM.fetch` mitjançant JSPI
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit crida `cloudflare:sockets` mitjançant JSPI
| Altres | Altres camins | Retorna `404` `{ error: "not_found" }`

#### Proves automatitzades i publicació

`./test.js` executa successivament tres etapes de validació: construeix i verifica la reducció de mida, realitza una comprovació estàtica de les 5 exportacions de `wasm:js-string` i les constants de `wasm:js/string-constants`, i arranca `workerd` juntament amb el servei local d'eco TCP per executar tots els casos de prova HTTP/JSPI/TCP de `lib/cases.js`.

El desplegament en línia es realitza mitjançant `./dist.js` i `lib/cloudflare.js`, que invoquen directament l'API REST v4 de Cloudflare Workers, sense necessitat d'instal·lar `wrangler`. Abans del desplegament, exporteu `CF_ID` i `CF_TOKEN` des de `~/.config/token/cf.js` (o mitjançant la ruta especificada a través de `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "Token d'API amb permisos d'edició de Workers";
```

Un cop s'executa `./dist.js`, el script recompila i optimitza el `.wasm`, puja `mooncf-upstream` i `mooncf-app`, associa `UPSTREAM` i activa el subdomini `workers.dev` de tots dos, i després executa la validació `onlineCases` contra l'adreça en línia.

#### Comandes habituals

| Comanda | Descripció |
| --- | --- |
| `bun install` | Instal·la les dependències (incloent-hi `workerd`) |
| `./build.js` | Compila, optimitza i genera el `.wasm` amb la mida en Brotli |
| `./test.js` | Executa la compilació, les importacions estàtiques i les proves d'integració locals |
| `./dev.js` | Inicia el `workerd` local (`127.0.0.1:8787`) i el servei TCP echo (`127.0.0.1:19999`) |
| `./dist.js` | Publica a Cloudflare i executa la validació en línia |
| `CF_TEST_TCP=1 ./dist.js` | Publica i força l'execució de la validació TCP en línia |

## 5. Plans de següents passos

L'actual projecte ha validat la manera de fer col·laborar `wasm-gc`, JS String Builtins, JSPI i `cloudflare:sockets`. Es preveu ampliar aquesta capacitat en llibreries de clients independents de PostgreSQL i de Redis:

1. **Capa de transmissió de flux de bytes (`mooncf/socket`)**: transformar la sol·licitud de text actual (d'una sola vegada) en un pont de lectura i escriptura de flux de bytes binari de connexió llarga (`Bytes` / `Uint8Array`), amb suport per a `secureTransport: "off" | "on" | "starttls"`, la promoció de `socket.startTls()` i el tractament de temporitzacions.
2. **Client de Redis (`mooncf/redis`)**: implementar la codificació i descodificació en flux de RESP2 / RESP3 en MoonBit pur, amb suport per a `AUTH` / `HELLO`, comandes habituals de KV/Hash/List/ZSet, Pipeline i `MULTI` / `EXEC`.
3. **Client de PostgreSQL (`mooncf/pg`)**: implementar el Wire Protocol v3 en MoonBit pur, incloent-hi `SSLRequest`, `StartupMessage`, autenticació Cleartext / MD5 / SCRAM-SHA-256, consultes parametritzades de Simple/Extended Query, transaccions i descodificació de tipus habituals.

## 6. Referències

- [Blog oficial de MoonBit: Notes sobre el suport de JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Documentació oficial de MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Repositori de la proposta WebAssembly GC](https://github.com/WebAssembly/gc)
- [Proposta de WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [Proposta de WebAssembly JavaScript Promise Integration (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [Blog oficial de V8: Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Repositori de codi obert de Cloudflare workerd](https://github.com/cloudflare/workerd)
- [Documentació de Cloudflare Workers: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Documentació de Cloudflare Workers: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Adreça de demostració en línia de mooncf](https://mooncf-app.5kk.workers.dev/)
