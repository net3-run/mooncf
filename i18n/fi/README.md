# mooncf

MoonBitin `wasm-gc` ja itsenäisen `workerd`:n minimaalinen käytännönhanke. Tällä hetkellä on toimittu HTTP-reititys, JS String Builtins -nollakopioitavat merkkijonot, JSPI-async `fetch` ja `cloudflare:sockets` TCP-yhteydet. Optimoinnin jälkeen `.wasm`-tiedoston koko on 4.0 KB (Brotli-puristettuna 1.8 KB).

Tämän perustan päälle projektin seuraava vaihe on PostgreSQLin (Wire Protocol v3) ja Redisin (RESP2 / RESP3) natiiviyhteyskirjastojen kehitys MoonBit `wasm-gc`:lle Cloudflaren `connect()`-kutsuja hyödyntäen.

## I. Tausta

Cloudflare Workers ja sen avoimen lähdekoodin runtime `workerd` ajetaan V8 Isolateilla, joilla on tiukat rajaukset skriptipakettien koon ja kylmän käynnistyksen viiveen suhteen. Tällaisessa ympäristössä ei-JavaScript-kieleen tuominen on aiemmin törmännyt erityisesti kolmeen esteeseen:

- **Runtime-koko**: Kierrätyksellinen kieli (esim. Go) pakottaa yleensä runtime- ja GC-komponentit `.wasm`-tiedostoon, mikä nostaa koon useisiin megatavuihin; Rust on pienempää, mutta bisneslogiikassa on käsiteltävä omistusoikeutta ja `wasm-bindgen`-liittimiä.
- **Merkkijonojen koodaus-/dekoodauskulu**: Perinteisessä Wasmissa ei ole natiivia merkkijonotyyppiä, joten jokaisella JS:n ja Wasm:n välisellä merkkijonon siirrolla on tehtävä UTF-8 / UTF-16 -muunnos ja muistinkopiointi lineaarmuistissa.
- **Asynkronisen I/O:n sopeutus**: Reunasyötelogiikka perustuu laajasti `fetch`-kutsuihin ja verkkoyhteyksiin. Perinteinen synkroni Wasm ei voi odottaa JS:n `Promise`-oliot suoraan, ja Asyncify-instrumentointi puolestaan paisuttaa tulostetta.

MoonBit ja kolme WebAssembly-ominaisuutta ratkaisevat nämä kolme ongelmaa yhtä aikaa:

- **WasmGC**: Olkien asettelu ja roskanpoisto luovutetaan isännän V8-moottorille; runtimea ei tarvitse pakata `.wasm`-tiedostoon.
- **JS String Builtins**: `wasm:js-string`- ja `wasm:js/string-constants`-ominaisuuksien avulla MoonBitin `String` vastaa suoraan V8:n JS-merkkijono-olioihin, toteuttaen nollakopioitavan parametrin siirron ja palautuksen.
- **JSPI (JavaScript Promise Integration)**: `WebAssembly.Suspending`- ja `WebAssembly.promising`-ominaisuuksien avulla V8 keskeyttää ja palauttaa Wasm-kutsupinoja, jotta MoonBit voi kutsua isännän asynkronisia API:ita tavallisella synkronilla tavalla.

Varhainen `workerd` ei siirretty JS String Builtinsille vaadittavia kääntöparametreja statisten `.wasm`-moduulien latauksessa, minkä vuoksi `wasm:js-string`-moduulien instanssointi epäonnistui. Uusi `workerd` (tässä artikkelissa vahvistettu versio `workerd@1.20261216.1` / V8 `16.0.141.12`) lisäsi `wasm_esm_integration_builtins`-yhteensopimismerkinnän ja tarjoaa JSPI:n natiivisesti, jolloin tämä yhdistelmä toimii täysin sekä paikallisesti että tuotannossa.

## II. Tavoitteet

1. Tarjoaa suoraan purettava ja uudelleenkäytettävä MoonBit `wasm-gc` + `workerd` -minaaliarkeeminen pohja.
2. Vahvista `JS String Builtins` -nollakopioitavuus ASCII:ssä, kiinan kielen merkeissä ja emojien proxy-parissa.
3. Vahvista JSPI:llä siltoitu asynkroninen `fetch` ja `cloudflare:sockets` lähtevä TCP-yhteys.
4. Anna `moon-wasm-opt` -koonleikkauksen parametrit, paikalliset automaattitestit ja Cloudflare API:n julkaisuskriptit, jotta PostgreSQL- ja Redis-yhteyskirjastojen kehitys on valmis.

