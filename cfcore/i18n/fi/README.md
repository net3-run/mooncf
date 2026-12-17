# cfcore

`3tieto/cfcore` on Cloudflare Workersille (`workerd` + MoonBit `wasm-gc`) suunniteltu alustatasoinen infrastruktuuripaketti. Se kokoaa siirtoabstraktiot, binaaribittisillat, koodauksen ja dekoodauksen sekä salaamisen primitiivit moduuliin, jossa ei ole ulkoisia riippuvuuskiertoja, jotta `3tieto/cfpg`, `3tieto/cfvk` ja muut protokollaklietit voivat käyttää sitä uudelleen.

## Suunnittelutavoitteet ja kutsusuhteet

Workers-ympäristössä sekä TCP-socketit että WebCrypto ovat epäsynkronisia Promise-rajapintoja, kun taas Wasm-moduulit tuovat oletusarvoisesti ulos synkronisia funktion allekirjoituksia. `cfcore` toimii näiden välissä ja käyttää yhdessä JS-puolen `WebAssembly.Suspending`- ja `WebAssembly.promising`-mekanismeja siirtäen epäsynkronisen odotuksen V8:n JSPI-pinon vaihtojen käsiteltäväksi.

```mermaid
flowchart TD
  A["Ylemmän tason protokollapaketit (cfpg / cfvk / käyttäjäkoodi)"] --> B["3tieto/cfcore/socket (Transport / TlsMode)"]
  A --> C["3tieto/cfcore/codec (Base64 / Hex)"]
  A --> D["3tieto/cfcore/crypto (WebCrypto / MD5)"]
  A -. "Valinnainen yhteistyöajoitus" .-> E["3tieto/cfcore/rt (Deque-korutiinien ajoitin)"]
  B --> F["src/worker/socket.js (cloudflare:sockets + JSPI)"]
  D --> G["src/worker/crypto.js (crypto.subtle)"]
```

Keskeinen protokollalogiikka on kirjoitettu ainoastaan `Transport`-traitia vastaan, joten yksikkötestauksessa sen voi korvata muistissa toimivalla Mock-kohteella ilman todellisen verkkoympäristön käynnistämistä joka kerta.

## Asennus ja tuonti

Asenna moduuli projektihakemistoon:

```sh
moon add 3tieto/cfcore
```

Tuo alipaketti tarvittavaan `moon.pkg`-tiedostoon:

```
import {
  "3tieto/cfcore/socket" @socket,
  "3tieto/cfcore/codec" @codec,
  "3tieto/cfcore/crypto" @crypto,
  "3tieto/cfcore/rt" @rt,
}
```

## Alipakettien vastuut

| Alipaketti | Keskeiset tuodut ja kyvyt | Alustatason toteutus |
| --- | --- | --- |
| `3tieto/cfcore/socket` | `pub(open) trait Transport`, `CfTransport`, `TlsMode` (`Off` / `On` / `StartTls`, `from_int` / `to_int`), `bytes_to_latin1` / `latin1_to_bytes` | Isännöity `cloudflare:sockets` + UTF-16:n kiinteän pituuden koodiyksikön merkkisilta |
| `3tieto/cfcore/codec` | `base64_encode` / `base64_decode` (pakollinen 4 tavun tasaus ja täydennystarkistus), `hex_encode` / `hex_decode`, `CodecError` | `moonbitlang/core/encoding/base64` ja `encoding/hex` |
| `3tieto/cfcore/crypto` | `sha256`, `hmac_sha256`, `pbkdf2_sha256`, `random_bytes`, `normalize_password`, `md5` / `md5_hex` | Isännöity WebCrypto + puhdas MoonBit-MD5 |
| `3tieto/cfcore/rt` | `run`, `run_noraise`, `spawn`, `spawn_task`, `Task::wait`, `pause` | `@deque.Deque`-pohjainen yhden säikeen $O(1)$-aikainen yhteistyöajoitus |

Puhtaassa JSPI-tilanteessa ylemmän tason yhteys- ja kyselyfunktiot eivät tarvitse erillistä `async`-merkintää, vaan ne voidaan keskeyttää suoraan luku- ja kirjoitusrajalla. `3tieto/cfcore/rt` tarvitsee tuoda vasta, kun MoonBitin sisällä halutaan hajauttaa tehtäviä alitehtäviksi samanaikaisesti.

## Pikaesimerkki

Alkuperäisten bittien lähetys ja vastaanotto `@socket.CfTransport`- ja `@codec`-rajapintojen avulla:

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

Jos protokollatestaukseen tarvitaan oma muistissa toimiva Mock-kohte, julkaistu `@socket.Transport`-trait voidaan toteuttaa suoraan.

## Isännän liimarakennesopimus

`socket`- ja `crypto`-alipaketit edellyttävät, että JS-isäntä tuottaa vastaavat funktiot `env`-tuontitaulukon kautta:

- `socket`: `env.socket_connect`, `socket_write`, `socket_read`, `socket_start_tls`, `socket_close`, `socket_set_timeout`, `socket_error`. Katso arkiston tiedosto `src/worker/socket.js`.
- `crypto`: `env.crypto_random`, `crypto_sha256`, `crypto_hmac_sha256`, `crypto_pbkdf2_sha256`, `crypto_normalize`. Katso arkiston tiedosto `src/worker/crypto.js`.

Epäsynkroniset isännän funktiot on käärittävä `WebAssembly.Suspending`-rakenteeseen. Binaariset tietosisällöt siirretään edestakaisin merkkijonona, jossa kukin tavu edustaa yhtä UTF-16-koodiyksikköä, jotta ylimääräinen UTF-8-koodaus tai -dekoodaus ei vaurioita alkuperäisiä bittejä. Tarkemmat toteutukset: `src/worker/wasm.js` ja `src/worker/bytes.js`.

## Kehitys ja testaus

Suorita tarkistus ja testit työtilan juurihakemistossa:

```sh
moon check --target wasm-gc --deny-warn
moon test --target wasm-gc -p 3tieto/cfcore/codec -p 3tieto/cfcore/crypto -p 3tieto/cfcore/socket -p 3tieto/cfcore/rt
```

Huomaa, ettei erikseen ajettaviin yksikkötestipoluihin saa tuoda `env.socket_*`- tai `env.crypto_*`-isännän symboleja, sillä muuten `moon test`-suoritin ei pysty instansoimaan niitä, kun isännän moduulit puuttuvat.

## Lisenssi

MIT, katso arkiston juurihakemiston tiedosto `LICENSE`.
