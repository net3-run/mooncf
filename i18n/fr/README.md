# mooncf

Projet minimal de pratique de MoonBit `wasm-gc` avec `workerd` autonome. Les routes HTTP, les chaînes sans copie via JS String Builtins, l'asynchronisme JSPI pour `fetch` et les connexions TCP `cloudflare:sockets` sont fonctionnels. Après optimisation, la taille du `.wasm` est de 4,0 Ko (1,8 Ko après compression Brotli).

Sur cette base, l'étape suivante consistera à créer des bibliothèques de connexion natives PostgreSQL (Wire Protocol v3) et Redis (RESP2 / RESP3) pour MoonBit `wasm-gc`, encapsulées autour de `connect()` de Cloudflare.

## I. Contexte

Cloudflare Workers et son runtime open source `workerd` s'exécutent sur des isolats V8, avec des restrictions strictes sur la taille des packages et le temps de démarrage à froid. L'introduction de langages autres que JavaScript dans cet environnement se heurtait traditionnellement à trois obstacles :

- **Taille du runtime** : Les langages avec collecte de déchets (comme Go) doivent intégrer le runtime et le GC dans le `.wasm`, atteignant souvent plusieurs Mo ; Rust, plus compact, impose néanmoins de gérer la propriété et la couche de liaison `wasm-bindgen` dans la logique métier.
- **Coût de codage/décodage des chaînes** : Le Wasm traditionnel ne dispose pas de type de chaîne natif ; chaque passage de chaîne entre JS et Wasm exige une conversion UTF-8 / UTF-16 et une copie en mémoire linéaire.
- **Adaptation de l'E/S asynchrone** : La logique edge repose massivement sur `fetch` et les connexions réseau ; le Wasm synchrone classique ne peut pas attendre directement une `Promise` JS, et l'instrumentation Asyncify gonfle la taille du binaire.

MoonBit, combiné à trois caractéristiques de WebAssembly, résout simultanément ces trois problèmes :

- **WasmGC** : La disposition des objets et la collecte de déchets sont déléguées directement au moteur V8 hôte, éliminant la nécessité d'intégrer un runtime dans le `.wasm`.
- **JS String Builtins** : Grâce à `wasm:js-string` et `wasm:js/string-constants`, le type `String` de MoonBit correspond directement aux objets de chaîne JS dans V8, permettant un passage d'arguments et de retours sans copie.
- **JSPI (JavaScript Promise Integration)** : Via `WebAssembly.Suspending` et `WebAssembly.promising`, V8 met en suspension et restaure la pile d'appels Wasm, permettant à MoonBit d'appeler les API asynchrones de l'hôte avec une syntaxe synchrone classique.

Les premières versions de `workerd` ne transmettaient pas les options de compilation requises par JS String Builtins lors du chargement des modules `.wasm` statiques, ce qui causait l'échec de l'instanciation des modules contenant `wasm:js-string`. La nouvelle version de `workerd` (version validée ici : `workerd@1.20261216.1` / V8 `16.0.141.12`) introduit le drapeau de compatibilité `wasm_esm_integration_builtins` et fournit nativement JSPI, permettant à cet ensemble de fonctionner intégralement en local comme en production.

## II. Objectifs

1. Fournir un modèle de projet minimal MoonBit `wasm-gc` + `workerd`, directement décomposable et réutilisable.
2. Vérifier l'interopérabilité sans copie de `JS String Builtins` sur les caractères ASCII, chinois et paires de proxy Emoji.
3. Vérifier le pontage via JSPI des connexions TCP sortantes par `fetch` asynchrone et `cloudflare:sockets`.
4. Fournir les paramètres de réduction de taille de `moon-wasm-opt`, les tests automatisés en local et les scripts de publication via l'API Cloudflare, posant les bases pour les bibliothèques de connexion PostgreSQL / Redis à venir.

## III. Architecture et chaîne d'outils

### Relations d'appel

