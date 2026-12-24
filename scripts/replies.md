## Задание №7

### 1. Пользователи жалуются на 502 Bad Gateway от nginx. Твои действия по шагам?

- ```tail -n 50 /var/log/nginx/error.log``` (connect() failed, upstream prematurely closed, too big header)
- Смотрим `access.log` (какие URL и с каким временем ответа отдают 502):**```bash
awk '$9 == 502 {print $1, $4, $7, $NF}' /var/log/nginx/access.log | tail -n 20

- Проверяем логи самого приложения:
  - ```journalctl -u app -n 100 --no-pager```
  - Логи приложения в `/var/log/...` (ищем `Out of memory`, `Fatal error`, `Traceback`, ошибки подключения к БД).
- Проверяем, не убил ли процесс OOM Killer (нехватка RAM):

  - ```bash dmesg -T | grep -i -E 'killed process|oom'```

  - Очередь воркеров и сетевые сокеты:
    - Хватает ли воркеров у бэкенда (например, `pm.max_children` в PHP-FPM или `--workers` в Gunicorn/Uvicorn)? Если все воркеры заняты долгими запросами к БД, новые соединения встают в очередь (`somaxconn`) и отбиваются.
    - Хватает ли файловых дескрипторов (`ulimit -n`, ошибки `Too many open files` в логах).
  - Состояние базы данных и внешних сервисов: Бэкенд часто зависает и падает с 502 из-за блокировок или исчерпания пула соединений в PostgreSQL / MySQL / Redis.

  - Восстановление и профилактика

    - Если сервис упал: перезапускаем (```systemctl restart <service>```), убеждаемся, что 502 исчезли.

    - Если был недавний деплой: при массовых ошибках приложения — откатываем релиз (`rollback`) и разбираем баг на тестовом стенде.
    - Профилактика: настраиваем `Restart=always` в systemd-юните бэкенда, мониторинг 5xx-ошибок и утилизации воркеров, а также алерты по памяти.

    - Проверить конфигурацию Nginx (если проблема в буферах или маршрутизации)

    - Проверяем, куда именно Nginx проксирует запрос (`proxy_pass` или `fastcgi_pass`), и совпадает ли адрес/порт/сокет с настройками бэкенда.
    - Если в логе была ошибка `upstream sent too big header`, увеличиваем буферы в секции `location` или `http`:```nginx```
      - proxy_buffer_size          128k;
      - proxy_buffers              4 256k;
      - proxy_busy_buffers_size    256k;

    - Для PHP-FPM:
      - fastcgi_buffer_size 128k;
      - fastcgi_buffers 4 256k

### 2. Сервис запущен, но не отвечает / таймауты. Как отличить проблему приложения, сети и ресурсов?

- ```curl -v -m 5 '<http://127.0.0.1:8080>'```
   • Если на 127.0.0.1 отвечает быстро, а снаружи висит таймаут → проблема в сети или прокси (фаервол, Security Groups, маршрутизация, балансировщик, MTU, DNS).
  • Если зависает даже на 127.0.0.1 → проблема в приложении, ресурсах хоста или его зависимостях (БД/Redis).
- ```ss -tulpn``` — типичная ошибка: сервис биндится на 127.0.0.1 вместо 0.0.0.0
- Проходит ли TCP-рукопожатие снаружи? (```nc -zv 'ip' 'port'``` или 'telnet'). Если висит на SYN_SENT — пакеты режет фаервол (iptables/nftables, AWS Security Groups) или нет обратного маршрута.
- ```tcpdump -ni any port 8080```   видно, доходят ли пакеты до хоста и уходят ли ответы.
- Скрытые сетевые проблемы: исчерпание таблицы conntrack (nf_conntrack: table full, dropping packet в dmesg), проблемы с MTU (проходит ping, но виснут большие HTTP-ответы), потерю пакетов (mtr).
- Если запрос висит даже локально (127.0.0.1), проверяем, не уперся ли процесс в ресурсы ОС или лимиты: uptime, htop, mpstat -P ALL, free -m, vmstat 1, iostat -xz 1, iotop, df -h, df -i
- Если CPU, RAM, диск и сеть в норме, но ```curl http://127.0.0.1:8080``` всё равно висит по таймауту — проблема внутри самого приложения или его зависимостей/ ss -tpn | grep 'PID' или lsof -i -a -p 'PID' — покажет открытые исходящие соединения в статусе ESTABLISHED или SYN_SENT к БД/API. посмотреть, тратит ли процесс CPU, и снять трассировку/дамп потоков (strace -p 'PID' покажет, на каком системном вызове — например, futex, epoll_wait, read — завис процесс; для Java — jstack, для Go — pprof)

