#!/usr/bin/env bash
# tests/sandbox-allowed-domains.test.sh
# Unit test for claude-code/settings.json's sandbox.network.allowedDomains array.
# Run from the repo root: bash tests/sandbox-allowed-domains.test.sh
# Requires: jq
#
# issue #351: corporate-site の seed-harvest（harvest_topics.sh）が叩く hn.algolia.com・
# suggestqueries.google.com・b.hatena.ne.jp を user scope に足す。user scope の
# sandbox.network.strictAllowlist: true により repo の .claude/settings.json の allowedDomains は
# 無視され、sandbox が `host is not on the allow list` で拒否していた。
# どれも読み取り用の公開 API / RSS なので完全一致のホスト名で足し、wildcard（*.）は増やさない。
#
# issue #352: gh run view --log / --log-failed はログ本体を GitHub の Actions ログ用ストレージ
# productionresultssa<N>.blob.core.windows.net から取る（N は run ごとに変わり、観測は 1〜19）。
# *.blob.core.windows.net は誰でもストレージを作れる外部の書き込み先になるので、0〜19 を完全一致で列挙する。
#
# issue #385: Prisma CLI は実行のたびに checkpoint.prisma.io:443 へ使用状況を送り、sandbox が
# `host is not on the allow list` で拒否していた。allowedDomains には足さず、env の
# CHECKPOINT_DISABLE=1 で送信そのものを止める。
#
# back-office の領収書の自動添付: 証憑を MF クラウド会計 API（POST /api/v3/vouchers）で仕訳に付け、
# クラウドBox API で取引日・金額を書き、OAuth のトークンを更新する。sandbox が
# `host is not on the allow list` で拒否し、毎回 host-exec の承認が要っていた。
# どれも OAuth のトークンが要る API なので、完全一致の 3 ホストだけ足し、*.moneyforward.com にはしない。
# 認可画面（api.biz.moneyforward.com/authorize）はブラウザで開くので sandbox を通らない。
#
# OpenTofu の provider の取得: `tofu init` は registry.opentofu.org で provider の版と配布元を引き、
# sandbox が `host is not on the allow list` で拒否していた（thdexd/shakenkan-dev の infra）。
# 配布物（zip・SHA256SUMS・署名）は github.com の Releases から取り、実体は *.githubusercontent.com に
# リダイレクトされる。どちらも許可済みなので、足すのは registry.opentofu.org の完全一致 1 件だけ。
#
# Codex CLI の sandbox 内の実行（dev-flow の security review）: API は chatgpt.com / api.openai.com、token の更新は
# auth.openai.com へ行く。auth.openai.com が無いと token の期限切れの後は 401 で起動できない。*.openai.com にはしない。
#
# issue #478: sandbox 内の `playwright install` はブラウザを cdn.playwright.dev から取り、sandbox が
# `host is not on the allow list` で拒否していた。実測で拒否されたこの 1 ホストだけを完全一致で足し、
# *.playwright.dev や予備の配布元（ミラー）は足さない。
#
# shift-bud の staging の画面確認: sandbox 内のブラウザは起動するが接続が拒否され、毎回 host-exec の承認が要っていた
# （30 日で 101 回）。staging の 4 つだけを足し、本番が入る *.shift-bud.com にはしない。

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SETTINGS="${REPO_ROOT}/claude-code/settings.json"

PASS=0
FAIL=0
ERRORS=()

pass() {
  echo "  PASS: $1"
  PASS=$((PASS + 1))
}

fail() {
  echo "  FAIL: $1"
  echo "        $2"
  FAIL=$((FAIL + 1))
  ERRORS+=("$1: $2")
}

if ! command -v jq >/dev/null 2>&1; then
  echo "jq required" >&2
  exit 1
fi

echo "=== sandbox.network.allowedDomains unit tests ==="
echo ""

# ---------------------------------------------------------------------------
# seed_harvest_hosts_exact: hn.algolia.com / suggestqueries.google.com / b.hatena.ne.jp が完全一致のエントリで入っている
# ---------------------------------------------------------------------------
echo "- seed_harvest_hosts_exact"
missing=()
for host in hn.algolia.com suggestqueries.google.com b.hatena.ne.jp; do
  if ! jq -e --arg h "${host}" '.sandbox.network.allowedDomains | index($h) != null' "${SETTINGS}" >/dev/null; then
    missing+=("${host}")
  fi
done
if [ "${#missing[@]}" -eq 0 ]; then
  pass "seed_harvest_hosts_exact"
else
  fail "seed_harvest_hosts_exact" "missing=${missing[*]}"
fi

# ---------------------------------------------------------------------------
# gh_actions_log_hosts_exact: productionresultssa0〜19.blob.core.windows.net の 20 ホストが完全一致のエントリで入っている
# ---------------------------------------------------------------------------
echo "- gh_actions_log_hosts_exact"
missing=()
for n in $(seq 0 19); do
  host="productionresultssa${n}.blob.core.windows.net"
  if ! jq -e --arg h "${host}" '.sandbox.network.allowedDomains | index($h) != null' "${SETTINGS}" >/dev/null; then
    missing+=("${host}")
  fi
done
if [ "${#missing[@]}" -eq 0 ]; then
  pass "gh_actions_log_hosts_exact"
else
  fail "gh_actions_log_hosts_exact" "missing=${missing[*]}"
fi

# ---------------------------------------------------------------------------
# moneyforward_api_hosts_exact: MF の会計 API・クラウドBox API・トークン更新の 3 ホストが完全一致のエントリで入っている
# ---------------------------------------------------------------------------
echo "- moneyforward_api_hosts_exact"
missing=()
for host in api-accounting.moneyforward.com api.box.moneyforward.com api.biz.moneyforward.com; do
  if ! jq -e --arg h "${host}" '.sandbox.network.allowedDomains | index($h) != null' "${SETTINGS}" >/dev/null; then
    missing+=("${host}")
  fi
