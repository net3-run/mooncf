# mooncf

Proecto mínimo práctico de MoonBit `wasm-gc` con `workerd` independente. Actualmente xa se implementou correctamente o roteo HTTP, as cadenas de cero copia con JS String Builtins, a chamada asíncrona `fetch` con JSPI e as conexións TCP con `cloudflare:sockets`; despois da optimización, o tamaño do `.wasm` é de 4,0 KB (1,8 KB despois da compresión Brotli).

Sobre esta liña base, o seguinte paso do proxecto consistirá en encapsular bibliotecas de conexión nativas para PostgreSQL (Wire Protocol v3) e Redis (RESP2 / RESP3) baseadas en `connect()` de Cloudflare, para uso con MoonBit `wasm-gc`.

## Un, Contexto

Cloudflare Workers e o seu tempo de execución de código aberto `workerd` execútase en isolados V8, con restricións estritas sobre o tamaño do paquete de script e o tempo de arranque en frío. Nese entorno, a introdución de linguaxes non JavaScript estivo condicionada tradicionalmente por tres obstáculos:

- **Tamaño do tempo de execución**: As linguaxes con recollida de basura (por exemplo, Go) normalmente teñen que incluír o tempo de execución e o GC dentro do `.wasm`, con tamaños que poden alcanzar varios MB; Rust é menor en tamaño, pero a lóxica de negocio require tratar a propiedade e o código de adaptación de `wasm-bindgen`.
- **Sobrecarga de codificación/descodificación de cadenas**: O Wasm tradicional non ten un tipo nativo de cadenas; cada vez que JS e Wasm se pasan cadenas mutuamente, hai que facer a conversión UTF-8 / UTF-16 e a copia de memoria na memoria lineal.
- **Adaptación de E/S asíncrona**: A lóxica de bordo depende en gran medida de `fetch` e de conexións de rede; o Wasm síncrono tradicional non pode esperar directamente a unha `Promise` de JS, e usar a instrumentación Asyncify amplía aínda máis o tamaño do produto.

MoonBit e tres características de WebAssembly resolven simultaneamente estes tres tipos de problema:

- **WasmGC**: O deseño de obxectos e a recollida de basura déxanse a cargo do motor V8 hóspede, sen necesidade de empacar o tempo de execución no `.wasm`.
- **JS String Builtins**: A través de `wasm:js-string` e `wasm:js/string-constants`, a `String` de MoonBit corresponde directamente ao obxecto de cadenas JS en V8, permitindo pasar e retornar parámetros con cero copia.
- **JSPI (JavaScript Promise Integration)**: A través de `WebAssembly.Suspending` e `WebAssembly.promising`, V8 suspende e recupera a pila de chamadas Wasm, permitindo que MoonBit use unha escritura síncrona habitual para chamar ás APIs asíncronas do hóspede.

Os primeiros `workerd` non transmitían as opcións de compilación necesarias para JS String Builtins ao cargar módulos `.wasm` estáticos, o que provocaba o fallo da instanciación de módulos con `wasm:js-string`. A nova versión de `workerd` (versión verificada neste artigo: `workerd@1.20261216.1` / V8 `16.0.141.12`) engadiu a bandeira de compatibilidade `wasm_esm_integration_builtins` e ofrece JSPI de forma nativa, permitindo que esta combinación funcione por completo tanto en local como en produción.

## Dous, Obxectivo

1. Facilitar unha plantilla mínima de proxecto MoonBit `wasm-gc` + `workerd` que se pueda desmontar e reutilizar directamente.
2. Verificar a interoperabilidade de cero copia de `JS String Builtins` con ASCII, chinés e parellas de proxie de Emoji.
3. Verificar a ponte a través de JSPI para `fetch` asíncrono e conexións TCP de saída con `cloudflare:sockets`.
4. Propor parámetros de recorte de tamaño para `moon-wasm-opt`, tests automatizados en local e scripts de publicación a través da API de Cloudflare, para sentar as bases do posterior encapsulamento de bibliotecas de conexión PostgreSQL / Redis.

## Tres, Estrutura e cadea de ferramentas

### Relacións de chamada

```mermaid
flowchart TD
    Client["HTTP Client (curl / navegador)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — Roteo HTTP"]
        WasmJS["src/worker/wasm.js — Empaquetado JSPI (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — Ligazón de servizo UPSTREAM"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"Chamada a funcións exportadas"| WasmJS
        WasmJS <-->|"Cadena de cero copia (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (suspensión/recuperación JSPI)"| Upstream
        Wasm -.->|"env.tcp (suspensión/recuperación JSPI)"| TcpJS
    end

    TcpJS -->|"connect() TCP de saída"| TcpSrv["Servizo TCP (127.0.0.1:19999 / público)"]
```

