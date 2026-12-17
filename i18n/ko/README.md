# mooncf

MoonBit `wasm-gc`와 독립형 `workerd`의 최소 실전 프로젝트. 현재 HTTP 라우팅, JS String Builtins 제로 카피 문자열, JSPI 비동기 `fetch` 및 `cloudflare:sockets` TCP 연결까지 모두 정상 동작하며, 최적화 후 `.wasm` 크기는 4.0 KB(Brotli 압축 시 1.8 KB)입니다.

이 기준을 바탕으로, 프로젝트의 다음 단계는 Cloudflare `connect()`를 기반으로 MoonBit `wasm-gc`에서 사용할 PostgreSQL(Wire Protocol v3) 및 Redis(RESP2 / RESP3) 네이티브 연결 라이브러리를 패키징하는 것입니다.

## 1. 배경

Cloudflare Workers 및 오픈 소스 런타임 `workerd`는 V8 Isolates에서 실행되며, 스크립트 패키지 크기와 콜드 스타트 시간에 엄격한 제한이 있다. 이런 환경에서 비-JavaScript 언어를 도입하는 것은 과거에 주로 세 가지 장벽에 막혔다:

- **런타임 크기**: 가비지 컬렉션이 있는 언어(예: Go)는 보통 런타임과 GC를 함께 `.wasm`에 포함해야 하므로 크기가 수 MB에 달하는 경우가 많다. Rust는 크기가 작지만, 비즈니스 로직에서 소유권과 `wasm-bindgen` 접착 코드를 처리해야 한다.
- **문자열 인코딩/디코딩 오버헤드**: 기존 Wasm에는 네이티브 문자열 타입이 없어, JS와 Wasm 간에 문자열을 전달할 때마다 리니어 메모리에서 UTF-8 / UTF-16 변환과 메모리 복사를 수행해야 한다.
- **비동기 I/O 호환**: 엣지 로직은 `fetch` 및 네트워크 연결에 크게 의존하지만, 기존 동기 Wasm은 JS `Promise`를 직접 대기할 수 없고, Asyncify 인스트루멘테이션을 사용하면 결과물 크기가 더 커진다.

MoonBit는 세 가지 WebAssembly 특성을 통해 이 세 가지 문제 유형을 동시에 해결한다:

- **WasmGC**: 객체 레이아웃과 가비지 컬렉션을 호스트 V8 엔진이 직접 담당하므로 `.wasm`에 런타임을 포함할 필요가 없다.
- **JS String Builtins**: `wasm:js-string`과 `wasm:js/string-constants`를 통해 MoonBit `String`이 V8의 JS 문자열 객체에 직접 매핑되어, 제로 복사 인자 전달과 반환을 구현한다.
- **JSPI(JavaScript Promise Integration)**: `WebAssembly.Suspending`과 `WebAssembly.promising`을 통해 V8이 Wasm 호출 스택을 일시 중지하고 복원하여, MoonBit가 일반 동기 코드로 호스트의 비동기 API를 호출할 수 있게 한다.

초기 `workerd`는 정적 `.wasm` 모듈을 로드할 때 JS String Builtins에 필요한 컴파일 옵션을 전달하지 않아, `wasm:js-string`이 포함된 모듈의 인스턴스화에 실패했다. 신규 `workerd`(본문에서 검증한 버전 `workerd@1.20261216.1` / V8 `16.0.141.12`)는 `wasm_esm_integration_builtins` 호환성 플래그를 추가하고 JSPI를 네이티브로 제공하여, 이 조합이 로컬 및 프로덕션 환경에서 완전히 실행되도록 했다.

## 2. 목표

1. 직접 분해하고 재사용할 수 있는 MoonBit `wasm-gc` + `workerd` 최소 프로젝트 템플릿을 제공한다.
2. `JS String Builtins`가 ASCII, 중국어 및 Emoji 서리
3. JSPI를 통해 비동기 `fetch` 및 `cloudflare:sockets` 아웃바운드 TCP 연결을 검증합니다.
4. `moon-wasm-opt` 볼륨 축소 파라미터, 로컬 자동화 테스트 및 Cloudflare API 배포 스크립트를 제공하고, 향후 PostgreSQL / Redis 커넥션 라이브러리 패키징의 기초를 다집니다.