```mermaid
flowchart TD
    Client["Client HTTP (curl / navigateur)"] --> Index

    subgraph Workerd["workerd (127.0.0.1:8787 / Cloudflare Workers)"]
        Index["src/worker/index.js — Routage HTTP"]
        WasmJS["src/worker/wasm.js — Enveloppe JSPI (promising / Suspending)"]
        Wasm["mooncf.wasm — MoonBit wasm-gc (4,0 Ko)"]
        Upstream["src/worker/upstream.js — UPSTREAM Service Binding"]
        TcpJS["src/worker/tcp.js — cloudflare:sockets"]

        Index -->|"Appel des fonctions exportées"| WasmJS
        WasmJS <-->|"String sans copie (JS String Builtins)"| Wasm
        Wasm -.->|"env.fetch (suspension/restauration JSPI)"| Upstream
        Wasm -.->|"env.tcp (suspension/restauration JSPI)"| TcpJS
    end

    TcpJS -->|"connect() TCP sortant"| TcpSrv["Service TCP (127.0.0.1:19999 / réseau public)"]
```

`index.js` gère la réception des requêtes et la distribution des routes ; `wasm.js` instancie le `.wasm` et ponte les capacités asynchrones via JSPI, tandis que le traitement des chaînes et l'assemblage des résultats s'exécutent dans `_build/mooncf.wasm`.

### Arborescence

**Source MoonBit (`src/`)**

- `src/moon.pkg` : configuration du paquet racine, déclaration du type `foreign_library` et des options de liaison `wasm-gc`
- `src/app.mbt` : export de `hello` / `analyze` / `fetch_summary` / `tcp_exchange`
- `src/text/` : `text.mbt` et `moon.pkg`, concaténation de chaînes et analyse Unicode
- `src/fetch/` : `fetch.mbt` et `moon.pkg`, import de `env.fetch` et retour d'un résumé de la réponse
- `src/tcp/` : `tcp.mbt` et `moon.pkg`, importe `env.tcp` et renvoie un résumé des réponses TCP

**Couche hôte du Worker (`src/worker/`)**

- `src/worker/index.js` : point d'entrée de `workerd` et routage HTTP
- `src/worker/wasm.js` : instancie le WASM et enveloppe `fetch` / `tcp` avec JSPI
- `src/worker/tcp.js` : implémentation lecture/écriture via `connect()` de `cloudflare:sockets`
- `src/worker/upstream.js` : Worker amont avec délai via `scheduler.wait()`

**Configuration et scripts (racine et `lib/`)**

- `workerd.capnp` : configuration locale autonome de `workerd`
- `moon.mod`, `package.json` : liste des modules MoonBit et des dépendances Bun
- `build.js` / `lib/build.js` : compilation de MoonBit, compression avec `moon-wasm-opt` et statistiques de taille Brotli
- `test.js` / `lib/wasm.js` / `lib/cases.js` / `lib/check.js` : vérification des imports statiques et tests d'intégration de `workerd`
- `dev.js` / `lib/workerd.js` / `lib/tcp-server.js` : lancement de `workerd` local et du service d'écho TCP
- `dist.js` / `lib/cloudflare.js` : déploiement du Worker via l'API Cloudflare et vérification en ligne

### Versions de la chaîne d'outils

| Outil | Version |
| --- | --- |
| MoonBit | `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d` |
| workerd | `workerd 2026-12-16` / `V8 16.0.141.12` (`workerd@1.20261216.1`) |
| Bun | `1.4.5` |

## IV. Mise en pratique étape par étape

### Étape 1 : le faire fonctionner

Après installation des dépendances, exécutez `./test.js` pour confirmer que MoonBit, Bun et `workerd` coopèrent correctement en local :

```sh
bun install
./test.js
```

Une fois les tests passés, la sortie est la suivante :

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

Pour interroger manuellement chaque route, exécutez `./dev.js` pour lancer le service local. Ce script écoute simultanément `127.0.0.1:8787` (HTTP) et `127.0.0.1:19999` (écho TCP) :

```sh
./dev.js
```

Vous pouvez ensuite valider les interfaces avec `curl` :

```sh
# État de l'exécution, des fonctions exportées et de la prise en charge de JSPI
curl http://127.0.0.1:8787/

# Transmet un paramètre en chinois et renvoie une chaîne de salutation
curl 'http://127.0.0.1:8787/hello?name=MoonBit%20%E4%BD%A0%E5%A5%BD'

# Analyse d'une chaîne mêlant ASCII, chinois et emojis
curl 'http://127.0.0.1:8787/analyze?text=Hello%20%E4%B8%96%E7%95%8C%20%F0%9F%91%8B'

# Aller-retour de texte multiligne via POST
curl -X POST --data-binary 'line1
Bonjour 👋' http://127.0.0.1:8787/echo

# Requête asynchrone vers l'interface amont avec délai via JSPI
curl 'http://127.0.0.1:8787/fetch'

# Requête vers le service d'écho TCP local sur le port 19999 via JSPI et connect()
curl 'http://127.0.0.1:8787/tcp'

# Envoi d'une requête HTTP/1.0 brute vers example.com:80 via TCP
curl 'http://127.0.0.1:8787/tcp?host=example.com&port=80&message=GET%20%2F%20HTTP%2F1.0%0D%0AHost%3A%20example.com%0D%0A%0D%0A'
```

