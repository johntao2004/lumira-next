#!/usr/bin/env bash
set -euo pipefail

# Lumira One-Click Installer & Docker Stack Manager (Chinese + English, stacked lines)
# Supports: Ubuntu/Debian, RHEL/CentOS/Rocky/Alma/Fedora, Alpine, openSUSE, Arch, macOS, Windows (Git Bash/WSL2)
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

# Color palette (enabled on TTY unless NO_COLOR is set)
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  C_RESET="$(printf '\033[0m')"
  C_BOLD="$(printf '\033[1m')"
  C_DIM="$(printf '\033[2m')"
  C_RED="$(printf '\033[31m')"
  C_GREEN="$(printf '\033[32m')"
  C_YELLOW="$(printf '\033[33m')"
  C_BLUE="$(printf '\033[34m')"
  C_CYAN="$(printf '\033[36m')"
else
  C_RESET=""
  C_BOLD=""
  C_DIM=""
  C_RED=""
  C_GREEN=""
  C_YELLOW=""
  C_BLUE=""
  C_CYAN=""
fi

IS_WINDOWS_BASH=0
case "$OS_NAME" in
  MINGW*|MSYS*|CYGWIN*) IS_WINDOWS_BASH=1 ;;
esac

SUDO_CMD=""
if [ "$IS_WINDOWS_BASH" -eq 0 ] && [ "$(id -u)" -ne 0 ] && command -v sudo >/dev/null 2>&1; then
  SUDO_CMD="sudo"
fi

DOCKER_CMD="docker"

banner() {
  local zh="$1"
  local en="$2"
  printf "\n%s%s%s\n" "${C_CYAN}${C_BOLD}" "$LINE" "${C_RESET}"
  printf "%s  %s%s\n" "${C_CYAN}${C_BOLD}" "$zh" "${C_RESET}"
  printf "%s  %s%s\n" "${C_CYAN}" "$en" "${C_RESET}"
  printf "%s%s%s\n" "${C_CYAN}${C_BOLD}" "$LINE" "${C_RESET}"
}

step_log() {
  local num="$1"
  local zh="$2"
  local en="$3"
  printf "%s[%s]%s %s%s%s\n" "${C_BLUE}${C_BOLD}" "$num" "${C_RESET}" "${C_BOLD}" "$zh" "${C_RESET}"
  printf "%s      %s%s\n" "${C_DIM}" "$en" "${C_RESET}"
}

ok_log() {
  local zh="$1"
  local en="$2"
  printf "%s  ✓ %s%s\n" "${C_GREEN}" "$zh" "${C_RESET}"
  printf "%s    %s%s\n" "${C_DIM}" "$en" "${C_RESET}"
}

info_log() {
  local zh="$1"
  local en="$2"
  printf "%s  -> %s%s\n" "${C_YELLOW}" "$zh" "${C_RESET}"
  printf "%s     %s%s\n" "${C_DIM}" "$en" "${C_RESET}"
}

dim_log() {
  local zh="$1"
  local en="$2"
  printf "%s     %s%s\n" "${C_DIM}" "$zh" "${C_RESET}"
  printf "%s     %s%s\n" "${C_DIM}" "$en" "${C_RESET}"
}

die() {
  local zh="$1"
  local en="$2"
  printf "\n%s✗ %s%s\n" "${C_RED}${C_BOLD}" "$zh" "${C_RESET}" >&2
  printf "%s  %s%s\n" "${C_RED}" "$en" "${C_RESET}" >&2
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
    printf "\n%s--- 日志末尾 (%s 行): %s ---%s\n" "${C_RED}" "$lines" "$file" "${C_RESET}" >&2
    printf "%s--- Last %s lines of %s ---%s\n" "${C_RED}" "$lines" "$file" "${C_RESET}" >&2
    tail -n "$lines" "$file" >&2 || true
    printf "%s----------------------------------------%s\n" "${C_RED}" "${C_RESET}" >&2
  fi
}

run_quiet_allow_fail() {
  local zh="$1"
  local en="$2"
  local log_file="$3"
  shift 3

  mkdir -p "$(dirname "$log_file")"
  info_log "${zh}..." "${en}..."
  local step_ts
  step_ts="$(date +%s)"

  "$@" >>"$log_file" 2>&1 &
  local cmd_pid=$!
  local ticks=0
  while kill -0 "$cmd_pid" 2>/dev/null; do
    sleep 2
    ticks=$((ticks + 2))
    if [ $((ticks % 16)) -eq 0 ]; then
      dim_log "...仍在执行中，已耗时 ${ticks}s" "...Still working (${ticks}s)"
    fi
  done

  set +e
  wait "$cmd_pid"
  local status=$?
  set -e

  if [ "$status" -eq 0 ]; then
    local used
    used="$(elapsed_since "$step_ts")"
    ok_log "${zh}完成 (${used})" "${en} done (${used})"
    return 0
  fi
  return "$status"
}