## 3. 구조와 툴체인

### 호출 관계

```mermaid
flowchart TD
    Client["HTTP 클라이언트 (curl / 브라우저)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP 라우팅"]
        WasmJS["src/worker/wasm.js — JSPI 래핑 (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"내보낸 함수 호출"| WasmJS
        WasmJS <-->|"제로 카피 String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI 일시정지/재개)"| Upstream
        Wasm -.->|"env.tcp (JSPI 일시정지/재개)"| TcpJS
    end

    TcpJS -->|"connect() 아웃바운드 TCP"| TcpSrv["TCP 서비스 (127.0.0.1:19999 / 공공 네트워크)"]
```

`index.js`는 요청 수신 및 라우트 분발을 담당하고, `wasm.js`는 `.wasm` 인스턴스화와 JSPI를 통한 비동기 기능 브리지를 담당하며, 문자열 가공과 결과 조립은 `_build/mooncf.wasm`에서 실행됩니다.

### 디렉토리 목록

**MoonBit 소스 코드(`src/`)**

- `src/moon.pkg`: 루트 패키지 구성으로, `foreign_library` 유형과 `wasm-gc` 링크 옵션을 선언
- `src/app.mbt`: `hello` / `analyze` / `fetch_summary` / `tcp_exchange` 내보내기
- `src/text/`: `text.mbt` 및 `moon.pkg`, 문자열 연결과 Unicode 분석
- `src/fetch/`: `fetch.mbt` 및 `moon.pkg`, `env.fetch` 가져오기 및 응답 요약 반환
- `src/tcp/`：`tcp.mbt` 및 `moon.pkg`에서 `env.tcp`를 가져와 TCP 응답 요약 반환

**Worker 호스트 계층(`src/worker/`)**

- `src/worker/index.js`：`workerd` 진입점 및 HTTP 라우팅
- `src/worker/wasm.js`：Wasm 인스턴스화 및 JSPI로 `fetch` / `tcp` 래핑
- `src/worker/tcp.js`：`cloudflare:sockets` `connect()` 읽기/쓰기 구현
- `src/worker/upstream.js`：`scheduler.wait()` 지연이 적용된 업스트림 Worker

**설정 및 스크립트(루트 디렉터리 및 `lib/`)**

- `workerd.capnp`：로컬 독립형 `workerd` 설정
- `moon.mod`, `package.json`：MoonBit 모듈 및 Bun 의존성 목록
- `build.js` / `lib/build.js`：MoonBit 컴파일, `moon-wasm-opt` 압축 및 Brotli 용량 통계
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`：정적 imports 검사 및 `workerd` 통합 테스트
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`：로컬 `workerd` 및 TCP echo 서비스 시작
- `dist.js` / `lib/cloudflare.js`：Cloudflare API를 통해 Worker 업로드 및 온라인 검증

### 툴체인 버전

| 툴 | 버전 |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12`(`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## 4. 단계별 실습

### 1단계: 먼저 실행해 보기

의존성을 설치한 후 `./test.js`를 실행하여 로컬 MoonBit, Bun 및 `workerd`가 모두 정상적으로 연동되는지 확인합니다.

```sh
bun install
./test.js
```

테스트 통과 시 다음과 같이 출력됩니다.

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

각 라우팅을 수동으로 요청하려면 `./dev.js`를 실행하여 로컬 서비스를 시작할 수 있습니다. 이 스크립트는 `127.0.0.1:8787`(HTTP)과 `127.0.0.1:19999`(TCP echo)를 동시에 리스닝합니다.

```sh
./dev.js
```

그런 다음 `curl`로 인터페이스를 확인할 수 있습니다.