`index.js` encárgase de recibir as peticións e distribuír o roteo; `wasm.js` instancia o `.wasm` e usa JSPI para puentear as capacidades asíncronas; o procesamento de cadenas e a compilación de resultados execútase en `_build/mooncf.wasm`.

### Lista de directorios

**Código fonte MoonBit (`src/`)**

- `src/moon.pkg`: configuración do paquete raíz, declara os tipos de `foreign_library` e as opcións de ligazón `wasm-gc`
- `src/app.mbt`: exporta `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` e `moon.pkg`, concatenación de cadenas e análise Unicode
- `src/fetch/`: `fetch.mbt` e `moon.pkg`, importa `env.fetch` e devuelve un resumo da resposta
- `src/tcp/`: `tcp.mbt` e `moon.pkg`, importa `env.tcp` e devolve un resumo da resposta TCP

**Capa do host do Worker (`src/worker/`)**

- `src/worker/index.js`: entrada de `workerd` e roteamento HTTP
- `src/worker/wasm.js`: instancia o wasm e empaqueta `fetch` / `tcp` con JSPI
- `src/worker/tcp.js`: implementación de lectura e escritura de `connect()` de `cloudflare:sockets`
- `src/worker/upstream.js`: Worker de fluxo montante con atraso de `scheduler.wait()`

**Configuración e scripts (directorio raíz e `lib/`)**

- `workerd.capnp`: configuración local independente de `workerd`
- `moon.mod`, `package.json`: módulo MoonBit e lista de dependencias de Bun
- `build.js` / `lib/build.js`: compilación de MoonBit, compresión de `moon-wasm-opt` e estatísticas de tamaño con Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: verificación de imports estáticos e probas de integración con `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: arranque de `workerd` local e servizo TCP echo
- `dist.js` / `lib/cloudflare.js`: carga do Worker a través da API de Cloudflare e verificación en produción

### Versión da cadea de ferramentas

# Ferramenta | Versión |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
# workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## Catro: Pasos práticos

### Paso 1: Poiso, que arranque

Instalar as dependencias e executar `./test.js`, para confirmar que MoonBit, Bun e `workerd` no equipo local colaboran correctamente:

```sh
bun install
./test.js
```

Despois de pasar as probas, a saída é a seguinte:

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

Se se desean solicitar manualmente os distintos routers, pode executar `./dev.js` para iniciar o servizo local. Este script escucha ao mesmo tempo en `127.0.0.1:8787` (HTTP) e `127.0.0.1:19999` (TCP echo):

```sh
./dev.js
```

A continuación, pode usar `curl` para verificar as interfaces:

```sh
# Estado do tempo de execución, funcións exportadas e soporte de JSPI
curl http://127.0.0.1:8787/

# Pasarse un parámetro en chin, devólvese unha corda de saúdo
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Análise dunha corda con ASCII, chin e Emoji mesturados
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# Ida e volta de texto en varias liñas por POST
curl -X POST --data-binary 'line1
Ola 👋' http://127.0.0.1:8787/echo

# Solicitude asíncrona ao fluxo montante con atraso mediante JSPI
curl 'http://127.0.0.1:8787/fetch'

# Solicitude ao servizo TCP echo local na porta 19999 mediante JSPI e connect()
curl 'http://127.0.0.1:8787/tcp'

# Enviar unha solicitude HTTP/1.0 en bruto a example.com:80 por TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

O código do repositorio tamén foi despregado en <https://mooncf-app.5kk.workers.dev/>; basta substituír `http://127.0.0.1:8787` nas ordes anteriores pola dirección en produción para accedelo directamente (para as limitacións de TCP en produción, consulte o paso 4).

### Paso 2: Copia cero de cordas (JS String Builtins)

Sen JS String Builtins, o intercambio de cordas entre JS e Wasm require unha conversión de codificación e copia a través da memoria lineal. Cando se activa esta característica, `String` de MoonBit correspóndese directamente cunha referencia a unha corda JS nativa de V8, e a pasaxe de parámetros, os retornos e a concatenación de cordas xa non copian memoria lineal.

O ficheiro de configuración do paquete raíz `src/moon.pkg` é o seguinte:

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

`foreign_library` indica que o paquete raíz se compila como un módulo de biblioteca para chamadas do host. Os subpaquetes `src/text/moon.pkg`, `src/fetch/moon.pkg` e `src/tcp/moon.pkg` decláranse como `pkgtype(kind: "library")` e configuran as mesmas opcións de ligazón de `wasm-gc`.

`src/app.mbt` usa `#export_name(...)` para exportar a función de entrada, e `src/text/text.mbt` usa directamente métodos estándar de corda:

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

