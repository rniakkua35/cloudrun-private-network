# Cloud Run 本体
#   上り: ingress = 内部のみ（インターネットからの run.app へのアクセスは拒否）
#   下り: Direct VPC egress + ALL_TRAFFIC（すべての送信を VPC に流す。NAT が無いのでインターネットには出られない）

# Docker Hub のイメージを Artifact Registry 経由で取ってくるリモートリポジトリ
# （Docker Hub の匿名プル制限を避けるため）
resource "google_artifact_registry_repository" "dockerhub" {
  location      = var.region
  repository_id = "${var.prefix}-dockerhub"
  format        = "DOCKER"
  mode          = "REMOTE_REPOSITORY"

  remote_repository_config {
    description = "Docker Hub"
    docker_repository {
      public_repository = "DOCKER_HUB"
    }
  }

  depends_on = [google_project_service.this]
}

# Cloud Run の実行用サービスアカウント（何の権限も付けない）
resource "google_service_account" "run" {
  account_id   = "${var.prefix}-run"
  display_name = "Cloud Run private network lab - app"

  depends_on = [google_project_service.this]
}

locals {
  postgrest_image = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.dockerhub.repository_id}/postgrest/postgrest:${var.postgrest_image_tag}"
}

resource "google_cloud_run_v2_service" "app" {
  name                = "${var.prefix}-app"
  location            = var.region
  ingress             = "INGRESS_TRAFFIC_INTERNAL_ONLY"
  deletion_protection = false

  template {
    service_account = google_service_account.run.email

    scaling {
      min_instance_count = 0
      max_instance_count = 2
    }

    vpc_access {
      network_interfaces {
        network    = google_compute_network.vpc.id
        subnetwork = google_compute_subnetwork.run_egress.id
        tags       = [local.run_network_tag] # DB 側のファイアウォールがこのタグで許可する
      }
      egress = "ALL_TRAFFIC"
    }

    containers {
      image = local.postgrest_image

      ports {
        container_port = 3000
      }

      # 学習用なのでパスワードを環境変数に直接入れる。本番では Secret Manager を参照する
      env {
        name  = "PGRST_DB_URI"
        value = "postgres://authenticator:${random_password.db.result}@${local.db_ip}:5432/appdb"
      }
      env {
        name  = "PGRST_DB_SCHEMAS"
        value = "api"
      }
      env {
        name  = "PGRST_DB_ANON_ROLE"
        value = "web_anon"
      }

      resources {
        limits = {
          cpu    = "1"
          memory = "512Mi"
        }
      }
    }
  }

  depends_on = [google_project_service.this]
}

# クライアント VM のサービスアカウントにだけ呼び出しを許可する（未認証の呼び出しは不可）
resource "google_cloud_run_v2_service_iam_member" "client_invoker" {
  location = google_cloud_run_v2_service.app.location
  name     = google_cloud_run_v2_service.app.name
  role     = "roles/run.invoker"
  member   = "serviceAccount:${google_service_account.client.email}"
}
