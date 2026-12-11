# Cloud Run 閉域網通信の検証環境

内部専用の Cloud Run を、上り（クライアント → Cloud Run）も下り（Cloud Run → DB）も
インターネットを通らない形で動かすための、学習用の使い捨て環境です。

## 構成

```
[VPC crpn-vpc]  no external IPs / no Private Google Access

  crpn-client (e2-micro)            subnet client 10.10.1.0/24
      |
      |  https://crpn-app-xxx.a.run.app
      |  private DNS zone: *.run.app -> 10.10.100.100
      v
  PSC endpoint 10.10.100.100 (all-apis)
      |
      |  (ingress)
      v
  Cloud Run crpn-app                ingress = internal only, IAM run.invoker
      |
      |  (egress) Direct VPC egress, ALL_TRAFFIC
      |  source IP = subnet run-egress 10.10.3.0/24, network tag cloudrun-app
      v
  crpn-db 10.10.2.10 (e2-small)     subnet db 10.10.2.0/24, PostgreSQL :5432
                                    Cloud NAT only for apt install, remove later
```

| 方向 | しくみ | ここで確かめること |
| --- | --- | --- |
| 上り | Cloud Run の ingress を「内部」にし、Google API 向けの PSC エンドポイントと `run.app` のプライベート DNS ゾーンを作る | VPC 内のクライアントからは呼べて、インターネットからは呼べない |
| 下り | Direct VPC egress（`ALL_TRAFFIC`）で Cloud Run の送信をすべて VPC に流す | Cloud Run が 10.10.3.x の IP で DB に届き、インターネットには出られない |

