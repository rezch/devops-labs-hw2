#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

VERSION=${1:?укажите версию: bash deploy.sh 5.0}
PREFIX=kryuzban-01
PORT=8003
REGISTRY=localhost:6001
IMAGE=$REGISTRY/$PREFIX/probe:$VERSION

if [ "$(docker info -f '{{.Swarm.LocalNodeState}}')" = inactive ]; then
  docker swarm init --advertise-addr eth0 > /dev/null
fi

if ! docker container inspect "$PREFIX-registry" >/dev/null 2>&1; then
  docker run -d --name "$PREFIX-registry" --restart unless-stopped \
    -p 127.0.0.1:6001:5000 -v "$PREFIX-registry:/var/lib/registry" registry:2
else
  docker start "$PREFIX-registry"
fi
SECONDS=0
until curl -sf -m 2 "$REGISTRY/v2/" > /dev/null; do
  if (( SECONDS >= 60 )); then echo "Реестр недоступен" >&2; exit 1; fi
  sleep 1
done

# В WSL DNS внутри сборки иногда не отвечает.
hosts=()
if grep -qi microsoft /proc/version; then
  for host in cdn.alpinelinux.org pypi.org files.pythonhosted.org; do
    ip=$(getent ahostsv4 "$host" | awk 'NR==1 {print $1}' || true)
    if [ -n "$ip" ]; then hosts+=(--add-host "$host:$ip"); fi
  done
fi
docker build "${hosts[@]}" --build-arg VERSION="$VERSION" -t "$IMAGE" .
docker push "$IMAGE"
VERSION="$VERSION" docker stack deploy --detach=false -c stack.yaml "$PREFIX"

# В WSL опубликованный порт Swarm иногда доступен только через шлюз bridge.
gateway=$(docker network inspect bridge -f '{{(index .IPAM.Config 0).Gateway}}')
SECONDS=0
until curl -sf -m 2 "127.0.0.1:$PORT/notes" ||
  docker run --rm "$IMAGE" python -c \
    "import urllib.request as u; print(u.urlopen('http://$gateway:$PORT/notes', timeout=2).read().decode())"
do
  if (( SECONDS >= 90 )); then echo "Приложение не ответило" >&2; exit 1; fi
  sleep 2
done
