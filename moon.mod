name = "3tieto/mooncf"

version = "0.2.0"

readme = "README.md"

license = "MIT"

repository = "https://github.com/net3-run/mooncf"

description = "Cloudflare Workers MoonBit toolkit: cfpg PostgreSQL Wire v3, cfvk Valkey RESP3, cfcore shared runtime/socket/crypto, and version probe worker"

preferred_target = "wasm-gc"

import {
  "3tieto/cfcore@0.1.0",
  "3tieto/cfpg@0.1.0",
  "3tieto/cfvk@0.1.0",
}
