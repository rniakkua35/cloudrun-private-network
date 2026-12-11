# VPC とサブネット、ファイアウォール、（インストールのあいだだけ）DB 用の Cloud NAT
locals {
  client_cidr     = "10.10.1.0/24"
  db_cidr         = "10.10.2.0/24"
  run_egress_cidr = "10.10.3.0/24"              # Cloud Run の Direct VPC egress が IP を取るサブネット（/26 以上が推奨）
  db_ip           = cidrhost(local.db_cidr, 10) # 10.10.2.10

  run_network_tag = "cloudrun-app"
}

resource "google_compute_network" "vpc" {
  name                    = "${var.prefix}-vpc"
  auto_create_subnetworks = false

  depends_on = [google_project_service.this]
}

# クライアント VM のサブネット。
# Private Google Access は無効にしておき、Google 側（run.app）には PSC エンドポイント経由でしか届かないようにする
resource "google_compute_subnetwork" "client" {
  name                     = "${var.prefix}-client"
  region                   = var.region
  network                  = google_compute_network.vpc.id
  ip_cidr_range            = local.client_cidr
  private_ip_google_access = false
}

resource "google_compute_subnetwork" "db" {
  name                     = "${var.prefix}-db"
  region                   = var.region
  network                  = google_compute_network.vpc.id
  ip_cidr_range            = local.db_cidr
  private_ip_google_access = false
}

# Cloud Run（Direct VPC egress）専用のサブネット。
# Cloud Run のインスタンスはこの範囲の IP を持って VPC に出てくる
resource "google_compute_subnetwork" "run_egress" {
  name                     = "${var.prefix}-run-egress"
  region                   = var.region
  network                  = google_compute_network.vpc.id
  ip_cidr_range            = local.run_egress_cidr
  private_ip_google_access = false
}

# IAP 経由の SSH だけを受け付ける（VM には外部 IP を付けない）
resource "google_compute_firewall" "allow_iap_ssh" {
  name          = "${var.prefix}-allow-iap-ssh"
  network       = google_compute_network.vpc.id
  direction     = "INGRESS"
  source_ranges = ["35.235.240.0/20"] # IAP TCP 転送の送信元
  target_tags   = ["client", "db"]

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }
}

# Cloud Run → DB（5432）だけを許可する。
# 送信元は Cloud Run に付けたネットワークタグで指定する（クライアント VM からは DB に届かない）
resource "google_compute_firewall" "allow_run_to_db" {
  name        = "${var.prefix}-allow-run-to-db"
  network     = google_compute_network.vpc.id
  direction   = "INGRESS"
  source_tags = [local.run_network_tag]
  target_tags = ["db"]

  allow {
    protocol = "tcp"
    ports    = ["5432"]
  }
}

# DB VM が apt で PostgreSQL を入れるための Cloud NAT。対象は DB サブネットだけ。
# Cloud Run の egress サブネットとクライアントのサブネットは NAT の対象外なので、インターネットには出られない
resource "google_compute_router" "router" {
  count = var.enable_db_nat ? 1 : 0

  name    = "${var.prefix}-router"
  region  = var.region
  network = google_compute_network.vpc.id
}

resource "google_compute_router_nat" "db" {
  count = var.enable_db_nat ? 1 : 0

  name                               = "${var.prefix}-db-nat"
  router                             = google_compute_router.router[0].name
  region                             = var.region
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "LIST_OF_SUBNETWORKS"

  subnetwork {
    name                    = google_compute_subnetwork.db.id
    source_ip_ranges_to_nat = ["ALL_IP_RANGES"]
  }
}
