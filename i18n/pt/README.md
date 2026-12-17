# mooncf

Projeto mínimo de prática com MoonBit `wasm-gc` e `workerd` standalone. Atualmente já funciona roteamento HTTP, strings de zero cópia com JS String Builtins, `fetch` assíncrono via JSPI e conexões TCP com `cloudflare:sockets`; após otimização, o tamanho do `.wasm` é de 4,0 KB (1,8 KB após compressão Brotli).

Sobre esta linha de base, o próximo passo do projeto será encapsular, com base no `connect()` do Cloudflare, bibliotecas de conexão nativas para PostgreSQL (Wire Protocol v3) e Redis (RESP2 / RESP3) destinadas ao uso com MoonBit `wasm-gc`.

## I. Contexto

Cloudflare Workers e seu runtime open-source `workerd` executam em isolates V8, com limites rígidos quanto ao tamanho do pacote de script e ao tempo de cold start. Nesse ambiente, a introdução de linguagens não-JavaScript, no passado, encontrava obstáculos principalmente em três pontos:

- **Tamanho do runtime**: linguagens com GC (por exemplo, Go) normalmente precisam embutir o runtime e o colector no `.wasm`, resultando em tamanhos de vários MB; Rust tem tamanho menor, mas exige lidar com ownership e código colante do `wasm-bindgen` na lógica de negócio.
- **Custo de codificação/decodificação de strings**: o Wasm tradicional não possui tipo de string nativo; toda transferência de string entre JS e Wasm exige conversão UTF-8 / UTF-16 e cópia de memória na memória linear.
- **Adaptação de I/O assíncrono**: a lógica de edge depende fortemente de `fetch` e conexões de rede; o Wasm síncrono tradicional não consegue aguardar diretamente uma `Promise` do JS, e o uso de instrumentação Asyncify aumenta ainda mais o tamanho do artefato.

O MoonBit, em conjunto com três recursos do WebAssembly, resolve simultaneamente essas três categorias de problemas:

- **WasmGC**: o layout de objetos e a coleta de garbage são delegados diretamente ao engine V8 hospedeiro, sem necessidade de empacotar um runtime no `.wasm`.
- **JS String Builtins**: por meio de `wasm:js-string` e `wasm:js/string-constants`, permite que `String` do MoonBit corresponda diretamente a objetos de string JS no V8, habilitando passagem e retorno de parâmetros sem cópia.
- **JSPI (JavaScript Promise Integration)**: por meio de `WebAssembly.Suspending` e `WebAssembly.promising`, o V8 suspende e retoma a pilha de chamadas do Wasm, permitindo que o MoonBit utilize APIs assíncronas do host com sintaxe síncrona convencional.

Versões anteriores do `workerd` não passavam as opções de compilação necessárias para JS String Builtins ao carregar módulos `.wasm` estáticos, fazendo com que a instanciação de módulos com `wasm:js-string` falhasse. A nova versão do `workerd` (versão verificada neste artigo: `workerd@1.20261216.1` / V8 `16.0.141.12`) adicionou a flag de compatibilidade `wasm_esm_integration_builtins` e passa a oferecer JSPI nativamente, permitindo que essa combinação funcione completamente tanto em ambiente local quanto em produção.

## II. Objetivos

1. Fornecer um template mínimo de projeto MoonBit `wasm-gc` + `workerd` que possa ser decomposto e reutilizado diretamente.
2. Validar a interoperação de zero cópia com `JS String Builtins` em ASCII, chinês e pares de proxy de Emoji.
3. Validar a ponte via JSPI para `fetch` assíncrono e conexões TCP de saída com `cloudflare:sockets`.
4. Fornecer parâmetros de redução de tamanho com `moon-wasm-opt`, testes automatizados locais e scripts de publicação via API do Cloudflare, criando a base para a futura encapsulação de bibliotecas de conexão PostgreSQL / Redis.

## III. Estrutura e toolchain

### Relação de chamadas

```mermaid
flowchart TD
    Client["HTTP Client (curl / navegador)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — roteamento HTTP"]
        WasmJS["src/worker/wasm.js — wrapper JSPI (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"chamada de funções exportadas"| WasmJS
        WasmJS <-->|"String de zero cópia (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI suspensão/retomada)"| Upstream
        Wasm -.->|"env.tcp (JSPI suspensão/retomada)"| TcpJS
    end

    TcpJS -->|"connect() TCP de saída"| TcpSrv["serviço TCP (127.0.0.1:19999 / rede pública)"]
```