```sh
# 실행 시, 내보낸 함수 및 JSPI 지원 상태
curl http://127.0.0.1:8787/

# 중국어 파라미터를 전달하면 인사 문자열 반환
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# ASCII, 중국어 및 Emoji가 혼합된 문자열 분석
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# 다중 행 텍스트 POST 왕복
curl -X POST --data-binary 'line1
안녕하세요 👋' http://127.0.0.1:8787/echo

# JSPI를 통해 업스트림 지연 인터페이스에 비동기 요청
curl 'http://127.0.0.1:8787/fetch'

# JSPI 및 connect()를 통해 로컬 19999 포트 TCP echo 서비스에 요청
curl 'http://127.0.0.1:8787/tcp'

# TCP를 통해 example.com:80으로 원시 HTTP/1.0 요청 전송
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

저장소 코드는 <https://mooncf-app.5kk.workers.dev/>에도 배포되어 있습니다. 위 명령의 `http://127.0.0.1:8787`을 온라인 주소로 바꾸면 바로 접속할 수 있습니다(온라인 TCP 제한은 4단계 참조).

### 2단계: 문자열 제로 복사(JS String Builtins)

JS String Builtins이 없으면 JS와 Wasm 간 문자열 교환 시 선형 메모리를 통한 인코딩 변환 및 복사가 필요합니다. 이 기능을 활성화하면 MoonBit의 `String`이 V8의 네이티브 JS 문자열 참조에 직접 매핑되어 함수 파라미터 전달, 반환 및 문자열 연결 시 더 이상 선형 메모리를 복사하지 않습니다.

루트 패키지 설정 파일 `src/moon.pkg`는 다음과 같습니다.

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

`foreign_library`는 루트 패키지가 호스트에서 호출하는 라이브러리 모듈로 컴파일됨을 나타냅니다. 하위 패키지 `src/text/moon.pkg`, `src/fetch/moon.pkg`, `src/tcp/moon.pkg`는 `pkgtype(kind: "library")`로 선언되었으며 동일한 `wasm-gc` 링크 옵션이 구성되었습니다.

`src/app.mbt`는 `#export_name(...)`으로 진입점 함수를 내보내고, `src/text/text.mbt`는 표준 문자열 메서드를 직접 사용합니다.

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

`"Hello 世界 👋"`를 전달하면 `/analyze`는 `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`를 반환합니다. Emoji `👋`는 2개의 UTF-16 코드 유닛을 차지하므로 `length()`는 `11`이고, 유니코드 코드 포인트로 계산한 `char_length()`는 `10`이며, `rev()`도 대리자 쌍을 손상시키지 않습니다.

호스트 측에서는 `workerd.capnp`에서 호환성 플래그를 반드시 활성화해야 합니다.

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

이 플래그가 없으면 `workerd`가 `wasm:js-string`을 일반 import로 검색하여 인스턴스화에 실패합니다.

