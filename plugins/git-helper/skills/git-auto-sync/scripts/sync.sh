#!/usr/bin/env bash
#
# git-auto-sync —— 安全同步主分支 + 通知，绝不 commit/push/force
#
# 设计原则：
#   - 只做「同步 + 通知」，永不 git push / git commit / git push -f
#   - 任何不确定都回滚到运行前状态，绝不留下半完成的冲突
#   - 输出全部为中文，供定时任务直接阅读
#
# 退出码：
#   0  正常（已同步 / 无需操作 / 已安全回滚）
#   2  非 git 仓库或环境异常
#
set -uo pipefail

# ----------------------------------------------------------------------------
# 工具函数
# ----------------------------------------------------------------------------
say()  { printf '%s\n' "$*"; }
hr()   { printf '%s\n' "------------------------------------------------------------"; }

# ----------------------------------------------------------------------------
# 0. 定位仓库根目录并 cd 进去（所有 git 命令在根目录执行）
# ----------------------------------------------------------------------------
REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null)"
if [ -z "${REPO_ROOT}" ]; then
  say "❌ 当前目录不是一个 git 仓库，无法执行同步。"
  say "   请把定时任务的工作目录设为前端项目所在文件夹。"
  exit 2
fi
cd "${REPO_ROOT}" || { say "❌ 无法进入仓库目录：${REPO_ROOT}"; exit 2; }

say "📁 仓库目录：${REPO_ROOT}"

# ----------------------------------------------------------------------------
# 1. 探测主分支（自动）
# ----------------------------------------------------------------------------
# 优先用 origin/HEAD 指向；失败则在 main/master 里探测；都没有则报错
MAIN_BRANCH=""
ref="$(git symbolic-ref --quiet refs/remotes/origin/HEAD 2>/dev/null)"
if [ -n "${ref}" ]; then
  MAIN_BRANCH="${ref#refs/remotes/origin/}"
fi
if [ -z "${MAIN_BRANCH}" ]; then
  for cand in main master; do
    if git show-ref --verify --quiet "refs/remotes/origin/${cand}" \
       || git show-ref --verify --quiet "refs/heads/${cand}"; then
      MAIN_BRANCH="${cand}"; break
    fi
  done
fi
if [ -z "${MAIN_BRANCH}" ]; then
  say "❌ 无法自动探测主分支（未找到 origin/HEAD，也没有 main 或 master）。"
  exit 2
fi

CURRENT_BRANCH="$(git rev-parse --abbrev-ref HEAD 2>/dev/null)"
say "🌿 主分支：${MAIN_BRANCH}    当前分支：${CURRENT_BRANCH}"
hr

# ----------------------------------------------------------------------------
# 2. 先抓取远端（只读，安全）
# ----------------------------------------------------------------------------
if ! git fetch origin --prune --quiet 2>/dev/null; then
  say "⚠️  无法连接远端（git fetch 失败），请检查网络或仓库权限后重试。"
  exit 0
fi

# 工作区是否有改动（含未跟踪文件）
DIRTY=0
if [ -n "$(git status --porcelain)" ]; then DIRTY=1; fi

# ----------------------------------------------------------------------------
# 3. 当前在主分支上的处理
# ----------------------------------------------------------------------------
if [ "${CURRENT_BRANCH}" = "${MAIN_BRANCH}" ]; then
  if [ "${DIRTY}" -eq 0 ]; then
    # 主分支 + 无改动 → 只提醒，不切分支、不改动
    behind="$(git rev-list --count "HEAD..origin/${MAIN_BRANCH}" 2>/dev/null || echo 0)"
    say "ℹ️  你当前在主分支 ${MAIN_BRANCH} 上，且没有任何改动。"
    say "   开始开发前，请先按规范创建你自己的功能分支："
    say "   命名格式：<设备名>/<MMdd-修改内容>，例如  $(hostname -s 2>/dev/null || hostname)/$(date +%m%d)-fix-login"
    [ "${behind}" -gt 0 ] && say "   （提示：本地 ${MAIN_BRANCH} 落后远端 ${behind} 个提交，建分支时会自动用上最新代码）"
    exit 0
  fi

  # 主分支 + 有改动 → 自动切出新分支，把改动带过去
  DEVICE="$(hostname -s 2>/dev/null || hostname)"
  DEVICE="$(printf '%s' "${DEVICE}" | sed -E 's/\.local$//; s/[^A-Za-z0-9_-]+/-/g; s/^-+//; s/-+$//')"
  [ -z "${DEVICE}" ] && DEVICE="device"
  DATE="$(date +%m%d)"

  # 从改动文件推断「内容总结」占位名
  mapfile -t CHANGED < <(git status --porcelain | awk '{print $NF}')
  if [ "${#CHANGED[@]}" -eq 1 ]; then
    base="$(basename "${CHANGED[0]}")"
    slug="$(printf '%s' "${base%.*}" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//')"
    [ -z "${slug}" ] && slug="update"
  else
    slug="update"
  fi
  NEW_BRANCH="${DEVICE}/${DATE}-${slug}"

  # 避免重名
  if git show-ref --verify --quiet "refs/heads/${NEW_BRANCH}"; then
    NEW_BRANCH="${NEW_BRANCH}-$(date +%H%M%S)"
  fi

  if git checkout -b "${NEW_BRANCH}" >/dev/null 2>&1; then
    say "✅ 检测到你在主分支上有未提交改动，已自动切到新分支并带上改动："
    say "      ${NEW_BRANCH}"
    say "   ⚠️ 分支名中的「${slug}」是自动占位，建议改成更贴切的描述，可执行："
    say "      git branch -m ${NEW_BRANCH} ${DEVICE}/${DATE}-你的内容"
    say "   接下来在这个分支上提交即可。下次定时任务会自动帮你同步主分支。"
  else
    say "⚠️  尝试自动切出新分支 ${NEW_BRANCH} 失败，未对仓库做任何改动。"
    say "   请手动执行：git checkout -b ${NEW_BRANCH}"
  fi
  exit 0
