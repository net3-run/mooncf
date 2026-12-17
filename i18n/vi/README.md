# mooncf

Dự án thực hành tối thiểu cho MoonBit `wasm-gc` và `workerd` độc lập. Hiện tại đã chạy thông định tuyến HTTP, chuỗi zero-copy của JS String Builtins, `fetch` bất đồng bộ qua JSPI và kết nối TCP `cloudflare:sockets`; sau tối ưu, kích thước `.wasm` là 4.0 KB (1.8 KB sau nén Brotli).

Trên nền tảng này, bước tiếp theo của dự án sẽ đóng gói các thư viện kết nối gốc cho PostgreSQL (Wire Protocol v3) và Redis (RESP2 / RESP3) dựa trên `connect()` của Cloudflare để MoonBit `wasm-gc` sử dụng.

## 1. Bối cảnh

Cloudflare Workers và môi trường chạy mã nguồn mở `workerd` hoạt động trên các V8 Isolate, với giới hạn nghiêm ngặt về kích thước gói tập lệnh và thời gian khởi động lạnh. Trong môi trường như vậy, việc tích hợp ngôn ngữ không phải JavaScript trước đây chủ yếu gặp trở ngại ở ba điểm:

- **Kích thước môi trường chạy**: Các ngôn ngữ có thu gom rác (ví dụ Go) thường phải đóng gói cả runtime và GC vào `.wasm`, kích thước thường lên tới vài MB; Rust tuy nhỏ gọn hơn nhưng logic nghiệp vụ lại cần xử lý quyền sở hữu và lớp keo `wasm-bindgen`.
- **Chi phí mã hóa/giải mã chuỗi**: Wasm truyền thống không có kiểu chuỗi gốc; mỗi khi JS và Wasm truyền chuỗi cho nhau đều phải thực hiện chuyển đổi UTF-8 / UTF-16 và sao chép bộ nhớ trong vùng nhớ tuyến tính.
- **Tích hợp I/O bất đồng bộ**: Logic ở biên phụ thuộc nhiều vào `fetch` và kết nối mạng; Wasm đồng bộ truyền thống không thể trực tiếp chờ `Promise` của JS, nếu chuyển sang chèn điểm Asyncify lại làm tăng kích thước sản phẩm.

MoonBit cùng ba tính năng WebAssembly đã giải quyết đồng thời ba loại vấn đề trên:

- **WasmGC**: Việc sắp xếp đối tượng và thu gom rác được giao trực tiếp cho công cụ V8 của môi trường chủ, không cần đóng gói runtime vào `.wasm`.
- **JS String Builtins**: Thông qua `wasm:js-string` và `wasm:js/string-constants`, kiểu `String` của MoonBit được ánh xạ trực tiếp tới đối tượng chuỗi JS trong V8, cho phép truyền tham số và trả về kết quả không cần sao chép.
- **JSPI (JavaScript Promise Integration)**: Thông qua `WebAssembly.Suspending` và `WebAssembly.promising`, V8 tạm dừng và khôi phục ngăn xếp gọi Wasm, cho phép MoonBit gọi các API bất đồng bộ của máy chủ bằng cú pháp đồng bộ thông thường.

Trước đây, khi tải các mô-đun `.wasm` tĩnh, `workerd` không truyền các tùy chọn biên dịch cần thiết cho JS String Builtins, dẫn đến việc khởi tạo các mô-đun chứa `wasm:js-string` thất bại. Phiên bản mới của `workerd` (phiên bản xác minh trong bài: `workerd@1.20261216.1` / V8 `16.0.141.12`) đã thêm cờ tương thích `wasm_esm_integration_builtins`, đồng thời hỗ trợ JSPI nguyên sinh, giúp tổ hợp này chạy hoàn chỉnh cả ở môi trường cục bộ lẫn trực tuyến.

## Hai, Mục tiêu

1. Cung cấp một mẫu dự án tối thiểu MoonBit `wasm-gc` + `workerd` có thể tháo rời và tái sử dụng ngay.
2. Xác minh khả năng trao đổi không sao chép của `JS String Builtins` trên các cặp ASCII, tiếng Trung và surrogate pair của Emoji.
3. Xác minh việc cầu nối `fetch` bất đồng bộ và kết nối TCP ra ngoài qua `cloudflare:sockets` bằng JSPI.
4. Cung cấp các tham số cắt giảm kích thước cho `moon-wasm-opt`, bài kiểm tra tự động cục bộ và tập lệnh phát hành qua Cloudflare API, tạo nền tảng cho việc đóng gói thư viện kết nối PostgreSQL / Redis về sau.