Cando se pasa `"Hello 世界 👋"`, `/analyze` devolve `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. O emoji `👋` ocupa 2 unidades de código UTF-16, polo que `length()` é `11`, `char_length()` (que conta puntos de código Unicode) é `10` e `rev()` tamén non rompe os pares de proxy.

No lado do host, é necesario activar a bandexa de compatibilidade en `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Se falta dita bandexa, `workerd` tratará `wasm:js-string` como un import normal, o que provocará un fallo na instanciación.

Con `lib/wasm.js` analizando `_build/mooncf.wasm`, pódense ver todos os imports estáticos:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 globais de constante de corda
```

No obstante, ao acceder a `GET /` en tempo de execución de `workerd`, `WebAssembly.Module.imports()` só devolve `env`, porque os builtins e as constantes de corda xa son proporcionados directamente polo embedder.

### Paso 3: `fetch` asíncrono (JSPI)

`moonbitlang/core/async` actualmente non ten unha implementación do bucle de eventos para `wasm-gc`; chamar directamente a `@async.sleep` xera o erro `sleep() is unimplemented on WASM backend`. Este proxecto usa JSPI para o I/O asíncrono: no lado de MoonBit mantense unha escritura de funcións síncronas, e durante a espera V8 suspende e recupera a pila de chamadas de Wasm.

Primeiro, en `src/fetch/fetch.mbt`, declara a función de importación do anfitrión `env.fetch` conforme á sinatura de sincronización:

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

A continuación, en `src/worker/wasm.js`, engade as envolturas JSPI en ambos os lados: a importación asíncrona envólvese con `WebAssembly.Suspending` e o punto de entrada asíncrono estráese con `WebAssembly.promising` como unha función que retorna un `Promise`:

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

Para verificar o proceso de suspensión e reanudación, `src/worker/upstream.js` usa `await scheduler.wait(ms)` para crear un atraso asíncrono real:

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

Cando se solicita `/fetch?path=/delay?ms=300&text=...`, V8 entra en Wasm mediante `fetchSummary` e, ao chamar a `host_fetch`, suspende o marco da pila actual despois de coincidir coa importación `Suspending`; cando `upstream.js` responde e retorna, V8 reanuda o marco da pila, continúa executando `summarize` e finalmente cumpre o `Promise`.

### Paso 4: TCP nativo (`cloudflare:sockets`)

O TCP de saída reutiliza o mesmo mecanismo JSPI. `src/tcp/tcp.mbt` declara a importación `host_tcp` e retorna un resumo dos primeiros 64 caracteres:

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

`src/worker/tcp.js` chama a `connect()` de Cloudflare Workers para establecer a conexión e ler/escribir os datos do fluxo; o límite de lectura por vez é `MAX_BYTES = 65536` e, ao rematar, pecha o socket no bloque `finally`:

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

`src/worker/wasm.js` engade un `try/catch` a `tcpExchange`; se se produce unha excepción de conexión, retorna a MoonBit `"TCP_ERROR: <mensaxe de erro>"`.

Para executalo localmente, é necesario permitir que `workerd` acceda ao bucle de retorno local e á rede. A configuración `workerd.capnp` define o servizo `internet`:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

O complemento `lib/tcp-server.js` escoita en `127.0.0.1:19999` e, ao recibir datos, responde con `"echo:" + payload` e pecha a conexión. Co `workerd` independente local, todas as probas de `/tcp` superan; actualmente, a conta de proba retorna `TCP_ERROR: proxy request failed` ao executar `connect()` en liña en Cloudflare. Por iso, `./dist.js` omite por defecto a verificación TCP en liña, pero pódese forzar a execución con `CF_TEST_TCP=1 ./dist.js`.

### Paso 5: optimización de tamaño (`moon-wasm-opt`)

`lib/build.js` chama, despois da compilación en `release`, a `moon-wasm-opt` incluída na cadea de ferramentas de MoonBit (Binaryen 125) para unha segunda optimización:

| Fase | Tamaño |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (redución de 2.2 KB, baixada do 35.9 %) |
| Despois da compresión con Brotli | `1.8 KB` |

O comando empregado é o seguinte:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

A función dos parámetros agrúpase en tres grupos:

- `--enable-gc --enable-reference-types --enable-multivalue`: actívase WasmGC, os tipos de referencia e o soporte de múltiples valores de retorno.
- `-O4 --converge`: optimización de nivel máximo e iteración ata que o tamaño deixa de cambiar.
- `--strip-debug --strip-producers --strip-target-features`: elimínase a información de depuración e as seccións de metadatos non de tempo de execución.

Hai dous tipos de passes que non se poden activar: `--gto` / `--remove-unused-types` / `--type-merging` requiren a suposición `--closed-world` e romperían os módulos de biblioteca con `imports` de host; `--minify-imports` reescribiría os nomes das importacións e rompería as convencións de módulos e vínculos integrados de `workerd`.

### Paso 6: enrutamento, probas e publicación

#### Enrutamento HTTP

| Método | Ruta | Descrición |
| --- | --- | --- |
| `GET` | `/` | Información sobre o tempo de execución, as exports de wasm e o soporte de JSPI |
| `GET` | `/hello?name=World` | A cadea pásase a MoonBit, que a concatena para formar un saúdo e devólvese |
| `GET` | `/analyze?text=Hello%20世界%20👋` | Lonxitude en UTF-16, número de puntos de código, primeiro carácter, primeiros 3 caracteres e resultado invertido |
| `POST` | `/echo` | A cadea do corpo da solicitude devólvese tal cal (se non é POST, devólvese `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit chama a `UPSTREAM.fetch` a través de JSPI |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit chama a `cloudflare:sockets` a través de JSPI |
| Outros | Outras rutas | Devólvese `404` `{ error: "not_found" }` |

