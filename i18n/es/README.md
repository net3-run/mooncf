# mooncf

Proyecto mínimo de práctica de MoonBit `wasm-gc` con `workerd` independiente. Actualmente ya se han validado las rutas HTTP, las cadenas de caracteres sin copia mediante JS String Builtins, el `fetch` asíncrono con JSPI y las conexiones TCP de `cloudflare:sockets`; el tamaño del `.wasm` optimizado es de 4.0 KB (1.8 KB con compresión Brotli).

Sobre esta base, el siguiente paso del proyecto será encapsular, sobre Cloudflare `connect()`, bibliotecas de conexión nativas de PostgreSQL (Wire Protocol v3) y Redis (RESP2 / RESP3) para su uso con MoonBit `wasm-gc`.

## I. Antecedentes

Cloudflare Workers y su runtime de código abierto `workerd` se ejecutan sobre V8 Isolates, con restricciones estrictas en el tamaño del paquete de scripts y el tiempo de arranque en frío. En este entorno, introducir un lenguaje distinto de JavaScript solía estrellarse principalmente en tres puntos:

- **Tamaño del runtime**: los lenguajes con recolección de basura (por ejemplo, Go) normalmente deben incluir el runtime y el GC en el `.wasm`, lo que suele suponer varios MB; Rust, aunque más ligero, exige gestionar la propiedad y el código pegamento de `wasm-bindgen` en la lógica de negocio.
- **Coste de codificación/decodificación de cadenas**: el Wasm tradicional no tiene un tipo de cadena nativo, por lo que cada vez que JS y Wasm intercambian cadenas hay que realizar la conversión UTF-8 / UTF-16 y la copia de memoria en la memoria lineal.
- **Adaptación de E/S asíncrona**: la lógica de borde depende en gran medida de `fetch` y de la red; el Wasm síncrono clásico no puede esperar directamente a una `Promise` de JS, e instar con Asyncify volvería a inflar el tamaño del artefacto.

MoonBit y tres características de WebAssembly resuelven simultáneamente estos tres tipos de problemas:

- **WasmGC**: el diseño de objetos y la recolección de basura los asume directamente el motor V8 del host, sin necesidad de empacar un runtime en el `.wasm`.
- **JS String Builtins**: mediante `wasm:js-string` y `wasm:js/string-constants`, la `String` de MoonBit se corresponde directamente con el objeto de cadena JS en V8, permitiendo pasar y devolver valores sin copia.
- **JSPI (JavaScript Promise Integration)**: mediante `WebAssembly.Suspending` y `WebAssembly.promising`, V8 suspende y reanuda la pila de llamadas Wasm, lo que permite a MoonBit invocar las API asíncronas del host con una sintaxis síncrona habitual.

En versiones anteriores, `workerd` no pasaba las opciones de compilación requeridas por JS String Builtins al cargar módulos `.wasm` estáticos, lo que provocaba que la instancia de módulos con `wasm:js-string` fallara. La nueva versión de `workerd` (versión verificada en este artículo: `workerd@1.20261216.1` / V8 `16.0.141.12`) introduce la bandera de compatibilidad `wasm_esm_integration_builtins` y ofrece JSPI de forma nativa, de modo que esta combinación puede funcionar por completo en local y en producción.

## II. Objetivo

1. Proporcionar una plantilla mínima de proyecto MoonBit `wasm-gc` + `workerd` que pueda desmontarse y reutilizar directamente.
2. Verificar la interoperabilidad sin copia de `JS String Builtins` con ASCII, chino y pares de surrogates de Emoji.
3. Verificar el puenteado de `fetch` asíncrona y conexiones TCP salientes de `cloudflare:sockets` mediante JSPI.
4. Indicar los parámetros de recorte de tamaño de `moon-wasm-opt`, pruebas automatizadas en local y scripts de publicación vía API de Cloudflare, sentando las bases para futuros wrappers de bibliotecas de conexión PostgreSQL / Redis.

## III. Estructura y cadena de herramientas

### Relaciones de llamadas

```mermaid
flowchart TD
    Client["HTTP Client (curl / navegador)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — Rutas HTTP"]
        WasmJS["src/worker/wasm.js — Envoltorio JSPI (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — Binding de servicio UPSTREAM"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"Llamar funciones exportadas"| WasmJS
        WasmJS <-->|"String sin copia (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI suspensión/reanudación)"| Upstream
        Wasm -.->|"env.tcp (JSPI suspensión/reanudación)"| TcpJS
    end

    TcpJS -->|"connect() TCP saliente"| TcpSrv["Servicio TCP (127.0.0.1:19999 / Internet)"]
```

