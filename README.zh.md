# eutopia-cordis

[English](README.md) | 中文

> 组合内核：上下文、可逆效应、反应式依赖。

[![许可证](https://badgen.net/github/license/Astra-Lab-Group/eutopia-cordis)](LICENSE)
[![Stars](https://badgen.net/github/stars/Astra-Lab-Group/eutopia-cordis)](https://github.com/Astra-Lab-Group/eutopia-cordis)
[![最近提交](https://badgen.net/github/last-commit/Astra-Lab-Group/eutopia-cordis)](https://github.com/Astra-Lab-Group/eutopia-cordis)
[![文档](https://img.shields.io/badge/docs-astra--lab--group.github.io-blue)](https://astra-lab-group.github.io/eutopia-cordis/)

`eutopia-cordis` 提供 Eutopia 及其插件据以装配的动态组合语义。它不规定任何应用
领域：它的主题就是这些语义本身。

## 它提供什么

三个机制，每个的保证先在一个组件上成立，再组合到整个系统：

| 机制 | 保证 |
|:--|:--|
| 可逆效应 | 组件对上下文的修改，在它被移除时可以完全撤销 |
| 反应式依赖 | 组件声明的东西可用时激活，被撤回时失活 |
| 单一上下文 | 每一次效应与每一次依赖读取都经由同一个结构，两者都不逃出跟踪 |

这三个机制的依据，以及各自的代价，在[设计理由](docs/explanation/design-rationale.zh.md)中。
实现要遵守的契约在[组合](docs/reference/composition.zh.md)中。

## 文档

按类型组织：`reference/` 陈述这个组件是什么，`howto/` 陈述任务，`explanation/` 陈述为什么。

| 文档 | 类型 | 回答 |
|:--|:--|:--|
| [组合](docs/reference/composition.zh.md) | reference | 上下文类型、效应原语、依赖解析、组件生命周期 |
| [并发](docs/reference/concurrency.zh.md) | reference | 什么可以并发、上下文所有权、阻塞在哪里被允许 |
| [编写组件](docs/howto/authoring.zh.md) | how-to | 写一个组件：模块形状、效应体、依赖声明 |
| [测试](docs/howto/testing.zh.md) | how-to | 契约要求的断言，以及套件必须能复现的故障 |
| [设计理由](docs/explanation/design-rationale.zh.md) | explanation | 每条规则为什么是这样，以及它的代价 |

## 状态

设计阶段。尚无实现；上述文档就是交付物，直到第一个版本发布。它们陈述的规则是
那个版本的验收判据。

## 许可证

AGPL-3.0-or-later。见 [LICENSE](LICENSE)。
