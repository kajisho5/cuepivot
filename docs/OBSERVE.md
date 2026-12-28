# ATEM 単体の観測試験

この試験は Osmo Client を起動せず、ATEM だけで行います。デモの画角名・角度・倍率は架空です。「観測を終了」しても ATEM の待機は解除されません。[カメラ連動の試験](DEVICES.md)は別手順です。

## 通常ビルド（UDP）

```sh
scripts/build-mac.sh
open .build/demo/CuePivot.app
```

「ATEM・Osmo」で ATEM の IPv4 アドレスを指定し、UDP 9910 に接続します。接続開始と受信確認だけを送信します。初期通知のマクロ数（_MAC）、記録状態（MRcS）、再生状態（MRPr）がそろい、初期化完了（InCm）を受けるまで検出を始めません。接続時にすでに待機中なら、アイドルを経るまで検出しません。初期化 10 秒超、パケットの欠落、無通信 3 秒などで観測を中断します。機種・ファームウェアにより必要な通知が届かない可能性があります。

製品表示（_pin）とマクロ情報（MPrp）が届けば、製品名、総枠数と 01・02 の名前・使用状況を確認できます。マクロ情報は CSV に含めません。通常の観測では通知自体を検証するため、マクロ情報の有無にかかわらず待機判定を記録します。UDP での実機連動は情報がそろった使用中の番号だけに限定し、未対応操作フラグが付いた番号を除きます。連動中の製品表示・対象マクロ情報の変更で連動を中止します。マクロ自体の操作内容は読み出していないため、同じ名称・フラグのままの編集は検知できません。任意の SDK 版にはこの情報の照合機能がありません。

## 任意の公式 SDK ビルド

[SDK 規約](https://www.blackmagicdesign.com/support/modal/download-with-terms-start/bmd-standard-sdk)を確認し、正当に利用できる開発環境でのみ試します。SDK の取得・同意・機器更新をスクリプトは行いません。SDK は作業ツリー外で管理し、公式の ATEM Software と互換性のある機器を用意します。公共の CI は SDK を使いません。

候補は [ATEM Switchers 11.0.2 SDK](https://www.blackmagicdesign.com/developer/products/atem) です。実際のファイル構成・宣言・リンカー要件は未照合です。macOS 向けの BMDSwitcherAPI.h を含むディレクトリと、検出関数を提供する SDK のディスパッチ実装を確認します。下記はその構成が存在する場合のローカル検証例です。

```sh
ATEM_INCLUDE="/path/to/macOS/Include" \
ATEM_DISPATCH="/path/to/macOS/Include/BMDSwitcherAPIDispatch.cpp" \
scripts/build-mac.sh
open .build/device/CuePivot.app
```

SDK の構成が違う場合は同梱のビルド手順に従い、リンク方法を再確認します。SDK を変更したら .build/device のビルドキャッシュも作り直します。生成したアプリはローカルテスト用のアドホック署名です。配布、公証、販売の承認は含みません。

## 手順

1. 本番から切り離し、ATEM の型番、ファームウェア、Mac の OS と ATEM Software の版を手元の記録に残します。SDK の ConnectTo はネットワークに失敗すると USB を試す場合があります。意図しない USB 接続を外し、試験対象を 1 台に限定します。
2. テスト用に空いている 01・02 のみを使用します。既存マクロを上書きしません。操作者が ATEM 側で各 1 回のユーザー待機を作り、ループや映像操作は入れません。画面の番号は 受信した index ＋ 1 という仮説で表示します。
3. 有線 LAN の接続先 IPv4 を入力し「接続」。必要ならローカルネットワークの利用を許可します。待機のない状態で「受付可能」を確認します。マクロ操作は ATEM 側で行います。
4. 01・02 の交互実行と同番号の再実行を各 10 回試します。待機ごとに番号と検出数を確認し、ATEM で手動再開または停止してから次に進みます。最終スロットが空いていれば、割当外として生の index と表示番号も CSV で照合します。
5. 起動時待機、待機中の再接続、手動中断、番号変更、ループ、短いマクロ、LAN 切断を別々に試します。待機中にアプリを終了しても ATEM は待機を続けるため、必ず実機で手動停止します。接続し直す前に CSV を保存します。

## 証拠と判定

- 1 接続ごとに最大 5,000 件をメモリに保持し、超過すると古い順に省略します。「CSV を保存」は押した時点の記録を保存します。新しい観測またはデモを開始すると前回の記録は消えます。
- source は demo（固定デモ） / virtual（仮想機材） / udp / device（公式 SDK）、capacity はマクロ枠数。sequence は読み取りの通番です。last_notify_us は集約した最後の通知時刻、signals は通知数、read_us は最初の読み取り開始時刻です。時刻はセッション開始からのマイクロ秒で、ATEM のボタンを押した実時刻とは異なります。デモは合成時刻です。
- UDP では通知から得たスナップショットを使います。check_ は同じ値の複製、signals は 1、通知・読取は同時刻です。同じパケットの再送は記録しません。独立した再読確認や遅延測定には使えません。
- SDK では通知時と約 500 ms ごとの補助読取で、再生状態、index、表示番号、ループ、記録中フラグを 2 回取得します。通知なしの場合は通知時刻が空欄、signals が 0 です。check_ は 2 回目の値です。待機が続けば補助読取でも duplicate になります。通知の重複回数と同一視しません。
- verdict が detected の行だけが検出数に入ります。ready は受付可能、tracking は実行中、needsIdle はアイドル待ち、duplicate は消費済み、mismatch は番号変更、unsupported は対象外、unstable は再読不一致です。読み取り中の新しい通知、切断、読取失敗、処理の滞留による溢れは観測中断とし、自動で再接続しません。
- 操作メモと CSV を比較し、正常時は正しい番号を毎回 1 回、異常時の誤検出は 0 回が目標です。待機を経ない短い動作や通知間に完了した実行は識別できない場合があります。マクロ実行 ID を保証する仕組みはありません。不明な取りこぼしや誤検出があればカメラ連動へ進みません。機材固有情報や実運用の記録はコミットしません。

## 保存した CSV を Windows または Mac で照合する

ATEM 観測は専用マクロ 01・02 のみを検出します。リハーサルの編集内容からは独立しています。Python 3.10 以降の標準ライブラリだけで、完全な 1 セッション分を検査します。下記のファイル名と順番は例です。Windows では python3 の代わりに python を使えます。

```sh
python3 scripts/audit_trace.py CuePivot-demo.csv --source demo --expect 02,01
python3 scripts/audit_trace.py CuePivot-virtual.csv --source virtual --expect 02
python3 scripts/audit_trace.py CuePivot-udp.csv --source udp --expect 01,02,02
python3 scripts/audit_trace.py CuePivot-device.csv --expect 01,02,02
python3 scripts/audit_trace.py CuePivot-device.csv --expect none
```

予定と検出順の一致は終了コード 0、不一致は 1、入力不正や判定上の矛盾は 2 です。デモと実機の取り違えや、保存上限を超えて冒頭が省略された記録も拒否します。結果の notifications は通知の総数、max_last_notify_to_read_us は各通知群の最後の通知から読み取り開始までの最大時間です。ボタンを押してからカメラが動くまでの時間は測れません。操作メモなしでは取りこぼしを確定できません。
