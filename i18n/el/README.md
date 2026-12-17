# mooncf

Ελάχιστο πρακτικό έργο MoonBit `wasm-gc` με αυτόνομο `workerd`. Έχουν ενεργοποιηθεί HTTP διαδρομές, μηδενικής αντιγραφής JS String Builtins, ασύγχρονο `fetch` μέσω JSPI και TCP συνδέσεις `cloudflare:sockets`, μετά βελτιστοποίηση το μέγεθος του `.wasm` είναι 4.0 KB (1.8 KB μετά συμπίεση Brotli).

Με βάση αυτόν τον πυρήνα, το επόμενο βήμα του έργου είναι η δημιουργία native βιβλιοθηκών συνδέσεων PostgreSQL (Wire Protocol v3) και Redis (RESP2 / RESP3) για το MoonBit `wasm-gc`, με χρήση του `connect()` του Cloudflare.

## Α. Πλαίσιο

Οι Cloudflare Workers και η ανοιχτή runtime `workerd` τρέχουν σε V8 Isolates, με αυστηρά όρια στο μέγεθος πακέκου σεναρίου και στον χρόνο ψυχρής εκκίνησης. Η εισαγωγή μη-JavaScript γλωσσών σε τέτοιο περιβάλλον περιοριζόταν στο παρελθόν κυρίως σε τρία θέματα:

- **Μέγεθος runtime**: Γλώσσες με αποκομιδή απορριμμάτων (π.χ. Go) συνήθως πρέπει να ενσωματώνουν runtime και GC στο `.wasm`, με μέγεθος που συχνά φτάνει σε πολλά MB· το Rust είναι μικρότερο, αλλά η επιχειρησιακή λογική απαιτεί διαχείριση ιδιοκτησίας και «κόλλα» `wasm-bindgen`.
- **Έξοδος κωδικοποίησης/αποκωδικοποίησης αλφαριθμητικών**: Το παραδοσιακό Wasm δεν διαθέτει ενσωματωμένο τύπο αλφαριθμητικού, κάθε μεταφορά αλφαριθμητικού μεταξύ JS και Wasm απαιτεί μετατροπή UTF-8 / UTF-16 και αντιγραφή μνήμης στη γραμμική μνήμη.
- **Προσάρμοση ασύγχρονου I/O**: Η λογική στην άκρη εξαρτάται έντονα από `fetch` και δικτυακές συνδέσεις, το παραδοσιακό συγχρονισμένο Wasm δεν μπορεί να περιμένει άμεσα σε JS `Promise`, ενώ η χρήση διαπύκνωσης Asyncify αυξάνει το μέγεθος του τελικού προϊόντος.

Το MoonBit και τρεις χαρακτηριστικές του WebAssembly λύουν ταυτόχρονα και τα τρία αυτά θέματα:

- **WasmGC**: Η διάταξη αντικειμένων και η αποκομιδή απορριμμάτων αναλαμβάνονται απευθείας από τον υποδοχείη V8, χωρίς ανάγκη ενσωμάτωσης runtime στο `.wasm`.
- **JS String Builtins**: Μέσω `wasm:js-string` και `wasm:js/string-constants`, το `String` του MoonBit αντιστοιχίζεται απευθείας σε αντικείμενο αλφαριθμητικού JS εντός του V8, επιτυγχάνοντας μηδενική αντιγραφή σε παραμέτρους και επιστροφές.
- **JSPI (JavaScript Promise Integration)**: Μέσω `WebAssembly.Suspending` και `WebAssembly.promising`, το V8 αναστέλλει και επαναφέρει το σωστό κλήσης Wasm, επιτρέποντας στο MoonBit να καλεί ασύγχρονες API του υποδοχέα με συνηθισμένο συγχρονικό στυλ.

Ο αρχικός `workerd` δεν παρείχε τις απαιτούμενες επιλογές μεταγλώττισης των JS String Builtins κατά τη φόρτωση στατικού `.wasm` module, με αποτέλεσμα η σταθεροποίηση modules με `wasm:js-string` να αποτυγχάνει. Η νέα έκδοση του `workerd` (έκδοση επαλήθευσης: `workerd@1.20261216.1` / V8 `16.0.141.12`) προσθέτει τη σημαία συμβατότητας `wasm_esm_integration_builtins` και παρέχει ενσωματωμένη υποστήριξη JSPI, επιτρέποντας σε αυτόν τον συνδυασμό να τρέχει πλήρως τόσο τοπικά όσο και σε παραγωγή.

