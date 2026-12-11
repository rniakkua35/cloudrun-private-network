# DB サーバ（PostgreSQL を入れた VM）。外部 IP は付けない
resource "random_password" "db" {
  length  = 24
  special = false # 接続 URI にそのまま埋め込むので記号は使わない
}

resource "google_service_account" "db" {
  account_id   = "${var.prefix}-db"
  display_name = "Cloud Run private network lab - DB VM"

  depends_on = [google_project_service.this]
}

resource "google_compute_instance" "db" {
  name         = "${var.prefix}-db"
  machine_type = "e2-small"
  zone         = var.zone
  tags         = ["db"]

  allow_stopping_for_update = true

  boot_disk {
    initialize_params {
      image = "debian-cloud/debian-12"
      size  = 10
      type  = "pd-standard" # いちばん安いディスク
    }
  }

  # 消し忘れの保険: 作ってから vm_max_run_hours たつと GCP が VM ごと削除する
  scheduling {
    max_run_duration {
      seconds = var.vm_max_run_hours * 3600
    }
    instance_termination_action = "DELETE"
  }

  network_interface {
    subnetwork = google_compute_subnetwork.db.id
    network_ip = local.db_ip
    # access_config を書かない = 外部 IP なし
  }

  metadata = {
    enable-oslogin = "TRUE"
  }

  # 学習用なので DB のパスワードがメタデータに入る。本番では Secret Manager などを使う
  metadata_startup_script = templatefile("${path.module}/scripts/db-startup.sh.tftpl", {
    run_egress_cidr = local.run_egress_cidr
    db_password     = random_password.db.result
  })

  service_account {
    email  = google_service_account.db.email
    scopes = ["cloud-platform"]
  }

  shielded_instance_config {
    enable_secure_boot = true
  }

  # 起動時の apt install に NAT が要る
  depends_on = [google_compute_router_nat.db]
}
