variable "name_prefix" {
  type        = string
  description = "Префикс имён всех ресурсов стека pulse"
  default     = "tf-pulse-dev"
}
variable "volumes" {
  type        = map(string)
  description = "Тома Docker: логическое имя -> суффикс имени тома"
  default = {
    postgres = "postgres-data"
    redis    = "redis-data"
  }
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

variable "postgres_user" {
  type        = string
  description = "Пользователь PostgreSQL"
  default     = "pulse"
}

variable "postgres_db" {
  type        = string
  description = "Имя базы данных PostgreSQL"
  default     = "pulse"
}

variable "postgres_password" {
  type        = string
  description = "Пароль пользователя PostgreSQL"
  sensitive   = true
}
variable "app_image" {
  type        = string
  description = "Образ приложения pulse"
  default     = "sbtdev/devops_study:v1.0.0"
}

variable "app_port" {
  type        = number
  description = "Порт на 127.0.0.1, на который публикуется приложение (внутри контейнера 8080)"
  default     = 8080
}
