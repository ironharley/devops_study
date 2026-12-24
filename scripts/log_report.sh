#!/usr/bin/env bash
set -euo pipefail

usage() {
    local exit_code="${1:-2}"
    cat >&2 <<EOF
Usage: $0 <access.log>
       $0 -h | --help

Arguments:
  access.log   Path to readable Nginx access log file (combined format)
EOF
    exit "$exit_code"
}

# 1. Обработка справки до проверки существования файла
if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage 0
fi

# 2. Валидация количества аргументов
if [[ $# -ne 1 ]]; then
    echo "Error: Exactly one argument is required." >&2
    usage 2
fi

LOG_FILE="$1"

if [[ ! -f "$LOG_FILE" || ! -r "$LOG_FILE" ]]; then
    echo "Error: File '$LOG_FILE' does not exist or is not readable." >&2
    exit 1
fi

# 3. Подсчет общего числа запросов и количества 5xx-ошибок за один проход awk.
read -r TOTAL_REQ ERR_5XX PERCENT_5XX < <(
    awk -F'"' '
    NF >= 3 {
        total++
        split($3, rest, " ")
        if (rest[1] ~ /^5[0-9]{2}$/) {
            err++
        }
    }
    END {
        pct = (total > 0) ? (err / total) * 100 : 0
        printf "%d %d %.2f%%\n", total, err, pct
    }' "$LOG_FILE"
)

echo "=== Nginx Access Log Report: $LOG_FILE ==="
echo "Total requests : $TOTAL_REQ"
echo "5xx errors     : $ERR_5XX ($PERCENT_5XX)"
echo ""
echo "Top 10 IPs by 5xx errors:"

if [[ "$ERR_5XX" -eq 0 ]]; then
    echo "  No 5xx errors found."
    exit 0
fi

# 4. Извлечение IP, подсчет, сортировка и вывод топ-10.
# Вместо `head -n 10` (который закрывает pipe и вызывает SIGPIPE / exit 141 у sort при pipefail)
# используем фильтр `NR <= 10` в финальном awk — он дочитывает поток до конца без разрыва канала.
awk -F'"' '
NF >= 3 {
    split($1, pre, " ")
    split($3, rest, " ")
    if (rest[1] ~ /^5[0-9]{2}$/) {
        print pre[1]
    }
}' "$LOG_FILE" \
    | sort \
    | uniq -c \
    | sort -rn \
    | awk 'NR <= 10 {printf "  %-18s %s\n", $2, $1}'

exit 0