#### Probas automatizadas e publicación

`./test.js` realiza sucesivamente tres verificacións: constrúe e valida a redución de tamaño, compraba estaticamente as 5 exports de `wasm:js-string` e as constantes de `wasm:js/string-constants`, e inicia `workerd` e un servizo local de eco TCP para executar todos os casos de uso HTTP/JSPI/TCP de `lib/cases.js`.

A implementación en liña realízase chamando directamente á API REST v4 de Cloudflare Workers desde `./dist.js` e `lib/cloudflare.js`, sen necesidade de instalar `wrangler`. Antes da implementación, exporte `CF_ID` e `CF_TOKEN` en `~/.config/token/cf.js` (ou mediante a ruta especificada con `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "Token de API con permisos de edición en Workers";
```

Tras executar `./dist.js`, o script recompilará e optimizará de novo `.wasm`, cargará `mooncf-upstream` e `mooncf-app`, vinculará `UPSTREAM`, activará os subdominios `workers.dev` de ambos e, a continuación, executará a validación `onlineCases` sobre as direccións en liña.

#### Comandos habituais

| Comando | Descrición |
| --- | --- |
| `bun install` | Instala as dependencias (incluído `workerd`) |
| `./build.js` | Compila, optimiza e mostra os tamaños de `.wasm` e Brotli |
| `./test.js` | Executa probas de compilación, imports estáticos e integración local |
| `./dev.js` | Inicia o `workerd` local (`127.0.0.1:8787`) e o servizo TCP echo (`127.0.0.1:19999`) |
| `./dist.js` | Publica en Cloudflare e executa a validación en liña |
| `CF_TEST_TCP=1 ./dist.js` | Publica e forza a execución da validación TCP en liña |

## V. Planes futuros

O proxecto actual xa validou a forma de colaboración entre `wasm-gc`, as funcións integradas de cadeas de JS, JSPI e `cloudflare:sockets`. Nos próximos pasos, ampliarase esta capacidade para crear bibliotecas independentes de clientes de PostgreSQL e Redis:

1. **Capa de transmisión de fluxos de bytes (`mooncf/socket`)**: transformará a actual solicitude de texto puntual nunha ponte de lectura/escritura de fluxos de bytes binarios (`Bytes` / `Uint8Array`) mediante conexións persistentes, compatible con `secureTransport: "off" | "on" | "starttls"`, a actualización mediante `socket.startTls()` e a xestión de tempos de espera.
2. **Cliente de Redis (`mooncf/redis`)**: implementará en MoonBit puro a análise e codificación en fluxo de RESP2 / RESP3, compatible con `AUTH` / `HELLO`, comandos habituais de KV/Hash/List/ZSet, Pipeline e `MULTI` / `EXEC`.
3. **Cliente de PostgreSQL (`mooncf/pg`)**: implementará en MoonBit puro o Wire Protocol v3, incluídos `SSLRequest`, `StartupMessage`, autenticación Cleartext / MD5 / SCRAM-SHA-256, consultas parametrizadas Simple/Extended Query, transaccións e descodificación de tipos habituais.

## VI. Materiais de referencia

- [Blog oficial de MoonBit: explicación do soporte para as funcións integradas de cadeas de JS](https://www.moonbitlang.com/blog/js-string-builtins)
- [Documentación oficial de MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Repositorio da proposta de WebAssembly GC](https://github.com/WebAssembly/gc)
- [Proposta de WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [Proposta de WebAssembly JavaScript Promise Integration (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [Blog oficial de V8: presentación da API WebAssembly JSPI](https://v8.dev/blog/jspi)
- [Repositorio de código aberto de Cloudflare workerd](https://github.com/cloudflare/workerd)
- [Documentación de Cloudflare Workers: sockets TCP (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Documentación de Cloudflare Workers: bandeiras de compatibilidade](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Enderezo de demostración en liña de mooncf](https://mooncf-app.5kk.workers.dev/)
