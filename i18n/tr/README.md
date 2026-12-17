# mooncf

MoonBit `wasm-gc` ve bağımsız `workerd` için minimal pratik proje. Halihazırda HTTP yönlendirme, JS String Builtins sıfır kopya diziler, JSPI asenkron `fetch` ve `cloudflare:sockets` TCP bağlantıları başarıyla çalışıyor; optimizasyon sonrası `.wasm` boyutu 4.0 KB (Brotli sıkıştırma sonrası 1.8 KB).

Bu taban çizgisi üzerinde projenin bir sonraki adımı, Cloudflare `connect()` temelinde MoonBit `wasm-gc` için PostgreSQL (Wire Protocol v3) ve Redis (RESP2 / RESP3) yerel bağlantı kitaplıklarını sarmalamak olacak.

## Bir, Arka Plan

Cloudflare Workers ve açık kaynak çalıştırma ortamı `workerd`, V8 İzolasyonlarında çalışır ve script paket boyutu ile soğuk başlatma süresine sıkı sınırlamalar uygular. Bu ortamda JavaScript dışı bir dil kullanmak geçmişte üç ana noktada takılıyordu:

- **Çalışma zamanı boyutu**: GC'li diller (ör. Go) çalışma zamanını ve GC'yi genellikle `.wasm` içine birlikte paketler; boyut birkaç MB'a ulaşır. Rust boyutu küçük olsa da iş mantığında sahiplik ve `wasm-bindgen` yapışkanıyla ilgilenmek gerekir.
- **Dize kodlama/çözme maliyeti**: Geleneksel Wasm'ın yerel dize türü yoktur; JS ile Wasm arasında her dize geçişinde doğrusal bellek üzerinde UTF-8 / UTF-16 dönüşümü ve bellek kopyalama yapılmalıdır.
- **Asenkron I/O uyumu**: Kenar mantığı büyük ölçüde `fetch` ve ağ bağlantılarına bağlıdır; geleneksel senkron Wasm JS `Promise`'lerini doğrudan beklemede bulunamaz, Asyncify enstrümantasyonu kullanmak da çıktı boyutunu artırır.

MoonBit ve üç WebAssembly özelliği bu üç sorunu aynı anda çözer:

- **WasmGC**: Nesne yerleşimi ve çöp toplama doğrudan ev sahipliği yapan V8 motoruna devredilir; `.wasm` içine çalışma zamanı paketlenmez.
- **JS String Builtins**: `wasm:js-string` ve `wasm:js/string-constants` ile MoonBit `String` tipi doğrudan V8'deki JS dize nesnesine karşılık gelir; sıfır kopyalama ile parametre geçişi ve dönüşü sağlanır.
- **JSPI (JavaScript Promise Integration)**: `WebAssembly.Suspending` ve `WebAssembly.promising` ile V8, Wasm çağrı yığınını askıya alır ve yeniden başlatır; böylece MoonBit, ev sahibi asenkron API'leri sıradan senkron yazımla çağırabilir.

Erken sürüm `workerd`, statik `.wasm` modülleri yüklerken JS String Builtins'in gerektirdiği derleme seçeneklerini geçmiyordu; bu da `wasm:js-string` içeren modüllerin örneklenmesinde hata vermesine yol açıyordu. Yeni `workerd` sürümü (bu makalede doğrulanan sürüm: `workerd@1.20261216.1` / V8 `16.0.141.12`) `wasm_esm_integration_builtins` uyumluluk bayrağını ekledi ve JSPI'yi yerel olarak sağladı; bu sayede bu kombinasyon hem yerel hem de üretim ortamında sorunsuz çalışabiliyor.

## Iki, Hedefler

1. Doğrudan parçalanaıp yeniden kullanılabilen bir MoonBit `wasm-gc` + `workerd` minimal proje şablonu sunmak.
2. `JS String Builtins`'in ASCII, Çince ve Emoji ikili takoz (surrogate pair) üzerindeki sıfır kopyalama etkileşimini doğrulamak.
3. JSPI köprüsüyle asenkron `fetch` ve `cloudflare:sockets` çıkış TCP bağlantılarının doğrulaması yapıldı.
4. `moon-wasm-opt` boyut küçültme parametreleri, yerel otomatik testler ve Cloudflare API dağıtım betikleri sunuldu; PostgreSQL / Redis bağlantı kütüphanelerinin sonraki aşamada kapsüllendirilmesi için temel oluşturuldu.