## Ba, Kiến trúc và chuỗi công cụ

### Mối quan hệ gọi

```mermaid
flowchart TD
    Client["HTTP Client (curl / trình duyệt)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — Định tuyến HTTP"]
        WasmJS["src/worker/wasm.js — Bao bọc JSPI (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"Gọi hàm xuất"| WasmJS
        WasmJS <-->|"String không sao chép (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI tạm dừng/khôi phục)"| Upstream
        Wasm -.->|"env.tcp (JSPI tạm dừng/khôi phục)"| TcpJS
    end

    TcpJS -->|"connect() TCP ra ngoài"| TcpSrv["Dịch vụ TCP (127.0.0.1:19999 / mạng công)"]
```

`index.js` chịu trách nhiệm nhận yêu cầu và phân phối định tuyến, `wasm.js` chịu trách nhiệm khởi tạo `.wasm` và dùng JSPI cầu nối các khả năng bất đồng bộ, việc xử lý chuỗi và lắp ráp kết quả được thực hiện trong `_build/mooncf.wasm`.

### Danh mục thư mục

**Mã nguồn MoonBit (`src/`)**

- `src/moon.pkg`: Cấu hình gói gốc, khai báo loại `foreign_library` và các tùy chọn liên kết `wasm-gc`
- `src/app.mbt`: Xuất `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` và `moon.pkg`, nối chuỗi và phân tích Unicode
- `src/fetch/`: `fetch.mbt` và `moon.pkg`, nhập `env.fetch` và trả về tóm tắt phản hồi
- `src/tcp/`: `tcp.mbt` và `moon.pkg`, nhập `env.tcp` và trả về tóm tắt phản hồi TCP

**Lớp host Worker (`src/worker/`)**

- `src/worker/index.js`: điểm nhập `workerd` và định tuyến HTTP
- `src/worker/wasm.js`: khởi tạo wasm, và dùng JSPI bọc `fetch` / `tcp`
- `src/worker/tcp.js`: triển khai đọc/ghi `connect()` của `cloudflare:sockets`
- `src/worker/upstream.js`: Worker upstream có độ trễ `scheduler.wait()`

**Cấu hình và script (thư mục gốc và `lib/`)**

- `workerd.capnp`: cấu hình `workerd` độc lập cục bộ
- `moon.mod`, `package.json`: danh mục module MoonBit và phụ thuộc Bun
- `build.js` / `lib/build.js`: biên dịch MoonBit, nén `moon-wasm-opt` và thống kê kích thước Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: kiểm tra imports tĩnh và kiểm thử tích hợp `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: khởi động `workerd` cục bộ và dịch vụ TCP echo
- `dist.js` / `lib/cloudflare.js`: tải lên Worker qua Cloudflare API và xác nhận trực tuyến

### Phiên bản bộ công cụ

| Công cụ | Phiên bản |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## IV. Thực hiện từng bước

### Bước 1: Chạy trước

Sau khi cài đặt phụ thuộc, chạy `./test.js` để xác nhận MoonBit, Bun và `workerd` trên máy cục bộ đều hợp tác bình thường:

```sh
bun install
./test.js
```

Sau khi kiểm thử thông, đầu ra như sau:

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

Nếu cần yêu cầu thủ công các định tuyến, hãy chạy `./dev.js` để khởi động dịch vụ cục bộ. Script này sẽ đồng thời lắng nghe `127.0.0.1:8787` (HTTP) và `127.0.0.1:19999` (TCP echo):

```sh
./dev.js
```

Sau đó có thể dùng `curl` để xác nhận giao diện:

```sh
# Trạng thái thời gian chạy, hàm xuất và hỗ trợ JSPI
curl http://127.0.0.1:8787/

# Truyền tham số tiếng Trung, trả về chuỗi chào hỏi
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Phân tích chuỗi kết hợp ASCII, tiếng Trung và Emoji
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST văn bản nhiều dòng qua lại
curl -X POST --data-binary 'line1
Xin chào 👋' http://127.0.0.1:8787/echo

