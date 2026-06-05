# team-git-tools

前端团队内部 git 工具集。当前包含一个 skill：**git-auto-sync**，帮助不熟悉 git 的成员
定期、安全地把主分支（main/master）最新代码同步进自己的功能分支，把「攒几天后爆发的大冲突」
变成「每天小范围、易处理的小问题」。

核心特性：

- 只做「同步 + 通知」，**绝不** `commit` / `push` / `push -f`
- 遇冲突 `git merge --abort` 回滚到运行前状态，绝不留下半完成的冲突
- 输出全中文；冲突时列出冲突文件与主分支上的相关改动者
- 在主分支上有改动时，自动按 `<设备名>/<MMdd-内容>` 切出新分支
- 自动探测主分支、自动定位仓库根目录

这个 skill 遵循开放的 **agent-skills 标准**（agentskills.io），所以同一份文件在
**Claude Code / Cowork** 和 **Codex** 中都能用；它的核心 `sync.sh` 是纯 bash+git 脚本，
**也可以脱离任何 AI、直接在 cron 里运行**。

skill 路径：`plugins/git-helper/skills/git-auto-sync/`

---

## 一、在 Claude Code / Cowork 中安装（marketplace 方式）

本仓库根目录已是一个 Claude 插件市场（`.claude-plugin/marketplace.json`）。把仓库推到
GitHub/GitLab 后，团队成员执行：

```shell
/plugin marketplace add <你的用户名>/<仓库名>
/plugin install git-helper@team-git-tools
```

之后 skill 即可用，定时任务也能调用。你更新脚本并 push 后，成员用
`/plugin marketplace update` 同步。

> 私有仓库也支持，成员需对仓库有读权限（详见 Claude 官方 plugin-marketplaces 文档）。

---

## 二、在 Codex 中安装（agent-skills 方式）

Codex 会自动扫描这些位置的 `.agents/skills/`。把 skill 文件夹放进去即可，二选一：

**A. 只给某个项目用** —— 放进该项目仓库：

```bash
mkdir -p <你的前端项目>/.agents/skills
cp -r plugins/git-helper/skills/git-auto-sync <你的前端项目>/.agents/skills/
```

**B. 给该成员的所有项目用** —— 放进用户级目录：

```bash
mkdir -p ~/.agents/skills
cp -r plugins/git-helper/skills/git-auto-sync ~/.agents/skills/
```

放好后在 Codex 里用 `$git-auto-sync` 显式调用，或让它在任务匹配时自动调用
（由 `agents/openai.yaml` 的 `allow_implicit_invocation` 控制）。Codex 会自动检测新
skill，若没出现就重启 Codex。

> 想做成 Codex 可一键安装的分发包，可按 Codex 官方「plugins/build」文档把本 skill 打成
> Codex plugin；上面的拷贝方式对团队内部已经够用。

---

## 三、不用 AI，直接定时运行（最通用）

`sync.sh` 不依赖任何 AI，任何成员都能直接在项目目录下运行：

```bash
bash plugins/git-helper/skills/git-auto-sync/scripts/sync.sh
```

配 crontab 示例（每天 9:30 同步一次，把路径换成成员本地的项目路径）：

```cron
30 9 * * *  cd /path/to/frontend-project && bash /path/to/git-auto-sync/scripts/sync.sh >> ~/git-sync.log 2>&1
```

---

## 给团队成员的使用约定

1. 永远在自己的功能分支 `<设备名>/<MMdd-内容>` 上开发，不要直接在主分支上写。
2. 配好定时任务后基本无需关心；看到 **⚠️ 冲突** 报告时，按提示找相关同事一起手动解决。
3. 这个工具只在本地同步、永不推送，无人值守运行也不会影响别人。
