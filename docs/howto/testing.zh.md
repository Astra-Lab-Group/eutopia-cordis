# 测试

[English](testing.md) | 中文

如何测试这份契约的一个实现：不变量断言什么，以及一个测试套件必须能展示什么。

## 范围

这是一篇 how-to，对象是一份实现的测试：每条不变量要求的断言、这些断言的形状、以及套件
必须能复现的故障。测试框架的选择属于实现者。

## 一个套件必须证明什么

[组合](../reference/composition.zh.md)中的六条不变量，各有一条断言：

| 不变量 | 断言 |
|:--|:--|
| 无效应缺少逆 | `an effect's revert withdraws the binding it provided` |
| 逆按相反顺序复合 | `two registered inverses run in reverse registration order` |
| 每个实例有自己的累积器 | `unloading one instance leaves its sibling loaded` |
| 卸载先停止提供 | `a provider's own binding is unreadable from its first inverse` |
| 分类是完备的 | `every declarer of a changed key is notified` |
| 写入可交换 | `two writes to distinct keys read back the same in either order` |

套件还带着另外四条子句的断言，因为契约陈述了它们，而断言是把实现钉在它们上的唯一办法：

| 子句 | 断言 |
|:--|:--|
| 读解析到装载时提交的视图 | `a read during unload sees the view committed at load, not the live table` |
| realm 收窄一个上下文能解析什么 | `ctx-isolate gives two contexts the same binding for one realm` |
| 拦截改变所见的元数据，不改变所解析的绑定 | `ctx-intercept changes the metadata seen, not the binding resolved` |
| 装载顺序不受约束 | `a component activates when its dependency appears, in any declaration order` |

**一个没有测试第六条而通过的套件，没有在测试这份契约。** 那条是一个修改共享表的实现
无法通过的。

## 测试一个效应

```scheme
(test-group "an effect reverts"
  (let* ((ctx (root-context))
         (before (ctx-observable ctx))
         (revert (ctx-effect ctx
                             (lambda ()
                               (ctx-provide ctx 'x 1))
                             "provide-x")))
    (test-assert "key is present while loaded" (ctx-ref ctx 'x))
    (revert)
    (test-equal "table restored" before (ctx-observable ctx))))
```

`ctx-provide` 返回撤销该绑定的函数；`ctx-effect` 返回撤销整个效应的函数。**不存在单独的
withdraw 或 unload 操作**——两者都是执行那次改动的效应的逆。

`ctx-observable` 是测试辅助函数，不属于契约。它读取依赖键及其值。**断言的是观测等价**，
不是逐字节相等：一个移动了的内部计数器不是失败。

## 测试生命周期

```scheme
(test-group "a dependent unloads before its provider"
  (let* ((ctx (root-context))
         (order '()))
    (let ((stop-counter (ctx-use ctx counter-component '()))
          (stop-reporter (ctx-use ctx reporter-component '())))
      (ctx-on-unload ctx 'counter (lambda () (set! order (cons 'counter order))))
      (ctx-on-unload ctx 'reporter (lambda () (set! order (cons 'reporter order))))
      (stop-counter)
      (test-equal "reporter first" '(counter reporter) order))))
```

`ctx-on-unload` 是仅供测试的观察钩子：它登记一个在组件逆函数之前运行的回调。它不属于
实现必须向用户暴露的契约。期望的顺序是 reporter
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

`ctx-on-classify` 是仅供测试的观察钩子。它观察分类，不执行分类。**一个被分类遗漏的组件在行为上看不出来**——
它只是永远不激活——所以这条断言是抓住它的唯一方式。

## 测试交换律

对同一个上下文的两个不同键的两次写入，以任一顺序必须得到相同结果。写下两种顺序，比较
观察者能看到的东西：

```scheme
(define (write-both order)
  (let ((ctx (root-context)))
    (for-each (lambda (k) (ctx-provide ctx k k))
              order)
    (observable ctx)))

(test-group "writes to distinct keys commute"
  (test-equal "same observable state"
    (write-both '(x y))
    (write-both '(y x))))
```

这条测试在一个修改共享表的实现上失败：第二次写入干扰了第一次，两种顺序留下不同的结构。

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
