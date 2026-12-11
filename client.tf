# クライアント（小さい VM）。外部 IP なし、Private Google Access なしのサブネットに置く
resource "google_service_account" "client" {
  account_id   = "${var.prefix}-client"
  display_name = "Cloud Run private network lab - client VM"

  depends_on = [google_project_service.this]
}

resource "google_compute_instance" "client" {
  name         = "${var.prefix}-client"
  machine_type = "e2-micro"
  zone         = var.zone
  tags         = ["client"]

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
    subnetwork = google_compute_subnetwork.client.id
    # access_config を書かない = 外部 IP なし
  }

  metadata = {
    enable-oslogin = "TRUE"
  }

  service_account {
    email  = google_service_account.client.email
    scopes = ["cloud-platform"]
  }

  shielded_instance_config {
    enable_secure_boot = true
  }
}
