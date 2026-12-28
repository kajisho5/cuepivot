# CuePivot

ATEM のマクロから固定した DJI Osmo Pocket 4P の画角を呼び出すための macOS アプリ。現在は **マクロの観測専用** です。カメラ制御、マクロの記録・再開・停止、映像切替は行いません。

[観測テストの手順](docs/OBSERVE.md) · [詳細設計](docs/DESIGN.md) · [引き継ぎ](docs/HANDOFF.md)

![macOS のデモでマクロ 02 の待機を検出した画面](docs/screens/mac-observer.png)

## 機材なしで試す

Apple Silicon、macOS 26 以降、Xcode 26.6 を検証基準にしています。リポジトリのルートで実行します。

```sh
swift test
scripts/build-mac.sh
open .build/demo/CuePivot.app
```

「デモを開始」→「次の操作」で架空の記録を順に読み込みます。接続前からの待機は数えず、4 件目の 02 で 1 回、重複は数えず、8 件目の 01 で合計 2 回になれば想定通りです。「CSV を保存」で読み取り結果を手元に残せます。

通常ビルドには ATEM SDK が含まれず、実機には接続できません。実機経路は SDK を利用できる環境でのビルドと機材による検証が必要です。
