#!/usr/bin/env bash
set -euo pipefail

# Lumira One-Click Installer & Docker Stack Manager (Chinese + English)
# Usage:
#   bash install.sh [start|stop|restart|status|logs]

LINE="================================================================"
REPO_URL="${LUMIRA_REPO_URL:-https://github.com/johntao2004/lumira-next.git}"
REPO_BRANCH="${LUMIRA_BRANCH:-main}"
INSTALL_DIR="${LUMIRA_INSTALL_DIR:-./lumira-next}"
ACTION="${1:-start}"
OS_NAME="$(uname -s)"
ARCH_NAME="$(uname -m)"
START_TS="$(date +%s)"

SUDO_CMD=""
if [ "$(id -u)" -ne 0 ] && command -v sudo >/dev/null 2>&1; then
  SUDO_CMD="sudo"
fi

DOCKER_CMD="docker"

banner() {
  printf "\n%s\n" "$LINE"
  printf "  %s\n" "$1"
  printf "%s\n" "$LINE"
}

die() {
  printf "\n✗ %s\n" "$1" >&2
  exit 1
}

elapsed_since() {
  local now
  now="$(date +%s)"
  printf "%ss" "$((now - $1))"
}

tail_log() {
  local file="$1"
  local lines="${2:-30}"
  if [ -f "$file" ]; then
    printf "\n--- 日志末尾 / Last %s lines of %s ---\n" "$lines" "$file" >&2
    tail -n "$lines" "$file" >&2 || true
    printf "%s\n" "----------------------------------------" >&2
  fi
}

run_quiet() {
  local zh="$1"
  local en="$2"
  local log_file="$3"
  shift 3

  mkdir -p "$(dirname "$log_file")"
  printf "  -> %s / %s...\n" "$zh" "$en"
  local step_ts
  step_ts="$(date +%s)"

  "$@" >>"$log_file" 2>&1 &
  local cmd_pid=$!
  local ticks=0
  while kill -0 "$cmd_pid" 2>/dev/null; do
    sleep 2
    ticks=$((ticks + 2))
    if [ $((ticks % 16)) -eq 0 ]; then
      printf "     ...仍在执行中，已耗时 %ss / Still working (%ss)...\n" "$ticks" "$ticks"
    fi
  done

  set +e
  wait "$cmd_pid"
  local status=$?
  set -e

  if [ "$status" -ne 0 ]; then
    tail_log "$log_file" 30
    die "${zh}失败 / ${en} failed (exit ${status}). 完整日志 / Full log: ${log_file}"
  fi
  printf "  ✓ %s完成 / %s done (%s)\n" "$zh" "$en" "$(elapsed_since "$step_ts")"
}

install_linux_packages() {
  local log_file="$1"
  shift
  local pkgs=("$@")
  if command -v apt-get >/dev/null 2>&1; then
    run_quiet "正在安装缺失系统组件 (${pkgs[*]})" "Installing missing packages (${pkgs[*]})" "$log_file" \
      bash -c "${SUDO_CMD} apt-get update -y && ${SUDO_CMD} apt-get install -y ${pkgs[*]}"
  elif command -v dnf >/dev/null 2>&1; then
    run_quiet "正在安装缺失系统组件 (${pkgs[*]})" "Installing missing packages (${pkgs[*]})" "$log_file" \
      ${SUDO_CMD} dnf install -y "${pkgs[@]}"
  elif command -v yum >/dev/null 2>&1; then
    run_quiet "正在安装缺失系统组件 (${pkgs[*]})" "Installing missing packages (${pkgs[*]})" "$log_file" \
      ${SUDO_CMD} yum install -y "${pkgs[@]}"
  elif command -v apk >/dev/null 2>&1; then
    run_quiet "正在安装缺失系统组件 (${pkgs[*]})" "Installing missing packages (${pkgs[*]})" "$log_file" \
      ${SUDO_CMD} apk add --no-cache "${pkgs[@]}"
  else
    die "无法识别 Linux 包管理器，请先手动安装: ${pkgs[*]} / Unsupported package manager; please install: ${pkgs[*]}"
  fi
}

