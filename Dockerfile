# Стадия 1: сборка
FROM golang:1.26-alpine AS builder
ARG VERSION=0.0.0
WORKDIR /app
COPY go.mod ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags "-s -w -X main.version=${VERSION}"  -o pulse . 

# Стадия 2: запуск
FROM alpine:3.21
RUN apk --no-cache add ca-certificates && addgroup -g 10050 servicegroup && adduser -D -u 10050 -G servicegroup serviceuser
WORKDIR /app
COPY --from=builder /app/pulse /app/pulse
USER 10050:10050
EXPOSE 8080
ENTRYPOINT ["/app/pulse"]
HEALTHCHECK --interval=10s --start-period=5s --timeout=5s --retries=3 CMD wget -q -O /dev/null http://127.0.0.1:8080/healthz  || exit 1