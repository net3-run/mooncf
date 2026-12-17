# 22 抽离公共底层模块 cfcore

目标：把被 PG 与 Valkey 共用的底层能力从演示工程中独立为可复用的 MoonBit 模块。

- 建立 `cfcore/` 独立模块（`3tieto/cfcore`）与根目录 `moon.work` 工作区。
- 迁移 `src/rt` -> `cfcore/rt`、`src/socket` -> `cfcore/socket`。
- 把 `base64` / `hex` 抽到 `cfcore/codec`，`crypto` / `md5` 抽到 `cfcore/crypto`，解码错误改为通用 `CodecError`。
- 根模块与 `src/pg`、`src/valkey`、`src/demo`、`src/tcp` 改为依赖 `3tieto/cfcore` 子包。
- 运行 `moon check --target wasm-gc`、`moon test --target wasm-gc`、`./test.js` 与生成器 `--check`。

验收：公共代码只保留在 `cfcore/`，原有 46 项单测与 19 项检查全部通过。