O `index.js` é responsável por receber requisições e distribuir rotas; o `wasm.js` instancia o `.wasm` e faz a ponte de capacidades assíncronas via JSPI; o processamento de strings e a montagem de resultados são executados em `_build/mooncf.wasm`.

### Lista de diretórios

**Código-fonte MoonBit (`src/`)**

- `src/moon.pkg`: configuração do pacote raiz, declarando o tipo `foreign_library` e as opções de linkagem `wasm-gc`
- `src/app.mbt`: exporta `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` e `moon.pkg`, concatenação de strings e análise Unicode
- `src/fetch/`: `fetch.mbt` e `moon.pkg`, importa `env.fetch` e retorna um resumo da resposta
- `src/tcp/`: `tcp.mbt` e `moon.pkg`, importa `env.tcp` e retorna um resumo da resposta TCP

**Camada anfitriã do Worker (`src/worker/`)**

- `src/worker/index.js`: ponto de entrada do `workerd` e roteamento HTTP
- `src/worker/wasm.js`: instancia o wasm e encapsula `fetch` / `tcp` com JSPI
- `src/worker/tcp.js`: implementação de leitura/escrita para `connect()` de `cloudflare:sockets`
- `src/worker/upstream.js`: Worker upstream com atraso via `scheduler.wait()`

**Configurações e scripts (diretório raiz e `lib/`)**

- `workerd.capnp`: Configuração local independente do `workerd`
- `moon.mod`, `package.json`: Lista de módulos MoonBit e dependências do Bun
- `build.js` / `lib/build.js`: Compilação do MoonBit, compressão com `moon-wasm-opt` e estatísticas de tamanho com Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: Verificação de imports estáticos e testes de integração com `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: Inicialização do `workerd` local e do serviço TCP echo
- `dist.js` / `lib/cloudflare.js`: Upload do Worker via API do Cloudflare e verificação em produção

### Versões da cadeia de ferramentas

| Ferramenta | Versão |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## Quatro: passo a passo, mão na massa

### Passo 1: fazer tudo rodar

Após instalar as dependências, execute `./test.js` para confirmar que o MoonBit, o Bun e o `workerd` locais funcionam em conjunto:

```sh
bun install
./test.js
```

Se os testes forem aprovados, a saída será:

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

Para solicitar manualmente cada rota, execute `./dev.js` para iniciar o serviço local. O script escutará simultaneamente em `127.0.0.1:8787` (HTTP) e `127.0.0.1:19999` (TCP echo):

```sh
./dev.js
```

Em seguida, use `curl` para verificar a interface:

```sh
# Estado do runtime, funções exportadas e suporte a JSPI
curl http://127.0.0.1:8787/

# Recebe um parâmetro em chinês e retorna uma string de saudação
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Análise de string mista com ASCII, chinês e emojis
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# Envio e retorno de texto multilinha via POST
curl -X POST --data-binary 'line1
Olá 👋' http://127.0.0.1:8787/echo

# Requisição assíncrona via JSPI a uma interface upstream com atraso
curl 'http://127.0.0.1:8787/fetch'

# Requisição via JSPI e connect() ao serviço TCP de eco local na porta 19999
curl 'http://127.0.0.1:8787/tcp'

# Envio de uma requisição HTTP/1.0 bruta via TCP para example.com:80
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

O código do repositório também já foi implantado em <https://mooncf-app.5kk.workers.dev/>. Substitua `http://127.0.0.1:8787` nos comandos acima pelo endereço online para acessar diretamente (consulte o passo 4 para ver as restrições do TCP online).

### Passo 2: cópia zero de strings (JS String Builtins)

Sem os JS String Builtins, a troca de strings entre JS e Wasm exige codificação, conversão e cópia por meio da memória linear. Com esse recurso ativado, o `String` do MoonBit passa a corresponder diretamente a uma referência de string nativa do JS no V8; a passagem de parâmetros, o retorno e a concatenação de strings deixam de copiar a memória linear.

A configuração do pacote raiz em `src/moon.pkg` é a seguinte:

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

`foreign_library` indica que o pacote raiz será compilado como um módulo de biblioteca para ser chamado pelo hospedeiro. Os subpacotes `src/text/moon.pkg`, `src/fetch/moon.pkg` e `src/tcp/moon.pkg` são declarados como `pkgtype(kind: "library")` e configurados com a mesma opção de vinculação `wasm-gc`.

`src/app.mbt` usa `#export_name(...)` para exportar a função de entrada, enquanto `src/text/text.mbt` utiliza diretamente os métodos padrão de string:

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

