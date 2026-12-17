# mooncf

MoonBit `wasm-gc`-ഉം സ്വതന്ത്ര `workerd`-ഉം ഉപയോഗിച്ചുള്ള ഏറ്റവും ചെറിയ പ്രായോഗിക പ്രോജക്റ്റ്. നിലവിൽ HTTP റൂട്ടിങ്, JS String Builtins സീറോ-കോപ്പി സ്ട്രിങ്ങുകൾ, JSPI അസിങ്ക്രോണസ് `fetch`, `cloudflare:sockets` TCP കണക്ഷൻ എന്നിവ വിജയകരമായി നടപ്പിലാക്കിയിട്ടുണ്ട്. ഒപ്റ്റിമൈസ് ചെയ്ത ശേഷം `.wasm` വലുപ്പം 4.0 KB (Brotli കംപ്രഷനിൽ 1.8 KB).

ഈ അടിസ്ഥാനത്തിൽ, പ്രോജക്റ്റിന്റെ അടുത്ത ഘട്ടത്തിൽ Cloudflare `connect()` അടിസ്ഥാനമാക്കി MoonBit `wasm-gc`-ന് ഉപയോഗിക്കാൻ PostgreSQL (Wire Protocol v3), Redis (RESP2 / RESP3) നേറ്റീവ് കണക്ഷൻ ലൈബ്രറികൾ പാക്കേജ് ചെയ്യും.

## ഒന്ന്, പശ്ചാത്തലം

Cloudflare Workers-ഉം അതിന്റെ ഓപ്പൺ സോഴ്‌സ് റൺടൈമായ `workerd`-ഉം V8 Isolates-ലാണ് പ്രവർത്തിക്കുന്നത്; സ്ക്രിപ്റ്റ് പാക്കേജിന്റെ വലുപ്പത്തിനും കോൾഡ് സ്റ്റാർട്ട് സമയത്തിനും കർശനമായ പരിധികളുണ്ട്. ഇത്തരമൊരു പരിസ്ഥിതിയിൽ JavaScript അല്ലാത്ത ഭാഷകൾ ഉൾപ്പെടുത്തുന്നതിൽ മുമ്പ് പ്രധാനമായും മൂന്ന് പ്രശ്നങ്ങളാണ് തടസ്സമായിരുന്നത്:

- **റൺടൈം വലുപ്പം**: ഗാർബേജ് കളക്ഷൻ ഉള്ള ഭാഷകൾ (ഉദാ. Go) സാധാരണയായി റൺടൈമും GC-യും ഒരുമിച്ച് `.wasm`-ലേക്ക് പാക്കേജ് ചെയ്യേണ്ടതുണ്ട്; വലുപ്പം പലപ്പോഴും നിരവധി MB ആകാറുണ്ട്. Rust-ന്റെ വലുപ്പം കുറവാണെങ്കിലും, ബിസിനസ് ലോജിക്കിൽ ഉടമസ്ഥത നിയന്ത്രണവും `wasm-bindgen` ഗ്ലൂ കോഡും കൈകാര്യം ചെയ്യേണ്ടതുണ്ട്.
- **സ്ട്രിങ്ങുകളുടെ എൻകോഡിങ്/ഡീകോഡിങ് ചെലവ്**: പരമ്പരാഗത Wasm-ൽ നേറ്റീവ് സ്ട്രിങ് തരങ്ങളില്ല. JS-ഉം Wasm-ഉം തമ്മിൽ സ്ട്രിങ്ങുകൾ കൈമാറുമ്പോൾ ഓരോ തവണയും ലീനിയർ മെമ്മറിയിൽ UTF-8 / UTF-16 പരിവർത്തനവും മെമ്മറി കോപ്പിയുമുണ്ടാകും.
- **അസിങ്ക്രോണസ് I/O അഡാപ്റ്റേഷൻ**: എഡ്ജ് ലോജിക്കിൽ `fetch`-ഉം നെറ്റ്‌വർക്ക് കണക്ഷനുകളും വൻതോതിൽ ആശ്രയിക്കുന്നു. പരമ്പരാഗത സിങ്ക്രോണസ് Wasm-ന് JS `Promise`-കളെ നേരിട്ട് കാത്തിരിക്കാനാവില്ല; Asyncify ഇൻസ്ട്രുമെന്റേഷൻ ഉപയോഗിച്ചാൽ പ്രൊഡക്റ്റിന്റെ വലുപ്പം കൂടും.

MoonBit മൂന്ന് WebAssembly സവിശേഷതകളും ഒരുമിച്ച് ഉപയോഗിച്ച് ഈ മൂന്ന് തരത്തിലുള്ള പ്രശ്നങ്ങളും പരിഹരിക്കുന്നു:

