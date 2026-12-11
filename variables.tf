variable "project_id" {
  description = "検証に使う GCP プロジェクト ID"
  type        = string
}

variable "region" {
  description = "リソースを作るリージョン"
  type        = string
  default     = "asia-northeast1"
}

variable "zone" {
  description = "VM を置くゾーン"
  type        = string
  default     = "asia-northeast1-b"
}

variable "prefix" {
  description = "リソース名の接頭辞"
  type        = string
  default     = "crpn"
}

variable "psc_endpoint_name" {
  description = "PSC エンドポイント（Google API 向け）の名前。1〜20 文字の英小文字と数字だけで、ハイフンは使えない"
  type        = string
  default     = "crpnpsc"

  validation {
    condition     = can(regex("^[a-z][a-z0-9]{0,19}$", var.psc_endpoint_name))
    error_message = "英小文字で始まる 1〜20 文字の英小文字・数字にしてください（ハイフン不可）。"
  }
}

variable "psc_endpoint_ip" {
  description = "PSC エンドポイントの内部 IP。VPC のどのサブネットの範囲にも入らないアドレスにする"
  type        = string
  default     = "10.10.100.100"
}

variable "enable_db_nat" {
  description = "DB サブネットに Cloud NAT を付けるか。DB VM が PostgreSQL を apt で入れるあいだだけ必要で、入れ終わったら false にして完全な閉域にする"
  type        = bool
  default     = true
}

variable "vm_max_run_hours" {
  description = "VM が作られてから自動で削除されるまでの時間。消し忘れたときの保険（GCP 側で消えるので PC が落ちていても効く）"
  type        = number
  default     = 6

  validation {
    condition     = var.vm_max_run_hours >= 1 && var.vm_max_run_hours <= 24
    error_message = "1〜24 時間の範囲にしてください。"
  }
}

variable "postgrest_image_tag" {
  description = "Cloud Run で動かす PostgREST（DB の表を REST API として返すアプリ）のイメージタグ"
  type        = string
  default     = "v12.2.3"
}
