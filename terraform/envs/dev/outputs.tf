output "network_name" {
  description = "Имя docker-сети стека"
  value       = module.pulse_stack.network_name
}
output "volume_names" {
  description = "Имена docker-томов стека"
  value       = module.pulse_stack.volume_names
}
output "container_names" {
  description = "Имена контейнеров стека"
  value       = module.pulse_stack.container_names
}
output "app_url" {
  description = "Адрес приложения на localhost"
  value       = module.pulse_stack.app_url
}
