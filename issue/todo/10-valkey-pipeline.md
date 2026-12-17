# 10 Valkey Pipeline 与事务

目标：一次往返发出多条命令，以及 MULTI/EXEC 事务。

- `pipeline(cmds : Array[Array[Arg]]) -> Array[Resp]`，统一编码、写入、按顺序读回复。
- 支持并发/队列化调用与超时，失败时保留每个位置错误。
- `multi` / `exec` / `discard` 封装，或在 `transaction(fn)` 中自动处理。
- 订阅与 push 回复处理范围与参考实现对齐：明确报错或提供回调。

验收：pipeline 与逐条调用结果一致；事务提交、回滚测试通过。