Ao passar `"Hello 世界 👋"`, `/analyze` retorna `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. O emoji `👋` ocupa 2 unidades de código UTF-16, portanto `length()` é `11`, enquanto `char_length()`, que conta por pontos de código Unicode, é `10`; `rev()` também não corrompe o par de substituição.

O lado do hospedeiro deve ativar a flag de compatibilidade em `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Se essa flag estiver ausente, o `workerd` tratará `wasm:js-string` como uma importação comum e tentará localizá-la, o que fará com que a instanciação falhe.

Usando `lib/wasm.js` para analisar `_build/mooncf.wasm`, é possível ver todas as importações estáticas:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 constantes de string globais
```

Por outro lado, ao acessar `GET /` durante a execução no `workerd`, `WebAssembly.Module.imports()` retornará apenas `env`, pois os builtins e as constantes de string já são fornecidos diretamente pelo embedder.

### Passo 3: `fetch` assíncrono (JSPI)

Atualmente, `moonbitlang/core/async` não possui uma implementação de loop de eventos com `wasm-gc`. Chamar diretamente `@async.sleep` gera o erro `sleep() is unimplemented on WASM backend`. Este projeto utiliza JSPI para acessar I/O assíncrono: o lado do MoonBit mantém uma escrita de função síncrona, enquanto o V8 suspende e retoma a pilha de chamadas do Wasm durante a espera.

Primeiro, em `src/fetch/fetch.mbt`, declare a função de importação do host `env.fetch` com assinatura síncrona:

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

Em seguida, em `src/worker/wasm.js`, aplique o encapsulamento JSPI nos dois lados: imports assíncronos são encapsulados com `WebAssembly.Suspending`, e entradas assíncronas são exportadas com `WebAssembly.promising` como funções que retornam `Promise`:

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

Para verificar o processo de suspensão e retomação, `src/worker/upstream.js` usa `await scheduler.wait(ms)` para construir um atraso assíncrono real:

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

Ao solicitar `/fetch?path=/delay?ms=300&text=...`, o V8 entra no Wasm por meio de `fetchSummary` e, ao chamar `host_fetch` e atingir o import `Suspending`, suspende o frame de pilha atual; quando `upstream.js` responde e retorna, o V8 retoma o frame de pilha, continua a execução de `summarize` e, por fim, resolve o `Promise`.

### Passo 4: TCP nativo (`cloudflare:sockets`)

O TCP de saída reutiliza o mesmo mecanismo JSPI. `src/tcp/tcp.mbt` declara o import `host_tcp` e retorna um resumo truncado aos primeiros 64 caracteres:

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

`src/worker/tcp.js` chama `connect()` do Cloudflare Workers para estabelecer a conexão e ler/escrever dados do fluxo, com limite máximo de leitura por operação de `MAX_BYTES = 65536`; ao final, o socket é fechado em `finally`:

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

`src/worker/wasm.js` adiciona `try/catch` a `tcpExchange`; em caso de exceção de conexão, retorna a MoonBit a string `"TCP_ERROR: <mensagem de erro>"`.

Para execução local, é necessário permitir que o `workerd` acesse o loopback e a rede local. O `workerd.capnp` configura o serviço `internet`:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

O arquivo complementar `lib/tcp-server.js` escuta em `127.0.0.1:19999` e, ao receber dados, retorna `"echo:" + payload` e fecha a conexão. Com o `workerd` local independente, todos os testes de `/tcp` são aprovados; a conta de teste atual em produção na Cloudflare retorna `TCP_ERROR: proxy request failed` ao executar `connect()`, portanto `./dist.js` omite por padrão a verificação de TCP em produção, podendo ser forçada com `CF_TEST_TCP=1 ./dist.js`.

### Passo 5: Otimização de tamanho (`moon-wasm-opt`)

O `lib/build.js` chama o `moon-wasm-opt` (Binaryen 125) incluído na toolchain do MoonBit para uma segunda otimização após a compilação `release`:

| Fase | Tamanho |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (redução de 2.2 KB, queda de 35.9%) |
| Após compressão com Brotli | `1.8 KB` |

Os comandos utilizados são os seguintes:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Os parâmetros dividem-se em três grupos:

- `--enable-gc --enable-reference-types --enable-multivalue`: ativa o WasmGC, os tipos de referência e o suporte a múltiplos valores de retorno.
- `-O4 --converge`: otimização de nível máximo, iterando até que o tamanho não mude mais.
- `--strip-debug --strip-producers --strip-target-features`: remove informações de depuração e seções de metadados não relacionados ao tempo de execução.

Há duas categorias de passes que não podem ser ativadas: `--gto` / `--remove-unused-types` / `--type-merging` exigem a premissa `--closed-world` e quebrariam módulos de biblioteca com `imports` do host; `--minify-imports` reescreveria os nomes de importação, quebrando as convenções de módulos e bindings integrados do `workerd`.

### Passo 6: roteamento, testes e publicação

#### Roteamento HTTP

| Método | Caminho | Descrição |
| --- | --- | --- |
| `GET` | `/` | Informações sobre o runtime, exports Wasm e suporte a JSPI
| `GET` | `/hello?name=World` | A string é passada ao MoonBit, que concatena a saudação e a retorna
| `GET` | `/analyze?text=Hello%20世界%20👋` | Comprimento UTF-16, número de pontos de código, primeiro caractere, primeiros 3 caracteres e resultado invertido
| `POST` | `/echo` | A string do corpo da requisição é devolvida inalterada (requisições não POST retornam `405`)
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit via JSPI chama o upstream `UPSTREAM.fetch` |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit via JSPI chama `cloudflare:sockets` |
| Outros | Outros caminhos | Retorna `404` `{ error: "not_found" }` |

#### Testes automatizados e publicação

`./test.js` executa três etapas de validação em sequência: construir e verificar a redução de tamanho, realizar verificação estática das 5 exportações de `wasm:js-string` e das constantes de `wasm:js/string-constants`, e iniciar `workerd` e um serviço de eco TCP local para executar todos os casos HTTP/JSPI/TCP em `lib/cases.js`.

A implantação em produção é realizada por `./dist.js` e `lib/cloudflare.js`, que chamam diretamente a Cloudflare Workers REST API v4, sem necessidade de instalar `wrangler`. Antes da implantação, exporte `CF_ID` e `CF_TOKEN` em `~/.config/token/cf.js` (ou no caminho especificado por `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API Token com permissão de edição no Workers";
```

Após executar `./dist.js`, o script recompila e otimiza o `.wasm`, faz upload de `mooncf-upstream` e `mooncf-app`, vincula `UPSTREAM`, ativa os subdomínios `workers.dev` de ambos e, em seguida, executa a validação `onlineCases` no endereço de produção.

#### Comandos comuns

| Comando | Descrição |
| --- | --- |
| `bun install` | Instala dependências (incluindo `workerd`) |
| `./build.js` | Compila, otimiza e exibe o tamanho do `.wasm` e do Brotli |
| `./test.js` | Executa build, imports estáticos e testes de integração locais |
| `./dev.js` | Inicia o `workerd` local (`127.0.0.1:8787`) e o serviço TCP echo (`127.0.0.1:19999`) |
| `./dist.js` | Publica no Cloudflare e executa a validação em produção |
| `CF_TEST_TCP=1 ./dist.js` | Publica e força a execução da validação TCP em produção |

## Cinco. Próximos passos

O projeto atual já validou a integração de `wasm-gc`, JS String Builtins, JSPI e `cloudflare:sockets`. O plano é estender essa capacidade para bibliotecas de cliente independentes de PostgreSQL e Redis:

1. **Camada de transporte de fluxo de bytes (`mooncf/socket`)**: transformar o atual pedido de texto único em uma ponte de leitura/escrita de fluxo binário em conexão longa (`Bytes` / `Uint8Array`), suportando `secureTransport: "off" | "on" | "starttls"`, upgrade via `socket.startTls()` e tratamento de timeout.
2. **Cliente Redis (`mooncf/redis`)**: implementar em MoonBit puro o parsing e encoding em streaming de RESP2 / RESP3, com suporte a `AUTH` / `HELLO`, comandos comuns de KV/Hash/List/ZSet, Pipeline e `MULTI` / `EXEC`.
3. **Cliente PostgreSQL (`mooncf/pg`)**: implementar em MoonBit puro o Wire Protocol v3, incluindo `SSLRequest`, `StartupMessage`, autenticação Cleartext / MD5 / SCRAM-SHA-256, consultas parametrizadas Simple/Extended Query, transações e decodificação de tipos comuns.

## Seis. Referências

- [Blog oficial MoonBit: Notas de suporte a JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Documentação oficial MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Repositório da proposta WebAssembly GC](https://github.com/WebAssembly/gc)
- [Proposta WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [Proposta WebAssembly JavaScript Promise Integration (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [Blog oficial V8: Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Repositório open source do Cloudflare workerd](https://github.com/cloudflare/workerd)
- [Documentação Cloudflare Workers: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Documentação Cloudflare Workers: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Endereço da demonstração online mooncf](https://mooncf-app.5kk.workers.dev/)
