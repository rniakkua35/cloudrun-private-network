output "cloud_run_url" {
  description = "Cloud Run の URL（VPC の中からだけ届く）"
  value       = google_cloud_run_v2_service.app.uri
}

output "psc_endpoint_ip" {
  description = "PSC エンドポイントの IP。VPC 内では *.run.app がこの IP に解決される"
  value       = google_compute_global_address.psc.address
}

output "db_internal_ip" {
  description = "DB サーバの内部 IP"
  value       = local.db_ip
}

output "ssh_client" {
  description = "クライアント VM に IAP 経由で入るコマンド"
  value       = "gcloud compute ssh ${google_compute_instance.client.name} --zone ${var.zone} --tunnel-through-iap --project ${var.project_id}"
}

output "ssh_db" {
  description = "DB VM に IAP 経由で入るコマンド"
  value       = "gcloud compute ssh ${google_compute_instance.db.name} --zone ${var.zone} --tunnel-through-iap --project ${var.project_id}"
}