install_linux_docker() {
  local log_file="$1"
  if command -v apt-get >/dev/null 2>&1; then
    run_quiet "未检测到 Docker，正在自动安装 Docker 与 Compose 插件" "Docker not found; installing Docker & Compose plugin" "$log_file" \
      bash -c "${SUDO_CMD} apt-get update -y && (${SUDO_CMD} apt-get install -y docker.io docker-compose-v2 || ${SUDO_CMD} apt-get install -y docker.io docker-compose-plugin)"
  elif command -v dnf >/dev/null 2>&1; then
    run_quiet "未检测到 Docker，正在自动安装 Docker 与 Compose 插件" "Docker not found; installing Docker & Compose plugin" "$log_file" \
      bash -c "${SUDO_CMD} dnf install -y docker docker-compose-plugin || ${SUDO_CMD} dnf install -y docker-ce docker-ce-cli containerd.io docker-compose-plugin"
  elif command -v yum >/dev/null 2>&1; then
    run_quiet "未检测到 Docker，正在自动安装 Docker 与 Compose 插件" "Docker not found; installing Docker & Compose plugin" "$log_file" \
      bash -c "${SUDO_CMD} yum install -y docker docker-compose-plugin || ${SUDO_CMD} yum install -y docker-ce docker-ce-cli containerd.io docker-compose-plugin"
  elif command -v apk >/dev/null 2>&1; then
    run_quiet "未检测到 Docker，正在自动安装 Docker 与 Compose 插件" "Docker not found; installing Docker & Compose plugin" "$log_file" \
      ${SUDO_CMD} apk add --no-cache docker docker-cli-compose
  else
    die "无法自动安装 Docker，请先安装 Docker Engine 与 Docker Compose v2 后重试 / Unable to auto-install Docker; install Docker Engine & Compose v2 and re-run."
  fi
}

ensure_docker() {
  local log_file="$1"

  if [ "$OS_NAME" = "Linux" ]; then
    local missing=()
    command -v curl >/dev/null 2>&1 || missing+=("curl")
    command -v git >/dev/null 2>&1 || missing+=("git")
    command -v openssl >/dev/null 2>&1 || missing+=("openssl")
    if [ "${#missing[@]}" -gt 0 ]; then
      install_linux_packages "$log_file" "${missing[@]}"
    fi

    if ! command -v docker >/dev/null 2>&1; then
      install_linux_docker "$log_file"
    fi

    if command -v systemctl >/dev/null 2>&1; then
      ${SUDO_CMD} systemctl enable --now docker >>"$log_file" 2>&1 || true
    elif command -v service >/dev/null 2>&1; then
      ${SUDO_CMD} service docker start >>"$log_file" 2>&1 || true
    fi

    if docker info >/dev/null 2>&1; then
      DOCKER_CMD="docker"
    elif [ -n "$SUDO_CMD" ] && $SUDO_CMD docker info >/dev/null 2>&1; then
      DOCKER_CMD="$SUDO_CMD docker"
    else
      die "Docker 服务未运行，请执行 'sudo systemctl start docker' 后重试 / Docker daemon is not running."
    fi

    if ! $DOCKER_CMD compose version >/dev/null 2>&1; then
      install_linux_docker "$log_file"
    fi
  elif [ "$OS_NAME" = "Darwin" ]; then
    if ! command -v docker >/dev/null 2>&1; then
      if command -v brew >/dev/null 2>&1; then
        run_quiet "未检测到 Docker，正在通过 Homebrew 安装 Docker Desktop" "Docker not found; installing Docker Desktop via Homebrew" "$log_file" \
          brew install --cask docker
      else
        die "未检测到 Docker Desktop，请先安装 Docker Desktop 后重新运行 / Docker Desktop not found; install Docker Desktop and re-run."
      fi
    fi

    if ! docker info >/dev/null 2>&1; then
      printf "  -> 正在启动 Docker Desktop，等待引擎就绪... / Starting Docker Desktop and waiting for engine...\n"
      open -a Docker >/dev/null 2>&1 || true
      local waited=0
      while ! docker info >/dev/null 2>&1; do
        sleep 2
        waited=$((waited + 2))
        if [ "$waited" -ge 90 ]; then
          die "等待 Docker Desktop 启动超时，请确认已打开 Docker Desktop 后重试 / Timed out waiting for Docker Desktop."
        fi
      done
    fi
    DOCKER_CMD="docker"
  else
    die "暂不支持当前系统 (${OS_NAME})，请在 Linux 或 macOS 上运行 / Unsupported OS (${OS_NAME}); use Linux or macOS."
  fi

  if ! $DOCKER_CMD compose version >/dev/null 2>&1; then
    die "未检测到 Docker Compose v2，请升级 Docker 后重试 / Docker Compose v2 is required."
  fi
}