Le code du dépôt est également déployé sur <https://mooncf-app.5kk.workers.dev/>. Remplacez simplement `http://127.0.0.1:8787` dans les commandes ci-dessus par l'adresse en ligne pour y accéder directement (voir l'étape 4 pour les limitations du TCP en ligne).

### Étape 2 : zéro copie de chaînes (JS String Builtins)

Sans les JS String Builtins, l'échange de chaînes entre JS et Wasm impose une conversion d'encodage et une copie via la mémoire linéaire. Une fois cette fonctionnalité activée, le `String` de MoonBit correspond directement à une référence de chaîne native de V8 ; le passage de paramètres, le retour et la concaténation de chaînes n'effectuent plus aucune copie de la mémoire linéaire.

Le fichier de configuration du package racine `src/moon.pkg` est le suivant :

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

`foreign_library` indique que le package racine est compilé en module bibliothèque appelé par l'hôte. Les sous-packages `src/text/moon.pkg`, `src/fetch/moon.pkg` et `src/tcp/moon.pkg` sont déclarés avec `pkgtype(kind: "library")` et configurés avec les mêmes options de liaison `wasm-gc`.

`src/app.mbt` utilise `#export_name(...)` pour exporter la fonction d'entrée, tandis que `src/text/text.mbt` recourt directement aux méthodes standard des chaînes :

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

Lorsque `"Hello 世界 👋"` est transmis, `/analyze` renvoie `code_units=11|code_points=10|first=H|prefix=Hel|reversed=👋 界世 olleH`. L'emoji `👋` occupe 2 unités de code UTF-16, d'où une valeur de `11` pour `length()` et de `10` pour `char_length()` qui compte les points de code Unicode ; `rev()` ne brise pas non plus les paires de substitution.

Du côté de l'hôte, il est impératif d'activer le drapeau de compatibilité dans `workerd.capnp` :

```capnp
compatibilityDate = "2026-12-01",
compatibilityFlags = ["wasm_esm_integration_builtins"],
```

Sans ce drapeau, `workerd` traitera `wasm:js-string` comme un import ordinaire à résoudre, ce qui entraînera une instanciation ratée.

En analysant `_build/mooncf.wasm` avec `lib/wasm.js`, on peut voir l'ensemble des imports statiques :

```text
env.fetch
env.tcp
wasm:js-string: length, charCodeAt, concat, fromCodePoint, fromCharCodeArray
wasm:js/string-constants : 18 constantes de chaînes globales
```

En revanche, lors d'un accès à `GET /` dans le runtime `workerd`, `WebAssembly.Module.imports()` ne renverra que `env`, car les builtins et les constantes de chaînes sont déjà fournis directement par l'embedder.

### Étape 3 : `fetch` asynchrone (JSPI)

`moonbitlang/core/async` ne dispose actuellement pas d'implémentation de boucle d'événements en `wasm-gc` ; un appel direct à `@async.sleep` déclenche l'erreur `sleep() is unimplemented on WASM backend`. Ce projet recourt à JSPI pour l'E/S asynchrone : du côté de MoonBit, le code reste écrit avec des fonctions synchrones, tandis que V8 suspend et reprend la pile d'appels Wasm pendant les périodes d'attente.

D'abord, dans `src/fetch/fetch.mbt`, déclarez la fonction d'importation hôte `env.fetch` conformément à la signature de synchronisation :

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

Ensuite, dans `src/worker/wasm.js`, ajoutez l'enrobage JSPI des deux côtés : l'importation asynchrone est enveloppée par `WebAssembly.Suspending`, tandis que le point d'entrée asynchrone est exporté via `WebAssembly.promising` en tant que fonction retournant un `Promise` :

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

Pour valider le processus de suspension et de reprise, `src/worker/upstream.js` utilise `await scheduler.wait(ms)` afin de créer un délai asynchrone réel :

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