done
if [ "${#missing[@]}" -eq 0 ]; then
  pass "moneyforward_api_hosts_exact"
else
  fail "moneyforward_api_hosts_exact" "missing=${missing[*]}"
fi

# ---------------------------------------------------------------------------
# opentofu_registry_host_exact: registry.opentofu.org が完全一致のエントリで入っている
# ---------------------------------------------------------------------------
echo "- opentofu_registry_host_exact"
if jq -e '.sandbox.network.allowedDomains | index("registry.opentofu.org") != null' "${SETTINGS}" >/dev/null; then
  pass "opentofu_registry_host_exact"
else
  fail "opentofu_registry_host_exact" "missing=registry.opentofu.org"
fi

# ---------------------------------------------------------------------------
# codex_hosts_exact: Codex の API と token の更新の 3 ホストが完全一致のエントリで入っている
# ---------------------------------------------------------------------------
echo "- codex_hosts_exact"
missing=()
for host in chatgpt.com api.openai.com auth.openai.com; do
  if ! jq -e --arg h "${host}" '.sandbox.network.allowedDomains | index($h) != null' "${SETTINGS}" >/dev/null; then
    missing+=("${host}")
  fi
done
if [ "${#missing[@]}" -eq 0 ]; then
  pass "codex_hosts_exact"
else
  fail "codex_hosts_exact" "missing=${missing[*]}"
fi

# ---------------------------------------------------------------------------
# prisma_checkpoint_disabled_by_env: env.CHECKPOINT_DISABLE が "1" で、checkpoint.prisma.io は
# allowedDomains に入れていない（送信を止めて拒否をなくし、外向きの許可は広げない）
# ---------------------------------------------------------------------------
echo "- prisma_checkpoint_disabled_by_env"
checkpoint_disable="$(jq -r '.env.CHECKPOINT_DISABLE // ""' "${SETTINGS}")"
if [ "${checkpoint_disable}" != "1" ]; then
  fail "prisma_checkpoint_disabled_by_env" "env.CHECKPOINT_DISABLE=${checkpoint_disable} want=1"
elif jq -e '.sandbox.network.allowedDomains | index("checkpoint.prisma.io") != null' "${SETTINGS}" >/dev/null; then
  fail "prisma_checkpoint_disabled_by_env" "checkpoint.prisma.io is in allowedDomains"
else
  pass "prisma_checkpoint_disabled_by_env"
fi

# ---------------------------------------------------------------------------
# prisma_engine_host_exact: binaries.prisma.sh が完全一致のエントリで入っている（issue #444）。
# env の XDG_CACHE_HOME で prisma の engine のキャッシュを sandbox 専用の空の場所に向けたので、
# 初回の prisma generate はそこへ engine を取りに行く
# ---------------------------------------------------------------------------
echo "- prisma_engine_host_exact"
if jq -e '.sandbox.network.allowedDomains | index("binaries.prisma.sh") != null' "${SETTINGS}" >/dev/null; then
  pass "prisma_engine_host_exact"
else
  fail "prisma_engine_host_exact" "missing=binaries.prisma.sh"
fi

# ---------------------------------------------------------------------------
# playwright_cdn_host_exact: cdn.playwright.dev が完全一致のエントリで入っている（issue #478）。
# env の PLAYWRIGHT_BROWSERS_PATH でブラウザの置き場を sandbox 専用の空の場所に向けたので、
# sandbox 内の playwright install はそこへブラウザを取りに行く。*.playwright.dev にはしない（wildcard_entries_fixed）
# ---------------------------------------------------------------------------
echo "- playwright_cdn_host_exact"
if jq -e '.sandbox.network.allowedDomains | index("cdn.playwright.dev") != null' "${SETTINGS}" >/dev/null; then
  pass "playwright_cdn_host_exact"
else
  fail "playwright_cdn_host_exact" "missing=cdn.playwright.dev"
fi

# ---------------------------------------------------------------------------
# shift_bud_staging_only: shift-bud.com のエントリは staging の 4 つだけ（本番を開かない）
# ---------------------------------------------------------------------------
echo "- shift_bud_staging_only"
want='["*.preview.shift-bud.com","api-staging.shift-bud.com","lp-staging.shift-bud.com","preview.shift-bud.com"]'
got="$(jq -c '[.sandbox.network.allowedDomains[] | select(endswith("shift-bud.com"))] | sort' "${SETTINGS}")"
if [ "${got}" = "${want}" ]; then
  pass "shift_bud_staging_only"
else
  fail "shift_bud_staging_only" "got=${got} want=${want}"
fi

# ---------------------------------------------------------------------------
# wildcard_entries_fixed: wildcard（*.）のエントリはこの一覧だけ。サブドメインをまとめて開くので、
# 増やすときはここも直して、その理由を PR で確かめる
# ---------------------------------------------------------------------------
echo "- wildcard_entries_fixed"
want='["*.amazonaws.com","*.cachix.org","*.githubusercontent.com","*.googleapis.com","*.npmjs.org","*.preview.shift-bud.com"]'
got="$(jq -c '[.sandbox.network.allowedDomains[] | select(startswith("*."))] | sort' "${SETTINGS}")"
if [ "${got}" = "${want}" ]; then
  pass "wildcard_entries_fixed"
else
  fail "wildcard_entries_fixed" "got=${got} want=${want}"
fi

echo ""
echo "=== Results: ${PASS} passed, ${FAIL} failed ==="
if [ "${FAIL}" -gt 0 ]; then
  printf '  %s\n' "${ERRORS[@]}"
  exit 1
fi
