# cloud/settings.jq
# Claude Code のクラウドセッションの user settings（既にあるもの）に、claude-code/settings.json（Mac 版）の
# 安全用の hook だけを足す変換定義。cloud/setup.sh と tests/cloud-settings.test.sh が同じこのファイルを使う:
#   jq --argjson current <今の ~/.claude/settings.json。無ければ {}> \
#      --argjson hook_files <足す hook のファイル名の配列> \
#      --arg denylist <public repo guard の denylist のパス。無ければ ""> \
#      --arg checkout_root <repo の checkout が並ぶディレクトリ。無ければ ""> \
#      -f cloud/settings.jq claude-code/settings.json
#
# Mac 版の settings を丸ごとは写さない。Mac 版の permissions.deny は `gh api -X POST` や `curl` を拒否するが、
# クラウドの gh は REST（gh api）しか通らず、PR / issue はその形で作る。plugin の有効化などクラウドの環境が
# 書いた値（enabledPlugins など）も残す。足すのは hook と、その hook が読む env だけ。

# hook の command が参照する ~/.claude/hooks/ のファイル名（参照していなければ null）
def hook_file:
  (.command // "") | (capture("\\.claude/hooks/(?<f>[A-Za-z0-9._-]+)") | .f) // null;

# Mac 版から $hook_files を参照する hook だけを、イベント・matcher・順を保って抜く
(.hooks // {}
  | map_values(
      map(.hooks |= map(select(hook_file as $f | $f != null and ($hook_files | index($f)) != null)))
      | map(select(.hooks | length > 0))
    )
  | with_entries(select(.value | length > 0))) as $add

| $current
# 同じ matcher・同じ hook のグループが既にあれば足さない（再実行で重ならない）
| reduce ($add | to_entries[]) as $e (.;
    .hooks[$e.key] = ((.hooks[$e.key] // []) as $have
      | $have + [$e.value[] | select(. as $g | $have | index([$g]) | not)]))
| if $denylist != "" then .env.PUBLIC_GUARD_DENYLIST = $denylist else . end
| if $checkout_root != "" then .env.PUBLIC_GUARD_CHECKOUT_ROOT = $checkout_root else . end
# 共有 wiki（session-start-wiki.sh が読む）も repo の checkout と同じ場所に clone される
| if $checkout_root != "" then .env.AGENT_WIKI_DIR = ($checkout_root + "/agent-wiki") else . end
