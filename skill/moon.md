# MoonBit 开发规划、规范与代码审查指南

适用基线：MoonBit v1.0 工具链与 `moonbitlang/core` 标准库。本文档保持项目无关，用于约束包结构、开发流程、现代写法、测试策略与代码审查标准。

## 1. 项目与模块规划

### 1.1 分层与依赖边界

- 多独立组件共用仓库时，使用工作区文件 `moon.work` 管理成员模块；每个可发布单元使用 `moon.mod` 声明元信息、默认目标与跨模块依赖，避免在单一模块内堆砌无关依赖。
- 按目录划分包（每目录一个 `moon.pkg`），包名与目录职责单一对应。依赖关系保持单向无环：底层基础能力（运行时、编解码、传输抽象）不反向依赖上层协议、业务或命令行入口。
- 宿主交互（FFI、JSPI 悬停导出、WASI/JS 系统调用）收敛到专门的薄适配包。上层协议状态机只面向抽象接口编码，不直接绑定具体运行时。

### 1.2 接口契约优先

- 编码前先定公开类型、错误模型与函数签名，将 `pkg.generated.mbti` 视作包的正式对外契约。
- 不希望外部直接构造或拆包的结构体，所有字段保持私有（或统一使用全私有字段的 `struct T` 暴露抽象类型）；只有需要调用方直接匹配构造子的枚举才声明为 `pub(all) enum`。
- 需要跨包实现或用于依赖注入测试的接口，显式声明为 `pub(open) trait`；仅限包内多态或封闭扩展时才保留默认只读 `pub trait`。
- 公开错误使用带语义分支的 `pub suberror E { ... }`，并在签名上明确 `raise E`，让调用方可以精确捕获处理。

### 1.3 代码生成与复用边界

- 协议常量表、错误码映射、命令构造器等高重复声明由确定性脚本生成，并在产物顶部标注禁止手改。生成脚本必须提供 `--check` 模式接入测试流水线，防止手改与规范漂移。
- 相同编码、解析、选项拼接或错误格式化逻辑超过两处时抽为共享私有辅助函数；若跨包复用，下沉到公共基础包，不在上层各自复制粘贴。

## 2. 开发流程

### 2.1 需求拆解与设计

先明确本次改动涉及的包列表、`.mbti` 公开签名变化、错误分支以及预期边界测试用例，再开始写代码。涉及新协议或复杂状态流转时，先列出输入字节边界与失败清理路径。

### 2.2 增量实现

- 源文件按 `///|` 顶层块组织，函数、类型、实现各自成块，保持单个块简短、职责单一。
- 优先完成纯逻辑与单元测试（编解码、帧解析、状态迁移），再编写或调整宿主集成路径与入口胶水代码。
- 修改函数签名、类型字段或常量约定后，同一变更内同步迁移所有调用方、演示代码、测试与文档，不保留废弃签名探测分支。
- 遵循最新语言写法，不引入兼容性包装或冗余的弃用别名；确认废弃API时按模块划分迁入独立文件或直接清除。

### 2.3 提交前闭环验证

每次完成改动后，按固定顺序执行验证，任何一步有错误或警告都不算完成：

1. 运行 `moon fmt` 统一代码格式。
2. 运行 `moon info` 更新 `pkg.generated.mbti`，逐行核对 `.mbti` 差异是否符合设计预期。
3. 运行 `moon check --deny-warn`（若面向 WasmGC 等特定后端，显式传入 `--target wasm-gc`），要求零错误、零警告。
4. 运行 `moon test` 执行全部黑盒与白盒测试；涉及快照变更时先人工核对差异再用 `moon test --update` 确认。
5. 若存在生成脚本、构建优化（如 `wasm-opt` / 压缩体积校验）或宿主集成测试，全部跑通并记录前后产物体积与耗时变化。

## 3. 现代 MoonBit（v1.0）写法规范

### 3.1 声明、类型与命名

- 泛型参数写在函数名前，使用 `fn[T] name(...)`；类型别名用 `type A = B`，包内符号别名用 `using`。
- 派生 trait 使用前置属性 `#derive(Eq, Debug)`，不使用后置 `derive(...)` 语法，也不用已废弃的 `derive(Show)`。需要面向用户格式输出时手动实现 `impl Show for T`。
- 标识符与参数名避开语言保留字（例如不使用 `member` 作为参数名，可改用 `member_name`），确保在 `--deny-warn` 下零提示。
- 模块常量使用 `UPPER_SNAKE_CASE`，类型使用 `PascalCase`，变量与函数使用 `snake_case`。协议魔数、字段标签与上限阈值统一定义为命名常量。

### 3.2 控制流与错误处理

