# cfcore

`3tieto/cfcore` — Cloudflare Workers (`workerd` + MoonBit `wasm-gc`) uchun loyihalanigan quyi darajadagi infratuzilma paketi. U uzatish abstraksiyasini, ikkilik bayt koʻprigini, kodlash-dekodlash vositalarini va shifrlash primitivlarini tashqi siklik bogʻliqliksiz bitta modulda birlashtiradi va `3tieto/cfpg`, `3tieto/cfvk` hamda boshqa protokol klientlari tomonidan qayta foydalanishni taʼminlaydi.

## Dizayn maqsadlari va chaqiruv munosabatlari

Workers muhitida TCP soketlari va WebCrypto ikkalasim ham asinxron Promise interfeyslariga ega, Wasm modullari esa standart holda sinxron funksiya imzolari bilan eksport qilinadi. `cfcore` ularning oʻrtasida turib, JS tomondagi `WebAssembly.Suspending` va `WebAssembly.promising` orqali asinxron kutishni V8 JSPI yuguruvchi dastasi almashinuvi orqali bajaradi.

```mermaid
flowchart TD
  A["Yuqori darajadagi protokol paketlari (cfpg / cfvk / foydalanuvchi kodi)"] --> B["3tieto/cfcore/socket (Transport / TlsMode)"]
  A --> C["3tieto/cfcore/codec (Base64 / Hex)"]
  A --> D["3tieto/cfcore/crypto (WebCrypto / MD5)"]
  A -. "Ixtiyoriy hamkorlik asosidagi jadallashtirish" .-> E["3tieto/cfcore/rt (Deque korutina jadallagichi)"]
  B --> F["src/worker/socket.js (cloudflare:sockets + JSPI)"]
  D --> G["src/worker/crypto.js (crypto.subtle)"]
```

Asosiy protokol mantiqisi faqat `Transport` traitiga qarab yoziladi va birlik sinovlarda uni xotira Mockʻi bilan almashtirish mumkin — har safar haqiqiy tarmoq muhitini ishga tushirish shart emas.

## Oʻrnatish va import qilish

Modulni loyiha katalogiga oʻrnating:

```sh
moon add 3tieto/cfcore
```

Kerakli boʻlgan paketning `moon.pkg` faylida uni quyi paket sifatida import qiling:

```
import {
  "3tieto/cfcore/socket" @socket,
  "3tieto/cfcore/codec" @codec,
  "3tieto/cfcore/crypto" @crypto,
  "3tieto/cfcore/rt" @rt,
}
```

## Quyi paketlarning vazifalari

| Quyi paket | Asosiy eksportlar va imkoniyatlar | Quyi darajadagi amalga oshirish |
| --- | --- | --- |
| `3tieto/cfcore/socket` | `pub(open) trait Transport`, `CfTransport`, `TlsMode` (`Off` / `On` / `StartTls`, `from_int` / `to_int`), `bytes_to_latin1` / `latin1_to_bytes` | Mezbon `cloudflare:sockets` + UTF-16 doimiy uzunlikdagi kod birliklari koʻprigi |
| `3tieto/cfcore/codec` | `base64_encode` / `base64_decode` (4 baytli moslashtirish va toʻldirishni majburiy tekshiradi), `hex_encode` / `hex_decode`, `CodecError` | `moonbitlang/core/encoding/base64` va `encoding/hex` |
| `3tieto/cfcore/crypto` | `sha256`, `hmac_sha256`, `pbkdf2_sha256`, `random_bytes`, `normalize_password`, `md5` / `md5_hex` | Mezbon WebCrypto + sof MoonBit MD5 |
| `3tieto/cfcore/rt` | `run`, `run_noraise`, `spawn`, `spawn_task`, `Task::wait`, `pause` | `@deque.Deque` asosidagi bir oʻzakli $O(1)$ hamkorlikli jadallashtirish |

Sof JSPI holatida yuqori darajadagi ulanish va soʻrov funksiyalariga qoʻshimcha `async` belgilash shart emas — ular oʻqish-yozish chegarasida bevosita toʻxtatilishi mumkin. `3tieto/cfcore/rt` faqat MoonBit ichida bir vaqtning oʻzida bajariladigan quyi vazifalarga boʻlish zarur boʻlgandagina kerak boʻlganda kiritiladi.

## Tezkor misol

`@socket.CfTransport` va `@codec` yordamida xom baytlarni yuborish va qabul qilish:

```moonbit
let conn = @socket.connect(
  "127.0.0.1",
  8080,
  mode=@socket.TlsMode::from_int(tls_mode),
  timeout_ms=3000,
)
defer conn.close()
let _ = conn.write(b"PING\r\n")
if conn.read() is Some(chunk) {
  let _ = @codec.hex_encode(chunk)
}
```

Protokolni sinash uchun oʻz xotira Mockʻingizni yozish kerak boʻlsa, ochiq berilgan `@socket.Transport` traitini bevosita amalga oshirishingiz mumkin.

## Mezbon yopishqoq interfeysi

`socket` va `crypto` quyi paketlari JS mezboni `env` import jadvali orqali tegishli funksiyalarni taʼminlashiga bogʻliq:

- `socket`: `env.socket_connect`, `socket_write`, `socket_read`, `socket_start_tls`, `socket_close`, `socket_set_timeout`, `socket_error`. Tafsilotlar uchun repozitoriydagi `src/worker/socket.js` fayliga qarang.
- `crypto`: `env.crypto_random`, `crypto_sha256`, `crypto_hmac_sha256`, `crypto_pbkdf2_sha256`, `crypto_normalize`. Tafsilotlar uchun repozitoriydagi `src/worker/crypto.js` fayliga qarang.

Asinxron mezbon funksiyalar majburiy `WebAssembly.Suspending` bilan oʻralishi kerak. Ikkilik yuklamalar har bir bayt uchun bitta UTF-16 kod birligidan foydalanadigan satr koʻrinishida qayta uzatiladi, bu esa qoʻshimcha UTF-8 kodlash-dekodlash natijasida xom baytlarning buzilishiga yoʻl qoʻymaydi. Aniq amalga oshirish `src/worker/wasm.js` va `src/worker/bytes.js` fayllarida keltirilgan.

## Ishlab chiqish va sinov

Ish maydonining ildiz katalogida tekshiruv va sinovlarni bajaring:

```sh
moon check --target wasm-gc --deny-warn
moon test --target wasm-gc -p 3tieto/cfcore/codec -p 3tieto/cfcore/crypto -p 3tieto/cfcore/socket -p 3tieto/cfcore/rt
```

Mustaqil ishlaydigan birlik sinovlar yoʻlida `env.socket_*` yoki `env.crypto_*` mezbon belgilarini kiritmang — aks holda `moon test` ishga tushirgichi mezbon modullar yetishmasligi sababli ularni instansiyalashni bajara olmaydi.

## Licenziya

MIT. Tafsilotlar uchun repozitoriyning ildiz katalogidagi `LICENSE` fayliga qarang.
