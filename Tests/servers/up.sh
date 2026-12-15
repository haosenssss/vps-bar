#!/bin/bash
# Starts an Ubuntu hub, a Debian host and an Alpine host in Docker and prints the SSH config for them. Their SSH port is 2222, not 22.
# Usage: SERVERS=$(Tests/servers/up.sh) swift test --filter ServerTests; Tests/servers/down.sh
set -euo pipefail
cd "$(dirname "$0")"
work=${TMPDIR:-/tmp}/vpsbar-servers
rm -rf "$work" && mkdir -p "$work"
ssh-keygen -q -t ed25519 -N '' -f "$work/key"
cp Dockerfile Dockerfile.alpine "$work/"
docker build -q --build-arg BASE=public.ecr.aws/docker/library/ubuntu:24.04 -t vpsbar-hub-test "$work" >&2
docker build -q --build-arg BASE=public.ecr.aws/docker/library/debian:13 -t vpsbar-host-test "$work" >&2
docker build -q -f "$work/Dockerfile.alpine" -t vpsbar-alpine-test "$work" >&2
printf 'Match all\n  StrictHostKeyChecking no\n  UserKnownHostsFile /dev/null\n  LogLevel ERROR\n' >"$work/config"
docker network create vpsbar >/dev/null 2>&1 || true
for name in hub-test host-test alpine-test; do
  docker rm -f $name >/dev/null 2>&1 || true
  docker run -d -p 127.0.0.1::2222 --name $name --hostname $name --network vpsbar --privileged --cgroupns=private --tmpfs /run --tmpfs /tmp vpsbar-$name >&2
  printf 'Host %s\n  HostName %s\n  Port 2222\n  User root\n  IdentityFile %s/key\n  IdentitiesOnly yes\n  ProxyCommand docker exec -i %s nc 127.0.0.1 2222\n' $name $name "$work" $name >>"$work/config"
done
for name in hub-test host-test alpine-test; do
  for _ in $(seq 30); do ssh -F "$work/config" $name true 2>/dev/null && break; sleep 1; done
  ssh -F "$work/config" $name true
done
echo "$work/config"
