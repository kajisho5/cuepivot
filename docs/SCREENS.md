# CuePivot ｜ macOS 画面見本

[詳細設計案](DESIGN.md) · 架空データによる静止画。各状態は別の例。画像を開くと拡大できます。

## 移動中

対象は 02。移動中は「移動を停止」を同じ位置に固定する。

**A　画角操作盤**

![A 移動中](screens/A-moving.png)

**B　マクロ割当一覧**

![B 移動中](screens/B-moving.png)

**C　常駐パネル**

![C 移動中](screens/C-moving.png)

## 到達

角度と倍率が安定した例。プレビューを確認し、ATEM で手動再開する。

**A　画角操作盤**

![A 到達](screens/A-arrived.png)

**B　マクロ割当一覧**

![B 到達](screens/B-arrived.png)

**C　常駐パネル**

![C 到達](screens/C-arrived.png)

## 到達未確認

位置情報が途絶えた例。古い値を消し、停止を確認できるまで警告を残す。

**A　画角操作盤**

![A 到達未確認](screens/A-unknown.png)

**B　マクロ割当一覧**

![B 到達未確認](screens/B-unknown.png)

**C　常駐パネル**

![C 到達未確認](screens/C-unknown.png)

## 4P 切断

4P が切断された例。本体で止める。再接続しても移動は再送しない。

**A　画角操作盤**

![A 4P 切断](screens/A-lost.png)

**B　マクロ割当一覧**

![B 4P 切断](screens/B-lost.png)

**C　常駐パネル**

![C 4P 切断](screens/C-lost.png)

## 停止操作後

停止要求を送信した直後。静止を裏付ける情報が届くまでは「停止未確認」。

**A　画角操作盤**

![A 停止操作後](screens/A-stop.png)

**B　マクロ割当一覧**

![B 停止操作後](screens/B-stop.png)

**C　常駐パネル**

![C 停止操作後](screens/C-stop.png)
