# 上り（クライアント → Cloud Run）の閉域化
# Google API 向けの PSC エンドポイントを VPC 内の IP に作り、run.app の名前解決をその IP に向ける

resource "google_compute_global_address" "psc" {
  name         = "${var.prefix}-psc-ip"
  purpose      = "PRIVATE_SERVICE_CONNECT"
  address_type = "INTERNAL"
  address      = var.psc_endpoint_ip
  network      = google_compute_network.vpc.id
}

# PSC エンドポイント本体。target = "all-apis" で、run.app を含む Google API 全般に届く
resource "google_compute_global_forwarding_rule" "psc" {
  name                  = var.psc_endpoint_name # 1〜20 文字の英小文字と数字だけ
  target                = "all-apis"
  network               = google_compute_network.vpc.id
  ip_address            = google_compute_global_address.psc.id
  load_balancing_scheme = ""
}

# VPC の中だけで効く run.app のプライベートゾーン
resource "google_dns_managed_zone" "run_app" {
  name       = "${var.prefix}-run-app"
  dns_name   = "run.app."
  visibility = "private"

  private_visibility_config {
    networks {
      network_url = google_compute_network.vpc.id
    }
  }

  depends_on = [google_project_service.this]
}

# *.run.app を PSC エンドポイントの IP に向ける
resource "google_dns_record_set" "run_app_wildcard" {
  managed_zone = google_dns_managed_zone.run_app.name
  name         = "*.run.app."
  type         = "A"
  ttl          = 300
  rrdatas      = [google_compute_global_address.psc.address]
}