## III. Rakenne ja työkaluketju

### Kutsusuhde

```mermaid
flowchart TD
    Client["HTTP Client (curl / selain)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP-reititys"]
        WasmJS["src/worker/wasm.js — JSPI-käärö (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"kutsuu eksportoituja funktioita"| WasmJS
        WasmJS <-->|"nollakopio String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI keskeytys/palautus)"| Upstream
        Wasm -.->|"env.tcp (JSPI keskeytys/palautus)"| TcpJS
    end

    TcpJS -->|"connect() lähtevä TCP"| TcpSrv["TCP-palvelin (127.0.0.1:19999 / julkinen verkko)"]
```

`index.js` vastaanottaa pyynnöt ja jakaa reitityksen, `wasm.js` instansoi `.wasm`:in ja siltaa asynkronisia kykyjä JSPI:llä; merkkijonokäsittely ja tulosten kokoaminen suoritetaan `_build/mooncf.wasm`-tiedostossa.

### Hakemistolista

**MoonBit-lähdekoodi (`src/`)**

- `src/moon.pkg`: Juuripaketin asetukset, määrittelee `foreign_library`-tyypin ja `wasm-gc`-linkkausvaihtoehdot
- `src/app.mbt`: Eksportoi `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` ja `moon.pkg`, merkkijonojen liittäminen ja Unicode-analyysi
- `src/fetch/`: `fetch.mbt` ja `moon.pkg`, importoi `env.fetch` ja palauttaa vastauksen tiivisteen
- `src/tcp/`: `tcp.mbt` ja `moon.pkg`, importoi `env.tcp` ja palauttaa TCP-vastausyhteenveton

**Worker-isäntäkerros (`src/worker/`)**

- `src/worker/index.js`: `workerd`-sisääkäynti ja HTTP-reititys
- `src/worker/wasm.js`: Wasm-instanssio ja JSPI-kääre `fetch` / `tcp`
- `src/worker/tcp.js`: `cloudflare:sockets` `connect()`-luku- ja kirjoitusimplementaatio
- `src/worker/upstream.js`: ylävirtaukseen tarkoitettu Worker, jossa on `scheduler.wait()`-viive

**Määritykset ja skriptit (juurikansio ja `lib/`)**

- `workerd.capnp`: paikallinen itsenäinen `workerd`-määritys
- `moon.mod`, `package.json`: MoonBit-moduuli ja Bun-riippuvuuslista
- `build.js` / `lib/build.js`: MoonBit-kompilointi, `moon-wasm-opt`-paineistus ja Brotli-kokomittaus
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: staattisen importien tarkistus ja `workerd`-integraatiotestit
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: paikallisen `workerd`-instanssin ja TCP echo -palvelun käynnistys
- `dist.js` / `lib/cloudflare.js`: Workerin lataaminen Cloudflare API:n kautta ja tuotantotarkistus

### Työkaluketjun versiot

| Työkalu | Versio |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## 4. Vaiheittainen toteutus

### Vaihe 1: Käynnistä ensin

Asenna riippuvuudet ja suorita `./test.js` varmistaaksesi, että paikallinen MoonBit, Bun ja `workerd` toimivat yhdessä:

```sh
bun install
./test.js
```

Kun testi on läpäisty, tulostus on seuraava:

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

Jos haluat pyytää eri reittejä manuaalisesti, suorita `./dev.js` käynnistääksesi paikallisen palvelun. Skripti kuuntelee samanaikaisesti osoitteista `127.0.0.1:8787` (HTTP) ja `127.0.0.1:19999` (TCP echo):

```sh
./dev.js
```

Sen jälkeen voit tarkistaa rajapinnan `curl`-komentolla:

```sh
# Ajonaikainen ympäristö, eksportoidut funktiot ja JSPI-tuen tila
curl http://127.0.0.1:8787/

# Siirrä kiinarankielinen parametri, palauttaa tervehdyssanoman
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Merkkijonon analyysi, joka sisältää ASCII:n, kiinan ja emojien sekoituksen
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST-monirivinen teksti edes-taaksin
curl -X POST --data-binary 'line1
Hei 👋' http://127.0.0.1:8787/echo

# JSPI:n kautta asynkroninen pyyntö viivyttävään ylävirtauksen rajapintaan
curl 'http://127.0.0.1:8787/fetch'

# JSPI:n ja connect()-kutsun kautta pyyntö paikalliselle TCP echo -palvelulle portissa 19999
curl 'http://127.0.0.1:8787/tcp'

# Lähetä TCP:llä raa'a HTTP/1.0-pyyntö osoitteeseen example.com:80
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Koodivaraston koodi on myös deployattu osoitteeseen <https://mooncf-app.5kk.workers.dev/>. Korvaa yllä olevissa komennoissa `http://127.0.0.1:8787` tuotanto-osoitteella, jotta voit käyttää sitä suoraan (tuotantotyyppiset TCP-raportit, katso vaihe 4).

