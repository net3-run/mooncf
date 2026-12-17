# 13 PG 认证

目标：支持 Cleartext、MD5、SCRAM-SHA-256。

- 新建 `src/pg/auth.mbt`。
- 声明宿主密码学导入：SHA-256、HMAC、PBKDF2、随机字节（WebCrypto）。
- Cleartext：`PasswordMessage`；MD5：`md5` + salt 拼接再哈希。
- SCRAM-SHA-256：客户端 nonce、SASLInitialResponse、continuation 解析、PBKDF2、Client/Server proof、服务端签名常量时间校验、passwordFrame。
- SASLprep 基础归一化（非 ASCII 空格与可忽略字符、NFKC 可由宿主完成或按参考实现）。
- 单元测试：固定向量校验 SCRAM 计算，非法 challenge 报错。

验收：连接真实 PostgreSQL 的 scram-sha-256 与 cleartext 用户均通过。