## Β. Στόχοι

1. Παροχή αποσπαστού και επαναχρησιμοποιήσιμου ελάχιστου προτύπου έργου MoonBit `wasm-gc` + `workerd`.
2. Επαλήθευση μηδενικής αντιγραφής διακοπής `JS String Builtins` σε ASCII, Κινέζικα και ζεύγη εκπροσώπησης (surrogate pairs) Emoji.
3. Επαλήθευση γέφυρας μέσω JSPI για ασύγχρονο `fetch` και εκπεδόμενες TCP συνδέσεις `cloudflare:sockets`.
4. Παροχή παραμέτρων συμπαγώνου `moon-wasm-opt`, αυτόματων τοπικών δοκιμών και σεναρίων ανάρτησης Cloudflare API, θέτοντας τα θεμέλια για μελλοντική ενοποίηση βιβλιοθηκών συνδέσεων PostgreSQL / Redis.

## Γ. Δομή και εργαλειοσειρά

### Σχέσεις κλήσης

```mermaid
flowchart TD
    Client["HTTP Client (curl / Περιηγητής)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — HTTP διαδρομές"]
        WasmJS["src/worker/wasm.js — JSPI περίβλημα (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4.0 KB)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"κλήση εξαγόμενων συναρτήσεων"| WasmJS
        WasmJS <-->|"μηδενικής αντιγραφής String (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (JSPI αναστολή/επαναφορά)"| Upstream
        Wasm -.->|"env.tcp (JSPI αναστολή/επαναφορά)"| TcpJS
    end

    TcpJS -->|"connect() εκπεδούμενη TCP"| TcpSrv["TCP υπηρεσία (127.0.0.1:19999 / δημόσιο δίκτυο)"]
```

Το `index.js` είναι υπεύθυνο για τη λήψη αιτημάτων και τη διανομή διαδρομών, το `wasm.js` είναι υπεύθυνο για τη σταθεροποίηση του `.wasm` και τη γεφύρωση ασύγχρονων ικανοτήτων μέσω JSPI, η επεξεργασία αλφαριθμητικών και η συναρμολόγηση αποτελεσμάτων εκτελούνται στο `_build/mooncf.wasm`.

### Κατάλογος φακέλων

**Πηγαίος κώδικας MoonBit (`src/`)**

- `src/moon.pkg`: Ρύθμιση ριζικού πακέτου, δήλωση τύπων `foreign_library` και επιλογών συνδεσιμότητας `wasm-gc`
- `src/app.mbt`: Εξαγωγή `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/`: `text.mbt` και `moon.pkg`, συγχώνευση αλφαριθμητικών και ανάλυση Unicode
- `src/fetch/`: `fetch.mbt` και `moon.pkg`, εισαγωγή `env.fetch` και επιστροφή περίληψης απάντησης
- `src/tcp/`：`tcp.mbt` και `moon.pkg`, εισαγωγή του `env.tcp` και επιστροφή σύνοψης απόκρισης TCP

**Επίπεδο κεντρικού υπολογιστή Worker (`src/worker/`)**

- `src/worker/index.js`：σημείο εισόδου του `workerd` και διαδρομές HTTP
- `src/worker/wasm.js`：δημιουργία στιγμιοτύπου wasm και περιτύλιγμα `fetch` / `tcp` με JSPI
- `src/worker/tcp.js`：υλοποίηση ανάγνωσης/εγγραφής μέσω `connect()` του `cloudflare:sockets`
- `src/worker/upstream.js`：Worker ανώτερου επιπέδου με καθυστέρηση `scheduler.wait()`

**Ρυθμίσεις και σενάρια (ριζικός κατάλογος και `lib/`)**