- **WasmGC**: ഒബ്ജക്റ്റ് ലേഔട്ടും ഗാർബേജ് കളക്ഷനും ഹോസ്റ്റ് V8 എഞ്ചിന്റെ ചുമതലയാക്കുന്നതിനാൽ `.wasm`-ൽ റൺടൈം പാക്കേജ് ചെയ്യേണ്ടതില്ല.
- **JS String Builtins**: `wasm:js-string` ഉം `wasm:js/string-constants` ഉം ഉപയോഗിച്ച് MoonBit `String` നേരിട്ട് V8-ലെ JS സ്ട്രിങ്ങ് ഒബ്ജക്റ്റുകളുമായി ചേർക്കുന്നു; ഇതിലൂടെ പാരാമീറ്ററുകളും റിട്ടേൺ മൂല്യങ്ങളും സീറോ-കോപ്പിയായി കൈമാറാം.
- **JSPI (JavaScript Promise Integration)**: `WebAssembly.Suspending` ഉം `WebAssembly.promising` ഉം ഉപയോഗിച്ച് V8, Wasm കോൾ സ്റ്റാക്ക് സസ്പെൻഡ് ചെയ്യുകയും പുനരാരംഭിക്കുകയും ചെയ്യുന്നു. അതിനാൽ MoonBit-ന് സാധാരണ സിങ്ക്രോണസ് രീതിയിൽ ഹോസ്റ്റിന്റെ അസിങ്ക്രോണസ് API-കൾ വിളിക്കാനാകും.

ആദ്യകാല `workerd` സ്റ്റാറ്റിക് `.wasm` മോഡ്യൂളുകൾ ലോഡ് ചെയ്യുമ്പോൾ JS String Builtins-ന് ആവശ്യമായ കമ്പൈൽ ഓപ്ഷനുകൾ കൈമാറിയിരുന്നില്ല; അതിനാൽ `wasm:js-string` ഉൾപ്പെടുന്ന മോഡ്യൂളുകൾ ഇൻസ്റ്റൻസിയേറ്റ് ചെയ്യാൻ പരാജയപ്പെട്ടു. പുതിയ `workerd` പതിപ്പിൽ (ഈ ലേഖനത്തിൽ പരിശോധിച്ചത് `workerd@1.20261216.1` / V8 `16.0.141.12`) `wasm_esm_integration_builtins` കോംപാറ്റിബിലിറ്റി ഫ്ലാഗ് ചേർത്തതോടൊപ്പം JSPI-യും നേറ്റീവായി ലഭ്യമാക്കിയിട്ടുണ്ട്; ഇതോടെ ഈ സംയോജനം ലോക്കലായും ഓൺലൈനായും പൂർണമായി പ്രവർത്തിക്കുന്നു.

## രണ്ട്, ലക്ഷ്യങ്ങൾ

1. വേർതിരിച്ച് പുനഃഉപയോഗിക്കാവുന്ന MoonBit `wasm-gc` + `workerd` ഏറ്റവും ചെറിയ പ്രോജക്റ്റ് ടെംപ്ലേറ്റ് നൽകുക.
2. ASCII, ചൈനീസ്, Emoji പ്രോക്സി കോഡ് പെയർകൾ എന്നിവയിൽ `JS String Builtins` സീറോ-കോപ്പി ഇന്റർഓപ്പറബിലിറ്റി നേടുന്നുവെന്ന് സ്ഥിരീകരിക്കുക.
3. JSPI ബ്രിഡ്ജ് ഉപയോഗിച്ച് അസിങ്ക്രോണസ് `fetch`-ഉം `cloudflare:sockets` ഔട്ട്‌ബൗണ്ട് TCP കണക്ഷനുകളും ബന്ധിപ്പിക്കുന്നുവെന്ന് സ്ഥിരീകരിക്കുക.
4. `moon-wasm-opt` വലുപ്പ കുറയ്ക്കൽ പാരാമീറ്ററുകളും ലോക്കൽ ഓട്ടോമേറ്റഡ് ടെസ്റ്റുകളും Cloudflare API പബ്ലിഷിങ് സ്ക്രിപ്റ്റുകളും നൽകി, തുടർന്ന് PostgreSQL / Redis കണക്ഷൻ ലൈബ്രറികൾ പാക്കേജ് ചെയ്യുന്നതിനുള്ള അടിത്തറ ഒരുക്കുക.

## മൂന്ന്, ഘടനയും ടൂൾചെയിനും

### വിളിക്കൽ ബന്ധങ്ങൾ

```mermaid
flowchart TD
    Client["HTTP Client (curl / ബ്രൗസർ)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP റൂട്ടിങ്"]
        WasmJS["src/worker/wasm.js — JSPI പാക്കേജിങ് (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"എക്സ്പോർട്ട് ചെയ്ത ഫങ്ഷൻ വിളിക്കുന്നു"| WasmJS
        WasmJS <-->|"സീറോ-കോപ്പി String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI സസ്പെൻഡ്/പുനരാരംഭം)"| Upstream
        Wasm -.->|"env.tcp (JSPI സസ്പെൻഡ്/പുനരാരംഭം)"| TcpJS
    end

    TcpJS -->|"connect() ഔട്ട്‌ബൗണ്ട് TCP"| TcpSrv["TCP സർവീസ് (127.0.0.1:19999 / പബ്ലിക് നെറ്റ്‌വർക്ക്)"]
```