`index.js` se encarga de recibir peticiones y dispatchear rutas; `wasm.js` instancia el `.wasm` y puentea las capacidades asíncronas mediante JSPI; el procesamiento de cadenas y el ensamblaje de resultados se ejecutan en `_build/mooncf.wasm`.

### Inventario de directorios

**Código fuente de MoonBit (`src/`)**

- `src/moon.pkg`: configuración del paquete raíz, declara el tipo `foreign_library` y las opciones de enlace `wasm-gc`
- `src/app.mbt`: exporta `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` y `moon.pkg`, concatenación de cadenas y análisis Unicode
- `src/fetch/`: `fetch.mbt` y `moon.pkg`, importa `env.fetch` y devuelve un resumen de la respuesta
- `src/tcp/`: `tcp.mbt` y `moon.pkg`, importan `env.tcp` y devuelven un resumen de la respuesta TCP

**Capa de host del Worker (`src/worker/`)**

- `src/worker/index.js`: punto de entrada de `workerd` y enrutamiento HTTP
- `src/worker/wasm.js`: instancia el WASM y envuelve `fetch` / `tcp` con JSPI
- `src/worker/tcp.js`: implementación de lectura y escritura de `connect()` de `cloudflare:sockets`
- `src/worker/upstream.js`: Worker de nivel superior con retardo mediante `scheduler.wait()`

**Configuración y scripts (directorio raíz y `lib/`)**

- `workerd.capnp`: configuración local independiente de `workerd`
- `moon.mod` y `package.json`: lista de módulos de MoonBit y dependencias de Bun
- `build.js` / `lib/build.js`: compila MoonBit, comprime con `moon-wasm-opt` y calcula el tamaño con Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: comprueba las importaciones estáticas y realiza pruebas de integración con `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: inicia un `workerd` local y un servicio TCP echo
- `dist.js` / `lib/cloudflare.js`: sube el Worker mediante la API de Cloudflare y realiza una verificación en línea

### Versiones de la cadena de herramientas

| Herramienta | Versión |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## IV. Poniéndose manos a la obra paso a paso

### Paso 1: Ponerlo en marcha

Tras instalar las dependencias, ejecuta `./test.js` y verifica que MoonBit, Bun y `workerd` en tu máquina funcionan correctamente entre sí:

```sh
bun install
./test.js
```

Una vez superadas las pruebas, la salida es la siguiente:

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

Si necesitas solicitar manualmente cada ruta, ejecuta `./dev.js` para iniciar el servicio local. El script escuchará simultáneamente en `127.0.0.1:8787` (HTTP) y `127.0.0.1:19999` (TCP echo):

```sh
./dev.js
```

A continuación puedes usar `curl` para verificar la API:

```sh
# Estado del runtime, funciones exportadas y compatibilidad con JSPI
curl http://127.0.0.1:8787/

# Pasar un parámetro en chino y devolver una cadena de saludo
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Análisis de cadenas que mezclan ASCII, chino y emojis
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# Ida y vuelta de texto multilínea por POST
curl -X POST --data-binary 'line1
Hola 👋' http://127.0.0.1:8787/echo

# Solicitar de forma asíncrona la interfaz upstream con retardo a través de JSPI
curl 'http://127.0.0.1:8787/fetch'

# Solicitar el servicio TCP echo del puerto 19999 local a través de JSPI y connect()
curl 'http://127.0.0.1:8787/tcp'

# Enviar una solicitud HTTP/1.0 en bruto a example.com:80 por TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

El código del repositorio también se ha desplegado en <https://mooncf-app.5kk.workers.dev/>. Sustituye `http://127.0.0.1:8787` en los comandos anteriores por la dirección en producción para acceder directamente (las limitaciones del TCP en producción se detallan en el paso 4).

### Paso 2: Cero copias de cadenas (JS String Builtins)

Sin JS String Builtins, el intercambio de cadenas entre JS y Wasm requiere conversiones de codificación y copias a través de la memoria lineal. Al activar esta característica, el `String` de MoonBit corresponde directamente a la referencia de cadena JS nativa de V8; los parámetros de función, los valores de retorno y la concatenación de cadenas ya no copian la memoria lineal.

El archivo de configuración del paquete raíz, `src/moon.pkg`, es el siguiente:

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

`foreign_library` indica que el paquete raíz se compila como módulo de biblioteca para que el host lo invoque. Los subpaquetes `src/text/moon.pkg`, `src/fetch/moon.pkg` y `src/tcp/moon.pkg` se declaran con `pkgtype(kind: "library")` y configuran las mismas opciones de enlace `wasm-gc`.

`src/app.mbt` usa `#export_name(...)` para exportar la función de entrada, y `src/text/text.mbt` emplea directamente los métodos estándar de cadenas:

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