resolve_project_dir() {
  local log_file="$1"
  if [ -f "$PWD/deploy/compose.yml" ]; then
    PROJECT_DIR="$PWD"
    printf "  ✓ 使用当前项目目录 / Using current directory: %s\n" "$PROJECT_DIR"
    return
  fi

  if [ -f "$INSTALL_DIR/deploy/compose.yml" ]; then
    PROJECT_DIR="$(cd "$INSTALL_DIR" && pwd)"
    printf "  ✓ 已检测到安装目录 / Using existing directory: %s\n" "$PROJECT_DIR"
    return
  fi

  run_quiet "正在拉取 Lumira 源码 (${REPO_BRANCH})" "Cloning Lumira repository (${REPO_BRANCH})" "$log_file" \
    git clone --branch "$REPO_BRANCH" --depth 1 "$REPO_URL" "$INSTALL_DIR"
  PROJECT_DIR="$(cd "$INSTALL_DIR" && pwd)"
}

rand_hex() {
  local bytes="$1"
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex "$bytes"
  else
    od -An -tx1 -N "$bytes" /dev/urandom | tr -d ' \n'
  fi
}

rand_base64_32() {
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -base64 32 | tr -d '\n'
  else
    head -c 32 /dev/urandom | base64 | tr -d '\n'
  fi
}

ensure_env_file() {
  local env_file="$PROJECT_DIR/deploy/.env"
  if [ -f "$env_file" ]; then
    printf "  ✓ 保留已有密钥配置 / Keeping existing configuration: deploy/.env\n"
    return
  fi

  local default_bind="0.0.0.0"
  if [ "$OS_NAME" = "Darwin" ]; then
    default_bind="127.0.0.1"
  fi
  local bind_host="${LUMIRA_BIND_HOST:-$default_bind}"
  local http_port="${LUMIRA_HTTP_PORT:-8010}"
  local cookie_secure="${LUMIRA_COOKIE_SECURE:-false}"

  local db_bootstrap_pw
  local db_app_pw
  local db_migration_pw
  local secret_key
  local admin_pw
  local worker_token
  db_bootstrap_pw="$(rand_hex 20)"
  db_app_pw="$(rand_hex 20)"
  db_migration_pw="$(rand_hex 20)"
  secret_key="primary=$(rand_base64_32)"
  admin_pw="Lumira!$(rand_hex 8)"
  worker_token="$(rand_hex 48)"

  umask 077
  cat >"$env_file" <<EOF
# Auto-generated by Lumira One-Click Installer (keep private, mode 0600)
LUMIRA_BIND_HOST=${bind_host}
LUMIRA_HTTP_PORT=${http_port}
LUMIRA_COOKIE_SECURE=${cookie_secure}
LUMIRA_DB_BOOTSTRAP_PASSWORD=${db_bootstrap_pw}
LUMIRA_DB_PASSWORD=${db_app_pw}
LUMIRA_DB_MIGRATION_PASSWORD=${db_migration_pw}
LUMIRA_SECRET_KEYS=${secret_key}
LUMIRA_SECRET_ACTIVE_KEY=primary
LUMIRA_BOOTSTRAP_PASSWORD=${admin_pw}
LUMIRA_OFFICE_WORKER_TOKEN=${worker_token}
EOF
  chmod 600 "$env_file"
  printf "  ✓ 已自动生成全套随机安全密钥 / Generated all security keys: deploy/.env\n"
}

read_env_value() {
  local env_file="$1"
  local key="$2"
  local fallback="${3:-}"
  if [ ! -f "$env_file" ]; then
    printf "%s" "$fallback"
    return
  fi
  local val
  val="$(grep -E "^${key}=" "$env_file" | tail -n 1 | cut -d= -f2- || true)"
  if [ -n "$val" ]; then
    printf "%s" "$val"
  else
    printf "%s" "$fallback"
  fi
}

