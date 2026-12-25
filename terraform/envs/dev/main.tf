module "pulse_stack" {
  source = "../../modules/pulse_stack"

  name_prefix       = var.name_prefix
  app_port          = var.app_port
  postgres_image    = var.postgres_image
  redis_image       = var.redis_image
  app_image         = var.app_image
  postgres_password = var.db_password
}