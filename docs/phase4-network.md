# Phase 4 通信サンプル

別々の端末でサーバーとクライアントを起動する。サーバーは待ち受け、クライアントの ping に pong を返す。終了は Ctrl+C。

```sh
bundle exec ruby examples/phase4_network.rb tcp server 127.0.0.1 4444
bundle exec ruby examples/phase4_network.rb tcp client 127.0.0.1 4444
```

UDP の確認は両コマンドの tcp を udp に変更する。LAN では server の IP に待ち受けるインターフェースのアドレスを指定し、client の IP にそのサーバーのアドレスを指定する。数値の IP アドレスを使用する。

TCP は 4 バイトのネットワークバイト順の長さとペイロードでフレームを構成する。既定の最大メッセージ長は 1 MiB、各キューは 64 件、サーバーの接続上限は 16 件。UDP の既定最大長は 65,507 バイトで、配送や順序は保証されない。アプリケーションは定期的に poll し、受信イベントとエラーを処理する。送信キュー満杯時は QueueFull が発生する。

ゲーム側は `require "hayabusa/network"` で読み込み、`Hayabusa::Network::TCP.listen`、`TCP.connect` または `UDP.new` で通信を開始する。各エンドポイントにワーカーが 1 本あり、`poll(limit: 32)` でイベントを取り出す。TCP の `:accepted` と `:connected` で得た `event.peer` に `send_message(data)` を呼ぶ。UDP は `endpoint.send_message(data, to: [ip, port])` で送信し、返信先には `event.peer` も使える。受信内容は `:message` の `event.data`、失敗は `:error` の `event.error` で取得する。

TCP の接続タイムアウトは既定 5 秒。受信キューが満杯になるとワーカーは空きを待つ。TCP の `peer.disconnect` と両方式の `endpoint.close` は未送信のデータを破棄する。終了時には `ensure` で `endpoint.close` を実行する。

待ち受けアドレスの既定はループバックで、LAN への公開は明示的な指定が必要。認証と暗号化はアプリケーション側で対応する。受信データをコードとして評価したり Marshal.load に渡したりしない。