Lors de la requête `/fetch?path=/delay?ms=300&text=...`, V8 accède à Wasm via `fetchSummary` ; après l'appel de `host_fetch` qui déclenche l'importation `Suspending`, la pile d'exécution actuelle est suspendue. Une fois que `upstream.js` renvoie sa réponse, V8 reprend la pile, continue l'exécution de `summarize` et finit par résoudre le `Promise`.

### Étape 4 : TCP natif (`cloudflare:sockets`)

Le TCP sortant réutilise le même mécanisme JSPI. `src/tcp/tcp.mbt` déclare l'importation `host_tcp` et renvoie un résumé en ne conservant que les 64 premiers caractères :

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

`src/worker/tcp.js` appelle `connect()` de Cloudflare Workers pour établir une connexion et lire/écrire les données du flux, avec une limite de lecture de `MAX_BYTES = 65536` par opération. À la fin, il ferme le socket dans le bloc `finally` :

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

`src/worker/wasm.js` entoure `tcpExchange` d'un bloc `try/catch` ; en cas d'exception de connexion, il renvoie à MoonBit `"TCP_ERROR: <message d'erreur>"`.

Pour l'exécution locale, il faut autoriser `workerd` à accéder à la boucle locale et au réseau. La configuration `workerd.capnp` définit le service `internet` :

```capnp
( name = "internet",
  network = (
    allow = ["public", "private", "local"],
  )
)
```

Le script complémentaire `lib/tcp-server.js` écoute sur `127.0.0.1:19999` et, à réception de données, renvoie `"echo:" + payload` avant de fermer la connexion. Tous les tests `/tcp` réussissent avec un `workerd` local autonome. Cependant, avec le compte de test actuel, l'exécution de `connect()` en ligne sur Cloudflare renvoie `TCP_ERROR: proxy request failed`. Par conséquent, `./dist.js` ignore par défaut la validation TCP en ligne ; celle-ci peut être forcée via `CF_TEST_TCP=1 ./dist.js`.

### Étape 5 : optimisation de la taille (`moon-wasm-opt`)

Après la compilation en mode `release`, `lib/build.js` appelle `moon-wasm-opt` (Binaryen 125), fourni par la chaîne d'outils MoonBit, pour une optimisation secondaire :

| Étape | Taille |
| --- | --- |
| debug | `14.9 KB` |
| release | `6.2 KB` |
| `release` + `moon-wasm-opt` | `4.0 KB` (réduction de 2.2 KB, soit 35,9 %) |
| Après compression Brotli | `1.8 KB` |

Les commandes utilisées sont les suivantes :

```sh
moon build --target wasm-gc --release
moon-wasm-opt _build/wasm-gc/release/build/src/src.wasm \
  --enable-gc --enable-reference-types --enable-multivalue \
  -O4 --converge --strip-debug --strip-producers --strip-target-features \
  -o _build/mooncf.wasm
```

Les paramètres se répartissent en trois groupes :

- `--enable-gc --enable-reference-types --enable-multivalue` : active WasmGC, les types de référence et les valeurs multiples.
- `-O4 --converge` : applique l'optimisation de niveau maximal et itère jusqu'à ce que la taille ne varie plus.
- `--strip-debug --strip-producers --strip-target-features` : supprime les informations de débogage et les sections de métadonnées non nécessaires à l'exécution.

Deux catégories de passes ne doivent pas être activées : `--gto` / `--remove-unused-types` / `--type-merging` exigent l'hypothèse `--closed-world` et endommageraient les modules de bibliothèque comportant des `imports` vers l'hôte ; `--minify-imports` modifierait les noms des importations, ce qui romprait les conventions de liaison des modules et des fonctions intégrées de `workerd`.

### Étape 6 : routage, tests et déploiement

#### Routage HTTP

| Méthode | Chemin | Description |
| --- | --- | --- |
| `GET` | `/` | Informations sur le temps d'exécution, les exports Wasm et la prise en charge de JSPI |
| `GET` | `/hello?name=World` | La chaîne est transmise à MoonBit, qui construit et renvoie un message de salutation |
| `GET` | `/analyze?text=Hello%20世界%20👋` | Longueur UTF-16, nombre de points de code, premier caractère, trois premiers caractères et résultat inversé |
| `POST` | `/echo` | La chaîne du corps de la requête est renvoyée telle quelle (les autres méthodes renvoient `405`) |
| `GET` | `/fetch?path=/delay?ms=250&text=...` | MoonBit appelle `UPSTREAM.fetch` en amont via JSPI |
| `GET` | `/tcp?host=127.0.0.1&port=19999&message=hello%20tcp` | MoonBit appelle `cloudflare:sockets` via JSPI |
| Autres | Autres chemins | Renvoie `404` `{ error: "not_found" }` |