## Üç, Yapı ve Araç Zinciri

### Çağrı İlişkileri

```mermaid
flowchart TD
    Client["HTTP İstemcisi (curl / tarayıcı)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP yönlendirme"]
        WasmJS["src/worker/wasm.js — JSPI sarmalayıcısı (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Hizmet Bağlamı"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"ihracat edilen fonksiyonu çağırma"| WasmJS
        WasmJS <-->|"sıfır kopya String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI askıya alma/devam ettirme)"| Upstream
        Wasm -.->|"env.tcp (JSPI askıya alma/devam ettirme)"| TcpJS
    end

    TcpJS -->|"connect() çıkış TCP"| TcpSrv["TCP hizmeti (127.0.0.1:19999 / genel ağ)"]
```

`index.js` istekleri alma ve yönlendirme dağıtımını üstlenir; `wasm.js` `.wasm` dosyasını örneklendirme ve JSPI ile asenkron yetenekleri köprülemeyi üstlenir; dize işleme ve sonuç birleştirme `_build/mooncf.wasm` içinde çalışır.

### Dizin Listesi

**MoonBit kaynak kodu (`src/`)**

- `src/moon.pkg`: Kök paket yapılandırması; `foreign_library` türünü ve `wasm-gc` bağlantı seçeneklerini bildirir
- `src/app.mbt`: `hello` / `analyze` / `fetch_summary` / `tcp_exchange` fonksiyonlarını dışa aktarır
- `src/text/`: `text.mbt` ve `moon.pkg`; dize birleştirme ve Unicode analizi
- `src/fetch/`: `fetch.mbt` ve `moon.pkg`; `env.fetch` içe aktarılır ve yanıt özeti döndürülür
- `src/tcp/`：`tcp.mbt` ve `moon.pkg` dosyaları; `env.tcp` içe aktarılır ve TCP yanıt özeti döndürülür

**Worker ana makine katmanı（`src/worker/`）**

- `src/worker/index.js`：`workerd` giriş noktası ve HTTP yönlendirmesi
- `src/worker/wasm.js`：Wasm örneği oluşturur ve `fetch` / `tcp` işlevlerini JSPI ile sarmalar
- `src/worker/tcp.js`：`cloudflare:sockets` `connect()` okuma/yazma uygulaması
- `src/worker/upstream.js`：`scheduler.wait()` gecikmeli üst akış Worker'ı

**Yapılandırma ve betikler（kök dizin ve `lib/`）**

- `workerd.capnp`：Yerel bağımsız `workerd` yapılandırması
- `moon.mod`, `package.json`：MoonBit modülü ve Bun bağımlılık listesi
- `build.js` / `lib/build.js`：MoonBit derlemesi, `moon-wasm-opt` sıkıştırma ve Brotli boyut istatistikleri
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`：Statik import denetimleri ve `workerd` entegrasyon testleri
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`：Yerel `workerd` ve TCP echo hizmetini başlatır
- `dist.js` / `lib/cloudflare.js`：Cloudflare API aracılığıyla Worker'ı yükler ve çevrimiçi doğrulama yapar

### Araç zinciri sürümleri

| Araç | Sürüm |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12`（`workerd@1.20261216.1`） |
| Bun | `1.4.5` |

## Dört: Adım Adım Uygulama

### Adım 1: Önce Çalıştırın

Bağımlılıkları kurduktan sonra `./test.js` çalıştırarak yerel MoonBit, Bun ve `workerd` bileşenlerinin düzgün bir şekilde iş birliği yaptığını doğrulayın:

```sh
bun install
./test.js
```

Testlerden geçildikten sonra çıktı şu şekilde olacaktır:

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

Her bir rotaya manuel istek göndermek isterseniz, yerel hizmeti başlatmak için `./dev.js` çalıştırabilirsiniz. Bu betik aynı anda `127.0.0.1:8787` (HTTP) ve `127.0.0.1:19999` (TCP echo) portlarını dinler:

```sh
./dev.js
```

Ardından `curl` ile uç noktaları doğrulayabilirsiniz:

```sh
# Çalışma Zamanı, Dışa Aktarılan Fonksiyonlar ve JSPI Desteği
curl http://127.0.0.1:8787/

# Çince parametre geçirilip selamlama dizesi döndürülür
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# ASCII, Çince ve Emoji karışımı dize analizi
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# Çok satırlı metin POST gidiş-dönüşü
curl -X POST --data-binary 'line1
Merhaba 👋' http://127.0.0.1:8787/echo