run_quiet() {
  local zh="$1"
  local en="$2"
  local log_file="$3"
  shift 3
  if ! run_quiet_allow_fail "$zh" "$en" "$log_file" "$@"; then
    tail_log "$log_file" 30
    die "${zh}失败，完整日志: ${log_file}" "${en} failed. Full log: ${log_file}"
  fi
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
  elif command -v zypper >/dev/null 2>&1; then
    run_quiet "正在安装缺失系统组件 (${pkgs[*]})" "Installing missing packages (${pkgs[*]})" "$log_file" \
      ${SUDO_CMD} zypper --non-interactive install "${pkgs[@]}"
  elif command -v pacman >/dev/null 2>&1; then
    run_quiet "正在安装缺失系统组件 (${pkgs[*]})" "Installing missing packages (${pkgs[*]})" "$log_file" \
      ${SUDO_CMD} pacman -Sy --noconfirm --needed "${pkgs[@]}"
  elif command -v apk >/dev/null 2>&1; then
    run_quiet "正在安装缺失系统组件 (${pkgs[*]})" "Installing missing packages (${pkgs[*]})" "$log_file" \
      ${SUDO_CMD} apk add --no-cache "${pkgs[@]}"
  else
    die "无法识别 Linux 包管理器，请先手动安装: ${pkgs[*]}" "Unsupported package manager; please install: ${pkgs[*]}"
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
  elif command -v zypper >/dev/null 2>&1; then
    run_quiet "未检测到 Docker，正在自动安装 Docker 与 Compose 插件" "Docker not found; installing Docker & Compose plugin" "$log_file" \
      ${SUDO_CMD} zypper --non-interactive install docker docker-compose
  elif command -v pacman >/dev/null 2>&1; then
    run_quiet "未检测到 Docker，正在自动安装 Docker 与 Compose 插件" "Docker not found; installing Docker & Compose plugin" "$log_file" \
      ${SUDO_CMD} pacman -Sy --noconfirm --needed docker docker-compose
  elif command -v apk >/dev/null 2>&1; then
    run_quiet "未检测到 Docker，正在自动安装 Docker 与 Compose 插件" "Docker not found; installing Docker & Compose plugin" "$log_file" \
      ${SUDO_CMD} apk add --no-cache docker docker-cli-compose
  else
    die "无法自动安装 Docker，请先安装 Docker Engine 与 Docker Compose v2 后重试" "Unable to auto-install Docker; install Docker Engine & Compose v2 and re-run."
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
      die "Docker 服务未运行，请执行 'sudo systemctl start docker'（WSL2 请先打开 Docker Desktop）后重试" "Docker daemon is not running."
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
        die "未检测到 Docker Desktop，请先安装 Docker Desktop 后重新运行" "Docker Desktop not found; install Docker Desktop and re-run."
      fi
    fi

    if ! docker info >/dev/null 2>&1; then
      info_log "正在启动 Docker Desktop，等待引擎就绪..." "Starting Docker Desktop and waiting for engine..."
      open -a Docker >/dev/null 2>&1 || true
      local waited=0
      while ! docker info >/dev/null 2>&1; do
        sleep 2
        waited=$((waited + 2))
        if [ "$waited" -ge 90 ]; then
          die "等待 Docker Desktop 启动超时，请确认已打开 Docker Desktop 后重试" "Timed out waiting for Docker Desktop."
        fi
      done
    fi
    DOCKER_CMD="docker"
  elif [ "$IS_WINDOWS_BASH" -eq 1 ]; then
    if ! command -v docker >/dev/null 2>&1; then
      if command -v winget.exe >/dev/null 2>&1; then
        run_quiet "未检测到 Docker，正在通过 winget 安装 Docker Desktop" "Docker not found; installing Docker Desktop via winget" "$log_file" \
          winget.exe install --id Docker.DockerDesktop -e --silent --accept-package-agreements --accept-source-agreements
      else
        die "未检测到 Docker Desktop，建议在 Windows PowerShell 运行 '.\\install.ps1' 或先安装 Docker Desktop" "Docker Desktop not found; run '.\\install.ps1' in PowerShell or install Docker Desktop."
      fi
    fi
    if ! docker info >/dev/null 2>&1; then
      info_log "正在启动 Docker Desktop，等待引擎就绪..." "Starting Docker Desktop and waiting for engine..."
      cmd.exe /c start "" "C:\\Program Files\\Docker\\Docker\\Docker Desktop.exe" >/dev/null 2>&1 || true
      local waited=0
      while ! docker info >/dev/null 2>&1; do
        sleep 2
        waited=$((waited + 2))
        if [ "$waited" -ge 90 ]; then
          die "等待 Docker Desktop 启动超时，请确认已打开 Docker Desktop 后重试" "Timed out waiting for Docker Desktop."
        fi
      done
    fi
    DOCKER_CMD="docker"
  else
    die "暂不支持当前系统 (${OS_NAME})，支持 Linux / macOS / Windows" "Unsupported OS (${OS_NAME}); use Linux, macOS, or Windows."
  fi

  if ! $DOCKER_CMD compose version >/dev/null 2>&1; then
    die "未检测到 Docker Compose v2，请升级 Docker 后重试" "Docker Compose v2 is required."
  fi
}

