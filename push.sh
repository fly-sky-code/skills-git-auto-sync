#!/usr/bin/env bash
#
# 一键把本仓库推送到 GitHub。
# 用法：在本仓库根目录执行
#     bash push.sh
# 可选：自定义远端地址
#     bash push.sh git@github.com:你的用户名/你的仓库.git
#
set -euo pipefail

DEFAULT_REMOTE="git@github.com:fly-sky-code/skills-git-auto-sync.git"
REMOTE="${1:-$DEFAULT_REMOTE}"
BRANCH="main"

cd "$(dirname "$0")"

say() { printf '%s\n' "$*"; }

# 0. 确认在正确的目录
if [ ! -f ".claude-plugin/marketplace.json" ]; then
  say "❌ 没找到 .claude-plugin/marketplace.json，请在解压后的仓库根目录运行本脚本。"
  exit 1
fi

# 1. 初始化（已是 git 仓库则跳过）
if [ ! -d ".git" ]; then
  say "▶ 初始化 git 仓库…"
  git init -q
fi

# 2. 配置提交身份（仅在未配置时设置，避免覆盖你的全局配置）
git config user.name  >/dev/null 2>&1 || git config user.name  "apricity"
git config user.email >/dev/null 2>&1 || git config user.email "llann@wgcards.com"

# 3. 提交（无改动则跳过）
git add -A
if git diff --cached --quiet 2>/dev/null && git rev-parse HEAD >/dev/null 2>&1; then
  say "▶ 没有新的改动，跳过提交。"
else
  git commit -qm "init: git-auto-sync universal skill (Claude Code / Codex / cron)" || true
fi

git branch -M "$BRANCH"

# 4. 设置远端
if git remote get-url origin >/dev/null 2>&1; then
  git remote set-url origin "$REMOTE"
else
  git remote add origin "$REMOTE"
fi
say "▶ 远端 origin = $REMOTE"

# 5. 连通性预检（SSH 远端时）
if printf '%s' "$REMOTE" | grep -q '^git@'; then
  if ! ssh -T -o BatchMode=yes -o ConnectTimeout=10 git@github.com 2>&1 | grep -qi "successfully authenticated\|does not provide shell"; then
    say "⚠️  SSH 连接 GitHub 似乎没通过认证。"
    say "   要么先配置好 SSH key（ssh -T git@github.com 能成功），"
    say "   要么改用 HTTPS：bash push.sh https://github.com/fly-sky-code/skills-git-auto-sync.git"
    say "   仍会继续尝试推送…"
  fi
fi

# 6. 推送
say "▶ 推送到 $BRANCH …"
if git push -u origin "$BRANCH"; then
  say "✅ 推送成功。团队成员现在可以按 README 安装了。"
else
  say "⚠️  推送被拒绝。常见原因：远端仓库非空（已有 README / commit）。"
  say "   可先合并远端再推："
  say "      git pull --rebase origin $BRANCH && git push -u origin $BRANCH"
  exit 1
fi