detect_server_ip() {
  if [ "$OS_NAME" = "Linux" ] && command -v hostname >/dev/null 2>&1; then
    hostname -I 2>/dev/null | awk '{print $1}' || true
  fi
}

wait_for_ready() {
  local port="$1"
  local url="http://127.0.0.1:${port}/user/login"
  local timeout_sec=180
  local waited=0

  printf "  -> 等待控制台与后端接口就绪 (%s) / Waiting for web console & backend (%s)...\n" "$url" "$url"
  while [ "$waited" -lt "$timeout_sec" ]; do
    local code
    code="$(curl -s -o /dev/null -w "%{http_code}" --max-time 3 "$url" || true)"
    if [ "$code" = "200" ]; then
      printf "  ✓ 全部服务健康就绪 / All services healthy (%ss)\n" "$waited"
      return 0
    fi
    sleep 2
    waited=$((waited + 2))
    if [ $((waited % 20)) -eq 0 ]; then
      printf "     ...后端正在初始化数据库基线与插件 (%ss) / Backend initializing schema & plugins (%ss)...\n" "$waited" "$waited"
    fi
  done

  die "等待服务就绪超时 (${url})，请运行 'bash install.sh logs' 查看日志 / Readiness timeout; run 'bash install.sh logs'."
}

compose_exec() {
  $DOCKER_CMD compose -f "$PROJECT_DIR/deploy/compose.yml" --env-file "$PROJECT_DIR/deploy/.env" "$@"
}

# Handle management subcommands when run inside an existing directory
if [ "$ACTION" != "start" ] && [ "$ACTION" != "up" ]; then
  if [ -f "$PWD/deploy/compose.yml" ]; then
    PROJECT_DIR="$PWD"
  elif [ -f "$INSTALL_DIR/deploy/compose.yml" ]; then
    PROJECT_DIR="$(cd "$INSTALL_DIR" && pwd)"
  else
    die "未找到 deploy/compose.yml，请先进入项目目录或运行一键安装 / deploy/compose.yml not found."
  fi

  if [ "$OS_NAME" = "Linux" ] && ! docker info >/dev/null 2>&1 && [ -n "$SUDO_CMD" ] && $SUDO_CMD docker info >/dev/null 2>&1; then
    DOCKER_CMD="$SUDO_CMD docker"
  fi

  case "$ACTION" in
    stop|down)
      printf "正在停止 Lumira Docker 服务... / Stopping Lumira Docker services...\n"
      compose_exec stop
      printf "✓ Lumira 容器已全部停止（数据库与文件数据卷已保留） / All Lumira containers stopped (data volumes preserved).\n"
      exit 0
      ;;
    status)
      banner "Lumira 运行状态 / Lumira Service Status"
      compose_exec ps
      PORT_VAL="$(read_env_value "$PROJECT_DIR/deploy/.env" "LUMIRA_HTTP_PORT" "8010")"
      printf "\n  访问地址 / Access URL : http://127.0.0.1:%s/user/login\n\n" "$PORT_VAL"
      exit 0
      ;;
    logs)
      shift || true
      compose_exec logs -f --tail=100 "$@"
      exit 0
      ;;
    restart)
      printf "正在重启 Lumira 服务... / Restarting Lumira services...\n"
      compose_exec restart
      PORT_VAL="$(read_env_value "$PROJECT_DIR/deploy/.env" "LUMIRA_HTTP_PORT" "8010")"
      wait_for_ready "$PORT_VAL"
      printf "✓ 重启完成 / Restart complete: http://127.0.0.1:%s/user/login\n" "$PORT_VAL"
      exit 0
      ;;
    *)
      die "未知命令: ${ACTION}（支持: start | stop | restart | status | logs） / Unknown action: ${ACTION}"
      ;;
  esac
fi

# Main one-click install & start flow
BOOTSTRAP_LOG="${TMPDIR:-/tmp}/lumira-install.log"
: >"$BOOTSTRAP_LOG"

banner "Lumira 一键安装与启动 / Lumira One-Click Installer (${OS_NAME} ${ARCH_NAME})"

