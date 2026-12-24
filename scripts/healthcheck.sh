#!/usr/bin/env bash
set -euo pipefail

export LC_NUMERIC=C

# Функция вывода справки (принимает код возврата, по умолчанию 2)
usage() {
    local code="${1:-2}"
    cat >&2 <<EOF
Usage: $0 <url> [retries] [timeout]
  url     : Must start with http:// or https://
  retries : Positive integer (default: 3)
  timeout : Positive number/integer in seconds (default: 5)
EOF
    exit "$code"
}

# 0. Обработка запроса справки
if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage 0
fi

# 1. Валидация количества аргументов
if [[ $# -lt 1 || $# -gt 3 ]]; then
    echo "Error: Invalid number of arguments." >&2
    usage 2
fi

URL="$1"
RETRIES="${2:-3}"
TIMEOUT="${3:-5}"
RETRY_DELAY="${RETRY_DELAY:-1}"

# 2. Валидация URL (проверка схемы http/https и отсутствия пробелов)
if [[ ! "$URL" =~ ^https?://[^[:space:]]+$ ]]; then
    echo "Error: Invalid URL '$URL'. Must start with http:// or https://" >&2
    usage 2
fi

# 3. Валидация RETRIES (целое число >= 1)
if [[ ! "$RETRIES" =~ ^[1-9][0-9]*$ ]]; then
    echo "Error: Retries must be a positive integer (got '$RETRIES')." >&2
    usage 2
fi

# 4. Валидация TIMEOUT (целое или дробное число > 0, например 5 или 2.5)
if [[ ! "$TIMEOUT" =~ ^[0-9]+(\.[0-9]+)?$ ]] || [[ "$TIMEOUT" =~ ^0+(\.0+)?$ ]]; then
    echo "Error: Timeout must be a positive number (got '$TIMEOUT')." >&2
    usage 2
fi

for ((attempt=1; attempt<=RETRIES; attempt++)); do
    CURL_EXIT=0
    OUTPUT=$(curl -s -o /dev/null -m "$TIMEOUT" -w "%{http_code} %{time_total}" "$URL" 2>/dev/null) || CURL_EXIT=$?

    read -r HTTP_CODE TIME_TOTAL <<< "${OUTPUT:-000 0}"

    # Проверяем успешный код завершения curl и HTTP-статус 2xx или 3xx
    if [[ $CURL_EXIT -eq 0 && "$HTTP_CODE" =~ ^[23][0-9]{2}$ ]]; then
        echo "Attempt ${attempt}/${RETRIES}: OK | Status: ${HTTP_CODE} | Time: ${TIME_TOTAL}s"
        exit 0
    fi

    STATUS_DISPLAY="${HTTP_CODE:-000}"
    [[ "$STATUS_DISPLAY" == "000" ]] && STATUS_DISPLAY="TIMEOUT/ERR (curl exit: $CURL_EXIT)"

    echo "Attempt ${attempt}/${RETRIES}: FAIL | Status: ${STATUS_DISPLAY} | Time: ${TIME_TOTAL:-0}s" >&2

    if [[ $attempt -lt $RETRIES ]]; then
        sleep "$RETRY_DELAY"
    fi
done

exit 1