- `workerd.capnp`：τοπική αυτόνομη ρύθμιση `workerd`
- `moon.mod`, `package.json`：κατάλογος μοντέλου MoonBit και εξαρτήσεων Bun
- `build.js` / `lib/build.js`：μεταγλώττιση MoonBit, συμπίεση `moon-wasm-opt` και στατιστικά μεγέθους Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js`：έλεγχος στατικών imports και ολοκληρωτικές δοκιμές `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js`：εκκίνηση τοπικού `workerd` και υπηρεσίας TCP echo
- `dist.js` / `lib/cloudflare.js`：φόρτωση Worker μέσω Cloudflare API και διαδικτυακός έλεγχος

### Εκδόσεις εργαλείων

| Εργαλείο | Έκδοση |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## IV. Βήμα προς βήμα

### Βήμα 1: Ξεκινήστε πρώτα

Μετά την εγκατάσταση των εξαρτήσεων, εκτελέστε το `./test.js` για να βεβαιωθείτε ότι το MoonBit, το Bun και το `workerd` συνεργάζονται κανονικά τοπικά:

```sh
bun install
./test.js
```

Μετά από επιτυχημένες δοκιμές, η έξοδος έχει ως εξής:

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

Αν χρειάζεται να κάνετε χειροκίνητα αιτήματα σε κάθε διαδρομή, εκτελέστε το `./dev.js` για να εκκινήσετε τη τοπική υπηρεσία. Το σενάριο παρακολουθεί ταυτόχρονα τις θύρες `127.0.0.1:8787` (HTTP) και `127.0.0.1:19999` (TCP echo):

```sh
./dev.js
```

Στη συνέχεια, μπορείτε να επαληθεύσετε τις διεπαφές με `curl`:

```sh
# Κατάσταση χρόνου εκτέλεσης, εξαγόμενων συναρτήσεων και υποστήριξης JSPI
curl http://127.0.0.1:8787/

# Παράμετροι κινεζικών χαρακτήρων, επιστροφή καλωσοριστικής συμβολοσειράς
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Ανάλυση συμβολοσειράς που συνδυάζει ASCII, κινεζικά και Emoji
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# Αποστολή/ανάγνωση πολλαπλών γραμμών κειμένου μέσω POST
curl -X POST --data-binary 'line1
Γεια σου 👋' http://127.0.0.1:8787/echo

# Ασύνχρονο αίτημα μέσω JSPI προς την καθυστερημένη διεπαφή ανώτερου επιπέδου
curl 'http://127.0.0.1:8787/fetch'

# Αίτημα μέσω JSPI και connect() προς την τοπική υπηρεσία TCP echo της θύρας 19999
curl 'http://127.0.0.1:8787/tcp'

# Αποστολή πρωτογενούς αιτήματος HTTP/1.0 μέσω TCP στο example.com:80
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Ο κώδικας του αποθετηρίου έχει επίσης αναπτυχθεί στο <https://mooncf-app.5kk.workers.dev/>. Αντικαθιστώντας το `http://127.0.0.1:8787` στις παραπάνω εντολές με τη διαδικτυακή διεύθυνση, μπορείτε να το επισκεφθείτε απευθείας (οι περιορισμοί του διαδικτυακού TCP περιγράφονται στο βήμα 4).

### Βήμα 2: Μηδενική αντιγραφή συμβολοσειρών (JS String Builtins)

Χωρίς τα JS String Builtins, η ανταλλαγή συμβολοσειρών μεταξύ JS και Wasm απαιτεί κωδικοποίηση και αντιγραφή μέσω γραμμικής μνήμης. Με την ενεργοποίηση αυτής της δυνατότητας, το `String` του MoonBit αντιστοιχεί απευθείας σε αναφορά εγγενούς συμβολοσειράς JS του V8, οπότε η μετάδοση παραμέτρων, η επιστροφή τιμών και η σύνδεση συμβολοσειρών δεν αντιγράφουν πλέον δεδομένα από τη γραμμική μνήμη.

Το αρχείο ρύθμισης του ριζικού πακέτου `src/moon.pkg` έχει ως εξής:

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

Το `foreign_library` δηλώνει ότι το ριζικό πακέτο μεταγλωττίζεται σε βιβλιοθήκη που καλείται από τον κεντρικό υπολογιστή. Τα υποπακέτα `src/text/moon.pkg`, `src/fetch/moon.pkg` και `src/tcp/moon.pkg` δηλώνονται ως `pkgtype(kind: "library")` με την ίδια επιλογή σύνδεσης `wasm-gc`.

Το `src/app.mbt` χρησιμοποιεί το `#export_name(...)` για την εξαγωγή της συνάρτησης εισόδου, ενώ το `src/text/text.mbt` χρησιμοποιεί απευθείας τις τυπικές μεθόδους συμβολοσειρών:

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