#### Tests automatisés et déploiement

`./test.js` effectue successivement trois vérifications : il construit et valide la réduction de taille, vérifie statiquement les 5 exports de `wasm:js-string` ainsi que les constantes de `wasm:js/string-constants`, puis lance `workerd` et le service d'écho TCP local pour exécuter l'ensemble des cas de test HTTP/JSPI/TCP contenus dans `lib/cases.js`.

Le déploiement en ligne est assuré directement par `./dist.js` et `lib/cloudflare.js` via l'API REST v4 de Cloudflare Workers, sans nécessiter l'installation de `wrangler`. Avant le déploiement, exportez `CF_ID` et `CF_TOKEN` dans `~/.config/token/cf.js` (ou via le chemin spécifié par `CF_CONFIG`) :

```js
export const CF_ID = "Cloudflare Account ID";
export const CF_TOKEN = "Jeton API disposant des droits d'édition de Workers";
```

Une fois `./dist.js` exécuté, le script recompile et optimise `.wasm`, téléverse `mooncf-upstream` et `mooncf-app`, lie `UPSTREAM`, active les sous-domaines `workers.dev` des deux, puis exécute la vérification `onlineCases` sur l'adresse en ligne.

#### Commandes courantes

| Commande | Description |
| --- | --- |
| `bun install` | Installe les dépendances (dont `workerd`) |
| `./build.js` | Compile, optimise et affiche `.wasm` et la taille Brotli |
| `./test.js` | Exécute la compilation, les imports statiques et les tests d'intégration locaux |
| `./dev.js` | Démarre `workerd` en local (`127.0.0.1:8787`) et le service echo TCP (`127.0.0.1:19999`) |
| `./dist.js` | Publie sur Cloudflare et exécute la vérification en ligne |
| `CF_TEST_TCP=1 ./dist.js` | Publie et force l'exécution de la vérification TCP en ligne |

## V. Plans à venir

Le projet actuel a déjà validé l'interopérabilité de `wasm-gc`, JS String Builtins, JSPI et `cloudflare:sockets`. Les plans à venir consistent à étendre ces capacités en clients PostgreSQL et Redis autonomes :

1. **Couche de transfert de flux de bytes (`mooncf/socket`)** : transformer la requête texte unitaire actuelle en passerelle de lecture/écriture de flux binaires en connexion persistante (`Bytes` / `Uint8Array`), en prenant en charge `secureTransport: "off" | "on" | "starttls"`, la montée en `socket.startTls()` ainsi que la gestion des dépassements de délai.
2. **Client Redis (`mooncf/redis`)** : implémentation pure MoonBit de l'analyse et de l'encodage en flux de RESP2 / RESP3, avec prise en charge de `AUTH` / `HELLO`, des commandes courantes KV/Hash/List/ZSet, du Pipeline et de `MULTI` / `EXEC`.
3. **Client PostgreSQL (`mooncf/pg`)** : implémentation pure MoonBit du Wire Protocol v3, incluant `SSLRequest`, `StartupMessage`, l'authentification Cleartext / MD5 / SCRAM-SHA-256, les requêtes paramétrées Simple/Extended Query, les transactions et le décodage des types courants.

## VI. Références

- [Blog officiel MoonBit : prise en charge de JS String Builtins](https://www.moonbitlang.com/blog/js-string-builtins)
- [Documentation officielle MoonBit](https://docs.moonbitlang.com/en/latest/index.html)
- [Dépôt de la proposition WebAssembly GC](https://github.com/WebAssembly/gc)
- [Proposition WebAssembly JS String Builtins](https://github.com/WebAssembly/js-string-builtins)
- [Proposition WebAssembly JavaScript Promise Integration (JSPI)](https://github.com/WebAssembly/js-promise-integration)
- [Blog officiel V8 : Introducing the WebAssembly JSPI API](https://v8.dev/blog/jspi)
- [Dépôt open source de Cloudflare workerd](https://github.com/cloudflare/workerd)
- [Documentation Cloudflare Workers : TCP Sockets (`cloudflare:sockets`)](https://developers.cloudflare.com/workers/runtime-apis/tcp-sockets/)
- [Documentation Cloudflare Workers : Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- [Démo en ligne de mooncf](https://mooncf-app.5kk.workers.dev/)