Al pasar `"Hello 世界 👋"`, `/analyze` devuelve `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. El emoji `👋` ocupa 2 unidades de código UTF-16, por lo que `length()` es `11`, `char_length()` que cuenta por puntos de código Unicode es `10`, y `rev()` no rompe los pares de sustitución.

El lado host debe activar el indicador de compatibilidad en `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Si falta este indicador, `workerd` tratará `wasm:js-string` como una importación común, lo que causará un fallo de instanciación.

Analizando `_build/mooncf.wasm` con `lib/wasm.js`, se pueden ver todas las importaciones estáticas:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 constantes globales de cadena
```

En cambio, al acceder a `GET /` en el runtime de `workerd`, `WebAssembly.Module.imports()` solo devuelve `env`, ya que los builtins y las constantes de cadena ya los proporciona directamente el incorporador.

### Paso 3: `fetch` asíncrono (JSPI)

`moonbitlang/core/async` aún no tiene una implementación del bucle de eventos con `wasm-gc`; llamar directamente a `@async.sleep` produce el error `sleep() is unimplemented on WASM backend`. Este proyecto usa JSPI para acceder a la E/S asíncrona: el lado de MoonBit mantiene la escritura de funciones síncronas y, durante la espera, V8 suspende y retoma la pila de llamadas de Wasm.

Primero, en `src/fetch/fetch.mbt`, declara la función de importación del host `env.fetch` con una firma síncrona:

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

A continuación, envuelve ambos lados en `src/worker/wasm.js` con JSPI: las importaciones asíncronas se envuelven con `WebAssembly.Suspending`, y los puntos de entrada asíncronos se exportan con `WebAssembly.promising` como funciones que devuelven un `Promise`:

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

Para verificar el proceso de suspensión y reanudación, `src/worker/upstream.js` utiliza `await scheduler.wait(ms)` para generar un retardo asíncrono real:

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

Al solicitar `/fetch?path=/delay?ms=300&text=...`, V8 entra en Wasm a través de `fetchSummary` y, al llamar a `host_fetch` y coincidir con la importación `Suspending`, suspende el marco de pila actual; cuando `upstream.js` responde y devuelve el resultado, V8 reanuda el marco de pila, continúa ejecutando `summarize` y finalmente resuelve el `Promise`:

### Paso 4: TCP nativo (`cloudflare:sockets`)

El TCP saliente reutiliza el mismo mecanismo JSPI. `src/tcp/tcp.mbt` declara la importación `host_tcp` y devuelve un resumen recortando los primeros 64 caracteres:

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

`src/worker/tcp.js` llama a `connect()` de Cloudflare Workers para establecer una conexión y leer y escribir datos de flujo; el límite máximo de lectura por vez es `MAX_BYTES = 65536`, y al finalizar cierra el socket en `finally`:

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

`src/worker/wasm.js` añade un `try/catch` a `tcpExchange` y, si se produce una excepción de conexión, devuelve a MoonBit `"TCP_ERROR: <mensaje de error>"`:

Para ejecutarlo localmente, es necesario permitir que `workerd` acceda al bucle de retorno local y a la red. `workerd.capnp` configura el servicio `internet`:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

El archivo complementario `lib/tcp-server.js` escucha en `127.0.0.1:19999` y, al recibir datos, devuelve `"echo:" + payload` y cierra la conexión. Todas las pruebas de `/tcp` pasan con un `workerd` independiente localmente; sin embargo, la cuenta de prueba actual devuelve `TCP_ERROR: proxy request failed` al ejecutar `connect()` en línea en Cloudflare. Por ello, `./dist.js` omite por defecto la verificación TCP en línea, pero se puede forzar su ejecución con `CF_TEST_TCP=1 ./dist.js`:

### Paso 5: Optimización del tamaño (`moon-wasm-opt`)

`lib/build.js` llama a `moon-wasm-opt` (Binaryen 125), incluido en la cadena de herramientas de MoonBit, para realizar una segunda optimización después de la compilación `release`:

| Fase | Tamaño |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (reducción de 2.2 KB, 35.9 %) |
| Tras compresión con Brotli | `1.8 KB` |

Los comandos utilizados son los siguientes:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Los efectos de los parámetros se dividen en tres grupos:

- `--enable-gc --enable-reference-types --enable-multivalue`: activa WasmGC, los tipos de referencia y el soporte de múltiples valores de retorno.
- `-O4 --converge`: aplica el nivel más alto de optimización e itera hasta que el tamaño deje de cambiar.
- `--strip-debug --strip-producers --strip-target-features`: elimina la información de depuración y las secciones de metadatos que no son necesarias en tiempo de ejecución.

Hay dos tipos de passes que no se pueden activar: `--gto` / `--remove-unused-types` / `--type-merging` requieren la suposición `--closed-world` y romperían los módulos de biblioteca con `imports` del host; `--minify-imports` modificaría los nombres de las importaciones y rompería las convenciones de módulos y vinculaciones integradas de `workerd`:

### Paso 6: Enrutamiento, pruebas y publicación

#### Enrutamiento HTTP

| Método | Ruta | Descripción |
| --- | --- | --- |
| `GET` | `/` | Información sobre el tiempo de ejecución, las exportaciones de Wasm y el soporte de JSPI |
| `GET` | `/hello?name=World` | La cadena se pasa a MoonBit, que la concatena para generar un saludo y la devuelve |
| `GET` | `/analyze?text=Hello%20世界%20👋` | Longitud UTF-16, número de puntos de código, primer carácter, primeros 3 caracteres y resultado invertido |
| `POST` | `/echo` | La cadena del cuerpo de la solicitud se devuelve tal cual (los métodos distintos de POST devuelven `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit llama a `UPSTREAM.fetch` a través de JSPI |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit llama a `cloudflare:sockets` a través de JSPI |
| Otros | Otras rutas | Devuelve `404` `{ error: "not_found" }` |