`index.js` ആവശ്യങ്ങൾ സ്വീകരിച്ച് റൂട്ടുകൾക്കായി വിതരണം ചെയ്യുന്നു; `wasm.js` `.wasm` ഇൻസ്റ്റൻസിയേറ്റ് ചെയ്യുകയും JSPI ഉപയോഗിച്ച് അസിങ്ക്രോണസ് കഴിവുകൾ ബ്രിഡ്ജ് ചെയ്യുകയും ചെയ്യുന്നു. സ്ട്രിങ് പ്രോസസ്സിങ്ങും ഫലങ്ങൾ കൂട്ടിച്ചേർക്കലും `_build/mooncf.wasm`-ലാണ് നടക്കുന്നത്.

### ഡയറക്ടറി പട്ടിക

**MoonBit സോഴ്‌സ് കോഡ് (`src/`)**

- `src/moon.pkg`: റൂട്ട് പാക്കേജ് കോൺഫിഗറേഷൻ; `foreign_library` തരവും `wasm-gc` ലിങ്ക് ഓപ്ഷനുകളും പ്രഖ്യാപിക്കുന്നു
- `src/app.mbt`: `hello` / `analyze` / `fetch_summary` / `tcp_exchange` എന്നിവ എക്സ്പോർട്ട് ചെയ്യുന്നു
- `src/text/`: `text.mbt` ഉം `moon.pkg` ഉം; സ്ട്രിങ്ങുകൾ കൂട്ടിച്ചേർക്കലും Unicode വിശകലനവും
- `src/fetch/`: `fetch.mbt` ഉം `moon.pkg` ഉം; `env.fetch` ഇമ്പോർട്ട് ചെയ്ത് പ്രതികരണ സാരാംശം തിരികെ നൽകുന്നു
- `src/tcp/`-ൽ `tcp.mbt`-ഉം `moon.pkg`-ഉം, `env.tcp` ഇമ്പോർട്ട് ചെയ്ത് TCP പ്രതികരണ സംഗ്രഹം തിരികെ നൽകുന്നു

**Worker ഹോസ്റ്റ് ലെയർ (`src/worker/`)**

- `src/worker/index.js`: `workerd` എൻട്രിപോയിന്റും HTTP റൂട്ടിങ്ങും
- `src/worker/wasm.js`: wasm ഇൻസ്റ്റാൻസിയേറ്റ് ചെയ്ത്, JSPI ഉപയോഗിച്ച് `fetch` / `tcp` പൊതിഞ്ഞുവെക്കുന്നു
- `src/worker/tcp.js`: `cloudflare:sockets`-ന്റെ `connect()` വായന-എഴുത്ത് നടപടിക്രമം
- `src/worker/upstream.js`: `scheduler.wait()` വൈകിപ്പ് ഉൾപ്പെടുന്ന അപ്‌സ്ട്രീം Worker

**കോൺഫിഗറേഷനുകളും സ്ക്രിപ്റ്റുകളും (റൂട്ട് ഡയറക്ടറിയിലും `lib/`-ലും)**

- `workerd.capnp`: പ്രാദേശിക സ്വതന്ത്ര `workerd` കോൺഫിഗറേഷൻ
- `moon.mod`, `package.json`: MoonBit മോഡ്യൂളുകളും Bun ഡിപ്പൻഡൻസികളുടെ പട്ടികകളും
- `build.js` / `lib/build.js`: MoonBit കംപൈൽ ചെയ്യൽ, `moon-wasm-opt` സമ്മർദ്ദീകരണവും Brotli വലുപ്പ കണക്കെടുപ്പും
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`: സ്റ്റാറ്റിക് imports പരിശോധനയും `workerd` ഇന്റഗ്രേഷൻ ടെസ്റ്റുകളും
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`: പ്രാദേശിക `workerd`-ഉം TCP echo സർവീസും ആരംഭിക്കുന്നു
- `dist.js` / `lib/cloudflare.js`: Cloudflare API വഴി Worker അപ്‌ലോഡ് ചെയ്ത് ഓൺലൈൻ സ്ഥിരീകരണം നടത്തുന്നു

### ടൂൾചെയിൻ പതിപ്പുകൾ

| ടൂൾ | പതിപ്പ് |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## നാല്, ഘട്ടംഘട്ടമായി പ്രായോഗികമായി നോക്കാം

### ഘട്ടം 1: ആദ്യം പ്രവർത്തിപ്പിക്കാം

ഡിപ്പൻഡൻസികൾ ഇൻസ്റ്റാൾ ചെയ്ത ശേഷം `./test.js` റൺ ചെയ്ത്, സ്ഥാനിക MoonBit, Bun, `workerd` എന്നിവയെല്ലാം പ്രശ്നമില്ലാതെ സഹകരിക്കുന്നുണ്ടെന്ന് ഉറപ്പുവരുത്തുക:

```sh
bun install
./test.js
```

ടെസ്റ്റ് വിജയിച്ചാൽ താഴെപ്പറയുന്നതുപോലെ ഔട്പുട്ട്:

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