resolve_project_dir() {
  local log_file="$1"
  if [ -f "$PWD/deploy/compose.yml" ]; then
    PROJECT_DIR="$PWD"
    ok_log "使用当前项目目录: ${PROJECT_DIR}" "Using current directory: ${PROJECT_DIR}"
    return
  fi

  if [ -f "$INSTALL_DIR/deploy/compose.yml" ]; then
    PROJECT_DIR="$(cd "$INSTALL_DIR" && pwd)"
    ok_log "已检测到安装目录: ${PROJECT_DIR}" "Using existing directory: ${PROJECT_DIR}"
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

ip_to_int() {
  local IFS=.
  local a b c d
  read -r a b c d <<<"$1"
  printf "%u" "$(( (a << 24) | (b << 16) | (c << 8) | d ))"
}

cidr_overlaps() {
  local cidr1="$1"
  local cidr2="$2"
  local ip1="${cidr1%/*}" m1="${cidr1#*/}"
  local ip2="${cidr2%/*}" m2="${cidr2#*/}"
  case "$ip1" in *:*|"") return 1 ;; esac
  case "$ip2" in *:*|"") return 1 ;; esac
  local min_m="$m1"
  if [ "$m2" -lt "$min_m" ]; then min_m="$m2"; fi
  local mask=0
  if [ "$min_m" -gt 0 ]; then
    mask=$(( (0xFFFFFFFF << (32 - min_m)) & 0xFFFFFFFF ))
  fi
  local i1 i2
  i1="$(ip_to_int "$ip1")"
  i2="$(ip_to_int "$ip2")"
  [ $(( i1 & mask )) -eq $(( i2 & mask )) ]
}

set_env_value() {
  local env_file="$1"
  local key="$2"
  local value="$3"
  local tmp_file="${env_file}.tmp.$$"
  if [ -f "$env_file" ]; then
    grep -v -E "^${key}=" "$env_file" >"$tmp_file" || true
  else
    : >"$tmp_file"
  fi
  printf "%s=%s\n" "$key" "$value" >>"$tmp_file"
  mv "$tmp_file" "$env_file"
  chmod 600 "$env_file" 2>/dev/null || true
}

