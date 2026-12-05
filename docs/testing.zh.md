# 测试

[English](testing.md) | 中文

如何测试这份契约的一个实现：不变量断言什么，以及一个测试套件必须能展示什么。

## 范围

这是一篇 how-to。它覆盖契约要求的断言、这些断言的形状、以及套件必须能复现的故障。
它不规定测试框架。

## 一个套件必须证明什么

[组合](composition.zh.md)中的六条不变量，各有一条断言：

| 不变量 | 断言 |
|:--|:--|
| 无效应缺少逆 | 卸载后，上下文的依赖表等于装载前的那张 |
| 逆按相反顺序复合 | 两个已登记的效应，其逆函数按相反顺序运行 |
| 每个实例有自己的累积器 | 卸载两个兄弟之一，另一个的状态完好 |
| 卸载先停止提供 | 依赖者的逆函数能读到那个键；一个新组件读不到 |
| 分类是完备的 | 每个声明了被改动键的组件恰好被重新分类一次 |
| 写入可交换 | 对两个不同键的写入，任一顺序得到同一张表 |

**一个没有测试第六条而通过的套件，没有在测试这份契约。** 那条正是共享可变表实现失败
的地方，而它是通过破坏内存失败的，不是通过返回错误的值。

## 测试一个效应

```scheme
(test-group "an effect reverts"
  (let* ((ctx (root-context))
         (before (ctx-snapshot ctx)))
    (ctx-effect ctx
                (lambda ()
                  (ctx-provide ctx 'x 1)
                  (lambda () (ctx-withdraw ctx 'x)))
                "provide-x")
    (test-assert "key is present while loaded" (ctx-ref ctx 'x))
    (ctx-unload! ctx)
    (test-equal "table restored" before (ctx-snapshot ctx))))
```

`ctx-snapshot` 返回可观测的表——依赖键及其值——不是内部表示。**断言的是观测等价**，
不是逐字节相等：一个移动了的内部计数器不是失败。

## 测试生命周期

```scheme
(test-group "a dependent unloads before its provider"
  (let* ((ctx (root-context))
         (order '()))
    (ctx-use ctx counter-component '())
    (ctx-use ctx reporter-component '())
    (ctx-on-unload ctx 'counter (lambda () (set! order (cons 'counter order))))
    (ctx-on-unload ctx 'reporter (lambda () (set! order (cons 'reporter order))))
    (ctx-unload! ctx)
    (test-equal "reporter first" '(counter reporter) order)))
```

`ctx-on-unload` 登记一个在组件逆函数之前运行的回调，仅供测试使用。期望的顺序是 reporter
在 counter 之前：依赖者在提供者停止提供之前先停止。

## 测试分类

```scheme
(test-group "classification reaches every dependent"
  (let* ((ctx (root-context))
         (seen '()))
    (ctx-use ctx a-component '())
    (ctx-use ctx b-component '())
    (ctx-on-classify ctx (lambda (name) (set! seen (cons name seen))))
    (ctx-provide ctx 'shared 1)
    (test-equal "both classified" '(b a) (sort seen symbol<?))))
```

`ctx-on-classify` 观察分类，它不执行分类。**一个被分类遗漏的组件在行为上看不出来**——
它只是永远不激活——所以这条断言是抓住它的唯一方式。

## 测试交换律

```scheme
(test-group "writes to distinct keys commute"
  (let* ((ctx (root-context))
         (a (derive ctx))
         (b (derive ctx)))
    (ctx-provide a 'x 1)
    (ctx-provide b 'y 2)
    (test-equal "same table either way"
      (ctx-snapshot (merge a b))
      (ctx-snapshot (merge b a)))))
```

这条测试在一个修改共享表的实现上失败，因为两个派生会写进同一个结构。

## 测试拒绝

拒绝是一个结果，不是异常：

```scheme
(test-group "an undeclared read does not compile"
  (test-assert "expansion fails"
    (not (compiles? '(lambda (ctx) (ctx-ref ctx 'not-declared))))))
```

键是动态的时候使用未检查形式，测试断言运行期错误：

```scheme
(test-assert "unknown key raises"
  (raises? (lambda () (ctx-ref/unchecked ctx 'absent))))
```

## 套件必须能复现的故障

一个实现要等到下列每一项都是一个通过的测试才算完成：

| 要复现的故障 | 测试 |
|:--|:--|
| 组件在依赖之前激活 | 扣住提供者；断言依赖者仍在等待 |
| 依赖者在自己的卸载期间读不到已撤销的键 | 断言逆函数成功且读到了键 |
| 效应的逆按登记顺序运行 | 登记两个，卸载，断言相反顺序 |
| 一次分类被遗漏 | 提供一个两个组件都声明的键；断言两者都被分类 |
| 并发写入破坏表 | 派生两次，以两种顺序写不同键 |

## 本文不决定什么

- 测试框架：任何能表达上述断言的都可以。
- `ctx-snapshot` 检查的内部表示：它被定义为可观测的表，因此表示不出现在测试里。
- 性能断言：不属于契约。
