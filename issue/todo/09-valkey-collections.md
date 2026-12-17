# 09 Valkey 集合类命令

目标：Hash、List、Set、ZSet 常用命令。

- Hash：`hget`、`hset`、`hgetall`、`hdel`、`hexists`、`hincrby`。
- List：`lpush`、`rpush`、`lpop`、`rpop`、`lrange`、`llen`。
- Set：`sadd`、`srem`、`smembers`、`sismember`、`scard`。
- ZSet：`zadd`、`zrem`、`zrange`、`zrange_with_scores`、`zscore`、`zcard`。
- `hgetall` 支持 `Map[String, String]` 与二进制 map。
- `scan` / `hscan` / `sscan` 分页迭代器。

验收：类型组合正确，边界参数（空列表、负索引、不存在 key）有测试。