# JSPI ile asenkron olarak gecikmeli upstream uç noktaya istek gönderimi
curl 'http://127.0.0.1:8787/fetch'

# JSPI ve connect() ile yerel 19999 portundaki TCP echo hizmetine istek
curl 'http://127.0.0.1:8787/tcp'

# TCP üzerinden example.com:80'e ham HTTP/1.0 isteği gönderimi
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Depo kodu da <https://mooncf-app.5kk.workers.dev/> adresine dağıtıldı. Yukarıdaki komuttaki `http://127.0.0.1:8787` adresini çevrimiçi adresle değiştirerek doğrudan erişebilirsiniz (çevrimiçi TCP kısıtlamaları için 4. adımı inceleyin).

### 2. Adım: Dize sıfır kopyalama (JS String Builtins)

JS String Builtins özelliği devre dışıyken, JS ile Wasm arasında dize alışverişi yapmak için doğrusal bellek üzerinden kodlama dönüştürmesi ve kopyalama yapılması gerekir. Bu özellik etkinleştirildiğinde, MoonBit'in `String` tipi doğrudan V8'in yerel JS dize referansına karşılık gelir; fonksiyon parametre aktarımı, dönüş değerleri ve dize birleştirmeleri artık doğrusal bellekte kopyalama yapmaz.

Kök paket yapılandırma dosyası `src/moon.pkg` aşağıdaki gibidir:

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

`foreign_library`, kök paketin ana program tarafından çağrılabilen bir kütüphane modülü olarak derlenmesini belirtir. Alt paketler `src/text/moon.pkg`, `src/fetch/moon.pkg` ve `src/tcp/moon.pkg` `pkgtype(kind: "library")` olarak tanımlanmış ve aynı `wasm-gc` bağlama seçenekleriyle yapılandırılmıştır.

`src/app.mbt` giriş fonksiyonunu dışa aktarmak için `#export_name(...)` kullanırken, `src/text/text.mbt` doğrudan standart dize yöntemlerini kullanır:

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

`"Hello 世界 👋"` iletildiğinde, `/analyze` şu sonucu döndürür: `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Emoji `👋` iki UTF-16 kod birimi kapladığından `length()` değeri `11` olur; Unicode kod noktalarına göre sayılan `char_length()` değeri ise `10`'dur. `rev()` işlemi de surrogate çiftini bozmaz.

Ana program tarafı, `workerd.capnp` dosyasında uyumluluk bayrağını etkinleştirmelidir:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Bu bayrak eksik olursa, `workerd` modülü `wasm:js-string`'i normal bir import olarak arar ve örneklendirme başarısız olur.

`lib/wasm.js` kullanarak `_build/mooncf.wasm` dosyasını ayrıştırarak tüm statik import'ları görebilirsiniz:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 adet dize sabiti global'i
```

Ancak `workerd` çalışırken `GET /` isteği yapıldığında, `WebAssembly.Module.imports()` yalnızca `env`'i döndürür, çünkü yerleşikler ve dize sabitleri doğrudan embedder tarafından sağlanmıştır.

### 3. Adım: Asenkron `fetch` (JSPI)

`moonbitlang/core/async` modülünde şu anda `wasm-gc` için bir olay döngüsü uygulaması bulunmamaktadır. `@async.sleep` fonksiyonunu doğrudan çağırmak, `sleep() is unimplemented on WASM backend` hatasına yol açar. Bu proje, asenkron I/O'ya bağlanmak için JSPI kullanır: MoonBit tarafında senkron fonksiyon yazımı korunurken, bekleme süresince Wasm çağrı yığını V8 tarafından askıya alınır ve daha sonra devam ettirilir.

Önce `src/fetch/fetch.mbt` içinde eşzamanlı imzaya uygun şekilde ana makine içe aktarma işlevi `env.fetch`'i bildirin:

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

Ardından `src/worker/wasm.js`'te her iki tarafta JSPI sarmalayıcısını hazırlayın: asenkron içe aktarımlar `WebAssembly.Suspending` ile sarılır, asenkron giriş noktaları `WebAssembly.promising` ile `Promise` döndüren işlevler olarak dışa aktarılır:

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

Askıya alma ve devam ettirme sürecini doğrulamak için `src/worker/upstream.js`, `await scheduler.wait(ms)` ile gerçek bir asenkron gecikme oluşturur:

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

