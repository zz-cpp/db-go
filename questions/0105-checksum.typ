#set document(title: "0105 校验和与日志恢复")
#set page(paper: "a4", margin: 22mm, numbering: "1 / 1")
#set text(font: "Noto Sans CJK SC", lang: "zh", size: 11pt)
#let teal = rgb("#146b69")
#let question(n, prompt, answer) = block(width: 100%, breakable: false)[
  #grid(
    columns: (10mm, 1fr),
    text(fill: teal, weight: "bold", n), prompt,
  )
  #block(inset: (left: 10mm, top: 3mm), width: 100%, height: auto)[
    #text(fill: teal, size: 9pt)[我的回答]
    #answer
  ]
  #line(length: 100%, stroke: 0.5pt + rgb("#c7d7d6"))
]
= 0105 · 校验和与日志恢复

#question("01", [每次写入日志后都调用了 `fsync()`，为什么还需要校验和？])[
  fsync 是将内存中的内容同步到disk中。 但是实际上 disk 的同步并没有不会保证，如果不在同一个sector。并且校验和还可以用来检查是否发生了位翻转。
]
#v(1fr)
#question("02", [为什么一条记录的实际长度与预期长度一致，内容仍可能不完整？])[
  因为文件长度是通过元信息来判断的，对于一个文件来说也就是他的innode。这与文件的内容并一定是放置在同一个sector中的。
]
#v(1fr)
#question("03", [为什么计算校验和时还要包含键长度、值长度和删除标志？])[
  以key 的长度为例子：
  1. 可能发生key value 过长， 要去read key self。
  2. key 的长度 会去用来申请内存，如果不检查可能会发生申请一个巨长的内存。

]
#v(1fr)
#question("04", [读取下一条记录的头部时遇到 `io.EOF`，与读取非空 Value 时遇到 `io.EOF`，为什么含义不同？])[
  前者说明记录已经读完了，后者是head 部分已经读取到了，但是value 不符合head 里的信息，可以判断为 这条记录已经损坏了。
]
#v(1fr)
#pagebreak()
= 0105 · 解码与回放

#question("05", [为什么 `Entry.Decode()` 要报告校验失败，而 `Log.Read()` 可以处理这个错误并向调用者返回空错误？])[
  log.Read 会根据Decode 的行为来判断，当前的log 是否读取正确， 以及log 是否读取完毕。而Decode 只负责具体的从文件中读取entry, 他的目标是这一次的操作。
]
#v(1fr)
#question(
  "06",
  [遇到损坏的尾部记录时，为什么 `Log.Read()` 应返回 `true, nil`？如果返回 `false, nil`，`KV.Open()` 接下来会做什么？],
)[
  1. (true, nil) 表明 读取完成，这是当前实现选择的一种策略，如果遇到某些错误，会直接停止读取，但是已经读取的是安全和有效的
  2. false nil , 表明此次读取完成，并且没有读取完毕需要继续读取， 会继续调用 Read
]
#v(1fr)
#question("07", [为什么校验和可以检测数据损坏，却无法单靠它恢复原始数据？])[
  1. 因为无法根据结果找到输入，这是单向的映射。且可能会出现不同的输入校验和的结果是一致的
]
#v(1fr)

// 以下为批改与参考解答。
#import "@preview/cetz:0.5.2"
#let diagram(body) = align(center, cetz.canvas(length: 1cm, body))
#let mint = rgb("#def1ed")
#let sand = rgb("#ffead5")
#let neutral = rgb("#e9edf2")
#let cell(x, y, w, label, color: mint) = {
  import cetz.draw: *
  rect((x,y), (x+w,y+0.76), fill: color, stroke: white + 0.8pt)
  content((x+w/2,y+0.38), text(size: 9pt, label))
}
#pagebreak()
#let review(title, score, feedback, solution) = block(width: 100%, above: 1.4em, breakable: false)[
  #text(fill: teal, weight: "bold", size: 13pt)[#title #h(1fr) #score / 10]
  #block(width: 100%, fill: rgb("#eef6f5"), inset: 8pt)[*点评*　#feedback]
  *参考解答*　#solution
]
= 0105 · 批改与参考解答