Όταν μεταδίδεται το `"Hello 世界 👋"`, η διαδρομή `/analyze` επιστρέφει `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. Το Emoji `👋` καταλαμβάνει 2 μονάδες κώδικα UTF-16, επομένως το `length()` είναι `11`, ενώ το `char_length()`, που μετράει βάσει σημείων Unicode, είναι `10`. Η `rev()` δεν προκαλεί επίσης κατεστραμμένα ζεύγη υποκατάστασης.

Ο κεντρικός υπολογιστής πρέπει να ενεργοποιήσει το σηματικό συμβατότητας στο `workerd.capnp`:

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Αν αυτό το σηματικό απουσιάζει, το `workerd` θα αναζητήσει το `wasm:js-string` ως συνηθισμένη import, με αποτέλεσμα αποτυχία δημιουργίας στιγμιοτύπου.

Χρησιμοποιώντας το `lib/wasm.js` για την ανάλυση του `_build/mooncf.wasm`, μπορείτε να δείτε όλα τα στατικά imports:

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants: 18 σταθερές συμβολοσειρές global
```

Όταν όμως κάνετε πρόσβαση στο `GET /` κατά την εκτέλεση του `workerd`, το `WebAssembly.Module.imports()` επιστρέφει μόνο το `env`, επειδή τα builtins και οι σταθερές συμβολοσειρών παρέχονται απευθείας από τον embedder.

### Βήμα 3: Ασύνχρονος `fetch` (JSPI)

Το `moonbitlang/core/async` δεν διαθέτει ακόμη υλοποίηση βρόχου συμβάντων με `wasm-gc`, οπότε η άμεση κλήση του `@async.sleep` προκαλεί το σφάλμα `sleep() is unimplemented on WASM backend`. Αυτό το έργο χρησιμοποιεί το JSPI για την πρόσβαση σε ασύγχρονο I/O: η πλευρά του MoonBit διατηρεί σύγχρονη μορφή συνάρτησης, ενώ κατά την αναμονή το V8 αναστέλλει και επαναφέρει τη στοίβα κλήσεων του Wasm.

Αρχικά, στο `src/fetch/fetch.mbt` να δηλωθεί με συγχρονισμένη υπογραφή η λειτουργία εισαγωγής host `env.fetch`:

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

Στο `src/worker/wasm.js` να ολοκληρωθεί το wrapping JSPI και στις δύο πλευρές: οι ασύγχρονες εισαγωγές τυλίγονται με `WebAssembly.Suspending`, ενώ οι ασύγχρονες εισόδους εξαχθούν με `WebAssembly.promising` ως συναρτήσεις που επιστρέφουν `Promise`:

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

Για επαλήθευση της διαδικασίας σασίματος και επαναφοράς, το `src/worker/upstream.js` χρησιμοποιεί `await scheduler.wait(ms)` για τη δημιουργία πραγματικής ασύγχρονης καθυστέρησης:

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

Κατά το αίτημα στο `/fetch?path=/delay?ms=300&text=...`, το V8 εισέρχεται στο Wasm μέσω του `fetchSummary`, καλεί το `host_fetch` και, συναντώντας την εισαγωγή `Suspending`, σασίζει το τρέχον πλαίσιο στοίβα· μόλις η απόκριση του `upstream.js` επιστρέψει, το V8 επαναφέρει το πλαίσιο, συνεχίζει την εκτέλεση του `summarize` και τελικά εκπληρώνει το `Promise`.

### Βήμα 4: Νέιτιβ TCP (`cloudflare:sockets`)

Το εξερχόμενο TCP επαναχρησιμοποιεί τον ίδιο μηχανισμό JSPI. Το `src/tcp/tcp.mbt` δηλώνει την εισαγωγή `host_tcp` και επιστρέφει σύνοψη μέσω αποκοπής των πρώτων 64 χαρακτήρων:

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

Το `src/worker/tcp.js` καλεί το `connect()` των Cloudflare Workers για δημιουργία σύνδεσης και ανάγνωση/γραφή δεδομένων ροής, με ανώτατο όριο ανάγνωσης `MAX_BYTES = 65536` ανά φορά, και στο `finally` κλείνει το socket:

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

Το `src/worker/wasm.js` προσθέτει `try/catch` στο `tcpExchange`. Σε περίπτωση εξαίρεσης σύνδεσης επιστρέφει στο MoonBit `"TCP_ERROR: <λεπτομέρειες_σφάλματος>"`.