ensure_proxy_subnet() {
  local env_file="$PROJECT_DIR/deploy/.env"
  local current_subnet
  current_subnet="$(read_env_value "$env_file" "LUMIRA_PROXY_SUBNET" "172.30.78.0/24")"

  local net_ids existing_subnets=""
  net_ids="$($DOCKER_CMD network ls -q 2>/dev/null || true)"
  if [ -n "$net_ids" ]; then
    local line_entry net_name net_subs sub
    while IFS= read -r line_entry; do
      net_name="${line_entry%%|*}"
      net_subs="${line_entry#*|}"
      if [ "$net_name" = "lumira-next_proxy" ]; then
        continue
      fi
      for sub in $net_subs; do
        case "$sub" in
          *.*/*) existing_subnets="${existing_subnets} ${sub}" ;;
        esac
      done
    done < <($DOCKER_CMD network inspect --format '{{.Name}}|{{range .IPAM.Config}}{{.Subnet}} {{end}}' $net_ids 2>/dev/null || true)
  fi

  local conflict=0 sub
  for sub in $existing_subnets; do
    if cidr_overlaps "$current_subnet" "$sub"; then
      conflict=1
      break
    fi
  done

  if [ "$conflict" -eq 0 ]; then
    return 0
  fi

  local candidates="10.178.78 10.178.79 10.179.78 10.180.78 10.89.78 10.89.79 192.168.178 192.168.179 192.168.180"
  local prefix cand_cidr
  for prefix in $candidates; do
    cand_cidr="${prefix}.0/24"
    local hit=0
    for sub in $existing_subnets; do
      if cidr_overlaps "$cand_cidr" "$sub"; then
        hit=1
        break
      fi
    done
    if [ "$hit" -eq 0 ]; then
      set_env_value "$env_file" "LUMIRA_PROXY_SUBNET" "${prefix}.0/24"
      set_env_value "$env_file" "LUMIRA_PROXY_POOL" "${prefix}.128/25"
      set_env_value "$env_file" "LUMIRA_EDGE_ADDRESS" "${prefix}.2"
      info_log \
        "检测到网段 ${current_subnet} 与本机已有 Docker 网络冲突，已自动切换至 ${prefix}.0/24" \
        "Subnet ${current_subnet} overlapped an existing Docker network; switched to ${prefix}.0/24"
      return 0
    fi
  done
  die "未找到空闲的 Docker 子网，请在 deploy/.env 中手动设置 LUMIRA_PROXY_SUBNET" "No free Docker subnet found; set LUMIRA_PROXY_SUBNET in deploy/.env."
}

ensure_env_file() {
  local env_file="$PROJECT_DIR/deploy/.env"
  if [ -f "$env_file" ]; then
    ok_log "保留已有密钥配置: deploy/.env" "Keeping existing configuration: deploy/.env"
    ensure_proxy_subnet
    return
  fi

  local default_bind="0.0.0.0"
  if [ "$OS_NAME" = "Darwin" ] || [ "$IS_WINDOWS_BASH" -eq 1 ]; then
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
  chmod 600 "$env_file" 2>/dev/null || true
  ok_log "已自动生成全套随机安全密钥: deploy/.env" "Generated all security keys: deploy/.env"
  ensure_proxy_subnet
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
  val="$(grep -E "^${key}=" "$env_file" | tail -n 1 | cut -d= -f2- | tr -d '\r' || true)"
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

  info_log "等待控制台与后端接口就绪 (${url})..." "Waiting for web console & backend (${url})..."
  while [ "$waited" -lt "$timeout_sec" ]; do
    local code
    code="$(curl -s -o /dev/null -w "%{http_code}" --max-time 3 "$url" || true)"
    if [ "$code" = "200" ]; then
      ok_log "全部服务健康就绪 (${waited}s)" "All services healthy (${waited}s)"
      return 0
    fi
    sleep 2
    waited=$((waited + 2))
    if [ $((waited % 20)) -eq 0 ]; then
      dim_log "...后端正在初始化数据库基线与插件 (${waited}s)" "...Backend initializing schema & plugins (${waited}s)"
    fi
  done

  die "等待服务就绪超时 (${url})，请运行 'bash install.sh logs' 查看日志" "Readiness timeout (${url}); run 'bash install.sh logs'."
}

compose_exec() {
  $DOCKER_CMD compose -f "$PROJECT_DIR/deploy/compose.yml" --env-file "$PROJECT_DIR/deploy/.env" "$@"
}

port_in_use() {
  local port="$1"
  if command -v nc >/dev/null 2>&1; then
    nc -z 127.0.0.1 "$port" >/dev/null 2>&1
    return $?
  fi
  if command -v lsof >/dev/null 2>&1; then
    lsof -iTCP:"$port" -sTCP:LISTEN -P -n >/dev/null 2>&1
    return $?
  fi
  (echo >/dev/tcp/127.0.0.1/"$port") >/dev/null 2>&1
}

all_images_exist() {
  local img
  for img in lumira-database:18.6 lumira-next-office-worker lumira-next-server lumira-next-web lumira-next-edge; do
    if ! $DOCKER_CMD image inspect "$img" >/dev/null 2>&1; then
      return 1
    fi
  done
  return 0
}

current_source_rev() {
  if command -v git >/dev/null 2>&1 && git -C "$PROJECT_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    git -C "$PROJECT_DIR" rev-parse HEAD:backend HEAD:plugins HEAD:apps HEAD:deploy 2>/dev/null | tr '\n' '-' || true
  fi
}

images_match_source() {
  local rev_file="$PROJECT_DIR/.runtime/docker-build-rev"
  local cur_rev
  cur_rev="$(current_source_rev)"
  [ -z "$cur_rev" ] && return 0
  [ -f "$rev_file" ] && [ "$(cat "$rev_file" 2>/dev/null || true)" = "$cur_rev" ]
}

stack_is_healthy() {
  local port="$1"
  local running_count
  running_count="$(compose_exec ps --status running --services 2>/dev/null | grep -cE '^(database|office-worker|server|web|edge)$' || true)"
  if [ "$running_count" -lt 5 ]; then
    return 1
  fi
  local code
  code="$(curl -s -o /dev/null -w "%{http_code}" --max-time 3 "http://127.0.0.1:${port}/user/login" || true)"
  [ "$code" = "200" ]
}

ensure_http_port_available() {
  local env_file="$PROJECT_DIR/deploy/.env"
  local port
  port="$(read_env_value "$env_file" "LUMIRA_HTTP_PORT" "8010")"
  local edge_running
  edge_running="$(compose_exec ps --status running --services 2>/dev/null | grep -c '^edge$' || true)"
  if [ "$edge_running" -ge 1 ]; then
    return 0
  fi
  if ! port_in_use "$port"; then
    return 0
  fi

  if [ -f "$PROJECT_DIR/.runtime/processes.json" ] && [ -f "$PROJECT_DIR/scripts/stop.mjs" ] && command -v node >/dev/null 2>&1; then
    info_log "检测到本地开发版占用了端口 ${port}，正在自动停止本地开发版..." "Local dev scaffold holds port ${port}; stopping it..."
    (cd "$PROJECT_DIR" && node scripts/stop.mjs) >>"$INSTALL_LOG" 2>&1 || true
    sleep 1
    if ! port_in_use "$port"; then
      ok_log "已释放端口 ${port}" "Freed port ${port}"
      return 0
    fi
  fi

  local cand
  for cand in 8011 8012 8013 8014 8015 8016 8017 8018 8019 8020 8080 8081; do
    if ! port_in_use "$cand"; then
      set_env_value "$env_file" "LUMIRA_HTTP_PORT" "$cand"
      info_log "检测到端口 ${port} 被其他程序占用，已自动切换至空闲端口 ${cand}" "Port ${port} is occupied; automatically switched to ${cand}"
      return 0
    fi
  done
}

# Handle management subcommands when run inside an existing directory
if [ "$ACTION" != "start" ] && [ "$ACTION" != "up" ]; then
  if [ -f "$PWD/deploy/compose.yml" ]; then
    PROJECT_DIR="$PWD"
  elif [ -f "$INSTALL_DIR/deploy/compose.yml" ]; then
    PROJECT_DIR="$(cd "$INSTALL_DIR" && pwd)"
  else
    die "未找到 deploy/compose.yml，请先进入项目目录或运行一键安装" "deploy/compose.yml not found."
  fi

  if [ "$OS_NAME" = "Linux" ] && ! docker info >/dev/null 2>&1 && [ -n "$SUDO_CMD" ] && $SUDO_CMD docker info >/dev/null 2>&1; then
    DOCKER_CMD="$SUDO_CMD docker"
  fi

  case "$ACTION" in
    stop|down)
      info_log "正在停止 Lumira Docker 服务..." "Stopping Lumira Docker services..."
      compose_exec stop
      ok_log "Lumira 容器已全部停止（数据库与文件数据卷已保留）" "All Lumira containers stopped (data volumes preserved)."
      exit 0
      ;;
    status)
      banner "Lumira 运行状态" "Lumira Service Status"
      compose_exec ps
      PORT_VAL="$(read_env_value "$PROJECT_DIR/deploy/.env" "LUMIRA_HTTP_PORT" "8010")"
      printf "\n  访问地址: %shttp://127.0.0.1:%s/user/login%s\n" "${C_CYAN}${C_BOLD}" "$PORT_VAL" "${C_RESET}"
      printf "%s  Access  : http://127.0.0.1:%s/user/login%s\n\n" "${C_DIM}" "$PORT_VAL" "${C_RESET}"
      exit 0
      ;;
    logs)
      shift || true
      compose_exec logs -f --tail=100 "$@"
      exit 0
      ;;
    restart)
      info_log "正在重启 Lumira 服务..." "Restarting Lumira services..."
      compose_exec restart
      PORT_VAL="$(read_env_value "$PROJECT_DIR/deploy/.env" "LUMIRA_HTTP_PORT" "8010")"
      wait_for_ready "$PORT_VAL"
      ok_log "重启完成: http://127.0.0.1:${PORT_VAL}/user/login" "Restart complete: http://127.0.0.1:${PORT_VAL}/user/login"
      exit 0
      ;;
    clean|clean-all|reset|reset-all)
      banner "彻底清空 Lumira 所有服务与数据" "Removing All Lumira Services & Data"
      if [ -f "$PROJECT_DIR/.runtime/processes.json" ] && [ -f "$PROJECT_DIR/scripts/stop.mjs" ] && command -v node >/dev/null 2>&1; then
        info_log "正在停止本地开发版服务..." "Stopping local dev scaffold..."
        (cd "$PROJECT_DIR" && node scripts/stop.mjs) >/dev/null 2>&1 || true
      fi
      info_log "正在删除所有 Lumira 容器、网络与数据卷..." "Removing all Lumira containers, networks & volumes..."
      if [ -f "$PROJECT_DIR/deploy/.env" ]; then
        compose_exec down -v --remove-orphans >/dev/null 2>&1 || true
      fi
      $DOCKER_CMD rm -f lumira-next-edge-1 lumira-next-web-1 lumira-next-server-1 lumira-next-office-worker-1 lumira-next-database-1 >/dev/null 2>&1 || true
      $DOCKER_CMD volume rm -f lumira-next_postgres_data lumira-next_files_data >/dev/null 2>&1 || true
      $DOCKER_CMD network rm lumira-next_proxy lumira-next_default lumira-next_office-internal >/dev/null 2>&1 || true
      if [ "$ACTION" = "reset-all" ] || [ "$ACTION" = "clean-all" ]; then
        info_log "正在删除 5 个本地 Lumira 镜像..." "Removing all 5 local Lumira images..."
        $DOCKER_CMD rmi -f lumira-database:18.6 lumira-next-office-worker lumira-next-server lumira-next-web lumira-next-edge >/dev/null 2>&1 || true
      fi
      rm -f "$PROJECT_DIR/deploy/.env" "$PROJECT_DIR/.runtime/docker-install.log" "$PROJECT_DIR/.runtime/docker-build-rev"
      ok_log "已彻底清空所有 Lumira 容器、网络、数据卷与密钥配置（未自动重启）" "All Lumira containers, networks, volumes & keys removed (not restarted)"
      info_log "如需重新安装启动，请运行: bash install.sh" "To install & start fresh, run: bash install.sh"
      exit 0
      ;;
    *)
      die "未知命令: ${ACTION}（支持: start | stop | restart | status | logs | clean | clean-all）" "Unknown action: ${ACTION} (supported: start | stop | restart | status | logs | clean | clean-all)"
      ;;
  esac
fi

# Main one-click install & start flow
BOOTSTRAP_LOG="${TMPDIR:-/tmp}/lumira-install.log"
: >"$BOOTSTRAP_LOG"

banner "Lumira 一键安装与启动 (${OS_NAME} ${ARCH_NAME})" "Lumira One-Click Installer (${OS_NAME} ${ARCH_NAME})"

step_log "1/5" "检测系统环境（缺什么自动补什么）..." "Detecting environment & installing prerequisites..."
ensure_docker "$BOOTSTRAP_LOG"
ok_log "Docker 与 Docker Compose v2 就绪" "Docker & Compose v2 ready"

step_log "2/5" "准备项目代码..." "Preparing Lumira repository..."
resolve_project_dir "$BOOTSTRAP_LOG"

INSTALL_LOG="$PROJECT_DIR/.runtime/docker-install.log"
mkdir -p "$PROJECT_DIR/.runtime"
: >"$INSTALL_LOG"

step_log "3/5" "校验安全密钥与网络端口..." "Checking security keys, subnet & port..."
ensure_env_file
HTTP_PORT="$(read_env_value "$PROJECT_DIR/deploy/.env" "LUMIRA_HTTP_PORT" "8010")"

ALREADY_HEALTHY=0
if [ "${LUMIRA_REBUILD:-0}" != "1" ] && stack_is_healthy "$HTTP_PORT"; then
  ALREADY_HEALTHY=1
fi

if [ "$ALREADY_HEALTHY" -eq 1 ]; then
  step_log "4/5" "检查服务状态..." "Checking running services..."
  ok_log "全部 5 个服务已在健康运行，跳过重建与重启" "All 5 services are already running & healthy; skipped rebuild"
  step_log "5/5" "健康检查..." "Health check..."
  ok_log "控制台与接口响应正常" "Console & API responding normally"
else
  ensure_http_port_available
  HTTP_PORT="$(read_env_value "$PROJECT_DIR/deploy/.env" "LUMIRA_HTTP_PORT" "8010")"

  step_log "4/5" "启动全部 5 个容器服务..." "Starting all 5 Docker services..."
  printf "%s  服务顺序 (Startup order):%s\n" "${C_DIM}" "${C_RESET}"
  printf "%s    1. database      (PostgreSQL 18.6 数据库)%s\n" "${C_DIM}" "${C_RESET}"
  printf "%s    2. office-worker (LibreOffice 无网隔离文档预览)%s\n" "${C_DIM}" "${C_RESET}"
  printf "%s    3. server        (Spring Boot / Java 25 后端 API + 15 个核心插件)%s\n" "${C_DIM}" "${C_RESET}"
  printf "%s    4. web           (Umi 前端静态应用)%s\n" "${C_DIM}" "${C_RESET}"
  printf "%s    5. edge          (Caddy 统一入口网关)%s\n" "${C_DIM}" "${C_RESET}"

  BUILD_FLAG="--build"
  BUILD_ZH="首次构建并启动全部 5 个容器（仅首次约 3–6 分钟，后续启动仅需数秒）"
  BUILD_EN="First-time build & start of all 5 containers (~3–6 min first run; seconds thereafter)"
  if [ "${LUMIRA_NO_BUILD:-0}" = "1" ]; then
    BUILD_FLAG="--no-build"
    BUILD_ZH="跳过编译，直接启动全部 5 个容器"
    BUILD_EN="Skipping build; starting all 5 containers"
  elif [ "${LUMIRA_REBUILD:-0}" != "1" ] && all_images_exist && images_match_source; then
    BUILD_FLAG="--no-build"
    BUILD_ZH="检测到 5 个镜像与当前源码一致，跳过编译直接启动"
    BUILD_EN="All 5 images match current source; skipping build and starting"
  elif all_images_exist; then
    BUILD_ZH="检测到源码已更新，正在增量重编并启动全部 5 个容器"
    BUILD_EN="Source updated; incrementally rebuilding and starting all 5 containers"
  fi

  sync_db_roles() {
    local sql_status=0
    compose_exec exec -T database psql -v ON_ERROR_STOP=1 -U lumira_bootstrap -d lumira_next <<'SQL' >>"$INSTALL_LOG" 2>&1 || sql_status=$?
\getenv app_password LUMIRA_DB_PASSWORD
\getenv migration_password LUMIRA_DB_MIGRATION_PASSWORD
SELECT format(
  CASE WHEN EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'lumira_migrator')
       THEN 'ALTER ROLE lumira_migrator LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD %L'
       ELSE 'CREATE ROLE lumira_migrator LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD %L'
  END, :'migration_password') \gexec
SELECT format(
  CASE WHEN EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'lumira_next')
       THEN 'ALTER ROLE lumira_next LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD %L'
       ELSE 'CREATE ROLE lumira_next LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD %L'
  END, :'app_password') \gexec
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
ALTER SCHEMA public OWNER TO lumira_migrator;
GRANT USAGE ON SCHEMA public TO lumira_next;
GRANT CONNECT, TEMPORARY ON DATABASE lumira_next TO lumira_next, lumira_migrator;
ALTER DEFAULT PRIVILEGES FOR ROLE lumira_migrator IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO lumira_next;
ALTER DEFAULT PRIVILEGES FOR ROLE lumira_migrator IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO lumira_next;
SQL
    if [ "$sql_status" -eq 0 ]; then
      ok_log "数据库业务角色与密钥已同步 (lumira_migrator / lumira_next)" "Database roles & passwords synced (lumira_migrator / lumira_next)"
    fi
    return "$sql_status"
  }

  dump_service_diagnostics() {
    local svc
    printf "\n%s--- 容器状态诊断 / Container Status ---%s\n" "${C_RED}${C_BOLD}" "${C_RESET}" >&2
    compose_exec ps -a 2>&1 | tee -a "$INSTALL_LOG" >&2 || true
    for svc in server database office-worker web edge; do
      local cid status health restarts
      cid="$(compose_exec ps -q "$svc" 2>/dev/null | head -n 1 || true)"
      [ -z "$cid" ] && continue
      status="$($DOCKER_CMD inspect --format '{{.State.Status}}' "$cid" 2>/dev/null || true)"
      health="$($DOCKER_CMD inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{end}}' "$cid" 2>/dev/null || true)"
      restarts="$($DOCKER_CMD inspect --format '{{.RestartCount}}' "$cid" 2>/dev/null || printf '0')"
      if [ "$status" != "running" ] || [ "${restarts:-0}" -gt 0 ] || { [ -n "$health" ] && [ "$health" != "healthy" ]; }; then
        printf "\n%s--- 异常服务日志 (%s: status=%s health=%s restarts=%s) ---%s\n" "${C_RED}${C_BOLD}" "$svc" "$status" "${health:-none}" "${restarts:-0}" "${C_RESET}" >&2
        printf "%s--- Failing service logs (%s) ---%s\n" "${C_RED}" "$svc" "${C_RESET}" >&2
        compose_exec logs --no-color --tail=80 "$svc" 2>&1 | tee -a "$INSTALL_LOG" >&2 || true
      fi
    done
  }

  # 先启动数据库并自动校验/同步角色密码；随后再校验一次 proxy 子网，避免与新建的 default 网络撞段
  if run_quiet_allow_fail "启动数据库并校验角色权限" "Starting database & syncing roles" "$INSTALL_LOG" \
    $DOCKER_CMD compose -f "$PROJECT_DIR/deploy/compose.yml" --env-file "$PROJECT_DIR/deploy/.env" up -d --wait $BUILD_FLAG database; then
    sync_db_roles || true
    ensure_proxy_subnet
  fi

  if ! run_quiet_allow_fail "$BUILD_ZH" "$BUILD_EN" "$INSTALL_LOG" \
    $DOCKER_CMD compose -f "$PROJECT_DIR/deploy/compose.yml" --env-file "$PROJECT_DIR/deploy/.env" up -d --remove-orphans $BUILD_FLAG; then
    info_log \
      "检测到启动异常，正在自动清理冲突网络与残留容器（保留数据卷）并重试..." \
      "Issue detected; auto-healing stale networks/containers (preserving data) and retrying..."
    compose_exec down --remove-orphans >>"$INSTALL_LOG" 2>&1 || true
    ensure_http_port_available
    HTTP_PORT="$(read_env_value "$PROJECT_DIR/deploy/.env" "LUMIRA_HTTP_PORT" "8010")"
    compose_exec up -d --wait $BUILD_FLAG database >>"$INSTALL_LOG" 2>&1 || true
    sync_db_roles || true
    ensure_proxy_subnet
    if ! run_quiet_allow_fail "正在自动修复并重新启动全部 5 个容器" "Auto-healing and restarting all 5 containers" "$INSTALL_LOG" \
      $DOCKER_CMD compose -f "$PROJECT_DIR/deploy/compose.yml" --env-file "$PROJECT_DIR/deploy/.env" up -d --remove-orphans $BUILD_FLAG; then
      tail_log "$INSTALL_LOG" 30
      dump_service_diagnostics
      die "容器启动失败，请根据上方异常服务日志排查，完整日志: ${INSTALL_LOG}" "Container startup failed; see failing service logs above. Full log: ${INSTALL_LOG}"
    fi
  fi

  CUR_SRC_REV="$(current_source_rev)"
  if [ -n "$CUR_SRC_REV" ]; then
    printf "%s" "$CUR_SRC_REV" >"$PROJECT_DIR/.runtime/docker-build-rev"
  fi

  step_log "5/5" "等待服务健康就绪..." "Waiting for services to become healthy..."
  wait_for_ready "$HTTP_PORT"
fi

BIND_HOST="$(read_env_value "$PROJECT_DIR/deploy/.env" "LUMIRA_BIND_HOST" "127.0.0.1")"
ADMIN_PASS="$(read_env_value "$PROJECT_DIR/deploy/.env" "LUMIRA_BOOTSTRAP_PASSWORD" "")"
SERVER_IP="$(detect_server_ip)"
TOTAL_TIME="$(elapsed_since "$START_TS")"

banner "Lumira 部署并启动成功 (${TOTAL_TIME})" "Lumira is Ready (${TOTAL_TIME})"
printf "  本机访问 : %shttp://127.0.0.1:%s/user/login%s  %s(端口: %s)%s\n" \
  "${C_CYAN}${C_BOLD}" "$HTTP_PORT" "${C_RESET}" "${C_GREEN}" "$HTTP_PORT" "${C_RESET}"
printf "%s  Local URL: http://127.0.0.1:%s/user/login  (Port: %s)%s\n" "${C_DIM}" "$HTTP_PORT" "$HTTP_PORT" "${C_RESET}"
if [ "$BIND_HOST" = "0.0.0.0" ] && [ -n "$SERVER_IP" ]; then
  printf "  外网访问 : %shttp://%s:%s/user/login%s\n" "${C_CYAN}${C_BOLD}" "$SERVER_IP" "$HTTP_PORT" "${C_RESET}"
  printf "%s  Server   : http://%s:%s/user/login%s\n" "${C_DIM}" "$SERVER_IP" "$HTTP_PORT" "${C_RESET}"
fi
printf "  初始账号 : %sadmin%s\n" "${C_YELLOW}${C_BOLD}" "${C_RESET}"
printf "%s  Username : admin%s\n" "${C_DIM}" "${C_RESET}"
if [ -n "$ADMIN_PASS" ]; then
  printf "  初始密码 : %s%s%s  %s(首次登录需改密)%s\n" "${C_YELLOW}${C_BOLD}" "$ADMIN_PASS" "${C_RESET}" "${C_DIM}" "${C_RESET}"
  printf "%s  Password : %s  (must change on first login)%s\n" "${C_DIM}" "$ADMIN_PASS" "${C_RESET}"
fi
printf "\n"
printf "%s  密钥配置 (Config) : %s/deploy/.env%s\n" "${C_DIM}" "$PROJECT_DIR" "${C_RESET}"
printf "%s  安装日志 (Log)    : %s%s\n" "${C_DIM}" "$INSTALL_LOG" "${C_RESET}"
printf "\n"
printf "  查看状态 : %sbash install.sh status%s\n" "${C_CYAN}" "${C_RESET}"
printf "  停止服务 : %sbash install.sh stop%s\n" "${C_CYAN}" "${C_RESET}"
printf "  重启服务 : %sbash install.sh restart%s\n" "${C_CYAN}" "${C_RESET}"
printf "  查看日志 : %sbash install.sh logs%s\n" "${C_CYAN}" "${C_RESET}"
printf "%s  Commands : status | stop | restart | logs%s\n" "${C_DIM}" "${C_RESET}"
printf "%s%s%s\n\n" "${C_CYAN}${C_BOLD}" "$LINE" "${C_RESET}"