### Vaihe 2: Merkkijonojen nollakopiointi (JS String Builtins)

Ilman JS String Builtins -tukea JS:n ja Wasm:n välillä siirrettävät merkkijonot edellyttävät koodauksen muunnosta ja kopiointia lineaarmuistin kautta. Kun tämä ominaisuus on käytössä, MoonBitin `String` vastaa suoraan V8:n natiivia JS-merkkijonoviitteitä, ja funktioiden parametrinsiirto, palautus ja merkkijonojen yhdistäminen eivät enää kopioi lineaarmuistia.

Juuripakkauden määritystiedosto `src/moon.pkg` on seuraava:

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

`foreign_library` tarkoittaa, että juuripakkaus kompiloidaan isäntäsovelluksen kutsuttavaksi kirjastomoduuliksi. Alipaketit `src/text/moon.pkg`, `src/fetch/moon.pkg` ja `src/tcp/moon.pkg` on julkaistu tyypillä `pkgtype(kind: "library")` ja niille on määritetty samat `wasm-gc`-linkkausasetukset.

`src/app.mbt` käyttää `#export_name(...)`-ominaisuutta eksportoidaaksensa sisääkäyntifunktion, ja `src/text/text.mbt` käyttää suoraan standardit merkkijonomenetelmät:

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

Kun syötteenä on `"Hello 世界 👋"`, `/analyze` palauttaa `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Emoji `👋` vie 2 UTF-16-koodiyksikköä, joten `length()` on `11`, Unicode-koodipisteiden mukaan laskettu `char_length()` on `10` ja `rev()` ei rikko surrogeettipareja.

Isäntäpuolella on aktivoitava yhteensopivuuslippu `workerd.capnp`-tiedostossa:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Jos tämä lippu puuttuu, `workerd` hakee `wasm:js-string`-modulea tavallisena importina, mikä johtaa instanssoinnin epäonnistumiseen.

Kun `lib/wasm.js`-skriptillä jäsennetään tiedostoa `_build/mooncf.wasm`, nähdään kaikki staattiset importit:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 merkkijonovakioa globaaleina muuttujina
```

Kun `workerd`-ajonaikaisessa ympäristössä pyydetään `GET /`, `WebAssembly.Module.imports()` palauttaa vain `env`-moduulin, koska builtinit ja merkkijonovakiot on tarjoanut embedder suoraan.

### Vaihe 3: Asynkroninen `fetch` (JSPI)

`moonbitlang/core/async`-moduulissa ei tällä hetkellä ole `wasm-gc`-tapahtelukierroksen toteutusta, ja suora `@async.sleep`-kutsu tuottaa virheen `sleep() is unimplemented on WASM backend`. Tämä projekti käyttää JSPI:tä asynkroniseen I/O:hon: MoonBit-puolella säilytään synkronisissa funktiokirjoituksissa, ja odotuksen aikana V8 keskeyttää ja palauttaa Wasm-kutsupinon.

Ensinnäkin määritä isäntäpuolen import-funktio `env.fetch` synkronoidun signaatin mukaisesti tiedostossa `src/fetch/fetch.mbt`:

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

Sen jälkeen lisää JSPI-kääreet `src/worker/wasm.js`-tiedostoon: asynkroniset importit kääritään `WebAssembly.Suspending`-funktion ympärille ja asynkroniset sisäänkäyntipisteet eksportataan `WebAssembly.promising`-funktiolla `Promise`-arvon palauttaviksi funktioiksi:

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

Keskeytys- ja palautusprosessin varmistamiseksi `src/worker/upstream.js` käyttää `await scheduler.wait(ms)`-kutsua todellisen asynkronisen viiveen luomiseen:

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

Pyyntöä `/fetch?path=/delay?ms=300&text=...` tehtäessä V8 siirtyy Wasm-koodiin `fetchSummary`-funktion kautta ja kutsuu `host_fetch`-funktiota. Kun `Suspending`-import osuu kohdalle, nykyinen pinorunko keskeytetään. Kun `upstream.js` vastaa ja palauttaa tuloksen, V8 palauttaa pinorungon, jatkaa `summarize`-funktion suorittamista ja täyttää lopulta `Promise`-objektin.

