# DeskPilot 宣传文案

> 所有文案只写已经做到的事；未实测的能力不要写进去。

## 一句话

**DeskPilot 给 DSH 一双眼睛和一双手：能看屏幕、读界面、点按钮、打中文，专治不能复制粘贴的页面。**

## 插件市场短描述

**中文（≤120 字）**

> 让 Agent 直接操作 Windows 桌面：截屏、读取界面元素树、按控件点击、逐字输入中文。界面树带单选/复选/输入框状态，做选择题和填空题时能读能改；自带截图保留策略，用完自动清理。

**English（≤160 chars）**

> Give the agent eyes and hands on a Windows desktop: screenshots, UI-tree reading with radio/checkbox state, clicking by control name, and Unicode typing that defeats copy-paste blocking.

## GitHub 仓库简介（About，一行）

```
Desktop control for DeepSeek Harness (Windows): screenshot, read UI tree, click, type Chinese.
```

## 群聊 / 朋友圈短帖

> 折腾出来一个 DSH 插件，叫 DeskPilot。
> 起因是有些在线作业页不让复制、也不给 DOM，模型只能干瞪眼。
> 现在它能：读界面元素树（连单选框选没选、输入框里是啥都读得到）→ 按控件名点 → 把中文逐字敲进去。
> 常驻进程，单次调用 60–400ms；截图用完自动删，不堆缓存。
> Windows 专用，一个包，零依赖。

## 长一点的介绍（知乎 / 小红书 / V2EX 风格）

**标题：让 AI 帮你做网页作业，卡在"不能复制粘贴"这一步？**

在线考试、作业系统、企业内网后台，很多页面都有一个共同点：右键禁用、复制禁用、DOM 也拿不到。截图发给模型，它能看懂，但没法替你点。

DeskPilot 解决的就是"看懂"之后的"动手"：

- **读**：把窗口的 UI 自动化树拉成文本。和截图不同，它给出的是结构化数据——单选框是 `[x]` 还是 `[ ]`、输入框里已经填了什么，一目了然。
- **点**：按控件名点击，优先调用平台自己的 invoke/select 模式，不硬模拟鼠标；控件不在可视区会先滚动到可见。
- **打字**：走 Unicode 按键注入，绕过页面禁用的粘贴；中文、换行都正常。
- **收尾**：截图落盘，每次自动清掉旧的，任务结束一条命令清空。

性能上做了常驻进程，单次调用 60–400 ms，不用每次重启 PowerShell。

要求：Windows 10/11 + DSH。不装任何环境、不联外网、不需要 API Key。

## 上架时填的字段

| 字段 | 值 |
|---|---|
| name | `dsh-deskpilot` |
| category | `tools` |
| engines.dsh | `>=0.2.1-rc.1 <0.3.0-0` |
| license | MIT |
| keywords | dsh, dsh-plugin, deepseek-harness, windows, desktop, ui-automation, computer-use, screenshot |

## 素材清单

- Logo：`icon.svg`（显示器 + 光标）。投稿时若对方要 PNG，导出 512×512。
- 截图建议拍三张：① 读取界面树的工具输出；② 单选题勾选前后对比；③ 输入框里写好的中文长答案。