`/fetch?path=/delay?ms=300&text=...` isteği yapıldığında V8, `fetchSummary` üzerinden Wasm'e girer, `host_fetch` çağrısı `Suspending` içe aktarmasına çarparak geçerli yığın çerçevesini askıya alır; `upstream.js` yanıtı döndüğünde V8 yığın çerçevesini devralıp `summarize` çalıştırmaya devam eder ve sonunda `Promise`'i karşılar.

### Adım 4: Yerel TCP (`cloudflare:sockets`)

Giden TCP, aynı JSPI mekanizmasını yeniden kullanır. `src/tcp/tcp.mbt`, `host_tcp` içe aktarmasını bildirir ve ilk 64 karakteri kesip özet olarak döndürür:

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

`src/worker/tcp.js`, Cloudflare Workers'ın `connect()` işlevini çağırarak bağlantı kurar ve akış verilerini okur/yazar; tek okuma sınırı `MAX_BYTES = 65536`'dır, bitişte `finally` bloğunda socket kapatılır:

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

`src/worker/wasm.js`, `tcpExchange` çevresine `try/catch` ekler; bağlantı hatasıyla karşılaşıldığında MoonBit'e `"TCP_ERROR: <hata mesajı>"` döner.

Yerel çalıştırmada `workerd`'ın yerel döngüsel ve ağ erişimine izin vermesi gerekir. `workerd.capnp` içinde `internet` hizmeti yapılandırılmıştır:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Eşleşen `lib/tcp-server.js`, `127.0.0.1:19999`'da dinler, veri alındığında `"echo:" + payload` yazar ve bağlantıyı kapatır. Bağımsız yerel `workerd` altında `/tcp` testlerinin tamamı geçiyor; mevcut test hesabı Cloudflare üretim ortamında `connect()` çağırdığında `TCP_ERROR: proxy request failed` döndürdüğü için `./dist.js` varsayılan olarak çevrimiçi TCP doğrulamasını atlıyor; `CF_TEST_TCP=1 ./dist.js` ile zorla çalıştırılabilir.

### Adım 5: Boyut optimizasyonu (`moon-wasm-opt`)

`lib/build.js`, `release` derlemesinin ardından MoonBit araç zincirine bağlı `moon-wasm-opt` (Binaryen 125) ile ikinci aşama optimizasyonu çalıştırır:

| Aşama | Boyut |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (2.2 KB azalma, %35,9 düşüş) |
| Brotli sıkıştırma sonrası | `1.8 KB` |

Kullanılan komutlar aşağıdadır:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Parametre etkileri üç gruba ayrılır:

- `--enable-gc --enable-reference-types --enable-multivalue`: WasmGC, referans türleri ve çoklu dönüş değeri desteğini etkinleştirir.
- `-O4 --converge`: En yüksek seviye optimizasyon; boyut değişene kadar iterasyon.
- `--strip-debug --strip-producers --strip-target-features`: Hata ayıklama bilgilerini ve çalışma zamanı dışı meta veri bölümlerini kaldırır.

Etkinleştirilemeyecek iki tür pass vardır: `--gto` / `--remove-unused-types` / `--type-merging` geçişleri `--closed-world` varsayımını gerektirir ve ana `imports` içeren kütüphane modüllerini bozar; `--minify-imports` içe aktarma adlarını yeniden yazar, `workerd` modülü ve yerleşik bağlama sözleşmelerini bozar.

### Adım 6: Yönlendirme, Test ve Dağıtım

#### HTTP Yönlendirmesi

| Yöntem | Yol | Açıklama |
| --- | --- | --- |
| `GET` | `/` | Çalışma zamanı, wasm dışa aktarımları ve JSPI destek bilgisi |
| `GET` | `/hello?name=World` | Dize MoonBit'e aktarılır, selamlama birleştirilip döndürülür |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 uzunluğu, kod noktası sayısı, ilk karakter, ilk 3 karakter, ters çevirme sonucu |
| `POST` | `/echo` | İstek gövdesi dizesi gidiş-dönüş (POST dışı `405` döner) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit, JSPI aracılığıyla üst akım `UPSTREAM.fetch` çağrısı yapar |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit, JSPI aracılığıyla `cloudflare:sockets` çağrısı yapar |
| Diğer | Diğer yollar | `404` `{ error: "not_found" }` döner |

