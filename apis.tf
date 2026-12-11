# 使う API を有効にする。destroy しても API は無効にしない
locals {
  services = [
    "compute.googleapis.com",          # VPC・VM・PSC エンドポイント
    "run.googleapis.com",              # Cloud Run
    "dns.googleapis.com",              # run.app のプライベートゾーン
    "servicedirectory.googleapis.com", # PSC エンドポイント（Google API 向け）が使う
    "artifactregistry.googleapis.com", # Docker Hub のリモートリポジトリ
    "iap.googleapis.com",              # VM への IAP 経由 SSH
  ]
}

resource "google_project_service" "this" {
  for_each = toset(local.services)

  service            = each.value
  disable_on_destroy = false
}
