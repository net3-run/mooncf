# 09 Valkey 集合类命令

目标：Hash、List、Set、ZSet 与 SCAN 常用命令。

- [x] Hash：`hget`、`hget_bytes`、`hset`、`hset_one`、`hgetall`、`hdel`、`hexists`、`hincrby`、`hlen`、`hkeys`、`hvals`。
- [x] List：`lpush`、`rpush`、`lpop`、`rpop`、`lrange`、`llen`。
- [x] Set：`sadd`、`srem`、`smembers`、`sismember`、`scard`。
- [x] ZSet：`zadd`、`zrem`、`zrange`、`zrange_with_scores`（兼容嵌套与扁平回复）、`zscore`、`zcard`、`zincrby`。
- [x] SCAN：`scan`、`scan_all`、`hscan`、`sscan`，`scan` 标签改用 `pattern=`。
- [x] workerd 实测 `/valkey-collections` 全部字段正确（hash/list/set/zset/scan）。

验收：真实 Redis/Valkey 上集合命令全流程通过。
