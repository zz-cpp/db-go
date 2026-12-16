#import "@preview/ilm:2.1.1": *

#show: ilm.with(
  raw-text: (font: "DejaVu Sans Mono"),
  title: [db-go 学习记录],
  date: datetime(year: 2026, month: 12, day: 3),
  cover-page: none,
  table-of-contents: none,
  chapter-pagebreak: false,
  bibliography: none,
)

= 0105 答疑 · 空键、空值和删除记录

0105 的 `Entry` 应能表示零长度的键和值。0102 用长度字段描述键和值。0103 用 `deleted` 区分记录类型。0105 加上校验和，官方 `TestEntryEncode` 明确要求 `Entry{key: []byte("k1"), deleted: true}` 编成值长度为 0 的记录，并能成功解码。本地 `TestEntryRecordFormat` 还要求普通写入的空键、空值四种组合都能编解码。#link("https://trialofcode.org/database/0102_kv_encode/")[0102] · #link("https://trialofcode.org/database/0103_log_rw/")[0103] · #link("https://trialofcode.org/database/0105_checksum/")[0105]

官方 `TestKVBasic` 使用非空键和值。0105 参考解通过 `string(key)` 查表，通过 `bytes.Equal` 判断值是否改变。临时实验确认参考解能写入并重放空键和空值。当前 `KV.Set` 的空键检查属于本项目现有的接口选择。若将非空键定为 `KV` 的正式契约，`Set`、`Get`、`Del` 和日志重放对该规则的处理都需要明确。`Entry` 的表示不变式描述一条日志记录能表示的状态。#link("https://web.mit.edu/6.102/www/sp26/classes/07-abstraction-functions-rep-invariants/#rep-invariant-and-abstraction-function")[MIT 6.102 · Rep invariant and abstraction function]

== Go 语言机制补充

`len([]byte(nil))` 和 `len([]byte{})` 都是 0，`bytes.Equal` 也认为它们的字节内容相等。对同一个 `k`，`Set(k, nil)` 记录 `vlen=0, deleted=0`，重放后 `Get(k)` 返回 `ok=true`。`Del(k)` 记录 `vlen=0, deleted=1`，重放后 `Get(k)` 返回 `ok=false`。解码时，一条有效的零载荷记录仍有完整的 13 字节头。`io.EOF` 对应尝试读取下一条记录时连第一个头字节都读不到。

计算 CRC32 时，空键的长度字段是四个 `00`，键数据占零字节。`nil`、`[]byte{}`、`[]byte("")` 都得到相同的编码。对 `key=nil, val=[]byte("v"), deleted=false`，校验和的输入为 `00 00 00 00 | 01 00 00 00 | 00 | 76`。计算结果以小端存为 `da 6f b0 91`，与 `TestEntryRecordFormat` 的空键用例一致。

0105 使用 CRC-32/IEEE。`crc32.ChecksumIEEE` 对校验和前缀之后的字节计算 `uint32`。空键例得到 `0x91b06fda`，再用小端编码为四字节。Go 的 `crc32.IEEE` 多项式常量采用反射表示 `0xedb88320`。用 Go 标准库重算的结果与 Python `zlib.crc32` 一致。

== 开源引擎的选择

- LevelDB 接受任意零长度键或值。测试分别覆盖空键读写与已有键改存空值。`WriteBatch` 写入用 `kTypeValue`，删除用 `kTypeDeletion` 并仅携带键。#link("https://github.com/google/leveldb/blob/main/db/db_test.cc#L540-L558")[边界测试] · #link("https://github.com/google/leveldb/blob/main/db/write_batch.cc#L98-L109")[记录编码]
- bbolt 的 `Bucket.Put` 拒绝零长度键，允许零长度值。`Get` 可以区分键存在且值为空，以及键缺失。#link("https://github.com/etcd-io/bbolt/blob/main/bucket.go#L525-L548")[Put] · #link("https://github.com/etcd-io/bbolt#using-keyvalue-pairs")[使用说明]
- RoseDB 的 `Batch.Put` 同样拒绝空键，允许空值。普通写入用 `LogRecordNormal`，删除用 `LogRecordDeleted`。#link("https://github.com/rosedblabs/rosedb/blob/main/batch.go#L119-L145")[Put] · #link("https://github.com/rosedblabs/rosedb/blob/main/batch.go#L222-L251")[Delete]

== 本次操作与当前状态

当前工作树的定点测试在 `kv.go:149`、`:198` 编译失败。`Entry` 新增字段后，两处位置式字面量需要同步调整。临时副本仅将两处改成字段名写法，重新运行 `TestEntryRecordFormat`，三个涉及空载荷字段的子用例都在编码字节断言失败。当前编码给头部预留了 12 字节，规格给 `deleted` 另留 1 字节，合计 13 字节。参考解的 `TestEntryEncode` 和临时的空键空值重放用例均通过。0105 仍在实现中。