### Vaihe 4: Natiivi TCP (`cloudflare:sockets`)

Lähtevässä TCP-liikenteessä käytetään samaa JSPI-mekanismia. `src/tcp/tcp.mbt`-tiedostossa määritellään `host_tcp`-import ja palautetaan yhteenveto vain ensimmäisistä 64 merkistä:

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

`src/worker/tcp.js` käyttää Cloudflare Workersin `connect()`-funktiota yhteyden muodostamiseen sekä datavirtojen lukemiseen ja kirjoittamiseen. Yhden lukukerran enimmäismäärä on `MAX_BYTES = 65536`, ja yhteyden lopussa soketti suljetaan `finally`-lohkossa:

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

`src/worker/wasm.js` ympäröi `tcpExchange`-funktiota `try/catch`-lohkolla. Jos yhteydessä ilmenee poikkeus, MoonBitille palautetaan `"TCP_ERROR: <virhesanoma>"`.

Paikallisessa suorituksessa `workerd`-prosessin on saatava käyttää sekä loopback-verkkoa että internetiä. `workerd.capnp`-konfiguraatiossa määritellään `internet`-palvelu:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Liitännäinen `lib/tcp-server.js` kuuntelee osoitteessa `127.0.0.1:19999`, kirjoittaa vastaanotetun datan takaisin muodossa `"echo:" + payload` ja sulkee yhteyden. Paikallisesti erillään käynnistetyllä `workerd`-prosessilla kaikki `/tcp`-testit läpäisevät. Nykyisellä testitilillä Cloudflaren tuotantoympäristössä `connect()`-kutsu palauttaa virheen `TCP_ERROR: proxy request failed`, siksi `./dist.js` ohittaa oletusarvoisesti tuotantoympäristön TCP-tarkistukset. Ne voidaan pakottaa ajettavaksi komennolla `CF_TEST_TCP=1 ./dist.js`.

### Vaihe 5: Koon optimointi (`moon-wasm-opt`)

`lib/build.js` kutsuu `release`-käännöksen jälkeen MoonBitin työkaluketjuun sisältyvää `moon-wasm-opt`-työkalua (Binaryen 125) toisen optimointikierroksen suorittamiseen:

| Vaihe | Koko |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (pienennys 2,2 KB, eli 35,9 %) |
| Brotli-kompression jälkeen | `1.8 KB` |

Käytetyt komennot ovat seuraavat:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Parametrit voidaan jakaa kolmeen ryhmään:

- `--enable-gc --enable-reference-types --enable-multivalue`: nämä lippurit ottavat käyttöön WasmGC:n, viittaus tyypit ja useiden arvojen palautuksen.
- `-O4 --converge`: nämä lippurit suorittavat korkeimman optimoinnin ja toistavat sen, kunnes koko ei enää muutu.
- `--strip-debug --strip-producers --strip-target-features`: nämä lippurit poistavat debuggaustiedot ja muut kuin ajoajan metadatan.

Kaksi pass-ryhmää ei saa ottaa käyttöön: `--gto`, `--remove-unused-types` ja `--type-merging` edellyttävät `--closed-world`-oletusta, mikä rikkoo isäntäpuolen `imports`-toimintoja käyttäviä kirjastomoduuleja. `--minify-imports` puolestaan muuttaa importtien nimiä ja rikkoo `workerd`-prosessin moduuli- ja sisäänrakennettujen sidosten sopimuksia.

### Vaihe 6: Reititys, testaus ja julkaisu

#### HTTP-reititys