`lib/wasm.js`로 `_build/mooncf.wasm`을 파싱하면 모든 정적 imports를 확인할 수 있습니다.

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18개의 문자열 상수 global
```

반면 `workerd` 실행 시 `GET /`에 접근하면 `WebAssembly.Module.imports()`는 `env`만 반환합니다. builtins 및 문자열 상수가 이미 임베더에 의해 직접 제공되기 때문입니다.

### 3단계: 비동기 `fetch`(JSPI)

`moonbitlang/core/async`에는 현재 `wasm-gc` 이벤트 루프 구현이 없어 `@async.sleep`을 직접 호출하면 `sleep() is unimplemented on WASM backend` 오류가 발생합니다. 이 프로젝트는 JSPI를 통해 비동기 I/O에 연결합니다. MoonBit 측에서는 동기 함수 작성 방식을 유지하고, 대기 기간 동안 V8이 Wasm 호출 스택을 일시 중단 및 복원합니다.

먼저 `src/fetch/fetch.mbt`에서 동기 시그니처로 호스트 임포트 함수 `env.fetch`를 선언합니다:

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

다음으로 `src/worker/wasm.js`에서 양쪽 JSPI 래핑을 수행합니다: 비동기 임포트는 `WebAssembly.Suspending`으로 래핑하고, 비동기 엔트리는 `WebAssembly.promising`으로 `Promise`를 반환하는 함수로 익스포트합니다:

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

일시 중단 및 복원 과정을 검증하기 위해 `src/worker/upstream.js`는 `await scheduler.wait(ms)`로 실제 비동기 지연을 구성합니다:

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

`/fetch?path=/delay?ms=300&text=...` 요청 시 V8은 `fetchSummary`를 통해 Wasm에 진입하고, `host_fetch`를 호출하여 `Suspending` 임포트를 만나면 현재 스택 프레임을 일시 중단합니다. `upstream.js` 응답이 반환되면 V8이 스택 프레임을 복원하여 `summarize`를 계속 실행하고 최종적으로 `Promise`를 이행합니다.

### 4단계: 네이티브 TCP(`cloudflare:sockets`)

아웃바운드 TCP도 동일한 JSPI 메커니즘을 재사용합니다. `src/tcp/tcp.mbt`는 `host_tcp` 임포트를 선언하고, 앞 64자를 잘라서 요약을 반환합니다:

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

`src/worker/tcp.js`는 Cloudflare Workers의 `connect()`를 호출하여 연결을 설정하고 스트림 데이터를 읽고 쓰며, 한 번 읽을 수 있는 상한은 `MAX_BYTES = 65536`이고 종료 시 `finally`에서 소켓을 닫습니다:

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

`src/worker/wasm.js`는 `tcpExchange`에 `try/catch`를 추가하여 연결 예외 발생 시 MoonBit에 `"TCP_ERROR: <오류 메시지>"`를 반환합니다.

로컬 실행에는 `workerd`가 로컬 루프백과 네트워크에 접근할 수 있도록 허용해야 합니다. `workerd.capnp`에 `internet` 서비스가 구성되어 있습니다:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

함께 제공되는 `lib/tcp-server.js`는 `127.0.0.1:19999`를 리스닝하며, 데이터를 수신하면 `"echo:" + payload`를 응답으로 쓰고 연결을 닫습니다. 로컬 독립 `workerd` 환경에서는 `/tcp` 테스트가 모두 통과하며, 현재 테스트 계정으로 Cloudflare 온라인에서 `connect()`를 실행하면 `TCP_ERROR: proxy request failed`가 반환되므로 `./dist.js`는 기본적으로 온라인 TCP 검증을 건너뛰고, `CF_TEST_TCP=1 ./dist.js`로 강제로 실행할 수 있습니다.

### 5단계: 크기 최적화(`moon-wasm-opt`)

`lib/build.js`는 `release` 컴파일 후 MoonBit 툴체인에 포함된 `moon-wasm-opt`(Binaryen 125)를 호출하여 2차 최적화를 수행합니다:

| 단계 | 크기 |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB`(2.2 KB 감소, 35.9% 축소) |
| Brotli 압축 후 | `1.8 KB` |

사용된 명령어는 다음과 같습니다:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

파라미터 역할을 세 그룹으로 나눕니다:

- `--enable-gc --enable-reference-types --enable-multivalue`: WasmGC, 참조 유형 및 다중 반환값 지원을 활성화합니다.
- `-O4 --converge`: 최고 수준 최적화 후 크기가 더 이상 변하지 않을 때까지 반복합니다.
- `--strip-debug --strip-producers --strip-target-features`: 디버깅 정보 및 런타임이 아닌 메타데이터 섹션을 제거합니다.

활성화할 수 없는 패스가 두 가지 유형입니다. `--gto` / `--remove-unused-types` / `--type-merging`는 `--closed-world` 가정이 필요하므로 호스트 `imports`를 가진 라이브러리 모듈을 손상시킬 수 있고, `--minify-imports`는 임포트 이름을 변경하여 `workerd`의 모듈 및 내장 바인딩 규약을 깨뜨립니다.

### 6단계: 라우팅, 테스트 및 배포

#### HTTP 라우팅

| 메서드 | 경로 | 설명 |
| --- | --- | --- |
| `GET` | `/` | 런타임, wasm exports 및 JSPI 지원 정보 |
| `GET` | `/hello?name=World` | 문자열을 MoonBit에 전달하여 인사말을 만든 후 반환 |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 길이, 코드 포인트 수, 첫 문자, 앞 3자, 뒤집기 결과 |
| `POST` | `/echo` | 요청 본문 문자열 왕복(POST가 아니면 `405` 반환) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit가 JSPI를 통해 업스트림 `UPSTREAM.fetch` 호출 |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit가 JSPI를 통해 `cloudflare:sockets` 호출 |
| 기타 | 기타 경로 | `404` `{ error: "not_found" }` 반환 |

