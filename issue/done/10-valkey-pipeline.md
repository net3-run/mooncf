# 10 Valkey Pipeline 与事务

目标：一次往返发出多条命令，以及 MULTI/EXEC 事务。

- [x] 新建 `src/valkey/pipeline.mbt`：`pipeline`、`pipeline_text`、`send_pipeline_raw`。
- [x] Pipeline 统一编码一次写入，按顺序收集固定数量回复；服务端 Error 保留在结果数组内。
- [x] 提供 `multi`、`discard`、`exec` 手动事务控制，以及 `transaction` 单往返 MULTI + 命令 + EXEC。
- [x] 推送消息单独进入 `pushes` 队列，由 `take_pushes` 取走；未开放订阅命令。
- [x] workerd 实测 `/valkey-pipeline`：`pipeline_ok=true|pipeline_get=8|tx_len=3|tx_get=ab|exec_ok=true|discard=true|after_discard=manual`。

验收：Pipeline 与事务在真实 Redis/Valkey 上结果正确。
