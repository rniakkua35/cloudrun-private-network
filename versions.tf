# Terraform 本体とプロバイダのバージョン
# 学習用の使い捨て環境なので、tfstate はローカルに置く（GCS バックエンドは使わない）
terraform {
  required_version = ">= 1.9"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 8.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
  zone    = var.zone
}