| Metodi | Polku | Kuvaus |
| --- | --- | --- |
| `GET` | `/` | Tieto ajoajasta, Wasm-exporteista ja JSPI-tuesta |
| `GET` | `/hello?name=World` | Merkkijono lähetetään MoonBitille, joka muodostaa siitä tervehdyksen ja palauttaa tuloksen |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16-pituus, koodipisteiden määrä, ensimmäinen merkki, kolme ensimmäistä merkkiä ja käännetty tulos |
| `POST` | `/echo` | Pyyntöruumiin merkkijono palautetaan ennallaan (muut kuin POST-pyyntö palauttavat `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit kutsuu JSPI:n kautta ylävirran `UPSTREAM.fetch`-funktiota |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit kutsuu JSPI:n kautta `cloudflare:sockets`-moduulia |
| Muut | Muut polut | Palautetaan `404` `{ error: "not_found" }` |

#### Automaattinen testaus ja julkaisu

`./test.js` suorittaa peräkkäin kolme tarkistusvaihetta: se rakentaa projektin ja varmistaa koonpienenemisen, tarkistaa staattisesti viisi `wasm:js-string`-exportia sekä `wasm:js/string-constants`-vakiot ja käynnistää `workerd`-prosessin sekä paikallisen TCP-echo-palvelun suorittaakseen kaikki `lib/cases.js`-tiedoston HTTP-, JSPI- ja TCP-testitapaukset.

Tuotantoympäristöön julkaisun suorittavat `./dist.js` ja `lib/cloudflare.js` suoraan Cloudflare Workersin REST API v4:n kautta, joten `wrangler`-työkalua ei tarvitse asentaa. Ennen julkaisua `CF_ID` ja `CF_TOKEN` on määriteltävä tiedostossa `~/.config/token/cf.js` (tai `CF_CONFIG`-ympäristömuuttujalla määritetyssä polussa):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API-tunnus, jolla on Workers-muokkausoikeudet";
```

Kun `./dist.js` on suoritettu, skripti kääntää ja optimoi uudelleen `.wasm`-tiedoston, lataa `mooncf-upstream`- ja `mooncf-app`-paketit ja sitoo niihin `UPSTREAM`-asetuksen, ottaa käyttöön molempien `workers.dev`-alidomeenit ja suorittaa sitten verkkoversioiden `onlineCases`-validoinnin.

#### Yleiset komennot

| Komento | Kuvaus |
| --- | --- |
| `bun install` | Asentaa riippuvuudet (mukaan lukien `workerd`) |
| `./build.js` | Rakentaa, optimoi ja tulostaa `.wasm`- ja Brotli-koot |
| `./test.js` | Suorittaa rakennuksen, staattiset importit ja paikalliset integraatiotestit |
| `./dev.js` | Käynnistää paikallisen `workerd`-palvelun (`127.0.0.1:8787`) ja TCP echo -palvelun (`127.0.0.1:19999`) |
| `./dist.js` | Julkaisee Cloudflareen ja suorittaa verkkotason validoinnin |
| `CF_TEST_TCP=1 ./dist.js` | Julkaisee ja suorittaa pakotetun verkkotason TCP-validoinnin |

## 5. Seuraavat vaiheet

Tässä projektissa on jo varmistettu `wasm-gc`:n, JS String Builtinsin, JSPI:n ja `cloudflare:sockets`:n yhteentoimivuus. Jatkossin tätä pohjaa laajennetaan itsenäisiksi PostgreSQL- ja Redis-asiakaskirjastoiksi:

1. **Bittivirta siirto-kerros (`mooncf/socket`)**: Muutetaan nykyinen kertaluonteinen tekstipyyntö pitkäyhteyden binääribittivirran (`Bytes` / `Uint8Array`) luku-/kirjoitusväyläksi, joka tukee `secureTransport: "off" | "on" | "starttls"`-asetuksen, `socket.startTls()`-päivityksen ja aikakatkaisun.
2. **Redis-asiakas (`mooncf/redis`)**: Toteutetaan puhtaalla MoonBitillä RESP2- ja RESP3-suoratoiston purku ja koodaus, joka tukee `AUTH` / `HELLO`-komentoja, yleisiä KV/Hash/List/ZSet-komentoja, Pipelinea sekä `MULTI` / `EXEC`-komentoa.
3. **PostgreSQL-asiakas (`mooncf/pg`)**: Toteutetaan puhtaalla MoonBitillä Wire Protocol v3, mukaan lukien `SSLRequest`, `StartupMessage`, Cleartext / MD5 / SCRAM-SHA-256 -tunnistautuminen, Simple/Extended Query -parametroidut kyselyt, transaktiot ja yleisten tyyppien dekoodaus.

## 6. Lähteet

- [MoonBitin virallinen blogi: JS String Builtins -tuen kuvaus](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBitin virallinen dokumentaatio](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC -ehdotuksen arkisto](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins -ehdotus](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) -ehdotus](https://github.com/WebAssembly/js-promise-integration)
- [V8:n virallinen blogi: WebAssembly JSPI API:n käyttöönotto](https://v8.dev/blog/jspi)
- [Cloudflare workerd -avoinlähdekoodivarasto](https://github.com/cloudflare/workerd)
- [Cloudflare Workers -dokumentaatio: TCP-socketit (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers -dokumentaatio: Yhteensopivuusliput](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf:n verkkodemon osoite](https://mooncf-app.5kk.workers.dev/)
