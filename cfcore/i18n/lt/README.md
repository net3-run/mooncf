# cfcore

`3tieto/cfcore` yra pagrindinės infrastruktūros paketas, sukurtas „Cloudflare Workers" („workerd" + „MoonBit" `wasm-gc`). Jame perduodamos abstrakcijos, dvejetainių baitų tiltai, kodavimo ir šifravimo primityvai sujungti į vieną modulį be išorinių ciklinių priklausomybių, kad jį galėtų pakartotinai naudoti `3tieto/cfpg`, `3tieto/cfvk` ir kiti protokolų klientai.

## Projektavimo tikslai ir skambučių ryšiai

„Workers" aplinkoje ir TCP lizdai, ir „WebCrypto" yra asinchroninės „Promise" sąsajos, o Wasm moduliai pagal nutylėjimą eksportuoja sinchronines funkcijų parašis. `cfcore` veikia tarp šių dviejų ir, pasitelkdamas JS pusėje esančius `WebAssembly.Suspending` bei `WebAssembly.promising`, perduoda asinchroninio laukimo užduotį V8 JSPI stekų persijungimui.

```mermaid
flowchart TD
  A["Aukštesnio lygio protokolų paketai (cfpg / cfvk / naudotojo kodas)"] --> B["3tieto/cfcore/socket (Transport / TlsMode)"]
  A --> C["3tieto/cfcore/codec (Base64 / Hex)"]
  A --> D["3tieto/cfcore/crypto (WebCrypto / MD5)"]
  A -. "Pasirenkamas bendradarbiškas planavimas" .-> E["3tieto/cfcore/rt (Deque koretinis planuotojas)"]
  B --> F["src/worker/socket.js (cloudflare:sockets + JSPI)"]
  D --> G["src/worker/crypto.js (crypto.subtle)"]
```

Pagrindinė protokolo logika rašoma tik remiantis „Transport" traktu, todėl testavimo metu ją galima pakeisti atminties mock objektu ir kiekvieną kartą nepradėti tikros tinklo aplinkos.

## Diegimas ir importavimas

Įdiekite modulį projekto kataloge:

```sh
moon add 3tieto/cfcore
```

Importuokite kaip subpaketą reikiamame pakete `moon.pkg`:

```
import {
  "3tieto/cfcore/socket" @socket,
  "3tieto/cfcore/codec" @codec,
  "3tieto/cfcore/crypto" @crypto,
  "3tieto/cfcore/rt" @rt,
}
```

## Subpaketų paskirtys

| Subpaketas | Pagrindiniai eksportai ir galimybės | Bazinė implementacija |
| --- | --- | --- |
| `3tieto/cfcore/socket` | `pub(open) trait Transport`, `CfTransport`, `TlsMode` (`Off` / `On` / `StartTls`, `from_int` / `to_int`), `bytes_to_latin1` / `latin1_to_bytes` | Hosto `cloudflare:sockets` + fiksuoto ilgio UTF-16 kodavimo vienetų tiltas |
| `3tieto/cfcore/codec` | `base64_encode` / `base64_decode` (privaloma 4 baitų išlyginimo ir papildymo patikra), `hex_encode` / `hex_decode`, `CodecError` | `moonbitlang/core/encoding/base64` ir `encoding/hex` |
| `3tieto/cfcore/crypto` | `sha256`, `hmac_sha256`, `pbkdf2_sha256`, `random_bytes`, `normalize_password`, `md5` / `md5_hex` | Hosto „WebCrypto" + grynojo „MoonBit" MD5 |
| `3tieto/cfcore/rt` | `run`, `run_noraise`, `spawn`, `spawn_task`, `Task::wait`, `pause` | Vieno gijos $O(1)$ bendradarbinis planavimas, pagrįstas `@deque.Deque` |

Grynai JSPI scenarijuose aukštesnio lygio ryšio ir užklausų funkcijoms nereikia papildomai žymėti `async` – jos gali būti tiesiogiai sustabdytos skaitymo ar rašymo ribose. `3tieto/cfcore/rt` reikia įtraukti tik tada, kai „MoonBit" viduje būtina konkurenciškai skaidyti užduotis į subužduotis.

## Greitas pavyzdys

Siųskite ir priimkite žalius baitus naudodami `@socket.CfTransport` ir `@codec`:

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

Jei norite patys parašyti atminties mock objektą protokolui testuoti, galite tiesiog implementuoti atvertą `@socket.Transport` traktą.

## Hosto jungties sutartis

`socket` ir `crypto` subpaketai priklauso nuo to, kad JS hostas per `env` importavimo lentelę pateiktų atitinkamas funkcijas:

- `socket`: `env.socket_connect`, `socket_write`, `socket_read`, `socket_start_tls`, `socket_close`, `socket_set_timeout`, `socket_error`. Žr. saugyklos failą `src/worker/socket.js`.
- `crypto`: `env.crypto_random`, `crypto_sha256`, `crypto_hmac_sha256`, `crypto_pbkdf2_sha256`, `crypto_normalize`. Žr. saugyklos failą `src/worker/crypto.js`.

Asinchroninės hosto funkcijos turi būti apgaubtos `WebAssembly.Suspending`, o dvejetainiai duomenų kroviniai perduodami pirmyn ir atgal kaip eilutės, kuriose kiekvienas baitas atitinka vieną UTF-16 kodavimo vienetą. Taip išvengiama papildomo UTF-8 kodavimo ir dekodavimo, galinčio sugadinti originalius baitus. Išsamesnę implementaciją žr. failuose `src/worker/wasm.js` ir `src/worker/bytes.js`.

## Plėtra ir testavimas

Darbo srities pagrindiniame kataloge paleiskite patikrą ir testus:

```sh
moon check --target wasm-gc --deny-warn
moon test --target wasm-gc -p 3tieto/cfcore/codec -p 3tieto/cfcore/crypto -p 3tieto/cfcore/socket -p 3tieto/cfcore/rt
```

Įsitikinkite, kad atskirai paleidžiamuose testavimo keliuose neįtraukiate hosto simbolių `env.socket_*` ar `env.crypto_*`, nes kitaip `moon test` vykdytojas negalės jų suinstancijuoti dėl trūkstamų hosto modulių.

## Licencija

MIT. Žr. saugyklos pagrindiniame kataloge esantį failą `LICENSE`.