# Yêu cầu bất đồng bộ upstream có độ trễ qua JSPI
curl 'http://127.0.0.1:8787/fetch'

# Yêu cầu dịch vụ TCP echo cổng 19999 cục bộ qua JSPI và connect()
curl 'http://127.0.0.1:8787/tcp'

# Gửi yêu cầu HTTP/1.0 thô qua TCP đến example.com:80
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Mã trong kho cũng đã được triển khai tại <https://mooncf-app.5kk.workers.dev/>, thay thế `http://127.0.0.1:8787` trong các lệnh trên bằng địa chỉ trực tuyến là có thể truy cập trực tiếp (hạn chế TCP trực tuyến xem bước 4).

### Bước 2: Sao chép chuỗi zero-copy (JS String Builtins)

Khi không có JS String Builtins, JS và Wasm trao đổi chuỗi phải qua bộ nhớ tuyến tính để chuyển mã và sao chép. Bật tính năng này, `String` của MoonBit tương ứng trực tiếp với tham chiếu chuỗi JS bản địa của V8, truyền tham số hàm, trả về và nối chuỗi đều không còn sao chép bộ nhớ tuyến tính.

Tệp cấu hình gói gốc `src/moon.pkg` như sau:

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

`foreign_library` nghĩa là gói gốc được biên dịch thành module thư viện cho host gọi. Các con gói `src/text/moon.pkg`, `src/fetch/moon.pkg` và `src/tcp/moon.pkg` được khai báo là `pkgtype(kind: "library")`, và cấu hình các tùy chọn liên kết `wasm-gc` giống nhau.

`src/app.mbt` sử dụng `#export_name(...)` để xuất hàm entry, `src/text/text.mbt` sử dụng trực tiếp các phương thức chuỗi tiêu chuẩn:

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

Khi truyền `"Hello 世界 👋"`, `/analyze` trả về `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Emoji `👋` chiếm 2 đơn vị mã UTF-16, do đó `length()` là `11`, `char_length()` đếm theo mã điểm Unicode là `10`, và `rev()` cũng không phá vỡ cặp surrogate.

Phía host phải bật cờ tương thích trong `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Nếu thiếu cờ này, `workerd` sẽ coi `wasm:js-string` là import thông thường để tìm kiếm, dẫn đến thất bại khởi tạo.