- 使用 `guard cond else { ... }`、`guard expr is Pat else { ... }` 与 `x is Pat` 做前置校验与早退，保持主流程低缩进。
- 区间遍历用 `for i in 0..<n`，集合遍历用 `for item in items` 或 `for i, item in items`，无限循环用 `for ;;`（或 `while true`），不使用已移除的 `for { ... }`。
- 错误处理使用普通调用配合 `try ... catch { ... }`（`f!()` 与 `try?` 已移除）。需要将错误转为可选值时写 `try Some(expr) catch { _ => None }`，无需构造额外异常值。
- 捕获可能为抽象类型的子错误时用 `T::_` 或 `_`，避免直接匹配私有/半私有构造子触发 `alert_visibility` 警告。

### 3.3 资源生命周期与异步边界

- 无条件释放连接、锁或句柄统一使用 `defer resource.close()`。
- 仅在出错或异常提前退出时触发清理的场景（例如握手、认证、事务初始化中途失败），在资源创建后立即声明 `errdefer resource.close()`。不使用手写 `try { ... } catch { err => { cleanup(); raise err } }`，既消除 `fragile_catch_all` 警告，也避免遗漏异步取消路径。
- 只在函数内部真正发生协程挂起或任务调度时才标注 `async`。若底层 I/O 已由宿主运行环境（如 V8 JSPI）无缝挂起，协议客户端与业务方法保持同步签名，避免无谓的 CPS 状态机堆分配和 `unused_async` 警告。

### 3.4 字节、字符串与位模式

- 字符串拼接优先使用插值 `"prefix \{value}"` 与多行字面量，减少零散 `+` 串联与 `.to_string()` 噪音。
- 协议解码优先基于 `BytesView` 推进游标，而非把切片转成 `Array[Byte]` 再重组。复制切片统一用 `view.to_owned()`，子串查找用 `view.find(b"...")`，边界切片区分 `clamped_view` / `exact_view` / `get_view`。
- 二进制整数与定长报文头解析优先使用 bitstring 模式匹配，如 `[tag, i32be(len), .. rest]`、`[u16be(count), .. rest]`、`[u32le(word), ..]` 与 `[u64be(bits)]`，替代手工移位拼装：
  - `u16be` / `u32be` 需要转为有符号整数时使用 `.reinterpret_as_int()`。
  - `i16be` / `i32be` / `i64be` 直接绑定为对应有符号整数。
  - 模式匹配的剩余切片绑定为不可变视图 `.. rest`，需要移动游标时在外部声明 `let mut view = rest`。

```moonbit
fn read_frame(chunk : BytesView) -> (Byte, Bytes, BytesView)? {
  guard chunk is [tag, i32be(len), .. rest] else { return None }
  if len < 4 || rest.length() < len - 4 {
    return None
  }
  let n = len - 4
  Some((tag, rest[:n].to_owned(), rest[n:]))
}

fn build_packet(head : Byte, label : String) -> Bytes {
  let buf = @buffer.Buffer(capacity=5 + label.length())
  buf.write_byte(head)
  buf.write_int_be(label.length())
  buf.write_string_utf8(label)
  buf.to_bytes()
}
```

### 3.5 标准库复用与性能

- 编解码、文本解析与容器操作优先复用 `moonbitlang/core`（如 `encoding/base64`、`encoding/hex`、`encoding/utf8`、`encoding/percent` 与 `string::parse_*`），不手工重写校验脆弱的字符转换或进制解析；特别留意外层契约差异（例如 `base64.decode` 默认允许无填充输入，若协议要求严格 4 字节对齐需在入口显式校验长度）。
- FIFO 队列使用 `@deque.Deque` 的 `push_back` / `pop_front`（均摊 $O(1)$），禁用 `Array::remove(0)`（$O(n)$ 搬移）。
- 已知大致长度的缓冲区和字符串构筑器显式传入容量提示：`@buffer.Buffer(capacity=...)`、`StringBuilder(capacity=...)`。向 `Buffer` 写入 UTF-8 字符串或整数文本时直接调用 `buf.write_string_utf8(...)`，避免先生成临时 `@utf8.encode(...)` 字节数组；需要注意 `StringBuilder(capacity=...)` 的容量提示按 UTF-16 code unit 计数。
- 空容器构造使用 `Array()`、`@buffer.Buffer()`、`StringBuilder()`、`@deque.Deque([])`。只读常量查找表优先用 `ReadOnlyArray[T]`；定长工作数组与跨宿主边界数组使用 `FixedArray[T]`。
- 位运算统一用中缀运算符 `<<`、`>>`、`&`、`|`、`^`，取代旧式 `.shl()` / `.lsr()` / `.land()` / `.lor()` / `.lxor()` 方法。
- `trait` 对象（`&Trait`）适合消除几十个上层辅助函数的泛型膨胀；若仅需零开销单态化且调用点极少，再使用 `fn[T : Trait]` 泛型参数。

## 4. 测试规范