ഓരോ റൂട്ടിലേക്കും കൈകൊണ്ട് അഭ്യർത്ഥനകൾ അയയ്ക്കണമെങ്കിൽ, പ്രാദേശിക സർവീസ് ആരംഭിക്കാൻ `./dev.js` റൺ ചെയ്യാം. ഈ സ്ക്രിപ്റ്റ് `127.0.0.1:8787` (HTTP), `127.0.0.1:19999` (TCP echo) എന്നിവയിൽ ഒരേസമയം ലിസൺ ചെയ്യും:

```sh
./dev.js
```

തുടർന്ന് `curl` ഉപയോഗിച്ച് ഇന്റർഫേസുകൾ പരിശോധിക്കാം:

```sh
# റൺടൈം, എക്സ്പോർട്ട് ചെയ്ത ഫംഗ്ഷനുകളും JSPI പിന്തുണയുടെ സ്ഥിതിയും
curl http://127.0.0.1:8787/

# ചൈനീസ് പാരാമീറ്റർ നൽകി അഭിവാദ്യ സ്ട്രിങ് തിരികെ നേടുക
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# ASCII, ചൈനീസ്, Emoji എന്നിവ കലർത്തിയ സ്ട്രിങ് വിശകലനം
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# POST വഴി മൂലകളുള്ള ടെക്സ്റ്റ് അയച്ചു തിരികെ നേടുക
curl -X POST --data-binary 'line1
ഹലോ 👋' http://127.0.0.1:8787/echo

# JSPI വഴി അസിങ്ക്രണസായി അപ്‌സ്ട്രീം വൈകിപ്പ് ഇന്റർഫേസിലേക്ക് അഭ്യർത്ഥിക്കുക
curl 'http://127.0.0.1:8787/fetch'

# JSPI-യും connect()-ഉം ഉപയോഗിച്ച് പ്രാദേശിക 19999 പോർട്ടിലെ TCP echo സർവീസിലേക്ക് അഭ്യർത്ഥിക്കുക
curl 'http://127.0.0.1:8787/tcp'

# TCP വഴി example.com:80-ലേക്ക് ഒറിജിനൽ HTTP/1.0 അഭ്യർത്ഥന അയയ്ക്കുക
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

റിപ്പോസിറ്ററിക്കോഡും <https://mooncf-app.5kk.workers.dev/>-ലും ഡിപ്ലോയ് ചെയ്തിട്ടുണ്ട്. മുകളിലെ കമാൻഡുകളിലെ `http://127.0.0.1:8787` ഓൺലൈൻ വിലാസത്താൽ മാറ്റിയാൽ നേരിട്ട് ആക്സസ് ചെയ്യാം (ഓൺലൈൻ TCP നിയന്ത്രണങ്ങൾക്കായി ഘട്ടം 4 കാണുക).

### ഘട്ടം 2: സ്ട്രിങ് സീറോ-കോപ്പി (JS String Builtins)

JS String Builtins ഇല്ലാത്തപ്പോൾ, JS-ഉം Wasm-ഉം തമ്മിൽ സ്ട്രിങ്ങുകൾ കൈമാറാൻ ലീനിയർ മെമ്മറിയുടെ വഴി എൻകോഡിങ് പരിവർത്തനവും പകർപ്പും ആവശ്യമാണ്. ഈ സവിശേഷത പ്രവർത്തനക്ഷമമാക്കിയാൽ, MoonBit-ന്റെ `String` നേരിട്ട് V8-ന്റെ നേറ്റീവ് JS സ്ട്രിങ് റഫറൻസുമായി യോജിക്കും; ഫംഗ്ഷൻ പാരാമീറ്റർ നൽകലും തിരികെ നൽകലും സ്ട്രിങ് കോൺകറ്റനേഷനും ലീനിയർ മെമ്മറി കോപ്പി ചെയ്യാതെ നടക്കും.

റൂട്ട് പാക്കേജിന്റെ കോൺഫിഗറേഷൻ ഫയലായ `src/moon.pkg` ഇപ്രകാരമാണ്:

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

`foreign_library` എന്നത് റൂട്ട് പാക്കേജിനെ ഹോസ്റ്റിന് വിളിക്കാൻ പാകത്തിലുള്ള ലൈബ്രറി മോഡ്യൂളായി കംപൈൽ ചെയ്യുന്നതിനെ സൂചിപ്പിക്കുന്നു. ഉപപാക്കേജുകളായ `src/text/moon.pkg`, `src/fetch/moon.pkg`, `src/tcp/moon.pkg` എന്നിവ `pkgtype(kind: "library")` ആയി പ്രഖ്യാപിച്ച്, ഒരേ `wasm-gc` ലിങ്കിംഗ് ഓപ്ഷനുകളും കോൺഫിഗർ ചെയ്തിട്ടുണ്ട്.

`src/app.mbt` `#export_name(...)` ഉപയോഗിച്ച് എൻട്രി ഫംഗ്ഷൻ എക്സ്പോർട്ട് ചെയ്യുന്നു; `src/text/text.mbt` സ്റ്റാൻഡേർഡ് സ്ട്രിങ് മെത്തഡുകൾ നേരിട്ട് ഉപയോഗിക്കുന്നു:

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