Dùng `lib/wasm.js` phân tích `_build/mooncf.wasm` có thể xem toàn bộ imports tĩnh:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 global hằng số chuỗi
```

Còn khi chạy `workerd` và truy cập `GET /`, `WebAssembly.Module.imports()` chỉ trả về `env`, vì builtins và hằng số chuỗi đã được embedder cung cấp trực tiếp.

### Bước 3: `fetch` bất đồng bộ (JSPI)

`moonbitlang/core/async` hiện chưa có triển khai vòng lặp sự kiện `wasm-gc`, gọi trực tiếp `@async.sleep` sẽ báo lỗi `sleep() is unimplemented on WASM backend`. Dự án này sử dụng JSPI để tiếp cận I/O bất đồng bộ: phía MoonBit giữ cách viết hàm đồng bộ, trong thời gian chờ V8 treo và khôi phục ngăn xếp gọi Wasm.

Trước tiên, trong `src/fetch/fetch.mbt`, khai báo hàm nhập từ phía host `env.fetch` theo chữ ký đồng bộ:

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

Tiếp theo, ở hai bên của `src/worker/wasm.js`, thực hiện bao bọc JSPI: nhập bất đồng bộ được bao bọc bằng `WebAssembly.Suspending`, còn điểm vào bất đồng bộ được xuất bằng `WebAssembly.promising` thành một hàm trả về `Promise`:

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

Để xác minh quá trình tạm dừng và khôi phục, `src/worker/upstream.js` sử dụng `await scheduler.wait(ms)` để tạo ra một độ trễ bất đồng bộ thực tế:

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

Khi yêu cầu `/fetch?path=/delay?ms=300&text=...`, V8 đi vào Wasm thông qua `fetchSummary`, gọi `host_fetch` và sau khi khớp với hàm nhập `Suspending` thì tạm dừng khung ngăn xếp hiện tại; khi `upstream.js` phản hồi và trả về kết quả, V8 khôi phục khung ngăn xếp, tiếp tục thực thi `summarize` và cuối cùng hoàn tất `Promise`.

### Bước 4: TCP gốc (`cloudflare:sockets`)

TCP đi ra cũng sử dụng cùng một cơ chế JSPI. `src/tcp/tcp.mbt` khai báo hàm nhập `host_tcp` và trả về bản tóm tắt gồm 64 ký tự đầu tiên:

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

`src/worker/tcp.js` gọi `connect()` của Cloudflare Workers để thiết lập kết nối, đọc và ghi dữ liệu luồng, với giới hạn đọc mỗi lần là `MAX_BYTES = 65536`; khi kết thúc, socket được đóng trong khối `finally`:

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

`src/worker/wasm.js` bao bọc `tcpExchange` bằng `try/catch`, khi gặp lỗi kết nối sẽ trả về cho MoonBit chuỗi `"TCP_ERROR: <thông báo lỗi>"`.

Để chạy cục bộ, cần cho phép `workerd` truy cập vào địa chỉ vòng lặp lại cục bộ và mạng. Cấu hình `workerd.capnp` đã thiết lập dịch vụ `internet`:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Tệp đi kèm `lib/tcp-server.js` lắng nghe trên `127.0.0.1:19999`, sau khi nhận được dữ liệu sẽ ghi lại `"echo:" + payload` và đóng kết nối. Khi chạy `workerd` độc lập cục bộ, tất cả các bài kiểm tra `/tcp` đều vượt qua; tuy nhiên, tài khoản kiểm tra hiện tại khi thực thi `connect()` trên Cloudflare trực tuyến lại trả về `TCP_ERROR: proxy request failed`, do đó `./dist.js` mặc định bỏ qua kiểm tra TCP trực tuyến, nhưng có thể buộc chạy bằng lệnh `CF_TEST_TCP=1 ./dist.js`.

### Bước 5: Tối ưu hóa dung lượng (`moon-wasm-opt`)

Sau khi biên dịch `release`, `lib/build.js` gọi `moon-wasm-opt` (Binaryen 125) đi kèm với bộ công cụ MoonBit để tối ưu hóa lần hai:

| Giai đoạn | Dung lượng |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (giảm 2.2 KB, tỷ lệ giảm 35.9%) |
| Sau khi nén Brotli | `1.8 KB` |

Lệnh được sử dụng như sau:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Các tham số được chia thành ba nhóm:

- `--enable-gc --enable-reference-types --enable-multivalue`: bật hỗ trợ WasmGC, kiểu tham chiếu và đa giá trị trả về.
- `-O4 --converge`: tối ưu hóa ở mức cao nhất và lặp lại cho đến khi dung lượng không còn thay đổi.
- `--strip-debug --strip-producers --strip-target-features`: loại bỏ thông tin gỡ lỗi và các đoạn siêu dữ liệu không cần thiết khi chạy.

Có hai loại pass không thể bật: `--gto` / `--remove-unused-types` / `--type-merging` yêu cầu giả định `--closed-world`, sẽ phá hủy các mô-đun thư viện có `imports` từ host; `--minify-imports` sẽ sửa đổi tên nhập, làm hỏng các quy ước liên kết mô-đun và tích hợp sẵn của `workerd`.

### Bước 6: Định tuyến, kiểm tra và phát hành

#### Định tuyến HTTP

| Phương thức | Đường dẫn | Mô tả |
| --- | --- | --- |
| `GET` | `/` | Thông tin về thời gian chạy, các export của wasm và hỗ trợ JSPI |
| `GET` | `/hello?name=World` | Chuỗi được truyền vào MoonBit để ghép thành lời chào rồi trả về |
| `GET` | `/analyze?text=Hello%20世界%20👋` | Độ dài UTF-16, số điểm mã, ký tự đầu tiên, 3 ký tự đầu, kết quả đảo ngược |
| `POST` | `/echo` | Chuỗi thân yêu cầu được gửi đi và trả về nguyên vẹn (nếu không phải POST sẽ trả về `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit gọi `UPSTREAM.fetch` thông qua JSPI |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit gọi `cloudflare:sockets` thông qua JSPI |
| Khác | Các đường dẫn khác | Trả về `404` `{ error: "not_found" }` |

