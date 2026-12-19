# Karabiner-Elements Configuration

Karabiner-Elements の Default プロファイルを Nix で管理する。

## 使い方

`profile.nix` を編集したら `home-manager switch` で
`~/.config/karabiner/karabiner.json` に反映される。

[Nix のビルド](../../overlays/karabiner-config.nix)がプロファイルの JSON を生成し、
[Home Manager の activation script](../../modules/home/programs/karabiner.nix) が
既存の設定にマージする。Karabiner の設定だけを反映する場合は
`just karabiner-build` を実行する。

## ドライラン

適用せずに Default プロファイルへマージする JSON を確認する。

```bash
just karabiner-dry-run
```

## 設定内容

| ルール                                      | 説明                                                                                                  |
| ------------------------------------------- | ----------------------------------------------------------------------------------------------------- |
| simple_modifications                        | 左 Control ↔ 左 Command を入れ替え (ターミナル以外で物理 Ctrl を Cmd として使う)                      |
| Terminal: Command to Control (for CLI apps) | ターミナルアプリでは英数字 / 記号 / 矢印 / 数字キーの Command+key と Command+Shift+key を Control に戻す |
| Chrome: Command+Tab to Control+Tab          | Chrome で Command+Tab / Command+Shift+Tab をタブ切り替え (Control+Tab) にする                         |
| Disable Command+Tab app switcher            | macOS の Command+Tab アプリ切り替えを無効化 (Raycast に置き換え)                                      |
| ABC: Yen key types backslash                | ABC 入力時に JIS の円記号キーでバックスラッシュを入力 (herdr の prefix モード用)      |
| Option+Tab to Raycast Switch Windows        | Option+Tab で Raycast のウィンドウ切り替え                                                            |