`"Hello 世界 👋"` നൽകിയാൽ, `/analyze` `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH` എന്ന് തിരികെ നൽകും. Emoji `👋` 2 UTF-16 കോഡ് യൂണിറ്റുകൾ എടുക്കുന്നതിനാൽ `length()` `11` ആണ്; Unicode കോഡ് പോയിന്റുകൾ അടിസ്ഥാനമാക്കി ഘണിക്കുന്ന `char_length()` `10` ആണ്; `rev()` പ്രോക്സി ജോഡികൾ തകർക്കുകയുമില്ല.

ഹോസ്റ്റ് വശത്ത് `workerd.capnp`-ൽ കോംപാറ്റിബിലിറ്റി ഫ്ലാഗ് തീർച്ചയായും ഓണാക്കണം:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

ഈ ഫ്ലാഗ് ഇല്ലെങ്കിൽ, `workerd` `wasm:js-string`-നെ സാധാരണ import ആയി തിരയുകയും ഇൻസ്റ്റാൻസിയേഷൻ പരാജയപ്പെടുകയും ചെയ്യും.

`lib/wasm.js` ഉപയോഗിച്ച് `_build/mooncf.wasm` പാഴ്സ് ചെയ്താൽ എല്ലാ സ്റ്റാറ്റിക് imports-ഉം കാണാം:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 സ്ട്രിങ് കോൺസ്റ്റന്റ് ഗ്ലോബലുകൾ
```

`workerd` റൺടൈമിൽ `GET /` ആക്സസ് ചെയ്താൽ, `WebAssembly.Module.imports()` `env` മാത്രമേ തിരികെ നൽകൂ; കാരണം builtins-ഉം സ്ട്രിങ് കോൺസ്റ്റന്റുകളും embedder നേരിട്ട് നൽകിയിട്ടുണ്ട്.

### ഘട്ടം 3: അസിങ്ക്രണസ് `fetch` (JSPI)

`moonbitlang/core/async`-ൽ ഇപ്പോൾ `wasm-gc` ഇവന്റ് ലൂപ്പ് നടപടിക്രമം ഇല്ലാത്തതിനാൽ, നേരിട്ട് `@async.sleep` വിളിച്ചാൽ `sleep() is unimplemented on WASM backend` എന്ന് പിശക് വരും. ഈ പ്രോജക്റ്റ് അസിങ്ക്രണസ് I/O-യുമായി ബന്ധിക്കാൻ JSPI ഉപയോഗിക്കുന്നു: MoonBit വശത്ത് സിങ്ക്രണസ് ഫംഗ്ഷൻ രീതി തുടരുമ്പോൾ, കാത്തിരിക്കുന്ന സമയത്ത് V8 Wasm കോൾ സ്റ്റാക്ക് സസ്പെൻഡ് ചെയ്ത് പുനഃരംഭിക്കും.

ആദ്യം `src/fetch/fetch.mbt`-ൽ സിങ്ക്രണൈസ് സിഗ്നേച്ചർ അനുസരിച്ച് ഹോസ്റ്റ് ഇംപോർട്ട് ഫംഗ്‌ഷൻ `env.fetch` പ്രഖ്യാപിക്കുക:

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

അതിനുശേഷം `src/worker/wasm.js`-ൽ JSPI റാപ്പിംഗ് ഇരുവശങ്ങളിലും ഏർപ്പെടുത്തുക: അസിങ്ക് ഇംപോർട്ടുകൾ `WebAssembly.Suspending` ഉപയോഗിച്ച് റാപ് ചെയ്യുക, അസിങ്ക് എൻട്രി പോയിന്റുകൾ `WebAssembly.promising` ഉപയോഗിച്ച് `Promise` തിരികെ നൽകുന്ന ഫംഗ്‌ഷനുകളായി എക്സ്പോർട്ട് ചെയ്യുക:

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

സസ്പെൻഡ്-പുനഃസജീവീകരണ പ്രക്രിയ പരിശോധിക്കാൻ, `src/worker/upstream.js` യഥാർത്ഥ അസിങ്ക് ദാലേയം സൃഷ്ടിക്കാൻ `await scheduler.wait(ms)` ഉപയോഗിക്കുന്നു:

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

`/fetch?path=/delay?ms=300&text=...` അഭ്യർത്ഥന വരുമ്പോൾ, V8 `fetchSummary` വഴി Wasm-ലേക്ക് പ്രവേശിച്ച് `host_fetch` വിളിക്കുന്നു; `Suspending` ഇംപോർട്ടിൽ എത്തുമ്പോൾ നിലവിലെ സ്റ്റാക്ക് ഫ്രെയിം സസ്പെൻഡ് ചെയ്യപ്പെടുന്നു; `upstream.js` ഉത്തരം തിരികെ വരുമ്പോൾ V8 സ്റ്റാക്ക് ഫ്രെയിം പുനഃസജീവമാക്കി `summarize` തുടർന്ന് `Promise` അന്തിമമായി പൂരിപ്പിക്കുന്നു.

### ഘട്ടം 4: നേറ്റീവ് TCP (`cloudflare:sockets`)

ഔട്ട്ബൗണ്ട് TCP ഇതേ JSPI മെക്കാനിസം തന്നെ പുനഃഉപയോഗിക്കുന്നു. `src/tcp/tcp.mbt`-ൽ `host_tcp` ഇംപോർട്ട് പ്രഖ്യാപിക്കുന്നു, ആദ്യ 64 അക്ഷരങ്ങൾ തിരിച്ചെടുത്ത് സംഗ്രഹം നൽകുന്നു:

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

`src/worker/tcp.js` ക്ലൗഡ്ഫ്ലെയർ വർക്കേഴ്സിന്റെ `connect()` വിളിച്ച് കണക്ഷൻ സ്ഥാപിക്കുകയും സ്ട്രീം ഡാറ്റ റീഡ്/റൈറ്റ് ചെയ്യുകയും ചെയ്യുന്നു; ഒരു റീഡിൽ പരമാവധി `MAX_BYTES = 65536`, സമാപ്തിയിൽ `finally`-ൽ സോക്കറ്റ് അടയ്ക്കുന്നു:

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

`src/worker/wasm.js`-ൽ `tcpExchange`-ക്ക് `try/catch` ചേർത്തിട്ടുണ്ട്; കണക്ഷൻ വിലക്കുലേശം സംഭവിച്ചാൽ MoonBit-ലേക്ക് `"TCP_ERROR: <ബാധ്യത വിവരണം>"` തിരിച്ച നൽകുന്നു.

ലോക്കൽ എക്സ്രക്ഷൻക്ക് `workerd`-ക്ക് ലോക്കൽ ലൂപ്പ്ബാക്കും നെറ്റ്വർക്കും ആക്സസ് ചെയ്യാൻ അനുവദിക്കണം. `workerd.capnp`-ൽ `internet` സേവൻ കോൺഫിഗർ ചെയ്തിട്ടുണ്ട്:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

കൂടെയുള്ള `lib/tcp-server.js` `127.0.0.1:19999`-ൽ ലിസ്റ്റൻ ചെയ്യുന്നു; ഡാറ്റ ലഭിക്കുമ്പോൾ `"echo:" + payload` തിരിച്ച നൽകി കണക്ഷൻ അടയ്ക്കുന്നു. ലോക്കൽ സ്വതന്ത്ര `workerd`-ൽ `/tcp` ടെസ്റ്റുകൾ എല്ലാം വിജയിച്ചു; നിലവിലെ ടെസ്റ്റ് അക്കൗണ്ട് ക്ലൗഡ്ഫ്ലെയർ ലൈവ് എൻവയറൺമെന്റിൽ `connect()` എക്സർട്ട് ചെയ്യുമ്പോൾ `TCP_ERROR: proxy request failed` നൽകുന്നു, അതിനാൽ `./dist.js` ഡെഫോൾട്ടായി ലൈവ് TCP വാലിഡേഷൻ തുറന്നിടുന്നു, `CF_TEST_TCP=1 ./dist.js` ഉപയോഗിച്ച് ബലിഗ്തമായി നടത്താം.

### ഘട്ടം 5: വലിപ്പം കുറയ്ക്കൽ (`moon-wasm-opt`)

`lib/build.js` `release` കംപൈലേഷന് ശേഷം MoonBit ടൂൾചെയിനിനൊപ്പം ലഭ്യമായ `moon-wasm-opt` (Binaryen 125) വിളിച്ച് രണ്ടാംഘട്ട ഒപ്റ്റിമൈസേഷൻ നടത്തുന്നു:

| ഘട്ടം | വലിപ്പം |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (2.2 KB കുറവ്, 35.9% ന്യൂനത) |
| Brotli കംപ്രഷൻ ശേഷം | `1.8 KB` |

ഉപയോഗിച്ച കമ്മാൻഡ് ഇതാണ്:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

പാരാമിറ്റർ പേരികൾ മൂന്ന് ഗ്രൂപ്പുകളായി തിരിക്കാം:

- `--enable-gc --enable-reference-types --enable-multivalue`: WasmGC, റഫറൻസ് ടൈപ്പുകൾ, മൾട്ടിവ്യൂ സപ്പോർട്ട് സജീവമാക്കുന്നു.
- `-O4 --conge`: ഏറ്റവും ഉയർന്ന ഒപ്റ്റിമൈസേഷൻ ലെവൽ, വലിപ്പം മാറ്റം വരെയ്തുപോലെ ഇടറേഷൻ.
- `--strip-debug --strip-producers --strip-target-features`: ഡിബഗ് ഇൻഫോർമേഷൻ എന്ന് നോൺ-റൺടൈം മെറ്റാഡാറ്റ സെക്ഷനുകൾ നീക്കം ചെയ്യുന്നു.

രണ്ട് തരം പാസ്സുകൾ സജീവമാക്കാൻ പറ്റില്ല: `--gto` / `--remove-unused-types` / `--type-merging` എന്നിവ `--closed-world` അനുമാനം ആവശ്യമാണ്, ഹോസ്റ്റ് `imports` ഉള്ള ലൈബ്രി മോഡ്യൂളുകൾ തകരാറിലാക്കും; `--minify-imports` ഇംപോർട്ട് നാമങ്ങൾ മാറ്റി എഴുതുന്നു, `workerd`-ന്റെ മോഡ്യൂൾ ഉം ബിൽട്ടിൻ ബൈൻഡിംഗ് കൺവെൻഷനുകൾ തകരാറിലാക്കും.

### ഘട്ടം 6: റൗട്ടിംഗ്, ടെസ്റ്റിംഗ്, പ്രൊഡക്ഷൻ

#### HTTP റൗട്ടുകൾ

| മെത്ത് | പാത്ത് | വിവരണം |
| --- | --- | --- |
| `GET` | `/` | റൺടൈം, wasm എക്സ്പോർട്ടുകൾ, JSPI സപ്പോർട്ട് വിവരങ്ങൾ |
| `GET` | `/hello?name=World` | സ്റ്റ്രിംഗ് MoonBit-ലേക്ക് കൈമാറ്റം ചെയ്ത് ഗ്രീറ്റിംഗ് ചേർത്ത് തിരിച്ച നൽകുന്നു |
| `GET` | `/analyze?text=Hello%20世界%20👋` | UTF-16 നീളം, കോഡ് പോയന്റ് എണ്ണം, ആദ്യ അക്ഷരം, ആദ്യ 3 അക്ഷരങ്ങൾ, വലിച്ചിച്ചിരിച്ച ഫലം |
| `POST` | `/echo` | അഭ്യർത്ഥന ബോഡി സ്റ്റ്രിംഗ് റൗണ്ട്-ട്രിപ്പ് (പോസ്റ്റ് അല്ലെങ്കിൽ `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit JSPI വഴി അപ്പ്‌സ്റ്റ്രീം `UPSTREAM.fetch` വിളിക്കുന്നു |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit JSPI വഴി `cloudflare:sockets` വിളിക്കുന്നു |
| മറ്റ് | മറ്റുള്ള പാത്റുകൾ | `404` `{ error: "not_found" }` തിരിച്ച നൽകുന്നു |