#### Pruebas automatizadas y publicación

`./test.js` realiza tres verificaciones sucesivas: compila y comprueba la reducción del tamaño, verifica estáticamente las 5 exportaciones de `wasm:js-string` y las constantes de `wasm:js/string-constants`, y arranca `workerd` junto con el servicio local de eco TCP para ejecutar todos los casos de prueba HTTP/JSPI/TCP de `lib/cases.js`:

El despliegue en línea lo realizan `./dist.js` y `lib/cloudflare.js` llamando directamente a la API REST v4 de Cloudflare Workers, sin necesidad de instalar `wrangler`. Antes del despliegue, exporta `CF_ID` y `CF_TOKEN` en `~/.config/token/cf.js` (o especifica la ruta mediante `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API Token con permisos de edición de Workers";
```

Después de ejecutar `./dist.js`, el script recompilará y optimizará el `.wasm`, subirá `mooncf-upstream` y `mooncf-app` y vinculará `UPSTREAM`, habilitará los subdominios de `workers.dev` de ambos y ejecutará la validación `onlineCases` contra la dirección en línea.

#### Comandos comunes

| Comando | Descripción |
| --- | --- |
| `bun install` | Instalar dependencias (incluye `workerd`) |
| `./build.js` | Compilar, optimizar y mostrar el tamaño del `.wasm` y de Brotli |
| `./test.js` | Ejecutar el build, los imports estáticos y las pruebas de integración locales |
| `./dev.js` | Iniciar `workerd` local (`127.0.0.1:8787`) y el servicio TCP echo (`127.0.0.1:19999`) |
| `./dist.js` | Publicar en Cloudflare y ejecutar la validación en línea |
| `CF_TEST_TCP=1 ./dist.js` | Publicar y forzar la validación TCP en línea |

## V. Próximos pasos

El proyecto actual ha validado la forma en que colaboran `wasm-gc`, JS String Builtins, JSPI y `cloudflare:sockets`; los próximos pasos consisten en extender estas capacidades como bibliotecas de cliente independientes para PostgreSQL y Redis:

1. **Capa de transferencia de flujo de bytes (`mooncf/socket`)**: transformar la solicitud de texto individual actual en un puente de lectura/escritura de flujo de bytes binario de conexión persistente (`Bytes` / `Uint8Array`), con soporte para `secureTransport: "off" | "on" | "starttls"`, upgrade de `socket.startTls()` y manejo de timeouts.
2. **Cliente de Redis (`mooncf/redis`)**: implementación en MoonBit puro del análisis y codificación por flujo de RESP2 / RESP3, con soporte para `AUTH` / `HELLO`, comandos comunes de KV/Hash/List/ZSet, Pipeline y `MULTI` / `EXEC`.
3. **Cliente de PostgreSQL (`mooncf/pg`)**: implementación en MoonBit puro del Wire Protocol v3, incluyendo `SSLRequest`, `StartupMessage`, autenticación Cleartext / MD5 / SCRAM-SHA-256, consultas parametrizadas Simple/Extended Query, transacciones y decodificación de tipos comunes.

## VI. Referencias

- [Blog oficial de MoonBit: descripción del soporte para JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Documentación oficial de MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Repositorio de la propuesta de WebAssembly GC](https://github.com/WebAssembly/gc)
- [Propuesta de WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [Propuesta de WebAssembly JavaScript Promise Integration (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [Blog oficial de V8: Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Repositorio open source de Cloudflare workerd](https://github.com/cloudflare/workerd)
- [Documentación de Cloudflare Workers: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Documentación de Cloudflare Workers: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Dirección de la demo en línea de mooncf](https://mooncf-app.5kk.workers.dev/)
