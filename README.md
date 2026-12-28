# CuePivot

ATEM マクロから固定した DJI Osmo Pocket 4P の画角を呼び出すための macOS アプリです。**機材不要のリハーサル**、**ATEM の状態観測**、**Osmo の設定・状態取得**、**4P の 1 回限定の画角連動**を試せます。実機は未検証です。カメラの手動操作は通常起動でも指令を送ります。画角連動は初期状態で無効です。マクロの書き換え・再開・停止、映像切替は行いません。

[ATEM と Osmo の接続・機能一覧](docs/DEVICES.md) · [リハーサル手順](docs/REHEARSAL.md) · [ATEM 観測と CSV 照合](docs/OBSERVE.md) · [詳細設計](docs/DESIGN.md) · [引き継ぎ](docs/HANDOFF.md)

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
3. **ATEM・Osmo**で「デモを開始」→「次の操作」を進めます。固定の 8 件から 02 と 01 を各 1 回検出します。「CSV を保存」で記録を取り出せます。

## 機材と試す

通常ビルドは SDK なしで ATEM の UDP 通知を観測します。まず Mac の有線 LAN を ATEM に、Wi-Fi をカメラに接続する構成を想定しています。共有 Wi-Fi は実験機能です。SmallRig WTH500 経由の 4P 制御は未確認です。

「ATEM・Osmo」→「Osmo Client」で外部接続ツールをセットアップし、起動します。Git と Python 3.11 以上が必要です。ツールはカメラと Wi-Fi の情報を Mac に平文保存します。[接続手順と制限](docs/DEVICES.md)を確認してください。

![ATEM と Osmo の接続画面](docs/screens/desk-devices.png)

Apple の配布用署名や公証は行っていません。Windows では観測 CSV の照合ツールを検証し、アプリ本体は Mac 用です。
