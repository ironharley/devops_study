variable "name_prefix" {
  type        = string
  description = "Префикс имён ресурсов стека pulse"
  default     = "tf-pulse-dev"
}
variable "db_password" {
  type        = string
  description = "Пароль пользователя PostgreSQL (через TF_VAR_db_password или terraform.tfvars)"
  sensitive   = true
}
variable "app_port" {
  type        = number
  description = "Порт на 127.0.0.1 для приложения pulse"
  default     = 8080
}

variable "postgres_image" {
  type        = string
  description = "Образ PostgreSQL"
  default     = "postgres:16-alpine"
}

variable "redis_image" {
  type        = string
  description = "Образ Redis"
  default     = "redis:7-alpine"
}

variable "app_image" {
  type        = string
  description = "Образ приложения pulse"
  default     = "sbtdev/devops_study:v1.0.0"
}
