#import "@preview/ilm:2.1.1": *

#show: ilm.with(
  raw-text: (font: "DejaVu Sans Mono"),
  title: [db-go 学习记录],
  date: datetime(year: 2026, month: 11, day: 29),
  cover-page: none,
  table-of-contents: none,
  chapter-pagebreak: false,
  bibliography: none,
)

= 0104 练习框架 · 日志同步

项目路径 `db-go/project` 在本机不存在。根据已完成的 0103 和题目索引，采用 `../db-web/db_project/0104/` 的 starter，并与上游副本核对。

`Log.Open` 接入 `createFileSync`。Unix 版本同步日志所在的父目录，非 Unix 版本沿用 `os.OpenFile`。上游先取文件名再求父目录，对带目录的日志路径会同步当前目录。迁入时让 `syncDir` 接收完整文件路径，并用 `filepath.Dir` 取得父目录。

== Go 语言机制补充

`//go:build unix` 和 `//go:build !unix` 在编译时决定哪个文件提供 `createFileSync`。目录同步处理日志文件的目录项。每条记录的文件内容由 `Log.Write` 练习处理。

== 本次操作与当前状态

`TestKVBasic` 和 `TestEntryEncode` 在 0103 与 0104 的作者测试中相同，项目已有对应测试。迁入前后，全仓测试、构建和静态检查均通过。额外验证了 Windows 交叉构建、临时目录中日志的创建和重开，以及 `syncDir` 在父目录不存在时返回对应路径的错误。

`Log.Write` 保留 0103 的写入行为，新增的 `TODO` 要求写入成功后同步日志，并返回写入或同步的错误。常规的关闭重开测试验证日志重放，无法证明写入后已经同步到持久介质。0104 当前处于框架就绪阶段。

= 0104 答疑 · 跨平台同步与组提交

*文件同步用同一个 Go API。同步提交会让当前请求等到自己的 WAL 持久化，等待期间数据库仍可以继续做其他工作。*

== 各平台怎么同步

0104 有两个同步对象。*日志文件*存放 `Set`、`Del` 的记录，追加之后由 `log.fp.Sync()` 同步。*父目录*记录文件名指向哪个文件，创建 WAL 时要考虑这个名字断电后能否找回来。例如 Linux 明确要求用单独的目录 `fsync` 来保证目录项也被同步。#link("https://man7.org/linux/man-pages/man2/fsync.2.html#DESCRIPTION")[Linux `fsync(2)`]

- *Linux* 走 `os_unix.go`。Go 的 `File.Sync()` 调用 `fsync`，项目的 `createFileSync` 另外打开并同步父目录。#link("https://go.dev/src/internal/poll/fd_fsync_posix.go")[Go 源码]
- *macOS* 在 Go 里叫 `darwin`，也走 `os_unix.go`。Go 的 `File.Sync()` 优先用 `F_FULLFSYNC`，请求存储设备把自己的缓存也刷下去。遇到 `ENOTSUP` 时回退到 `fsync`。#link("https://go.dev/src/internal/poll/fd_fsync_darwin.go")[Go 源码]
- *Windows* 走 `os_other.go`。在共用的 `Log.Write` 里调用 `File.Sync()`，Go 会用 `FlushFileBuffers` 同步日志文件。当前 Windows 的 `createFileSync` 只打开或创建文件，父目录持久化需要按 Windows 的语义单独确认。#link("https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-flushfilebuffers")[微软文档]
- *其他系统*看 Go 的构建标签。实际用 `go list` 核对过，FreeBSD 走 `unix`，Plan 9 走 `!unix`。对新目标，仍用 `File.Sync()` 同步文件，再按目标系统和文件系统核实目录项的持久化语义。构建选择只能验证编译时选了哪个文件。

#block(breakable: false)[
  可以用下面的命令在 Linux 上检查 macOS 构建会选哪个文件。

  ```sh
  GOOS=darwin GOARCH=arm64 go list -f '{{.GoFiles}}' ./internal/db/
  ```
]

所以 0104 的 `Log.Write` 只写一份。`Write` 成功后调用 `Sync`，两步的错误都返回给调用者。平台差异已经由 Go 标准库和 `createFileSync` 各自处理。

== 等磁盘会慢，但等待可以重叠

