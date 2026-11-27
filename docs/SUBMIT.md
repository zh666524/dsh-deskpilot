# 让 DeskPilot 出现在 DSH 插件市场

DSH 的「发现 / 插件市场」不是应用商店后端，它**读的是一个 HTTP 上的 JSON 索引**（`index.json`，format 1）。索引里每条插件指向一个可安装来源：npm 包，或一个固定 commit 的公开 Git 仓库。

所以「在市场里搜到并下载」= **公开可安装来源** + **被某个索引收录**。两者都满足即可，索引不一定是官方的。

## 现状

| 路径 | 状态 |
|---|---|
| 本地安装（目录 / tgz） | ✅ 已经能用 |
| 自建索引 → 朋友添加后搜索安装 | ⚠️ 需要先有一个公开来源 |
| 官方/社区索引 dshopen.org | ⚠️ 需要提 issue 审核 |

## 第 1 步：做出公开可安装来源（二选一）

### A. 发布到 npm（推荐，索引默认就是这个）

```powershell
cd G:\DeepseekHarness\workspace\default-workspace\plugins\deskpilot
npm login                       # 用自己的 npm 账号，别把 token 发给任何人
npm publish --access public
```

包名 `dsh-deskpilot` 目前没人占用（查 registry 是 404）。发完检查：
<https://www.npmjs.com/package/dsh-deskpilot>

之后任何人都能直接 `install_bundle` 输入 `dsh-deskpilot` 安装，不必给路径。

### B. 公开 Git 仓库（不发 npm）

推到 GitHub，然后记下**固定 commit sha**，索引里的 `source` 改成：

```json
{ "type": "git", "url": "https://github.com/you/dsh-deskpilot", "commit": "<40 位 sha>" }
```

用 git 源要市场维护者确认，见贡献指南。

## 第 2 步：进索引（二选一）

### 路线 1：提交到 dshopen.org（社区市场，1512 个插件）

填收录申请，模板地址：
<https://github.com/polang233/dsh-plugin-index/issues/new?template=plugin-add.yml>

要求：公开源码、可安装的 npm 版本（或经确认的固定 commit）、明确许可证；有 Logo 和完整描述的优先审核。

按这个填：

| 字段 | 值 |
|---|---|
| 包名 | `dsh-deskpilot` |
| 仓库 | 你的 GitHub 地址 |
| npm | `https://www.npmjs.com/package/dsh-deskpilot` |
| 分类 | `tools` |
| DSH 兼容范围 | `>=0.2.1-rc.1 <0.3.0-0` |
| 许可证 | MIT |
| 中文简介 | 在 Windows 桌面上截图、读取界面元素树、点击控件并输入中文，专治禁止复制的页面。 |
| 英文简介 | Screenshot, read the UI tree, click controls and type Unicode text on a Windows desktop, including pages that block copy and paste. |

审核通过后，用户只要在「发现 → 添加索引源」填 `https://dshopen.org/index.json`（或装 `dsh-open-market`），就能搜到并点安装。

### 路线 2：自建索引（不用审核，立刻可分享）

1. 把 `docs/index.template.json` 里的 `author`、`repository`、`homepage`、`publishTimestamp` 改成真实值。
2. 传到一个 https 可访问的地址：GitHub raw、gist、自己的静态站都行。
3. 朋友在 DSH 里：**插件 → 实验性 → 打开「自定义插件市场」→ 发现 → 添加索引源**，粘贴那个 URL。

之后他在「发现」里搜 `DeskPilot` 或 `桌面操控`，点安装即可。

## 第 3 步：验收

```powershell
# 装完应当看到
plugin_manager list_bundles        # 出现 dsh-deskpilot 1.0.0
# 工具应当可见
screen_windows / screen_capture / screen_read / screen_click /
screen_type / screen_key / screen_scroll / screen_cleanup
```

## 注意事项

- 索引每条都要 `engines.dsh`，范围不对会被判不兼容而不显示安装按钮。本项目已在 `package.json` 的 `engines.dsh` 声明 `>=0.2.1-rc.1 <0.3.0-0`。
- 市场里已经有一个同类插件 `dsh-codex-style-computer-use`（桌面电脑操控），卖点是编号标记和逐次审批。DeskPilot 的差异点是：常驻进程低延迟、UI 树直接给状态（单选/复选/输入值）、截图自动清理、中文输入走 Unicode 注入。
- 插件需要 Windows + PowerShell 5.1，属于平台限定；描述里最好写明，避免 macOS 用户装了打不开。