- 测试只验证外部契约与真实回归：行为出错时必须失败，否则不写。不要为内部实现细节、诊断输出列表的精确成员（如断言导出列表“只能包含 X/Y”）、字段顺序或恒定不变的字面量写断言。
- 删除随功能一起废弃的测试：已移除的旧路由、旧示例、旧签名，以及只验证“某东西不存在”的测试不保留。
- 禁止测试专属的死代码：若生产函数、导出或分支只被测试引用，连同测试一起删除；不要为测试保留无用兼容分支。
- 合并重复用例：更强的用例已覆盖的等价输入直接删除；空输入、极值、非法输入、分片与错误清理各保留一条代表性用例即可。
- 生成物（常量表、命令构造器等）由生成脚本的 `--check` 校验漂移；测试只覆盖生成物的运行时行为，不重复写常量等于字面量的断言。
- 公开接口的行为测试放黑盒文件 `*_test.mbt`，验证模块从外部看来的契约；内部私有函数与不变量测试放白盒文件 `*_wbtest.mbt`。
- 测试文件内构造的 mock 或辅助结构体加上 `priv` 修饰，避免被识别为公开抽象类型而触发 `implicit_impl_as_method` 检查或污染包接口。
- 复杂结构体或格式化结果优先用 `inspect(expr, content="...")` 配合 `moon test --update` 维护快照；循环体、随机值或动态集合断言使用 `assert_eq` / `assert_true`。
- 通过 `pub(open) trait` 注入内存 mock 验证协议状态机、帧拼接与失败关闭（如校验 `errdefer` 后传输已关闭、发送了终止帧）。编写 mock 测试时注意死代码消除边界：不要让纯单元测试路径传递依赖需要宿主运行时提供的 `extern` 符号（如真实 socket/crypto FFI），否则独立的 `moon test` 运行器会因缺少宿主导入表而无法实例化。
- 编解码与解析器测试必须覆盖五类用例：空输入、有符号极值（如 `-9223372036854775808L` 防取反溢出）、非法字符/非法长度（确认不吞错）、逐字节或跨边界分片、错误退出时的资源关闭。
- 使用 `moon coverage analyze` 检查未覆盖分支，补齐异常与边界用例。

## 5. 代码审查流程与清单

审查按以下顺序推进，先保契约与正确性，再看性能与风格：

1. 先读 `pkg.generated.mbti` 差异，确认公开 API、类型可见性与错误签名变动合理且最小。
2. 逐块核对协议、数值与边界正确性：重点检查整数边界溢出（如 `-x` 对 `Int64::min_value`）、长度校验、字节序、协议帧尾与空值编码、异常吞没（如 `catch { _ => 0 }`）。
3. 审查资源生命周期与错误处理：连接/句柄创建后是否配对 `defer` 或 `errdefer`，错误分支是否泄露打开的资源，重试或调度器状态转换是否存在死循环（如已完成任务重新入队）。
4. 审查性能与产物体积：热路径是否出现切片转数组再转字节的双重拷贝、`Array::remove(0)` 队列、不必要的临时 `@utf8.encode`、无用 `async` 封装、循环内重复分配，以及无外部调用时是否能被树摇/DCE 消除。
5. 核对现代写法与代码质量：是否存在手写重复轮子（可由标准库或代码生成替代）、超过两处未抽取的重复逻辑、废弃语法、保留字参数或缺失的回归测试。

审查通过的硬性标准：

- 工作区所有成员执行 `moon check --deny-warn` 为 0 错误、0 警告。
- `moon fmt` 后工作区无未格式化改动，`.mbti` 差异已审阅。
- `moon test` 全量通过（无跳过或放宽断言），对应 Bug 修复附带回归测试。
- 存在构建优化或集成套件时，全套验证全部通过且产物体积无非预期回退。

## 6. 常用命令速查

| 命令 | 作用 | 执行时机 |
| --- | --- | --- |
| `moon fmt` | 按标准格式排版所有 `.mbt` 源码 | 每次提交或改动收尾前 |
| `moon info` | 根据当前源码更新各包 `pkg.generated.mbti` | 修改任何 `pub` 声明后 |
| `moon check --deny-warn` | 静态类型、死代码与废弃用法检查，警告视为错误 | 每步编码后与审查必跑 |
| `moon test` | 运行黑盒（`*_test.mbt`）与白盒（`*_wbtest.mbt`）测试 | 核心逻辑改动后 |
| `moon test --update` | 更新 `inspect` 快照测试的预期输出 | 确认行为变化合理时 |
| `moon test --target wasm-gc` | 在 WasmGC 目标下执行全部单元测试 | 涉及 WasmGC / 宿主适配项目时 |
| `moon coverage analyze` | 生成测试覆盖率分析报告 | 补齐边界测试与代码审查时 |
| `moon build --release` | 生成发布模式构建产物（可附加 `--target wasm-gc`） | 验证可发布产物与体积回归前 |
