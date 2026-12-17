# mooncf

MoonBit `wasm-gc` と独立した `workerd` を用いた最小限の実践プロジェクト。現在、HTTP ルーティング、JS String Builtins によるゼロコピー文字列、JSPI による非同期 `fetch`、および `cloudflare:sockets` TCP 接続が正常に動作しており、最適化後の `.wasm` 容量は 4.0 KB（Brotli 圧縮後 1.8 KB）です。

このベースラインを基に、次のステップでは Cloudflare の `connect()` を基盤として、MoonBit `wasm-gc` で使用可能な PostgreSQL（Wire Protocol v3）および Redis（RESP2 / RESP3）のネイティブ接続ライブラリをカプセル化します。

## 一、背景

Cloudflare Workers およびそのオープンソースランタイム `workerd` は V8 Isolates 上で動作し、スクリプトパッケージのサイズとコールドスタート時間に対して厳しい制限があります。この環境で JavaScript 以外の言語を導入する際、これまで主に以下の3つの課題に直面していました。

- **ランタイムサイズ**：ガベージコレクションを備えた言語（Go など）は通常、ランタイムと GC をまとめて `.wasm` に組み込む必要があり、容量は数 MB に達することがよくあります。Rust はサイズこそ小さいものの、ビジネスロジックでは所有権の処理や `wasm-bindgen` の接着コードが必要です。
- **文字列のエンコード・デコードのオーバーヘッド**：従来の Wasm にはネイティブの文字列型がなく、JS と Wasm が文字列を相互にやり取りするたびに、リニアメモリ内で UTF-8 / UTF-16 の変換とメモリコピーを行う必要がありました。
- **非同期 I/O の適応**：エッジロジックは `fetch` やネットワーク接続に大きく依存しますが、従来の同期的 Wasm では JS の `Promise` を直接待機できず、Asyncify によるポーリングを導入すると生成物のサイズがさらに膨らんでしまいます。

MoonBit と3つの WebAssembly 機能がこれら3種類の課題を同時に解決します。

- **WasmGC**：オブジェクトのレイアウトとガベージコレクションをホストの V8 エンジンに直接任せるため、`.wasm` にランタイムをパックする必要がありません。
- **JS String Builtins**：`wasm:js-string` と `wasm:js/string-constants` を通じて、MoonBit の `String` を V8 内の JS 文字列オブジェクトに直接対応させ、引数と戻り値のゼロコピーを実現します。
- **JSPI（JavaScript Promise Integration）**：`WebAssembly.Suspending` と `WebAssembly.promising` を用いて V8 が Wasm の呼び出しスタックをサスペンド・レジュームするため、MoonBit は通常の同期的な書き方でホストの非同期 API を呼び出すことができます。

初期の `workerd` は、静的 `.wasm` モジュールをロードする際に JS String Builtins に必要なコンパイルオプションを渡していなかったため、`wasm:js-string` を含むモジュールのインスタンス化が失敗していました。新バージョンの `workerd`（本稿で検証したバージョン `workerd@1.20261216.1` / V8 `16.0.141.12`）では、`wasm_esm_integration_builtins` 互換性フラグが追加され、同時に JSPI もネイティブで提供されるようになったため、この組み合わせがローカルおよび本番環境で完全に動作するようになりました。

## 二、目標

1. 直接分解・再利用可能な、MoonBit `wasm-gc` + `workerd` の最小限プロジェクトテンプレートを提供します。
2. ASCII、中国語、および絵文字のサロゲートペアにおいて、`JS String Builtins` によるゼロコピーの相互運用を検証します。
3. JSPI を介した非同期 `fetch` と `cloudflare:sockets` のアウトバウンド TCP 接続のブリッジを検証します。
4. `moon-wasm-opt` のサイズ削減パラメータ、ローカルの自動テスト、および Cloudflare API 用のリリーススクリプトを提供し、今後の PostgreSQL / Redis 接続ライブラリのカプセル化に向けた基盤を固めます。

## 三、構成とツールチェーン

### 呼び出し関係

```mermaid
flowchart TD
    Client["HTTP クライアント (curl / ブラウザ)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP ルーティング"]
        WasmJS["src/worker/wasm.js — JSPI ラッパー (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"エクスポート関数の呼び出し"| WasmJS
        WasmJS <-->|"ゼロコピー String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI サスペンド/レジューム)"| Upstream
        Wasm -.->|"env.tcp (JSPI サスペンド/レジューム)"| TcpJS
    end

    TcpJS -->|"connect() によるアウトバウンド TCP"| TcpSrv["TCP サービス (127.0.0.1:19999 / 公開ネットワーク)"]
```

