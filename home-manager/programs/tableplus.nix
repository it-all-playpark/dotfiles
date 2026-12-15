{ lib, pkgs, ... }:
# TablePlus の「Keep connection alive」(30 秒ごとの ping) を切る。
# 開きっぱなしの接続が ping し続けると、Neon などの DB が自動休止に入れない。
lib.mkIf pkgs.stdenv.isDarwin {
  # キーは ViewSetting 辞書の中にある。targets.darwin.defaults や CustomUserPreferences は
  # 辞書を丸ごと置き換えて他の設定を消すので、-dict-add で 1 項目だけ足す。
  home.activation.tableplusKeepAlive = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    # Setapp 版と通常版で bundle id が違う
    for domain in com.tinyapp.TablePlus-setapp com.tinyapp.TablePlus; do
      # ViewSetting は初回起動でアプリが作る。無いうちは 1 項目だけの辞書を作らない
      if ! /usr/bin/defaults read "$domain" ViewSetting >/dev/null 2>&1; then
        continue
      fi
      current="$(/usr/bin/defaults export "$domain" - | /usr/bin/plutil -extract ViewSetting.DisableKeepConnectAlive raw -o - - 2>/dev/null || true)"
      if [ "$current" = "true" ]; then
        continue
      fi
      # 起動中に書くと、アプリが持っている設定で上書きされうる
      if /usr/bin/pgrep -x TablePlus >/dev/null; then
        warnEcho "TablePlus が起動中のため Keep connection alive を変更していません。終了してから再度反映してください ($domain)"
        continue
      fi
      run /usr/bin/defaults write "$domain" ViewSetting -dict-add DisableKeepConnectAlive -bool true
    done
  '';
}