### 3. На сервере закончилось место на диске (/ 100%). Как быстро найти виновника и что безопасно чистить?

- ```df -h```    # использование дискового пространства (блоки)
```df -i```    # использование инодов (количество файлов) Если IUse% = 100% при свободном месте по df -h — виновник папка с миллионами мелких файлов, чаще всего /var/spool, /tmp или кэш приложения

- Найти причину
  - Вариант 1: быстрый интерактивный поиск (если установлен ncdu)
```ncdu -x```/

  - Вариант 2: стандартными утилитами (топ-15 самых тяжелых каталогов в корне)
```du -xhd 1 / 2>/dev/null | sort -hr | head -n 15```
- ```du -xhd 1 /var 2>/dev/null | sort -hr | head -n 15```
- ```sudo find / -xdev -type f -size +500M -exec ls -lh {} + 2>/dev/null | sort -k5 -hr```
- ```sudo lsof +L1```

- Проверить «призраков» (удаленные, но открытые файлы) ```find /proc/*/fd -ls 2>/dev/null | grep '(deleted)```' Как освободить: Перезапустить или послать сигнал переоткрытия логов (USR1 для Nginx) процессу-владельцу (по его PID), либо обнулить дескриптор напрямую: ```truncate -s 0 /proc/<PID>/fd/<FD>```

- ```journalctl --vacuum-size=200M```
- ```truncate -s 0 'file'```
- ```apt-get clean```
- ```docker system df (оценка) → docker image prune -a / docker builder prune```
- ```find /tmp -type f -atime +7 -delete```

### 4. В контейнере не резолвится DNS (bad address / no such host). Где смотреть и что проверить?

- ```docker 'execcontainer' cat /etc/resolv.conf```
-```nslookup google.com 8.8.8.8```      # проверяем, работает ли DNS в обход локального резолвера
```nslookup google.com 127.0.0.11```   # проверяем встроенный DNS Docker
- Если ping до DNS-сервера идет, а nslookup висит — фаервол режет 53-й порт
- ```sysctl net.ipv4.ip_forward```   # должно быть 1
- Правила фаервола (iptables / nftables / ufw / firewalld)
- ```tcpdump -ni any port 53``` видно: уходит ли DNS-запрос из veth-интерфейса контейнера на внешний интерфейс хоста (eth0) и возвращается ли ответ

### 5. Под в CrashLoopBackOff. С чего начнёшь?

- Первым делом делаю ```kubectl describe pod``` и ```kubectl logs --previous``` для упавшего контейнера. В describe смотрю Last State (причину и Exit Code) и Events. Если там OOMKilled (137) — смотрю потребление и поднимаю limits.memory. Если SIGTERM (143) и в событиях Liveness probe failed — тюню тайминги проб или добавляю StartupProbe, чтобы kubelet не убивал медленно стартующий сервис. Если Exit Code 1 — разбираю ошибку в логах: чаще всего это неверный ConfigMap/Secret, недоступность БД при старте или ошибка в аргументах запуска. Если логов нет совсем — поднимаю дебаг-копию пода со sleep и запускаю бинарник вручную

### 6. CI-job падает с «no space left on device» или висит дольше обычного. Что проверить?