printf "[1/5] 检测系统环境（缺什么自动补什么） / Detecting environment & installing prerequisites...\n"
ensure_docker "$BOOTSTRAP_LOG"
printf "  ✓ Docker 与 Docker Compose v2 就绪 / Docker & Compose v2 ready\n"

printf "[2/5] 准备项目代码 / Preparing Lumira repository...\n"
resolve_project_dir "$BOOTSTRAP_LOG"

INSTALL_LOG="$PROJECT_DIR/.runtime/docker-install.log"
mkdir -p "$PROJECT_DIR/.runtime"
: >"$INSTALL_LOG"

printf "[3/5] 校验并生成安全密钥 / Checking & generating security keys...\n"
ensure_env_file

printf "[4/5] 启动全部 5 个容器服务 / Building & starting all 5 Docker services...\n"
printf "  服务顺序 / Startup order:\n"
printf "    1. database      (PostgreSQL 18.6 数据库)\n"
printf "    2. office-worker (LibreOffice 无网隔离文档预览)\n"
printf "    3. server        (Spring Boot / Java 25 后端 API + 15 个核心插件)\n"
printf "    4. web           (Umi 前端静态应用)\n"
printf "    5. edge          (Caddy 统一入口网关)\n"

BUILD_FLAG="--build"
if [ "${LUMIRA_NO_BUILD:-0}" = "1" ]; then
  BUILD_FLAG="--no-build"
fi

if $DOCKER_CMD image inspect lumira-database:18.6 >/dev/null 2>&1; then
  run_quiet "正在启动全部 5 个容器" "Starting all 5 containers" "$INSTALL_LOG" \
    $DOCKER_CMD compose -f "$PROJECT_DIR/deploy/compose.yml" --env-file "$PROJECT_DIR/deploy/.env" up -d $BUILD_FLAG
else
  run_quiet "首次构建并启动全部 5 个容器（仅首次约 3–6 分钟，后续启动仅需数秒）" "First-time build & start of all 5 containers (~3–6 min first run; seconds thereafter)" "$INSTALL_LOG" \
    $DOCKER_CMD compose -f "$PROJECT_DIR/deploy/compose.yml" --env-file "$PROJECT_DIR/deploy/.env" up -d $BUILD_FLAG
fi

HTTP_PORT="$(read_env_value "$PROJECT_DIR/deploy/.env" "LUMIRA_HTTP_PORT" "8010")"
BIND_HOST="$(read_env_value "$PROJECT_DIR/deploy/.env" "LUMIRA_BIND_HOST" "127.0.0.1")"
ADMIN_PASS="$(read_env_value "$PROJECT_DIR/deploy/.env" "LUMIRA_BOOTSTRAP_PASSWORD" "")"
SERVER_IP="$(detect_server_ip)"

printf "[5/5] 等待服务健康就绪 / Waiting for services to become healthy...\n"
wait_for_ready "$HTTP_PORT"

banner "Lumira 部署并启动成功 / Lumira is Ready ($(elapsed_since "$START_TS"))"
printf "  本机访问 / Local URL     : http://127.0.0.1:%s/user/login  (端口 / Port: %s)\n" "$HTTP_PORT" "$HTTP_PORT"
if [ "$BIND_HOST" = "0.0.0.0" ] && [ -n "$SERVER_IP" ]; then
  printf "  外网访问 / Server URL    : http://%s:%s/user/login\n" "$SERVER_IP" "$HTTP_PORT"
fi
printf "  初始账号 / Admin User    : admin\n"
if [ -n "$ADMIN_PASS" ]; then
  printf "  初始密码 / Initial Pass  : %s  (首次登录需改密 / must change on first login)\n" "$ADMIN_PASS"
fi
printf "  密钥配置 / Config File   : %s/deploy/.env\n" "$PROJECT_DIR"
printf "  安装日志 / Install Log   : %s\n" "$INSTALL_LOG"
printf "\n"
printf "  查看状态 / Status        : bash install.sh status\n"
printf "  停止服务 / Stop          : bash install.sh stop\n"
printf "  重启服务 / Restart       : bash install.sh restart\n"
printf "  查看日志 / View Logs     : bash install.sh logs\n"
printf "%s\n\n" "$LINE"
