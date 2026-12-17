# 13 PG 认证

目标：支持 Cleartext、MD5、SCRAM-SHA-256。

- [x] 新建 `src/pg/auth.mbt`、`src/pg/crypto.mbt`、`src/pg/base64.mbt`、`src/pg/hex.mbt`、`src/pg/md5.mbt`。
- [x] 纯 MoonBit 实现 MD5、Base64 与 hex 编解码。
- [x] 声明宿主 WebCrypto 导入：随机字节、SHA-256、HMAC-SHA256、PBKDF2、SASLprep 归一化；新增 `src/worker/crypto.js`。
- [x] Cleartext `PasswordMessage`；MD5 `md5(md5(password+user)+salt)`；SCRAM-SHA-256 客户端 nonce、SASLInitialResponse、server-first 解析、proof、server signature 常量时间校验、SASLResponse。
- [x] 单元测试覆盖 Base64 向量、MD5 向量、hex 往返、密码帧、SASL 初始帧；真实 PostgreSQL 19 SCRAM 与错误密码校验在 15 集成验证。

验收：MD5/Base64 固定向量通过；SCRAM 真实连接 PostgreSQL 成功，错误密码返回认证失败。
