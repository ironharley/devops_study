#!/usr/bin/env bash
set -euo pipefail

# Функция вывода справки
usage() {
    local exit_code="${1:-2}"
    cat >&2 <<EOF
Usage: $0 <db> [retention_days]
       $0 -h | --help

Arguments:
  db              Database name (allowed characters: A-Z, a-z, 0-9, _)
  retention_days  Non-negative integer for backup retention in days (default: 7)

Environment variables:
  BACKUP_DIR      Directory to store backups (default: /var/backups/postgresql)
EOF
    exit "$exit_code"
}

# 1. Обработка флагов справки до любых операций с ФС и БД
if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage 0
fi

# 2. Проверка количества аргументов
if [[ $# -lt 1 || $# -gt 2 ]]; then
    echo "Error: Invalid number of arguments." >&2
    usage 2
fi

DB_NAME="$1"
RETENTION_DAYS="${2:-7}"

# 3. Валидация имени БД (строго латиница, цифры и подчеркивание; защита от path traversal и инъекций в find)
if [[ ! "$DB_NAME" =~ ^[A-Za-z0-9_]+$ ]]; then
    echo "Error: Invalid database name '${DB_NAME}'. Only [A-Za-z0-9_] are allowed." >&2
    usage 2
fi

# 4. Валидация retention_days (только целое неотрицательное число: 0, 1, 7, 30...)
if [[ ! "$RETENTION_DAYS" =~ ^[0-9]+$ ]]; then
    echo "Error: Invalid retention_days '${RETENTION_DAYS}'. Must be a non-negative integer." >&2
    usage 2
fi

# Инициализация путей (только после успешной валидации)
BACKUP_DIR="${BACKUP_DIR:-/var/backups/postgresql}"
LOG_FILE="${BACKUP_DIR}/backup_${DB_NAME}.log"
TIMESTAMP=$(date +"%Y%m%d_%H%M%S")
BACKUP_FILE="${BACKUP_DIR}/${DB_NAME}_${TIMESTAMP}.dump"

# Создаем каталог для бэкапов
mkdir -p "$BACKUP_DIR"

# Функция логирования (пишет одновременно в консоль и в лог-файл)
log() {
    local level="$1"
    local message="$2"
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [$level] $message" | tee -a "$LOG_FILE"
}

log "INFO" "Starting backup for database '${DB_NAME}'..."

# Выполнение pg_dump
if pg_dump -Fc -d "$DB_NAME" -f "$BACKUP_FILE" 2>>"$LOG_FILE"; then
    if [[ -s "$BACKUP_FILE" ]]; then
        FILE_SIZE=$(du -h "$BACKUP_FILE" | cut -f1)
        log "INFO" "Backup succeeded: ${BACKUP_FILE} (Size: ${FILE_SIZE})"
    else
        log "ERROR" "Backup file is empty: ${BACKUP_FILE}"
        rm -f "$BACKUP_FILE"
        exit 1
    fi
else
    log "ERROR" "pg_dump failed for database '${DB_NAME}'. Check log for details."
    rm -f "$BACKUP_FILE"
    exit 1
fi

# Удаление старых бэкапов (только если RETENTION_DAYS > 0 или по стандартной логике mtime)
log "INFO" "Cleaning up backups older than ${RETENTION_DAYS} days..."
DELETED_COUNT=$(find "$BACKUP_DIR" -maxdepth 1 -type f -name "${DB_NAME}_*.dump" -mtime +"$RETENTION_DAYS" -print -delete | wc -l)
log "INFO" "Removed ${DELETED_COUNT} old backup file(s)."

log "INFO" "Backup process completed."
exit 0
