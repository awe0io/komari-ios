#!/usr/bin/env bash
# 打印最新正式版的标签（不算预发布、草稿）；还没发过正式版就打印空行。
# 接口出错时重试，还不行就失败退出：调用方不能把“查不到”当成“没发过版”，
# 不然版本号会退回 project.yml 里的初始值，定时发版也会跳过比较直接发包。
#
#   GH_TOKEN=... GITHUB_REPOSITORY=owner/repo scripts/latest-release.sh
set -euo pipefail

repo=${GITHUB_REPOSITORY:?}
for attempt in 1 2 3 4; do
    if out=$(gh release list --repo "$repo" --exclude-pre-releases --exclude-drafts --limit 1 \
        --json tagName -q '.[0].tagName // ""'); then
        printf '%s\n' "$out"
        exit 0
    fi
    echo "查最新正式版失败（第 $attempt 次）" >&2
    [ "$attempt" -lt 4 ] && sleep $((attempt * 10))
done
echo "::error::查不到最新正式版，停止发版" >&2
exit 1