#### Kiểm tra tự động và phát hành

`./test.js` lần lượt thực hiện ba bước xác minh: xây dựng và kiểm tra dung lượng đã giảm, kiểm tra tĩnh 5 export `wasm:js-string` và các hằng số `wasm:js/string-constants`, khởi động `workerd` cùng dịch vụ echo TCP cục bộ để chạy tất cả các trường hợp kiểm tra HTTP/JSPI/TCP trong `lib/cases.js`.

Việc triển khai trực tuyến được thực hiện trực tiếp thông qua Cloudflare Workers REST API v4 bởi `./dist.js` và `lib/cloudflare.js`, không cần cài đặt `wrangler`. Trước khi triển khai, xuất `CF_ID` và `CF_TOKEN` trong `~/.config/token/cf.js` (hoặc chỉ định đường dẫn qua `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API Token có quyền chỉnh sửa Workers";
```

Sau khi thực thi `./dist.js`, tập lệnh sẽ biên dịch và tối ưu hóa lại tệp `.wasm`, tải lên `mooncf-upstream` và `mooncf-app`, liên kết `UPSTREAM`, bật tên miền phụ `workers.dev` cho cả hai, rồi thực thi kiểm tra `onlineCases` đối với địa chỉ trực tuyến.

#### Các lệnh thường dùng

| Lệnh | Mô tả |
| --- | --- |
| `bun install` | Cài đặt các phụ thuộc (bao gồm `workerd`) |
| `./build.js` | Xây dựng, tối ưu hóa và xuất kích thước tệp `.wasm` và Brotli |
| `./test.js` | Chạy kiểm tra xây dựng, import tĩnh và kiểm tra tích hợp cục bộ |
| `./dev.js` | Khởi động `workerd` cục bộ (`127.0.0.1:8787`) và dịch vụ TCP echo (`127.0.0.1:19999`) |
| `./dist.js` | Phát hành lên Cloudflare và chạy xác minh trực tuyến |
| `CF_TEST_TCP=1 ./dist.js` | Phát hành và buộc chạy kiểm tra TCP trực tuyến |

## Năm, Kế hoạch tiếp theo

Hiện tại, dự án đã xác minh cách phối hợp giữa `wasm-gc`, JS String Builtins, JSPI và `cloudflare:sockets`. Kế hoạch tiếp theo là dựa vào đó để mở rộng khả năng thành các thư viện client PostgreSQL và Redis độc lập:

1. **Lớp truyền tải luồng byte (`mooncf/socket`)**: Chuyển đổi yêu cầu văn bản một lần hiện tại thành cầu nối đọc/ghi luồng byte nhị phân kết nối lâu dài (`Bytes` / `Uint8Array`), hỗ trợ `secureTransport: "off" | "on" | "starttls"`, nâng cấp `socket.startTls()` và xử lý quá thời gian chờ.
2. **Client Redis (`mooncf/redis`)**: Sử dụng hoàn toàn MoonBit để triển khai phân tích và mã hóa luồng RESP2 / RESP3, hỗ trợ `AUTH` / `HELLO`, các lệnh KV/Hash/List/ZSet thường dùng, Pipeline và `MULTI` / `EXEC`.
3. **Client PostgreSQL (`mooncf/pg`)**: Sử dụng hoàn toàn MoonBit để triển khai Wire Protocol v3, bao gồm `SSLRequest`, `StartupMessage`, xác thực Cleartext / MD5 / SCRAM-SHA-256, truy vấn tham số hóa Simple/Extended Query, giao dịch và giải mã các kiểu dữ liệu thường dùng.

## Sáu, Tài liệu tham khảo

- [Blog chính thức MoonBit: Hướng dẫn hỗ trợ JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Tài liệu chính thức MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Kho đề xuất WebAssembly GC](https://github.com/WebAssembly/gc)
- [Đề xuất WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [Đề xuất WebAssembly JavaScript Promise Integration (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [Blog chính thức V8: Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Kho mã nguồn mở workerd của Cloudflare](https://github.com/cloudflare/workerd)
- [Tài liệu Cloudflare Workers: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Tài liệu Cloudflare Workers: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Địa chỉ demo trực tuyến mooncf](https://mooncf-app.5kk.workers.dev/)