fi

# ----------------------------------------------------------------------------
# 4. 当前在功能分支上 → stash 现场 + merge 主分支 + 分级处理
# ----------------------------------------------------------------------------
# 分支命名规范提醒（不阻断，仅提醒）
if ! printf '%s' "${CURRENT_BRANCH}" | grep -Eq '^[^/]+/[0-9]{4}-.+'; then
  say "⚠️  分支名「${CURRENT_BRANCH}」不符合规范 <设备名>/<MMdd-内容>，建议重命名（不影响本次同步）。"
fi

BEHIND="$(git rev-list --count "HEAD..origin/${MAIN_BRANCH}" 2>/dev/null || echo 0)"
if [ "${BEHIND}" -eq 0 ]; then
  say "✅ 你的分支已是最新，没有落后主分支 ${MAIN_BRANCH}，无需同步。"
  [ "${DIRTY}" -eq 1 ] && say "   （你有未提交的改动，记得及时 commit）"
  exit 0
fi

say "🔄 你的分支落后主分支 ${MAIN_BRANCH} ${BEHIND} 个提交，开始同步…"

# 4a. 暂存现场
STASHED=0
if [ "${DIRTY}" -eq 1 ]; then
  STAMP="git-auto-sync-$(date +%Y%m%d-%H%M%S)"
  if git stash push -u -m "${STAMP}" >/dev/null 2>&1; then
    STASHED=1
    say "   已暂存你未提交的改动（stash: ${STAMP}），同步后会自动恢复。"
  else
    say "⚠️  暂存改动失败，为安全起见停止同步，未对仓库做任何改动。"
    exit 0
  fi
fi

# 4b. 合并主分支
if git merge --no-edit "origin/${MAIN_BRANCH}" >/dev/null 2>&1; then
  # 合并成功
  say "✅ 已成功把主分支 ${MAIN_BRANCH} 的最新代码合并进你的分支（补齐 ${BEHIND} 个提交）。"
  if [ "${STASHED}" -eq 1 ]; then
    if git stash pop >/dev/null 2>&1; then
      say "   你之前未提交的改动已恢复。"
    else
      # 恢复改动时与新代码冲突：丢弃半完成状态，保留 stash，交给人处理
      # reset --hard 清掉失败 pop 留下的未合并状态；失败的 pop 不会丢弃 stash，改动仍安全
      git reset --hard HEAD >/dev/null 2>&1
      say "⚠️  主分支已合并成功，但恢复你之前的改动时与新代码发生冲突。"
      say "   为避免留下混乱状态，已撤回这一步，你的改动仍安全保存在 stash 里。"
      say "   请找熟悉 git 的同事协助，手动执行： git stash pop  并解决冲突。"
    fi
  fi
  exit 0
else
  # 合并冲突：先记录冲突文件，再回滚，再恢复现场
  CONFLICTS="$(git diff --name-only --diff-filter=U 2>/dev/null)"
  git merge --abort >/dev/null 2>&1

  if [ "${STASHED}" -eq 1 ]; then
    git stash pop >/dev/null 2>&1 || true
  fi

  say "⚠️  你的分支和主分支 ${MAIN_BRANCH} 存在冲突，无法自动合并。"
  say "   为安全起见已回滚到同步前的状态，你的代码原封不动，未丢失任何东西。"
  hr
  say "冲突文件如下（以及主分支上最近改动它的提交）："
  if [ -n "${CONFLICTS}" ]; then
    while IFS= read -r f; do
      [ -z "${f}" ] && continue
      info="$(git log -1 --format='%an, %ar：%s' "origin/${MAIN_BRANCH}" -- "${f}" 2>/dev/null)"
      say "   • ${f}"
      [ -n "${info}" ] && say "       └ 主分支最近改动：${info}"
    done <<< "${CONFLICTS}"
  else
    say "   （无法逐一列出，建议手动执行 git merge origin/${MAIN_BRANCH} 查看）"
  fi
  hr
  say "建议：请找上面这些文件的改动者或熟悉 git 的同事一起处理，手动执行："
  say "   git merge origin/${MAIN_BRANCH}    然后解决冲突标记 <<<<<<< 后再提交。"
  exit 0
fi
