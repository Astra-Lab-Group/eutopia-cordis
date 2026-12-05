# 编写组件

[English](authoring.md) | 中文

如何写一个组件：模块的形状、效应体、依赖如何声明，以及装载生命周期对你的要求。

## 范围

这是一篇 how-to。它假定[组合](composition.zh.md)中的契约已经读过。它不复述那份
契约，也不涉及装载器的内部。

## 组件的形状

一个组件是一个模块，导出一个值：一个组件定义。

```scheme
(define-module (eutopia clock)
  #:use-module (eutopia cordis)
  #:export (clock-component))

(define (clock-component ctx config)
  ;; 效应体
  ...)

(define clock-component*
  (component
    (name clock)
    (inject console)
    (body clock-component)))
```

| 部分 | 含义 |
|:--|:--|
| `name` | 它注册时使用的标识符 |
| `inject` | 它在激活前需要的依赖键 |
| `body` | 激活时以 `(ctx config)` 调用 |

**效应体每次激活调用一次。** 重载会再次调用它。它必须可以被重复调用。

## 效应体

效应体接收组件的上下文与配置，返回三种之一：

| 返回 | 含义 |
|:--|:--|
| 一个过程 | 逆函数；组件卸载时运行 |
| `#f` | 没有需要撤销的 |
| 一组过程 | 多个逆函数，按相反顺序运行 |

```scheme
(define (clock-component ctx config)
  (let ((timer (make-timer)))
    (start-timer! timer (config-interval config)
                  (lambda ()
                    ((ctx-ref ctx 'console) 'tick)))
    (lambda ()
      (stop-timer! timer))))
```

**每一处修改都经由 `ctx-effect`。** 效应体本身就在一个效应里运行，因此登记多项的
效应体可以一并返回它们；稍后才登记的——从一个定时器、从一个回调——必须各自用
`ctx-effect` 包起来。

```scheme
(define (watcher-component ctx config)
  (ctx-effect
    ctx
    (lambda ()
      (let ((handle (open-watch (config-path config))))
        (lambda () (close-watch handle))))
    "watch"))
```

## 声明依赖

声明的依赖决定效应体何时运行。声明键未全部满足的组件处于等待。

```scheme
(component
  (name rsi)
  (inject session llm judge)
  (body rsi-component))
```

**未列在这里的键不能被读取。** `ctx-ref` 是一个宏，在展开期对照这份列表检查键；
未声明的读取编译失败。

当键只在运行期才确定时：

```scheme
(ctx-ref/unchecked ctx (dynamic-key))
```

未检查形式是一次明示的豁免，在调用点读起来就是如此。

## 配置

配置作为第二个参数传入，已经求值完毕。它的形状是组件自己的事；没有需要另行声明的
schema。

```scheme
(define (clock-component ctx config)
  (let ((interval (config-ref config 'interval 1000)))
    ...))
```

**在构造时拒绝你处理不了的配置。** 一份非法配置应当在构造组件时失败，而不是在第一次
触发时。

## 读取依赖

```scheme
(ctx-ref ctx 'session)
```

读取解析的是**本组件装载时提交的视图**。该视图在这个组件自己的卸载期间仍然有效，
所以效应体的逆函数仍能读到它正向时用过的东西。

## 提供服务

```scheme
(define (session-component ctx config)
  (let ((service (make-session-service config)))
    (ctx-provide ctx 'session service)))
```

`ctx-provide` 本身是一个效应：组件卸载时绑定被撤销，而所有声明了 `session` 的组件
在那一刻被重新分类。

**同一个键提供两次是错误。** 一个可能被实例化两次的组件，必须让每个实例有自己的键
或自己的隔离域。

## 隔离

一个组件的两个实例在同一个键下会冲突。两者必须共存时，隔离那个键：

```scheme
(define isolated (ctx-isolate ctx 'console 'clock-a))
(ctx-ref isolated 'console)
```

两个给同一域标识符的上下文看到同一个绑定；不同域看到独立的绑定。

## 生命周期的要求

| 事件 | 组件看到什么 |
|:--|:--|
| 激活 | 声明的键全部可用时调用效应体 |
| 重载 | 旧的逆函数已运行，然后再次调用效应体 |
| 卸载 | 效应体的逆函数按相反顺序运行 |
| 依赖丢失 | 卸载开始；卸载期间声明的键仍可从提交的视图读取 |

**不要假设激活顺序。** 激活由依赖满足决定，不由声明顺序决定。

**不要跨激活持有状态。** 重载是一次全新的激活；必须存活的东西属于一个所提供的服务，
不属于一个模块级变量。

## 一个完整例子

一个提供服务、一个消费它。

```scheme
;; counter.scm
(define-module (eutopia counter)
  #:use-module (eutopia cordis)
  #:export (counter-component))

(define (counter-component ctx config)
  (let ((n (make-parameter 0)))
    (ctx-provide ctx 'counter
                 (lambda ()
                   (n (+ (n) 1))
                   (n)))))

(define counter-component*
  (component
    (name counter)
    (inject)
    (body counter-component)))
```

```scheme
;; reporter.scm
(define-module (eutopia reporter)
  #:use-module (eutopia cordis)
  #:export (reporter-component))

(define (reporter-component ctx config)
  (let ((log (make-log)))
    (ctx-effect
      ctx
      (lambda ()
        (let ((timer (make-timer)))
          (start-timer! timer 1000
                        (lambda ()
                          (log (format #f "counter: ~a" ((ctx-ref ctx 'counter))))))
          (lambda () (stop-timer! timer))))
      "reporter-timer")))

(define reporter-component*
  (component
    (name reporter)
    (inject counter)
    (body reporter-component)))
```

两者一起装载时，`reporter` 等到 `counter` 提供 `counter` 才激活。先卸载 `counter`
会先卸载 `reporter`——它的定时器被停止——然后才撤销绑定。

## 本文不决定什么

- 装载器的文件布局，以及一个组件的 `name` 如何解析为模块：见装载器自己的文档。
- 效应体内部的并发：见[并发](concurrency.zh.md)。
- 如何测试一个组件：见[测试](testing.zh.md)。