Η τοπική εκτέλεση απαιτεί να επιτραπεί η πρόσβαση του `workerd` σε τοπικό loopback και δίκτυο. Το `workerd.capnp` ρυθμίζει την υπηρεσία `internet`:

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Το συνοδευτικό `lib/tcp-server.js` ακούει στο `127.0.0.1:19999`, και μετά τη λήψη δεδομένων γράφει `"echo:" + payload` και κλείνει τη σύνδεση. Τοπικά, σε αυτόνομο `workerd`, όλα τα τεστ `/tcp` περνούν· ο τρέχων λογαριασμός δοκιμών στο Cloudflare production επιστρέφει `TCP_ERROR: proxy request failed` κατά την εκτέλεση του `connect()`, οπότε το `./dist.js` παραλείπει κατ' επέκταση την επαλήθευση TCP production και μπορεί να αναγκαστεί μέσω `CF_TEST_TCP=1 ./dist.js`.

### Βήμα 5: Βελτισίμηση μεγέθους (`moon-wasm-opt`)

Το `lib/build.js` καλεί το `moon-wasm-opt` (Binaryen 125), που περιλαμβάνεται στο toolchain της MoonBit, μετά τον compile σε `release` για δευτερογενή βελτισίμηση:

| Φάση | Μέγεθος |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| release + `moon-wasm-opt` | `4.0 KB` (μείωση 2.2 KB, πτώση 35,9%) |
| Μετά από συμπίεση Brotli | `1.8 KB` |

Η εντολή που χρησιμοποιείται:

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Οι παράμετροι χωρίζονται σε τρεις ομάδες:

- `--enable-gc --enable-reference-types --enable-multivalue`: Ενεργοποίηση υποστήριξης WasmGC, αναφερομένων τύπων και πολλαπλών επιστρεφόμενων τιμών.
- `-O4 --converge`: Υψηλότερο επίπεδο βελτισίμησης με επανάληψη ώσπου το μέγεθος να σταθεροποιηθεί.
- `--strip-debug --strip-producers --strip-target-features`: Αφαίρεση πληροφοριών debugging και μετα-δεδομένων εκτός χρόνου εκτέλεσης.

Υπάρχουν δύο κατηγορίες passes που δεν μπορούν να ενεργοποιηθούν: το `--gto` / `--remove-unused-types` / `--type-merging` απαιτεί υποθέσεις `--closed-world` και θα καταστρέψει library modules με host `imports`· το `--minify-imports` μετασχηματίζει ονόματα εισαγωγών, καταστρέφοντας τις συμβάσεις σύνδεσης modules και built-in του `workerd`.

### Βήμα 6: Διαδρομές, δοκιμές και δημοσίευση

#### Διαδρομές HTTP