`index.js` はリクエストの受信とルーティングの振り分けを担当し、`wasm.js` は `.wasm` のインスタンス化と JSPI による非同期機能のブリッジを担当します。文字列の処理と結果の組み立ては `_build/mooncf.wasm` 内で実行されます。

### ディレクトリ一覧

**MoonBit ソースコード（`src/`）**

- `src/moon.pkg`：ルートパッケージの設定。`foreign_library` 型と `wasm-gc` のリンクオプションを宣言
- `src/app.mbt`：`hello` / `analyze` / `fetch_summary` / `tcp_exchange` をエクスポート
- `src/text/`：`text.mbt` と `moon.pkg`。文字
- `src/fetch/`：`fetch.mbt` と `moon.pkg`、`env.fetch` をインポートしてレスポンスの要約を返す
- `src/tcp/`：`tcp.mbt` と `moon.pkg`、`env.tcp` をインポートして TCP 応答サマリーを返す

**Worker ホスト層（`src/worker/`）**

- `src/worker/index.js`：`workerd` エントリポイントと HTTP ルーティング
- `src/worker/wasm.js`：wasm のインスタンス化、JSPI による `fetch` / `tcp` のラップ
- `src/worker/tcp.js`：`cloudflare:sockets` の `connect()` による読み書き実装
- `src/worker/upstream.js`：`scheduler.wait()` による遅延付き上流 Worker

**設定とスクリプト（ルートディレクトリと `lib/`）**

- `workerd.capnp`：ローカル独立 `workerd` 設定
- `moon.mod`、`package.json`：MoonBit モジュールと Bun の依存関係マニフェスト
- `build.js` / `lib/build.js`：MoonBit のコンパイル、`moon-wasm-opt` による圧縮と Brotli サイズ統計
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`：静的 import チェックと `workerd` 統合テスト
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`：ローカル `workerd` と TCP echo サービスの起動
- `dist.js` / `lib/cloudflare.js`：Cloudflare API による Worker アップロードと本番環境検証

### ツールチェーン

| ツール | バージョン |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12`（`workerd@1.20261216.1`） |
| Bun | `1.4.5` |

## 四、一歩ずつ実践する

### ステップ 1：まず動かしてみる

依存関係をインストールした後、`./test.js` を実行し、ローカルの MoonBit、Bun、`workerd` がすべて正常に連携できることを確認します：

```sh
bun install
./test.js
```

テストがパスすると、以下のような出力が表示されます：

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

各ルートを手動でリクエストする場合は、`./dev.js` を実行してローカルサーバーを起動します。このスクリプトは `127.0.0.1:8787`（HTTP）と `127.0.0.1:19999`（TCP echo）の両方を同時にリッスンします：

```sh
./dev.js
```

次に `curl` でインターフェースを検証できます：

```sh
# ランタイム、エクスポート関数、JSPI サポート状況
curl http://127.0.0.1:8787/

# 中国語パラメータを渡し、挨拶の文字列を返す
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# ASCII・中国語・絵文字が混在した文字列の分析
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST による複数行テキストの往復
curl -X POST --data-binary 'line1
你好 👋' http://127.0.0.1:8787/echo

# JSPI を経由してアップストリームの遅延インターフェースに非同期リクエスト
curl 'http://127.0.0.1:8787/fetch'

# JSPI と connect() を経由してローカル 19999 ポートの TCP echo サービスにリクエスト
curl 'http://127.0.0.1:8787/tcp'

# TCP 経由で example.com:80 に生 HTTP/1.0 リクエストを送信
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

リポジトリのコードは <https://mooncf-app.5kk.workers.dev/> にもデプロイ済みです。上記のコマンドの `http://127.0.0.1:8787` を本番アドレスに置き換えるだけで直接アクセスできます（本番の TCP に関する制限はステップ 4 を参照してください）。

### ステップ 2：文字列のゼロコピー（JS String Builtins）

JS String Builtins が無い場合、JS と Wasm 間での文字列交換には線形メモリ経由のエンコード変

ルートパッケージの設定ファイル `src/moon.pkg` は以下のとおりです：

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

`foreign_library` は、ルートパッケージがホストから呼び出されるライブラリモジュールとしてコンパイルされることを示します。サブパッケージ `src/text/moon.pkg`、`src/fetch/moon.pkg`、`src/tcp/moon.pkg` は `pkgtype(kind: "library")` として宣言され、同じ `wasm-gc` リンクオプションが設定されています。

`src/app.mbt` は `#export_name(...)` を用いてエントリ関数をエクスポートし、`src/text/text.mbt` は標準の文字列メソッドを直接使用します：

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

