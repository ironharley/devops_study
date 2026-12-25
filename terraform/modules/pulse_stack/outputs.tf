output "network_name" {
  description = "Имя созданной docker-сети"
  value       = docker_network.this.name
}
output "volume_names" {
  description = "Имена docker-томов: логическое имя -> реальное имя"
  value       = { for key, volume in docker_volume.this : key => volume.name }
}
output "container_names" {
  description = "Имена контейнеров стека"
  value = {
    postgres = docker_container.postgres.name
    redis    = docker_container.redis.name
    app      = docker_container.app.name
  }
}

output "app_url" {
  description = "Адрес приложения на localhost"
  value       = "http://127.0.0.1:${var.app_port}"
}