| Μέθοδος | Διαδρομή | Περιγραφή |
| --- | --- | --- |
| `GET` | `/` | Πληροφορίες runtime, exports wasm και υποστήριξης JSPI |
| `GET` | `/hello?name=World` | Επιστροφή χαιρετισμού συναρμολογημένου σε MoonBit με την περασμένη συμβολοσειρά |
| `GET` | `/analyze?text=Hello%20世界%20👋` | Μήκος UTF-16, αριθμός code points, πρώτο χαρακτήρα, πρώτοι 3 χαρακτήρες, αντεστραμμένο αποτέλεσμα |
| `POST` | `/echo` | Επιστροφή σώματος αίτηματος (μη POST επιστρέφει `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit καλεί upstream `UPSTREAM.fetch` μέσω JSPI |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit καλεί `cloudflare:sockets` μέσω JSPI |
| Άλλο | Άλλες διαδρομές | Επιστροφή `404` `{ error: "not_found" }` |

#### Αυτόματες δοκιμές και δημοσίευση

Το `./test.js` ολοκληρώνει τρεις διαδοχικές επαληθεύσεις: build και έλεγχο μείωσης μεγέθους, στατικό έλεγχο των 5 exports του `wasm:js-string` και των σταθερών `wasm:js/string-constants`, εκκίνηση `workerd` και τοπικής TCP echo υπηρεσίας για εκτέλεση όλων των cases HTTP/JSPI/TCP στο `lib/cases.js`.

Η production δημοσίευση γίνεται μέσω `./dist.js` και `lib/cloudflare.js` με άμεση κλήση στο Cloudflare Workers REST API v4, χωρίς εγκατάσταση `wrangler`. Πριν από τη δημοσίευση, να exportηθούν τα `CF_ID` και `CF_TOKEN` στο `~/.config/token/cf.js` (ή σε διαδρομή οριζόμενη μέσω `CF_CONFIG`):

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "API Token με δικαιώματα επεξεργασίας για τους Workers";
```

Μετά την εκτέλεση του `./dist.js`, το σκρίπτ επανακυκλοφορεί και βελτιστοποιεί το `.wasm`, ανεβάσει τα `mooncf-upstream` και `mooncf-app` και τα συνδέει με το `UPSTREAM`, ενεργοποιεί τα υποτομεά `workers.dev` για και τα δύο και στη συνέχεια εκτελεί τον έλεγχο `onlineCases` στις διαδικτυακές διευθύνσεις.

#### Συχνά χρησιμοποιούμενες εντολές

| Εντολή | Περιγραφή |
| --- | --- |
| `bun install` | Εγκαθιστά τις εξαρτήσεις (συμπεριλαμβανομένου του `workerd`) |
| `./build.js` | Κατασκευή, βελτιστοποίηση και εμφάνιση του `.wasm` και του μεγέθους Brotli |
| `./test.js` | Εκτέλεση δοκιμών κατασκευής, στατικών εισαγωγών και τοπικής ενοποίησης |
| `./dev.js` | Εκκινεί το τοπικό `workerd` (`127.0.0.1:8787`) και την υπηρεσία TCP echo (`127.0.0.1:19999`) |
| `./dist.js` | Αναρτά το έργο στο Cloudflare και εκτελεί διαδικτυακούς ελέγχους |
| `CF_TEST_TCP=1 ./dist.js` | Αναρτά το έργο και επιβάλλει την εκτέλεση του διαδικτυακού ελέγχου TCP |

## Πέντε: Επόμενα βήματα

Το τρέχον έργο έχει ήδη επαληθεύσει τον τρόπο συνεργασίας μεταξύ των `wasm-gc`, JS String Builtins, JSPI και `cloudflare:sockets`. Στη συνέχεια, σχεδιάζεται η επέκταση αυτών των δυνατοτήτων σε ανεξάρτητες βιβλιοθήκες πελατών για PostgreSQL και Redis:

1. **Στρώμα μεταφοράς ροών byte (`mooncf/socket`)**: Μετατρέπει την τρέχουσα αίτηση ενός μόνο κειμένου σε γέφυρα ανάγνωσης/εγγραφής δυαδικών ροών byte (`Bytes` / `Uint8Array`) μέσω μόνιμης σύνδεσης, υποστηρίζοντας `secureTransport: "off" | "on" | "starttls"`, αναβάθμιση μέσω `socket.startTls()` και διαχείριση λήξης προθεσμίας.
2. **Πελάτης Redis (`mooncf/redis`)**: Υλοποιεί αποκλειστικά με MoonBit τη ροή ανάλυσης και κωδικοποίησης των RESP2 / RESP3, υποστηρίζοντας `AUTH` / `HELLO`, συχνά χρησιμοποιούμενες εντολές KV/Hash/List/ZSet, Pipeline και `MULTI` / `EXEC`.
3. **Πελάτης PostgreSQL (`mooncf/pg`)**: Υλοποιεί αποκλειστικά με MoonBit το Wire Protocol v3, συμπεριλαμβανομένων των `SSLRequest`, `StartupMessage`, έγκρισης μέσω Cleartext / MD5 / SCRAM-SHA-256, παραμετρικών ερωτημάτων Simple/Extended Query, συναλλαγών και αποκωδικοποίησης συχνά χρησιμοποιούμενων τύπων.

## Έξι: Βιβλιογραφία

- [Επίσημο ιστολόγιο MoonBit: Επεξήγηση υποστήριξης για τα JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Επίσημο έγγραφο MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Αποθετήριο πρότασης για WebAssembly GC](https://github.com/WebAssembly/gc)
- [Πρόταση για WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [Πρόταση για WebAssembly JavaScript Promise Integration (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [Επίσημο ιστολόγιο V8: Παρουσίαση του WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Αποθετήριο ανοιχτού κώδικα του Cloudflare workerd](https://github.com/cloudflare/workerd)
- [Έγγραφο Cloudflare Workers: TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Έγγραφο Cloudflare Workers: Σημαίες συμβατότητας](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Διαδικτυακή διεύθυνση επίδειξης του mooncf](https://mooncf-app.5kk.workers.dev/)