`"Hello 世界 👋"` を渡すと、`/analyze` は `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH` を返します。絵文字 `👋` は 2 つの UTF-16 コードユニットを占めるため、`length()` は `11`、Unicode コードポイントで数える `char_length()` は `10` となり、`rev()` でもサロゲートペアが壊れることはありません。

ホスト側では `workerd.capnp` で互換性フラグを有効にする必要があります：

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

このフラグが欠けている場合、`workerd` は `wasm:js-string` を通常の import として参照しようとし、インスタンス化に失敗します。

`lib/wasm.js` で `_build/mooncf.wasm` を解析すると、すべての静的 import を確認できます：

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 文字列定数 global が 18 個
```

一方、`workerd` ランタイムで `GET /` にアクセスすると、`WebAssembly.Module.imports()` は `env` のみを返します。これは builtins と文字列定数がすでに embedder によって直接提供されているためです。

### 第 3 ステップ：非同期 `fetch`（JSPI）

`moonbitlang/core/async` には現在 `wasm-gc` 用のイベントループ実装がないため、`@async.sleep` を直接呼び出すと `sleep() is unimplemented on WASM backend` が返ります。本プロジェクトでは JSPI により非同期 I/O を実装します。MoonBit 側は同期関数の記述を維持し、待機中は V8 が Wasm の呼び出しスタックをサスペンド・リジュームします。

まず `src/fetch/fetch.mbt` 内で、同期シグネチャに従ってホストのインポート関数 `env.fetch` を宣言します：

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

次に `src/worker/wasm.js` の両側で JSPI ラッパを準備します。非同期インポートは `WebAssembly.Suspending` でラップし、非同期エントリは `WebAssembly.promising` で `Promise` を返す関数としてエクスポートします：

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

サスペンドと再開のプロセスを検証するため、`src/worker/upstream.js` では `await scheduler.wait(ms)` を使用して実際の非同期遅延を生成します：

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

`/fetch?path=/delay?ms=300&text=...` にリクエストすると、V8 は `fetchSummary` を介して Wasm に移行し、`host_fetch` を呼び出して `Suspending` インポートにヒットすると現在のスタックフレームをサスペンドします。`upstream.js` が応答を返すと、V8 はスタックフレームを再開して `summarize` の実行を続け、最終的に `Promise` を fulfill します。

### ステップ 4：ネイティブ TCP（`cloudflare:sockets`）

外部への TCP 通信も同じ JSPI メカニズムを再利用します。`src/tcp/tcp.mbt` で `host_tcp` インポートを宣言し、先頭 64 文字を切り取って要約を返します：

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

`src/worker/tcp.js` は Cloudflare Workers の `connect()` を呼び出して接続を確立し、ストリームデータの読み書きを行います。1 回の読み取り上限は `MAX_BYTES = 65536` であり、終了時には `finally` でソケットをクローズします：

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

`src/worker/wasm.js` は `tcpExchange` に `try/catch` を追加しており、接続エラーが発生した場合は MoonBit に `"TCP_ERROR: <エラーメッセージ>"` を返します。

ローカルで実行するには、`workerd` がローカルループバックとネットワークにアクセスできるようにする必要があります。`workerd.capnp` で `internet` サービスを設定しています：

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

関連する `lib/tcp-server.js` は `127.0.0.1:19999` でリッスンし、データを受信すると `"echo:" + payload` を書き戻して接続をクローズします。ローカル独立の `workerd` では `/tcp` テストがすべてパスしますが、現在のテストアカウントで Cloudflare 本番環境에서 `connect()` を実行すると `TCP_ERROR: proxy request failed` が返されるため、`./dist.js` はデフォルトで本番環境の TCP 検証をスキップします。`CF_TEST_TCP=1 ./dist.js` で強制的に実行できます。

### ステップ 5：サイズ最適化（`moon-wasm-opt`）

`lib/build.js` は `release` コンパイル後、MoonBit ツールチェーンに付属する `moon-wasm-opt`（Binaryen 125）を呼び出して二次最適化を行います：

| ステージ | サイズ |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB`（2.2 KB 削減、35.9% 減少） |
| Brotli 圧縮後 | `1.8 KB` |

使用したコマンドは以下の通りです：

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

パラメータの役割は 3 つのグループに分けられます：

- `--enable-gc --enable-reference-types --enable-multivalue`：WasmGC、参照型、複数値返しのサポートを有効にします。
- `-O4 --converge`：最高レベルの最適化を行い、サイズが変化しなくなるまで反復します。
- `--strip-debug --strip-producers --strip-target-features`：デバッグ情報と実行時以外のメタデータセクションを削除します。