#### Otomatik Test ve Dağıtım

`./test.js`, üç aşamalı doğrulamayı sırayla tamamlar: derleme ve boyut küçülmesinin doğrulanması, `wasm:js-string` içindeki 5 dışa aktarım ile `wasm:js/string-constants` sabitlerinin statik kontrolü, `workerd` ile yerel TCP echo servisini başlatarak `lib/cases.js` içindeki tüm HTTP/JSPI/TCP test senaryolarının çalıştırılması.

Üretim dağıtımı, `./dist.js` ve `lib/cloudflare.js` tarafından Cloudflare Workers REST API v4'ün doğrudan çağrılmasıyla gerçekleştirilir; `wrangler` kurulumu gerekmez. Dağıtım öncesi `~/.config/token/cf.js` içinde (veya `CF_CONFIG` ile belirtilen yolda) `CF_ID` ve `CF_TOKEN` dışa aktarılmalıdır:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "Workers düzenleme izinlerine sahip API Token";
```

`./dist.js` çalıştırıldıktan sonra betik, `.wasm` dosyalarını yeniden derleyip optimize eder, `mooncf-upstream` ve `mooncf-app` dosyalarını yükleyip `UPSTREAM` ile bağlar, her ikisi için de `workers.dev` alt alan adlarını etkinleştirir ve ardından çevrimiçi adresler üzerinde `onlineCases` doğrulaması yapar.

#### Sık kullanılan komutlar

| Komut | Açıklama |
| --- | --- |
| `bun install` | Bağımlılıkları yükler (`workerd` dahil) |
| `./build.js` | Derler, optimize eder ve `.wasm` ile Brotli boyutlarını çıktılar |
| `./test.js` | Derleme, statik importlar ve yerel entegrasyon testlerini çalıştırır |
| `./dev.js` | Yerel `workerd` (`127.0.0.1:8787`) ve TCP echo hizmetini (`127.0.0.1:19999`) başlatır |
| `./dist.js` | Cloudflare'a dağıtır ve çevrimiçi doğrulamayı çalıştırır |
| `CF_TEST_TCP=1 ./dist.js` | Dağıtır ve çevrimiçi TCP doğrulamasını zorunlu olarak çalıştırır |

## Beş, sonraki adımlar

Mevcut proje, `wasm-gc`, JS String Builtins, JSPI ve `cloudflare:sockets` iş birliği yöntemlerini doğrulamıştır. Bu temelde yetenekleri bağımsız PostgreSQL ve Redis istemci kütüphanelerine genişletmeyi planlıyoruz:

1. **Bayt akışı aktarım katmanı (`mooncf/socket`)**: Mevcut tek seferlik metin isteklerini, uzun süreli bağlantılı ikili bayt akışı (`Bytes` / `Uint8Array`) okuma/yazma köprüsüne dönüştürür; `secureTransport: "off" | "on" | "starttls"`, `socket.startTls()` yükseltmesi ve zaman aşımı işlemlerini destekler.
2. **Redis istemcisi (`mooncf/redis`)**: Tamamen MoonBit ile RESP2 / RESP3 akışsal ayrıştırma ve kodlamasını uygular; `AUTH` / `HELLO`, yaygın KV/Hash/List/ZSet komutları, Pipeline ve `MULTI` / `EXEC` işlemlerini destekler.
3. **PostgreSQL istemcisi (`mooncf/pg`)**: Tamamen MoonBit ile Wire Protocol v3'ü uygular; `SSLRequest`, `StartupMessage`, Cleartext / MD5 / SCRAM-SHA-256 kimlik doğrulaması, Simple/Extended Query parametreli sorgular, işlemler ve yaygın türlerin kod çözülmesini içerir.

## Altı, referanslar

- [MoonBit resmi blogu: JS String Builtins destek açıklaması](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit resmi dokümantasyonu](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC öneri deposu](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins önerisi](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) önerisi](https://github.com/WebAssembly/js-promise-integration)
- [V8 resmi blogu: WebAssembly JSPI API'sini tanıtıyoruz](https://v8.dev/blog/jspi)
- [Cloudflare workerd açık kaynak deposu](https://github.com/cloudflare/workerd)
- [Cloudflare Workers dokümantasyonu: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers dokümantasyonu: Uyumluluk Bayrakları](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf çevrimiçi demo adresi](https://mooncf-app.5kk.workers.dev/)