*总分 54 / 70*　你能根据读取位置解释 EOF，也理解校验和碰撞。建议优先复习第 03 题，再回看第 01、06 题，分别梳理断电时机和调用者的执行顺序。

#review[01　持久性与原子性][7][
  你注意到了跨扇区写入和位翻转。还需要区分两个时刻：开始同步和同步成功返回。
][
  `Write()` 返回后，数据可能仍在系统缓存中。即使每次写入都调用 `Sync()`，断电也可能发生在写入途中或同步完成前。这时磁盘上可能只留下半条记录。

  在存储系统遵守持久化保证的前提下，`Sync()` 成功返回意味着此前的写入已持久化。它不能保证中途断电时整条记录要么全部写入，要么完全没有写入。恢复时，数据库通过长度和校验和检查识别残缺记录，只回放通过检查的记录。
  #diagram({
    import cetz.draw: *
    cell(0,0,4,[Write() 执行中],color: sand)
    cell(4,0,3,[等待同步],color: sand)
    cell(7,0,4,[Sync() 执行中],color: sand)
    cell(11,0,3.6,[同步成功返回后])
    line((0,-0.14),(14.6,-0.14),mark: (end: ">"),stroke: teal + 0.7pt)
    for (x,t) in ((2,"A"),(5.5,"B"),(9,"C"),(12.8,"D")) {
      circle((x,-0.14),radius: 0.055,fill: teal,stroke: none)
      content((x,-0.46),text(size: 9pt,t))
    }
  })
  A、B、C 任一时刻断电，记录都可能不完整。到 D 时，本次同步已成功。
]

#review[02　文件长度与内容完整性][9][
  你抓住了文件元数据与内容可能分别更新这一点。术语拼作 `inode`。结论也适用于不了解具体磁盘布局的情况。
][
  假设追加 1000 字节后断电。重启时文件长度可能已经增加 1000 字节，前 500 字节是预期数据，后 500 字节却全是零。`io.ReadFull` 能读够 1000 字节，仍然无法证明这些字节就是当初写入的内容。
  #diagram({
    cell(0,0.82,2.6,[预期],color: neutral)
    cell(2.6,0.82,12,[1000 字节有效数据])
    cell(0,0,2.6,[断电后],color: neutral)
    cell(2.6,0,6,[500 字节有效数据])
    cell(8.6,0,6,[500 字节零值],color: sand)
  })
]

#pagebreak()
= 0105 · 记录格式与解码

#review[03　校验和的覆盖范围][4][
  你指出了长度损坏可能导致过量分配。这里还要解释两个问题：字段如何决定记录含义，以及校验发生在内存分配之前还是之后。
][
  假设载荷始终是 `abcde`，只有两个长度字段发生变化。

  #table(
    columns: (1.3fr, 1fr, 1fr, 1fr, 1fr), align: center,
    stroke: 0.5pt + rgb("#c7d7d6"),
    table.header([记录], [keyLen], [valLen], [键], [值]),
    [原始], [2], [3], [`ab`], [`cde`],
    [损坏后], [3], [2], [`abc`], [`de`],
  )

  两行的载荷完全相同。只校验载荷就无法发现键和值的分界已改变。同理，写入空值 `Set("k1", "")` 和删除 `Del("k1")` 可以有相同的载荷，只有删除标志不同。

  因此 `crc32.ChecksumIEEE(data[keyLenOffset:])` 覆盖两个长度、删除标志、键和值。凡是决定这些字节如何被解释的字段，都需要受到保护。

  *分配风险*　当前 `Decode()` 先执行 `make([]byte, keyLen)`，读完载荷才验证 CRC32。要避免损坏的长度引发过量分配，需要在分配前另做边界检查。
  #diagram({
    import cetz.draw: *
    cell(0,0,2.6,[CRC32 · 4 B],color: neutral)
    for (i,t) in ("keyLen · 4 B","valLen · 4 B","标志 · 1 B","key","value").enumerate() {
      cell(2.6+2.4*i,0,2.4,t)
    }
    line((2.6,-0.05),(2.6,-0.2),(14.6,-0.2),(14.6,-0.05),stroke: teal + 0.8pt)
    content((8.6,-0.5),text(size: 9pt,fill: teal)[CRC32 覆盖范围 · 从偏移 4 到记录末尾])
  })
]