有効にできないパスが 2 種類あります。`--gto` / `--remove-unused-types` / `--type-merging` は `--closed-world` 仮定を必要とし、ホストの `imports` を持つライブラリモジュールを壊します。`--minify-imports` はインポート名を書き換えるため、`workerd` のモジュールと組み込みバインディングの規約を壊します。

### ステップ 6：ルーティング、テスト、リリース

#### HTTP ルーティング

| メソッド | パス | 説明 |
| --- | --- | --- |
| `GET` | `/` | 実行時、Wasm exports、JSPI サポート情報 |
| `GET` | `/hello?name=World` | 文字列を MoonBit に渡して挨拶を結合し、返します |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 長、コードポイント数、先頭文字、先頭 3 文字、反転結果 |
| `POST` | `/echo` | リクエストボディの文字列をそのまま返します（POST 以外の場合は `405` を返す） |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit が JSPI を介してアップストリームの `UPSTREAM.fetch` を呼び出します |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit が JSPI を介して `cloudflare:sockets` を呼び出します |
| その他 | その他のパス | `404` `{ error: "not_found" }` を返します |

#### 自動テストとリリース

`./test.js` は 3 つの検証ステップを順に実行します。ビルドしてサイズ削減を検証し、`wasm:js-string` の 5 項目のエクスポートと `wasm:js/string-constants` の定数を静的チェックし、`workerd` とローカル TCP echo サービスを起動して `lib/cases.js` 内のすべての HTTP/JSPI/TCP ユースケースを実行します。

本番環境へのデプロイは `./dist.js` と `lib/cloudflare.js` が Cloudflare Workers REST API v4 を直接呼び出して行い、`wrangler` のインストールは不要です。デプロイ前に `~/.config/token/cf.js`（または `CF_CONFIG` で指定したパス）で `CF_ID` と `CF_TOKEN` をエクスポートしてください：

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "Workers 編集権限を有する API Token";
```

`./dist.js` を実行すると、スクリプトは `.wasm` を再コンパイル・最適化し、`mooncf-upstream` と `mooncf-app` をアップロードして `UPSTREAM` をバインドし、両方の `workers.dev` サブドメインを有効化します。その後、オンラインアドレスに対して `onlineCases` の検証を実行します。

#### よく使うコマンド

| コマンド | 説明 |
| --- | --- |
| `bun install` | 依存関係のインストール（`workerd` を含む） |
| `./build.js` | ビルド・最適化し、`.wasm` と Brotli 圧縮サイズを出力 |
| `./test.js` | ビルド、静的 imports、ローカル統合テストを実行 |
| `./dev.js` | ローカル `workerd`（`127.0.0.1:8787`）と TCP echo サービス（`127.0.0.1:19999`）を起動 |
| `./dist.js` | Cloudflare にデプロイしオンライン検証を実行 |
| `CF_TEST_TCP=1 ./dist.js` | デプロイしオンライン TCP 検証を強制実行 |

## 5. 今後の計画

現在のプロジェクトでは `wasm-gc`、JS String Builtins、JSPI、`cloudflare:sockets` の連携方法を検証済みであり、今後これを基盤として独立した PostgreSQL および Redis クライアントライブラリへ機能を拡張する計画である：

1. **バイトストリーム転送層（`mooncf/socket`）**：現在の単発テキストリクエストを長接続バイナリバイトストリーム（`Bytes` / `Uint8Array`）の読み書きブリッジへ改造し、`secureTransport: "off" | "on" | "starttls"`、`socket.startTls()` による TLS 昇格、およびタイムアウト処理をサポートする。
2. **Redis クライアント（`mooncf/redis`）**：純 MoonBit で RESP2 / RESP3 のストリーミング解析・エンコーディングを実装し、`AUTH` / `HELLO`、一般的な KV/Hash/List/ZSet コマンド、Pipeline、`MULTI` / `EXEC` をサポートする。
3. **PostgreSQL クライアント（`mooncf/pg`）**：純 MoonBit で Wire Protocol v3 を実装し、`SSLRequest`、`StartupMessage`、Cleartext / MD5 / SCRAM-SHA-256 認証、Simple/Extended Query パラメータ化クエリ、トランザクション、および一般的な型のデコードを含む。

## 6. 参考文献

- [MoonBit 公式ブログ：JS String Builtins サポートについて](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit 公式ドキュメント](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC プロポーザルリポジトリ](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins プロポーザル](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) プロポーザル](https://github.com/WebAssembly/js-promise-integration)
- [V8 公式ブログ：Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Cloudflare workerd オープンソースリポジトリ](https://github.com/cloudflare/workerd)
- [Cloudflare Workers ドキュメント：TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers ドキュメント：Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf オンラインデモ](https://mooncf-app.5kk.workers.dev/)
