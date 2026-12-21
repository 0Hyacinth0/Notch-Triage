#!/bin/bash
# Run on macOS. Uses the user's own SSH configuration and known_hosts.
set -euo pipefail
server="${1:-}"
if [[ -z "$server" ]]; then
    read -r -p 'SSH 目标（用户名@主机 或 SSH 别名）: ' server
fi
[[ "$server" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.@-]*$ ]] || { echo 'SSH 目标格式错误'; exit 1; }
opts=(-o StrictHostKeyChecking=yes -o ConnectTimeout=12 -o ServerAliveInterval=30 -o ServerAliveCountMax=3)
if ! ssh "${opts[@]}" "$server" 'command -v docker >/dev/null'; then
    ssh "${opts[@]}" "$server" 'test -f /etc/debian_version && command -v apt-get >/dev/null && test "$(id -u)" = 0 && ! command -v docker >/dev/null' || {
        echo 'SSH 未连接或服务器需要手动准备 Docker。'; exit 1;
    }
    read -r -p '服务器没有 Docker。要通过系统 apt 安装并启动 docker.io 吗？输入 YES 确认：' answer
    [[ "$answer" == YES ]] || exit 1
    ssh "${opts[@]}" "$server" 'set -e; apt-get update; DEBIAN_FRONTEND=noninteractive apt-get --no-remove -y install docker.io; systemctl enable --now docker'
fi
ssh "${opts[@]}" "$server" 'bash -se' <<'REMOTE'
set -euo pipefail
command -v docker >/dev/null || { echo '服务器尚未安装 Docker，未修改服务器。请先安装 Docker Engine。'; exit 1; }
docker info >/dev/null
name=notch-triage-ha
tag=org.notchtriage.homeassistant
if docker container inspect "$name" >/dev/null 2>&1; then
    [[ "$(docker inspect -f '{{index .Config.Labels "org.notchtriage.homeassistant"}}' "$name")" == "1" ]] || {
        echo '同名容器已存在，未修改。'; exit 1;
    }
    [[ "$(docker inspect -f '{{.State.Running}}' "$name")" == true ]] || docker start "$name"
else
    command -v ss >/dev/null || { echo '缺少 ss，无法检查端口。'; exit 1; }
    [[ -z "$(ss -H -lnt 'sport = :8123')" ]] || { echo '服务器 8123 端口已占用，未修改。'; exit 1; }
    if docker volume inspect notch-triage-ha-config >/dev/null 2>&1; then
        echo '已存在 HA 配置卷，请先检查备份，未覆盖。'; exit 1
    fi
    image=ghcr.io/home-assistant/home-assistant:stable
    docker pull "$image"
    docker run --detach --name "$name" --label "$tag=1" --restart unless-stopped \
        --publish 127.0.0.1:8123:8123 --env TZ=Asia/Shanghai \
        --volume notch-triage-ha-config:/config --log-opt max-size=10m --log-opt max-file=3 "$image"
fi
[[ "$(docker port "$name" 8123/tcp)" == '127.0.0.1:8123' ]] || { echo '容器端口绑定异常，停止连接。'; exit 1; }
echo 'HA 已启动，仅绑定 127.0.0.1:8123'
REMOTE
echo '保持此窗口打开。退出只会断开隧道，HA 容器将继续运行。'
ssh "${opts[@]}" -o ExitOnForwardFailure=yes -N -L 127.0.0.1:8123:127.0.0.1:8123 "$server" &
tunnel=$!
trap 'kill "$tunnel" 2>/dev/null || true' EXIT
for i in {1..90}; do
    sleep 2
    kill -0 "$tunnel" 2>/dev/null || { echo '隧道启动失败，请检查本机 8123 端口。'; exit 1; }
    if curl -fs --noproxy '*' --max-time 2 http://127.0.0.1:8123/ >/dev/null; then
        echo 'HA 已连接 http://127.0.0.1:8123'
        open http://127.0.0.1:8123/
        wait "$tunnel"
        exit
    fi
done
echo 'HA 尚未就绪，请检查服务器容器日志。'
exit 1
