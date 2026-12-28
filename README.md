# CuePivot

ATEM マクロから固定した DJI Osmo Pocket 4P の画角を呼び出すための macOS アプリです。現在は **機材不要のリハーサル** と **ATEM の観測** を独立して試せます。カメラへの送信、マクロの書き換え・再開・停止、映像切替は行いません。

[リハーサル手順](docs/REHEARSAL.md) · [ATEM 観測と CSV 照合](docs/OBSERVE.md) · [詳細設計](docs/DESIGN.md) · [引き継ぎ](docs/HANDOFF.md)

![マクロ 02 から演台の寄りへ移動するシミュレーション](docs/screens/desk-moving.png)

## 機材なしで試す

検証対象は Apple Silicon、macOS 26 以降です。Xcode 26.6 のある Mac でリポジトリのルートから実行します。

```sh
swift test
scripts/build-mac.sh
open .build/demo/CuePivot.app
```

1. **リハーサル**で「模擬連動を有効にする」を押し、02 の「呼び出す」を選びます。移動中に止めるか、到達後に「待機を解除」を押します。
2. 「割当を編集」で別の画角を登録し、試験条件を「4P 切断」などに変えて同じ手順を試します。
3. **ATEM 観測**で「デモを開始」→「次の操作」を進めます。固定の 8 件から 02 と 01 を各 1 回検出します。「CSV を保存」で記録を取り出せます。

通常ビルドには ATEM SDK が含まれず、実機には接続できません。実機経路の検証には正規の SDK と対象機材が必要です。Windows では観測 CSV の照合ツールを検証対象とし、アプリ本体は Mac 用です。