Cloud Run で動かすアプリは、自前でビルドしなくて済むように [PostgREST](https://postgrest.org/)（PostgreSQL の表をそのまま REST API にするもの）を使います。
`GET /todos` を呼ぶと、DB サーバの `api.todos` 表の中身が JSON で返ります。

## ファイル

| ファイル | 中身 |
| --- | --- |
| `apis.tf` | API の有効化 |
| `network.tf` | VPC、サブネット 3 つ、ファイアウォール、DB 用 Cloud NAT |
| `psc.tf` | PSC エンドポイント、`run.app` のプライベート DNS ゾーン |
| `cloudrun.tf` | Cloud Run、Docker Hub のリモートリポジトリ、呼び出し権限 |
| `db.tf` / `scripts/db-startup.sh.tftpl` | DB VM と PostgreSQL の初期設定 |
| `client.tf` | クライアント VM |
| `scripts/up.ps1` | 自動 destroy を予約してから apply する |
| `scripts/down.ps1` | destroy（失敗したらやり直す）と、残りものの確認 |

## 料金の目安（asia-northeast1）

| リソース | 1 時間あたり |
| --- | --- |
| VM crpn-db（e2-small） | 約 $0.022 |
| VM crpn-client（e2-micro） | 約 $0.011 |
| PSC エンドポイント | $0.010 |
| Cloud NAT（VM 1 台分 + 外部 IP 1 つ） | 約 $0.0064（`enable_db_nat=false` で 0） |
| ディスク 10GB × 2（pd-standard） | 約 $0.0015 |
| Cloud DNS ゾーン | $0.20 / 月 |
| Cloud Run・Artifact Registry | ほぼ 0（最小インスタンス 0、無料枠の範囲） |
| **合計** | **約 $0.05（1 ドル 150 円で 7〜8 円）** |

3 時間なら 25 円前後、1 日つけっぱなしで 180 円前後、1 か月消し忘れると 5,000 円台です。
VM の料金は、米国の公式単価に東京リージョンの価格差を掛けた概算です。

## 作る

前提:

- Terraform 1.9 以上、Google Cloud CLI（gcloud）
- `gcloud auth application-default login` 済みで、課金が有効なプロジェクトにオーナー相当の権限があること
- `scripts/` の up / down は Windows の PowerShell 7（`pwsh`）用です。Mac や Linux では `terraform apply` / `terraform destroy` を直接使ってください（自動 destroy の予約はありません）

```powershell
git clone https://github.com/rniakkua35/cloudrun-private-network.git
cd cloudrun-private-network
Copy-Item terraform.tfvars.example terraform.tfvars   # project_id を書き換える
./scripts/up.ps1            # 3 時間後に自動で消える。-Hours 5 のように変えられる
```

`up.ps1` は、Windows のタスクスケジューラに自動 destroy（`crpn-auto-destroy`）を予約してから `terraform apply` します。
延長したいときは `./scripts/up.ps1 -Hours <時間>` をもう一度実行してください（apply は差分なしで終わり、期限だけ付け直されます）。

- API を有効にした直後は反映が遅れて失敗することがあります。その場合はもう一度 `./scripts/up.ps1` を実行してください。
- DB VM は起動してから 1〜2 分かけて PostgreSQL を入れます。そのあいだ Cloud Run は DB につながらず 503 を返します。

## 確かめる

### 1. クライアント VM から Cloud Run を呼ぶ（上り）

```powershell
terraform output -raw ssh_client   # 表示されたコマンドで SSH する
terraform output -raw cloud_run_url
```

クライアント VM の中で:

```bash
URL=https://crpn-app-xxxxxxxx-an.a.run.app   # cloud_run_url の値

# run.app が PSC エンドポイントの IP（10.10.100.100）に解決される
getent hosts ${URL#https://}

# ID トークンを付けて呼ぶ → DB の中身が返る
TOKEN=$(curl -s -H "Metadata-Flavor: Google" \
  "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/identity?audience=$URL")
curl -s -H "X-Serverless-Authorization: Bearer $TOKEN" "$URL/todos"

# トークンなしだと 403（IAM で拒否）
curl -s -o /dev/null -w '%{http_code}\n' "$URL/todos"

# インターネットには出られない（外部 IP も NAT もない）
curl -m 5 -sS https://www.google.com || echo "外に出られない（期待どおり）"

# クライアントから DB には直接届かない（FW は Cloud Run のタグだけ許可）
timeout 3 bash -c '</dev/tcp/10.10.2.10/5432' && echo open || echo blocked
```

ID トークンは、ふつうの `Authorization` ヘッダーではなく `X-Serverless-Authorization` ヘッダーで送ります。
Cloud Run は IAM の確認に使った `Authorization` ヘッダーをコンテナにも渡すので、PostgREST がそれを自分用の JWT として検証しようとして
`{"code":"PGRST300","message":"Server lacks JWT secret"}`（500）になるためです。
`X-Serverless-Authorization` で送ると、IAM の確認は Cloud Run が行い、アプリには `Authorization` が届きません。

つまずきやすいところ:

- apply の直後は、トークンを付けても 403 になることがあります。呼び出し権限（`roles/run.invoker`）が反映されるまで数分待ってください
- DB の初期設定が終わるまでは 503 になります。Cloud Run のログに `connection to server at "10.10.2.10", port 5432 failed: Connection refused` が出ていれば、経路とファイアウォールは通っていて、PostgreSQL がまだ待ち受けていないだけです（ファイアウォールで止まっているときはタイムアウトになります）

### 2. 手元の PC から呼んでみる（届かないことの確認）

```powershell
curl.exe -s -o NUL -w "%{http_code}" "<cloud_run_url>/todos"   # 404 になる（ingress で拒否）
```

正しい ID トークンを付けても 404 です。IAM より手前の ingress で止まります。
VPC の中から呼んで 403、外から呼んで 404 になるのは、この順番の違いです。

### 3. DB 側で接続元を見る（下り）

```powershell
terraform output -raw ssh_db
```

DB VM の中で:

```bash
# 初期設定の進み具合（"DB setup finished" が出れば完了）
sudo journalctl -u google-startup-scripts --no-pager | tail

# Cloud Run からの接続が 10.10.3.x（run-egress サブネット）から来ている
sudo -u postgres psql -d appdb -c \
  "select client_addr, usename, application_name from pg_stat_activity where usename = 'authenticator';"
```

### 4. NAT を外して完全な閉域にする

PostgreSQL を入れ終わったら NAT は不要です。

`terraform.tfvars` の `# enable_db_nat = false` の `#` を外してから:

```powershell
terraform apply
```

（`-var` ではなく tfvars に書くのは、あとで `up.ps1` を実行して延長したときに NAT が復活しないようにするためです）

これで VPC からインターネットへ出る経路がなくなります。1. と 3. をもう一度試しても、同じように動きます。
（NAT を外したあとで DB VM を作り直すと、apt install ができずに初期設定が失敗します）

## 試すと理解が深まること

- `psc.tf` の `google_dns_record_set.run_app_wildcard` を消して apply → クライアントで `run.app` が公開 IP に解決され、つながらなくなる（PSC と DNS がセットであることがわかる）
- `cloudrun.tf` の `egress` を `PRIVATE_RANGES_ONLY` に変える → プライベート IP 宛てだけ VPC を通り、それ以外は Google の既定経路で外に出る
- `network.tf` の `allow_run_to_db` の `source_tags` を外す（または別のタグにする）→ Cloud Run が DB に届かず 503 になる
- `ingress` を `INGRESS_TRAFFIC_ALL` に変える → 手元の PC からも届く（トークンがなければ 403）
- クライアントで `X-Serverless-Authorization` の代わりに `Authorization` でトークンを送る → IAM は通るが PostgREST が 500 を返す

## 片付ける

```powershell
./scripts/down.ps1
```

`down.ps1` がすること:

1. `terraform destroy` を実行する。Direct VPC egress で使ったサブネットは、Cloud Run を消してから 1〜2 時間たたないと削除できないので、失敗したら 10 分ごとに最大 3 時間やり直す（そのあいだ PC はスリープしない）
2. gcloud で、課金されるもの（VM、ディスク、NAT、PSC エンドポイント、Cloud Run、DNS ゾーン、Artifact Registry）が残っていないかを確かめる
3. 予約してあった自動 destroy を取り消す
4. ログを `logs/` に残す

サブネットの削除待ちになるのは、無料のサブネットと VPC だけです。課金されるものは 1 回目の destroy で消えます。

### 消し忘れへの備え

| 備え | 効く場面 | 効かない場面 |
| --- | --- | --- |
| `down.ps1` | 手で消すとき。サブネットの解放待ちも自動でやり直す | — |
| 自動 destroy のタスク（`up.ps1` が予約） | 消し忘れたとき。スリープ中なら PC を起こし、電源が切れていたら次にログオンしたときに実行する | PC を何日も起動しないとき |
| VM の自動削除（`vm_max_run_hours`、既定 6 時間） | PC が動いていなくても GCP 側で VM を消す | VM 以外（PSC・NAT・DNS で 1 時間 $0.017 ほど）は残る |

- 自動 destroy が動いたかどうかは `logs/` のログで確かめられます。
- 6 時間より長く使うときは、作る前に `terraform.tfvars` で `vm_max_run_hours` を増やしてください。期限が来ると VM が消え、次の apply で作り直されます（NAT を外したあとだと DB の初期設定が失敗します）。
- さらに安心したいなら、課金アカウントに予算アラート（たとえば 500 円）を設定しておくと、消し忘れたときにメールで気づけます。

## 本番に寄せるなら

- DB のパスワードは Secret Manager に置き、Cloud Run からはシークレット参照にする（ここでは学習用に環境変数とメタデータへ直接入れている）
- DB は Cloud SQL（プライベート IP）にする
- 別プロジェクトや別 VPC から呼ばせたいときは、内部アプリケーションロードバランサ＋サーバーレス NEG を作り、PSC のサービスアタッチメントで公開する