#### ഓട്ടോമാറ്റിക് ടെസ്റ്റിംഗ് ഉം പ്രൊഡക്ഷൻ

`./test.js` മൂന്ന് പരിശോധന ഘട്ടങ്ങൾ അതിവേഗം പൂർത്തിയാക്കുന്നു: ബിൽഡ് ചെയ്ത് വലിപ്പം കുറവ് പരിശോധിക്കുക, `wasm:js-string`-ന്റെ 5 എക്സ്പോർട്ടുകളും `wasm:js/string-constants` കോൺസ്റ്റന്റുകളും സ്റ്റാട്ടിക് ചെക്ക് ചെയ്യുക, `workerd` ഉം ലോക്കൽ TCP echo സേവവും സജ്ജമാക്കി `lib/cases.js`-ലെ എല്ലാ HTTP/JSPI/TCP കേസുകളും നൽകുക.

ലൈവ് പ്രൊഡക്ഷൻ `./dist.js` ഉം `lib/cloudflare.js` ഉം ക്ലൗഡ്ഫ്ലെയർ വർക്കേഴ്സ് REST API v4 നേരിട്ട് വിളിച്ച് ചെയ്യുന്നു, `wrangler` ഇൻസ്റ്റാൾ ചെയ്യാൻ ആവശ്യമില്ല. പ്രൊഡക്ഷൻ മുൻപ് `~/.config/token/cf.js`-ൽ (അല്ലെങ്കിൽ `CF_CONFIG` വഴി പാത്ത് സൂചിപ്പിച്ച്) `CF_ID` ഉം `CF_TOKEN` ഉം എക്സ്പോർട്ട് ചെയ്യുക:

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "Workers എഡിറ്റ് അനുമതിയുള്ള API Token";
```

`./dist.js` എക്സിക്യൂട്ട് ചെയ്ത ശേഷം, സ്ക്രിപ്റ്റ് `.wasm` വീണ്ടും കമ്പൈൽ ചെയ്ത് ഒപ്റ്റിമൈസ് ചെയ്യുകയും `mooncf-upstream`, `mooncf-app` എന്നിവ അപ്‌ലോഡ് ചെയ്ത് `UPSTREAM`-ലേക്ക് ബൈൻഡ് ചെയ്യുകയും, ഇവ രണ്ടിനും `workers.dev` സബ്‌ഡൊമെയ്നുകൾ സജ്ജീകരിക്കുകയും ചെയ്യും; തുടർന്ന് ഓൺലൈൻ വിലാസങ്ങളിൽ `onlineCases` സ്ഥിരീകരണം നടത്തും.

#### പതിവായി ഉപയോഗിക്കുന്ന കമാൻഡുകൾ

| കമാൻഡ് | വിവരണം |
| --- | --- |
| `bun install` | ഡിപ്പൻഡൻസികൾ ഇൻസ്റ്റാൾ ചെയ്യുക (`workerd` ഉൾപ്പെടെ) |
| `./build.js` | ബിൽഡ് ചെയ്ത് ഒപ്റ്റിമൈസ് ചെയ്ത് `.wasm`-ഉം Brotli വലുപ്പവും പുറത്തെടുക്കുക |
| `./test.js` | ബിൽഡ്, സ്റ്റാറ്റിക് imports, ലോക്കൽ ഇന്റഗ്രേഷൻ ടെസ്റ്റുകൾ എന്നിവ റൺ ചെയ്യുക |
| `./dev.js` | ലോക്കൽ `workerd` (`127.0.0.1:8787`) ഉം TCP echo സർവീസും (`127.0.0.1:19999`) ആരംഭിക്കുക |
| `./dist.js` | Cloudflare-ലേക്ക് പബ്ലിഷ് ചെയ്ത് ഓൺലൈൻ സ്ഥിരീകരണം റൺ ചെയ്യുക |
| `CF_TEST_TCP=1 ./dist.js` | പബ്ലിഷ് ചെയ്ത് ഓൺലൈൻ TCP സ്ഥിരീകരണം നിർബന്ധമായി റൺ ചെയ്യുക |

## അഞ്ച്, അടുത്ത ഘട്ട പദ്ധതികൾ

നിലവിലെ പ്രോജക്റ്റിൽ `wasm-gc`, JS String Builtins, JSPI, `cloudflare:sockets` എന്നിവയുടെ സഹകരണ രീതികൾ സ്ഥിരീകരിച്ചിട്ടുണ്ട്. ഇതിനെ അടിസ്ഥാനമാക്കി ഇവയുടെ കഴിവുകൾ സ്വതന്ത്ര PostgreSQL, Redis ക്ലയന്റ് ലൈബ്രറികളായി വികസിപ്പിക്കാനാണ് പദ്ധതി:

1. **ബൈറ്റ്‌സ്ട്രീം ട്രാൻസ്ഫർ ലെയർ (`mooncf/socket`)**: നിലവിലെ ഏക തവണയുള്ള ടെക്സ്റ്റ് റിക്വസ്റ്റിനെ ദീർഘകാല കണക്ഷനിലുള്ള ബൈനറി ബൈറ്റ്‌സ്ട്രീം (`Bytes` / `Uint8Array`) വായന-എഴുത്ത് ബ്രിഡ്ജായി പരിവർത്തനം ചെയ്യുക; `secureTransport: "off" | "on" | "starttls"`, `socket.startTls()` അപ്‌ഗ്രേഡ്, ടൈംഔട്ട് കൈകാര്യം എന്നിവ പിന്തുണയ്ക്കുക.
2. **Redis ക്ലയന്റ് (`mooncf/redis`)**: ശുദ്ധ MoonBit ഉപയോഗിച്ച് RESP2 / RESP3 സ്ട്രീം പാർസിങ്ങും എൻകോഡിങ്ങും നടപ്പിലാക്കുക; `AUTH` / `HELLO`, പതിവായ KV/Hash/List/ZSet കമാൻഡുകൾ, Pipeline, `MULTI` / `EXEC` എന്നിവ പിന്തുണയ്ക്കുക.
3. **PostgreSQL ക്ലയന്റ് (`mooncf/pg`)**: ശുദ്ധ MoonBit ഉപയോഗിച്ച് Wire Protocol v3 നടപ്പിലാക്കുക; `SSLRequest`, `StartupMessage`, Cleartext / MD5 / SCRAM-SHA-256 അംഗീകാരം, Simple/Extended Query പാരാമീറ്ററൈസ്ഡ് ക്വറികൾ, ട്രാൻസാക്ഷനുകൾ, പതിവായ ടൈപ്പുകളുടെ ഡീകോഡിങ് എന്നിവ ഉൾപ്പെടും.

## ആറ്, അവലംബങ്ങൾ

- [MoonBit ഔദ്യോഗിക ബ്ലോഗ്: JS String Builtins പിന്തുണയെക്കുറിച്ചുള്ള വിവരണം](https://www.moonbitlang.com/blog/js-string-builtins)
- [MoonBit ഔദ്യോഗിക രേഖകൾ](https://docs.moonbitlang.com/en/latest/index.html)
- [WebAssembly GC പ്രൊപ്പോസൽ റിപ്പോസിറ്ററി](https://github.com/WebAssembly/gc)
- [WebAssembly JS String Builtins പ്രൊപ്പോസൽ](https://github.com/WebAssembly/js-string-builtins)
- [WebAssembly JavaScript Promise Integration (JSPI) പ്രൊപ്പോസൽ](https://github.com/WebAssembly/js-promise-integration)
- [V8 ഔദ്യോഗിക ബ്ലോഗ്: WebAssembly JSPI API പരിചയപ്പെടുത്തുന്നു](https://v8.dev/blog/jspi)
- [Cloudflare workerd ഓപ്പൺ സോഴ്‌സ് റിപ്പോസിറ്ററി](https://github.com/cloudflare/workerd)
- [Cloudflare Workers രേഖകൾ: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Cloudflare Workers രേഖകൾ: Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [mooncf ഓൺലൈൻ ഡെമോ വിലാസം](https://mooncf-app.5kk.workers.dev/)