- При no space left on device я сначала проверяю на раннере df -h, df -i (иноды) и docker system df — чаще всего диск забивают старые Docker-слои, кэш BuildKit, незачищенные workspace или /tmp в tmpfs. Для профилактики настраиваю регулярный prune, ротацию логов Docker и expire_in на артефакты.
Если джоба висит или тормозит, я смотрю по таймстампам лога, на каком этапе задержка: до старта скрипта (проблемы с раннером, пулом образов или сетью до registry) или внутри конкретного шага. Внутри шага основные причины — утилита ждет интерактивного ввода ([Y/n]), промах мимо кэша зависимостей, деградация сети/DNS до внешних репозиториев, зависший фоновый процесс в тестах или конкуренция за CPU/Disk I/O между параллельными джобами на одном раннере

### 7. Истёк TLS-сертификат, сайт отдаёт ошибку. Как проверить срок и цепочку сертификата из консоли?

- openssl s_client с обязательным флагом -servername для поддержки SNI и передачей через пайп в openssl x509 -noout -dates -subject -issuer, чтобы посмотреть сроки действия. Чтобы проверить всю цепочку и наличие промежуточных сертификатов, добавляю флаг -showcerts и смотрю в конце вывода на Verify return code: если там 0 (ok) — цепочка валидна, если 21 (unable to verify the first certificate) — сервер не отдает промежуточный сертификат (fullchain), а если 10 — один из сертификатов просрочен. Также проверяю локальный файл через openssl x509 -in на случай, если сертификат обновился на диске, но забыли сделать reload веб-сервера
```openssl s_client -connect example.com:443 -servername example.com -showcerts </dev/null | openssl x509 -noout -subject -issuer -dates```
```openssl s_client -connect example.com:443 -servername example.com </dev/null 2>&1 | grep 'Verify return code'```
```openssl x509 -in /etc/letsencrypt/live/example.com/fullchain.pem -noout -dates```

### 8. «Сайт медленный» — с чего начнёшь диагностику (метрики, логи, трейсы), какие команды выполнишь?

- начинаю с декомпозиции задержки. Сначала делаю curl -w с разбивкой по таймингам (DNS, TCP, TLS, TTFB, Total) снаружи и с localhost, чтобы отделить сеть от бэкенда. Дальше смотрю метрики RED и USE: тормозит весь сервис (p50) или только хвосты (p99), был ли скачок RPS или деплой, и нет ли деградации ресурсов на нодах (vmstat, iostat, free -m, ss -lnt). Затем по логам Nginx (сравнивая $request_time и $upstream_response_time) нахожу конкретные медленные эндпоинты, а через распределенные трейсы или pg_stat_activity / slow-логи БД определяю точное узкое место — тяжелый SQL-запрос, блокировку, нехватку воркеров или внешний API

```curl -s -o /dev/null -w 'dns=%{time_namelookup} tcp=%{time_connect} tls=%{time_appconnect} ttfb=%{time_starttransfer} total=%{time_total}\n' https://site/```

### 9. kubectl get pods показывает Pending. Какие причины и как проверить?

```kubectl describe pod``` и читаю секцию Events — там kube-scheduler почти всегда пишет точную причину FailedScheduling. Чаще всего это нехватка requests по CPU/RAM на нодах, несовпадение nodeSelector/affinity, отсутствие tolerations под taints нод, либо зависший в Pending том (unbound PVC). Проверяю ```kubectl get nodes``` (не в NotReady или SchedulingDisabled ли они), kubectl describe nodes (свободные ресурсы и taints) и ```kubectl get pvc```. Если в Events вообще пусто — проверяю, жив ли сам под kube-scheduler в kube-system

### 10. Как посмотреть, какой процесс слушает порт 8080, и кто его открыл?

```sudo ss -tulpn | grep :8080``` (или ```sudo lsof -i :8080 -sTCP:LISTEN```), чтобы получить PID процесса, его имя и проверить, на каком интерфейсе он слушает (0.0.0.0 или 127.0.0.1). Обязательно через sudo, иначе ядро не покажет PID чужих процессов. Затем по полученному PID через ```ps -fp 'PID'```, ```pstree -sp 'PID'``` и ```systemctl status 'PID'``` смотрю пользователя, полную команду запуска, родительский процесс, systemd-юнит или Docker-контейнер, которому принадлежит сокет