你的 OS 直觉是对的。A 调用 `Sync` 后，发起调用的 goroutine 等待内核返回，Go 仍能调度其他 goroutine。有并发控制的 DBMS 可以继续读取已提交的数据、执行其他事务，或准备下一批日志。*内核通知 I/O 完成，让 A 有机会继续运行。A 能否返回提交成功，取决于覆盖它那条日志的同步是否成功。* 即使把刷盘交给后台 goroutine，A 在同步提交模式下也要等它的结果。#link("https://go.dev/doc/faq#goroutines")[Go FAQ] · #link("https://www.postgresql.org/docs/current/wal-async-commit.html")[PostgreSQL 提交语义]

成熟数据库用*组提交（group commit）*摊薄同步成本。假设 A、B、C 三个请求几乎同时到达，一次磁盘同步耗时 2 ms。

1. 按顺序把 A、B、C 的 WAL 记录写入文件，记住这批的末尾。
2. 做一次 `Sync`。等待期间，数据库可以准备下一批 D、E。
3. 同步成功后，把已确认持久化的位置推进到 C，再让 A、B、C 返回成功。D、E 等覆盖自己的同步完成。

三次串行同步的示例成本是 6 ms，组提交只需这一次约 2 ms 的同步，另有排队和写入开销。*每个请求依然要等到覆盖自己的同步完成，同一次同步可以确认多笔请求*，所以吞吐量可以提高。提交时先同步顺序写入的日志，表和索引的数据页就可以稍后写回，崩溃后用 WAL 重做。若业务接受断电后丢掉最近一批已返回成功的事务，还可以选择异步提交，提前返回。#link("https://www.postgresql.org/docs/current/wal-intro.html")[PostgreSQL WAL 与组提交] · #link("https://www.postgresql.org/docs/current/wal-async-commit.html")[异步提交]

放回 `db-go`，0104 里的每个 `Set` / `Del` 就是一次独立的持久化操作。先把 *追加 WAL → `Sync` 成功 → 更新 `mem` → 返回成功* 这条顺序写清楚。将来做组提交时，可以让多次操作共享中间那次 `Sync`。

= 0104 答疑 · 本地项目的组提交与其他持久化方案

本机 `~/project` 里的 *LevelDB 和 GoLevelDB 都有组提交*。判断时看谁在组批、谁在等结果。组提交由引擎收集多个独立请求，让它们共享一次同步。显式 `Batch` 由一个调用者决定哪些操作一起提交。

== 本地源码

- *GoLevelDB* 的 `writeLocked` 从 `writeMergeC` 收集其他写者。`sync = sync || incoming.sync` 让组内任一同步请求带动整组做一次 `journalWriter.Sync()`。被合并的调用者通过 `writeAckC` 等结果。入口在 `goleveldb/leveldb/db_write.go` 的 `writeLocked` 和 `putRec`。
- *LevelDB（C++）* 的队首用 `BuildBatchGroup` 合并后续请求、追加 WAL、按需执行一次 `Sync`，再唤醒同组写者。与 GoLevelDB 的一个具体差别是，异步队首遇到同步请求时会停止收编。入口在 `leveldb/db/db_impl.cc` 的 `DBImpl::Write` 和 `BuildBatchGroup`。
- *RoseDB 和 LotusDB* 的本地前台写入路径处理调用者自己的 `Batch`。一次 `Commit` 把这一批记录和完成标记交给 `WriteAll`，各自的提交代码再按条件调用 `Sync`。两者使用的 `wal v1.3.8` 中，`WriteAll` 本身不按 `Sync` 或 `BytesPerSync` 选项同步新写的批次。可查 `rosedb/batch.go` 的 `Batch.Commit`、`lotusdb/memtable.go` 的 `putBatch` 和 WAL 依赖的 `WriteAll`。
- *本机的 SQLite* 在 WAL 模式下同时只允许一个写者。使用 `synchronous=FULL` 时，每个写事务提交都会同步 WAL。一个事务内可以放多条 SQL。#link("https://www.sqlite.org/wal.html#performance_considerations")[SQLite WAL]

两种 LevelDB 的写入选项默认都关闭 `Sync`。默认请求也能合并写 WAL，调用者可以打开 `Sync` 来要求返回前完成持久化。

== 主流系统怎么做