#### 자동화 테스트 및 배포

`./test.js`는 세 단계 검증을 순차적으로 수행합니다. 빌드 후 크기 축소를 검증하고, `wasm:js-string`의 5개 exports와 `wasm:js/string-constants` 상수를 정적으로 검사하며, `workerd`와 로컬 TCP echo 서비스를 기동하여 `lib/cases.js`의 모든 HTTP/JSPI/TCP 테스트 케이스를 실행합니다.

온라인 배포는 `./dist.js`와 `lib/cloudflare.js`가 Cloudflare Workers REST API v4를 직접 호출하여 수행하므로 `wrangler` 설치가 필요하지 않습니다. 배포 전 `~/.config/token/cf.js`(또는 `CF_CONFIG`로 지정된 경로)에서 `CF_ID`와 `CF_TOKEN`을 내보냅니다:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "Workers 편집 권한이 있는 API Token";
```

`./dist.js` 실행 후, 스크립트는 `.wasm`을(를) 다시 컴파일하여 최적화하고, `mooncf-upstream`과(와) `mooncf-app`을(를) 업로드한 뒤 `UPSTREAM`을(를) 바인딩하고 양쪽의 `workers.dev` 서브도메인을 활성화한 다음, 프로덕션 주소에 대해 `onlineCases` 검증을 실행합니다.

#### 자주 사용하는 명령

| 명령 | 설명 |
| --- | --- |
| `bun install` | 의존성 설치(`workerd` 포함) |
| `./build.js` | 빌드, 최적화 및 `.wasm`과 Brotli 크기 출력 |
| `./test.js` | 빌드, 정적 imports 및 로컬 통합 테스트 실행 |
| `./dev.js` | 로컬 `workerd`(`127.0.0.1:8787`) 및 TCP echo 서비스(`127.0.0.1:19999`) 시작 |
| `./dist.js` | Cloudflare 배포 및 프로덕션 검증 실행 |
| `CF_TEST_TCP=1 ./dist.js` | 배포 및 프로덕션 TCP 검증 강제 실행 |

## 5. 다음 단계 계획

현재 프로젝트는 `wasm-gc`, JS String Builtins, JSPI 및 `cloudflare:sockets`의 연동 방식을 검증했으며, 이를 기반으로 독립적인 PostgreSQL 및 Redis 클라이언트 라이브러리로 기능을 확장할 계획입니다:

1. **바이트 스트림 전송 계층(`mooncf/socket`)**: 현재 단일 텍스트 요청을 긴 연결 바이너리 바이트 스트림(`Bytes` / `Uint8Array`) 읽기/쓰기 브리징으로 개조하고, `secureTransport: "off" | "on" | "starttls"`, `socket.startTls()` 업그레이드 및 타임아웃 처리를 지원한다.
2. **Redis 클라이언트(`mooncf/redis`)**: 순수 MoonBit으로 RESP2 / RESP3 스트리밍 분석 및 인코딩을 구현하며, `AUTH` / `HELLO`, 일반 KV/Hash/List/ZSet 명령어, Pipeline 및 `MULTI` / `EXEC`를 지원한다.
3. **PostgreSQL 클라이언트(`mooncf/pg`)**: 순수 MoonBit으로 Wire Protocol v3를 구현하며, `SSLRequest`, `StartupMessage`, Cleartext / MD5 / SCRAM-SHA-256 인증, Simple/Extended Query 파라미터화 쿼리, 트랜잭션 및 일반 타입 디코딩을 포함한다.

## 6. 참고 자료

- [MoonBit 공식 블로그: JS String Builtins 지원 안내](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit 공식 문서](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC 제안 저장소](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins 제안](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) 제안](https://github.com/WebAssembly/js-promise-integration)
- [V8 공식 블로그: WebAssembly JSPI API 소개](https://v8.dev/blog/jspi)
- [Cloudflare workerd 오픈소스 저장소](https://github.com/cloudflare/workerd)
- [Cloudflare Workers 문서: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers 문서: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf 프로덕션 데모 주소](https://mooncf-app.5kk.workers.dev/)
