resource "docker_network" "this" {
  name = "${var.name_prefix}-net"
}
resource "docker_volume" "this" {
  for_each = var.volumes
  name     = "${var.name_prefix}-${each.value}"
}

resource "docker_container" "postgres" {
  name    = "${var.name_prefix}-postgres"
  image   = var.postgres_image
  restart = "unless-stopped"

  env = [
    "POSTGRES_USER=${var.postgres_user}",
    "POSTGRES_PASSWORD=${var.postgres_password}",
    "POSTGRES_DB=${var.postgres_db}",
  ]

  volumes {
    volume_name    = docker_volume.this["postgres"].name
    container_path = "/var/lib/postgresql/data"
  }

  networks_advanced {
    name    = docker_network.this.name
    aliases = ["postgres"]
  }

  healthcheck {
    test     = ["CMD-SHELL", "pg_isready -U ${var.postgres_user} -d ${var.postgres_db}"]
    interval = "10s"
    timeout  = "5s"
    retries  = 5
  }
}

resource "docker_container" "redis" {
  name    = "${var.name_prefix}-redis"
  image   = var.redis_image
  restart = "unless-stopped"
  command = ["redis-server", "--appendonly", "yes"]

  volumes {
    volume_name    = docker_volume.this["redis"].name
    container_path = "/data"
  }

  networks_advanced {
    name    = docker_network.this.name
    aliases = ["redis"]
  }

  healthcheck {
    test     = ["CMD", "redis-cli", "ping"]
    interval = "10s"
    timeout  = "5s"
    retries  = 5
  }
}

resource "docker_container" "app" {
  name    = "${var.name_prefix}-app"
  image   = var.app_image
  restart = "unless-stopped"

  env = [
    "PORT=8080",
    "DB_ADDR=postgres:5432",
    "REDIS_ADDR=redis:6379",
    "POSTGRES_PASSWORD=${var.postgres_password}",
  ]

  ports {
    ip       = "127.0.0.1"
    internal = 8080
    external = var.app_port
  }

  networks_advanced {
    name = docker_network.this.name
  }

healthcheck {
    test         = ["CMD-SHELL", "wget -q -O /dev/null http://127.0.0.1:8080/healthz || exit 1"]
    interval     = "10s"
    timeout      = "5s"
    retries      = 5
    start_period = "5s"
  }

  depends_on = [
    docker_container.postgres,
    docker_container.redis,
  ]
}