#review[04　同一个 EOF 的两种含义][10][
  你准确抓住了关键：遇到文件末尾时，当前记录是否已经开始读取。
][
  读取下一条记录头时，如果一个字节也没读到，`io.EOF` 表示正常结束。如果只读到部分头部，`io.ReadFull` 会返回 `io.ErrUnexpectedEOF`。

  一旦头部声明还有非空值要读，哪怕值的第一个字节都没读到，当前记录也已经开始。因此 `readField` 要把此时的 `io.EOF` 转成 `io.ErrUnexpectedEOF`。
]

#pagebreak()
= 0105 · 回放与恢复

#review[05　各层如何定义成功][8][
  你区分了单条记录与整段日志。再说明本章采用的故障假设，就能解释为什么上层可以处理这个错误。
][
  `Entry.Decode()` 必须交付一条完整、校验通过的记录，校验失败就返回 `ErrBadSum`。本章假设断电只影响最后一次未完成的追加，因此 `Log.Read()` 可以把失败处视为有效日志的终点，返回 `true, nil`。

  `KV.Open()` 已回放此前的有效记录，可以成功结束。其他读取错误仍应向上传播。单凭校验失败，无法证明损坏一定发生在最后一条记录。
  #diagram({
    import cetz.draw: *
    cell(0,0,3.2,[Entry.Decode()],color: sand)
    cell(5.8,0,3,[Log.Read()])
    cell(11.3,0,3.3,[KV.Open() 成功])
    for (x,y,t) in ((3.2,5.8,"ErrBadSum"),(8.8,11.3,"true, nil")) {
      line((x,0.18),(y,0.18), mark: (end: ">"),stroke: teal + 0.7pt)
      content(((x+y)/2,0.55),text(size: 8pt,t))
    }
  })
]

#review[06　返回之后，调用者先做什么][6][
  你正确解释了停止回放的条件，也知道循环会继续。遗漏的是下一次调用 `Read` 之前，`KV.Open()` 会先把当前 `ent` 应用到内存。
][
  `true, nil` 让循环在修改内存前退出。`false, nil` 则承诺 `ent` 可用，调用者会先写入或删除对应的键，再读取下一条记录。

  例如，第一条记录是 `Set("k1", "v1")`，第二条校验失败。循环复用同一个 `ent`，而 `Decode()` 只在校验成功后更新它。误返回 `false, nil` 会让第一条记录再执行一次。重复写入相同值不改变最终结果，所以原测试仍能通过。
  #diagram({
    import cetz.draw: *
    cell(0,0,3,[false, nil],color: sand)
    cell(4,0,5.6,[先把 ent 应用到 kv.mem],color: sand)
    cell(10.6,0,4,[再调用 Read()])
    for x in (3,9.6) {
      line((x,0.38),(x+1,0.38),mark: (end: ">"),stroke: teal + 0.7pt)
    }
  })
]

#review[07　校验和为什么无法还原数据][10][
  你指出了不同输入可能产生相同结果。用“多对一映射”更准确，也避免把 CRC32 与密码学上的单向性混淆。
][
  CRC32 只有 $2^32$ 种输出，而仅 5 字节的输入就有 $2^40$ 种。根据鸽巢原理，必然有不同输入共享同一校验和。校验不符能说明记录存在问题，却不能唯一确定原始字节。校验相符也不能完全排除碰撞。
]