- *PostgreSQL* 在并发事务之间共享 WAL 刷盘。`commit_delay=0` 时也可以形成组提交，因为上一次刷盘期间会积累新的等待者。#link("https://www.postgresql.org/docs/current/wal-configuration.html")[WAL 配置]
- *MySQL / InnoDB* 有 binlog 组提交。`sync_binlog=1` 表示每个 binlog 提交组同步一次。InnoDB redo 的持久化另由 `innodb_flush_log_at_trx_commit` 控制。#link("https://dev.mysql.com/doc/refman/8.4/en/replication-options-binary-log.html")[MySQL 8.4 binlog 文档]
- *RocksDB* 由写队列的组长为整组写 WAL。当启用流水线写入时，下一组可以写 WAL，同时前一组还在更新 MemTable。#link("https://github.com/facebook/rocksdb/wiki/Pipelined-Write")[RocksDB 流水线写入]
- *Redis* 开启 AOF 后，`appendfsync always` 也可以让一批命令共享刷盘。`everysec` 则让刷盘周期化，故障时可能丢失近期已经回复成功的写入。#link("https://redis.io/docs/latest/management/persistence/")[Redis AOF]

== 除了组提交还能怎么做

1. *调用者自己批量提交。* 把 100 次写放进一个 SQL 事务或一个同步 `WriteBatch`，只在批次提交时等待持久化。单客户端串行等待每次写入时，这个方法也有效，整个批次共享一次提交结果。#link("https://github.com/facebook/rocksdb/wiki/Basic-Operations")[RocksDB WriteBatch]
2. *异步提交。* 先回复成功，再由后台刷 WAL。PostgreSQL 的 `synchronous_commit=off` 就是这个方案。它减少了请求等待时间，代价是崩溃时可能丢失已确认的尾部事务。#link("https://www.postgresql.org/docs/current/wal-async-commit.html")[PostgreSQL 异步提交]
3. *降低单次同步成本。* 例如，用 `fdatasync` 省去和后续读取无关的元数据同步。某些系统也可以用 `O_DSYNC`，把同步要求放进写调用里。是否更快取决于文件系统和硬件。#link("https://man7.org/linux/man-pages/man2/fsync.2.html#DESCRIPTION")[Linux 同步语义] · #link("https://www.postgresql.org/docs/current/runtime-config-wal.html#GUC-WAL-SYNC-METHOD")[PostgreSQL `wal_sync_method`]
4. *改变持久化结构。* bbolt 用写时复制，把修改写入新页并同步，再写入并同步指向新版本的元数据页。它靠切换版本来提交，仍要等持久化完成。#link("https://github.com/etcd-io/bbolt")[bbolt 实现说明]

从 0104 往后看，GoLevelDB 最贴近现有代码。它在 `writeJournal` 中做的依然是先写再同步，新增的机制是提交前怎么收集其他调用者，以及完成后怎么把结果交还给他们。当前 `db-go` 仍是逐次写入的练习框架。

= 0104 实现与验证

`Log.Write` 先写入编码后的记录，写入成功后同步日志文件。写入或同步出错时，函数返回相应的错误。使用提交前已跟踪的模块配置，全仓构建、静态检查和测试均通过。

上游 0103 与 0104 的测试文件只有包名差异。关闭重开的用例验证日志重放。临时移除 `Log.Write` 的文件同步后，本地数据库包测试仍全部通过。`TODO(阶段末)` 核对每条日志的同步调用及失败分支是否需要专项测试。

= 0105 练习框架 · 日志校验和

核对 0105 的两个 starter 副本后，将校验和样例迁入 `kv_entry_test.go`，将日志尾部截断和校验和不符的恢复用例迁入 `kv_test.go`。原有的长度边界、短读和防止表示暴露用例继续使用固定字节样例，样例已调整为 0105 的记录格式。

题目落在 `Entry.Encode`、`Entry.Decode` 和 `Log.Read` 旁，加入 starter 中声明的 `ErrBadSum`。三个函数保留 0104 的函数体，练习从这里开始。

`go build ./...` 和 `go vet ./...` 通过。`go test -count=1 ./internal/db/` 确认现有 `TestKVBasic` 通过。0105 样例缺少校验和前缀，截断用例收到 `unexpected EOF`，损坏用例仍重放了第二个键。这些断言已经执行，作为 0105 的红基线。
