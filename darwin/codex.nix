_: {
  # Codex の guard hook を管理側の requirements（/etc/codex/requirements.toml）に置く。
  # ここの hook は /hooks での信頼が要らず、/hooks で無効にしても動き続け、
  # ~/.codex/config.toml の作り直しにも左右されない。中身は codex/requirements.toml の冒頭を参照
  environment.etc."codex/requirements.toml".source = ../codex/requirements.toml;
}
