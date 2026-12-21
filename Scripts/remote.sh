# Runs on a server as root. The app sends variables, this file and one function call to `bash -s`.
# Answers go to stdout, the reason for a failure goes to stderr.
set -euo pipefail

VERSION=0.21.2
HUB_PORT=8090
TUNNEL_PORT=45877
HUB_DIR=/opt/beszel
HUB_DATA=/var/lib/beszel
HUB_CONF=/etc/beszel
SSHD_CONF=/etc/ssh/sshd_config.d/60-beszel-tunnel.conf
ARCHIVE=/var/lib/beszel-move.tar.gz
AGENT_DIR=/opt/beszel-agent
AGENT_CONF=/etc/beszel-agent

die() { echo "$*" >&2; exit 1; }

# The agent and its tunnel also run with OpenRC, the service manager of Alpine. The hub needs systemd.
has_systemd() { [ -d /run/systemd/system ]; }

require_server() {
  [ "$(id -u)" = 0 ] || die "This needs root access"
  has_systemd || [ -e /run/openrc/softlevel ] || die "This needs a Linux server with systemd or OpenRC"
  for tool in curl sha256sum tar ssh-keygen; do command -v "$tool" >/dev/null || die "$tool is not installed"; done
}

# Values end up in config files, so only plain ones are accepted.
require_name() { [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || die "Unsupported name: $1"; }
require_key() { [[ $1 =~ ^ssh-ed25519\ [A-Za-z0-9+/=]+$ ]] || die "Unexpected key format"; }

checksum() {
  case "$1" in
    beszel_linux_amd64) echo 7d0b8d9547e36aa05230763fed3d9b75fb5a72e37b9d813712ba1c0c21fed045 ;;
    beszel_linux_arm64) echo 884f8b16b80032f2782ceead2cae8aaab020232d7277e724cd17bca2b8ef8327 ;;
    beszel-agent_linux_amd64) echo 0359a4c3b9d800ba865b2be4081c7f0df8ba29a8c5c0ac76e72f490f28496909 ;;
    beszel-agent_linux_arm64) echo 4f5dcea27c3f9e2ba30218e7d7039f4df548ded1c470df9eefe00975722aad13 ;;
  esac
}

# download <beszel|beszel-agent> <folder>
download() {
  local arch name temp
  case "$(uname -m)" in x86_64) arch=amd64 ;; aarch64) arch=arm64 ;; *) die "Unsupported processor: $(uname -m)" ;; esac
  name=$1_linux_$arch
  temp=$(mktemp -d)
  curl -fsSL --retry 5 --retry-all-errors --connect-timeout 15 --max-time 300 -o "$temp/file.tar.gz" \
    "https://github.com/henrygd/beszel/releases/download/v$VERSION/$name.tar.gz" || { rm -rf "$temp"; die "Could not download $name"; }
  echo "$(checksum "$name")  $temp/file.tar.gz" | sha256sum -c - >&2 || { rm -rf "$temp"; die "The download of $name is damaged"; }
  tar -xzf "$temp/file.tar.gz" -C "$temp" "$1"
  install -D -o root -g root -m 755 "$temp/$1" "$2/$1"
  rm -rf "$temp"
}

add_user() { id "$1" >/dev/null 2>&1 || useradd --system --user-group --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin "$1"; }

# wait_for <seconds> <command...>
wait_for() {
  local left=$1
  shift
  until "$@" >/dev/null 2>&1; do
    left=$((left - 1))
    [ "$left" -gt 0 ] || return 1
    sleep 1
  done
}

service_file() { if has_systemd; then echo "/etc/systemd/system/$1.service"; else echo "/etc/init.d/$1"; fi; }

# openrc_service <name> <command> <arguments> <seconds before a restart> <more lines>
openrc_service() {
  cat >"/etc/init.d/$1" <<SCRIPT
#!/sbin/openrc-run
supervisor=supervise-daemon
command=$2
command_args="$3"
command_user=beszel-agent
respawn_delay=$4
respawn_max=0
no_new_privs=yes
error_logger="logger -t $1"
$5
depend() { after net; }
SCRIPT
  chmod 755 "/etc/init.d/$1"
}

# Starts a service with its current settings, now and after every boot.
start_service() {
  if has_systemd; then
    systemctl daemon-reload
    systemctl enable "$1" >&2
    systemctl restart "$1"
  else
    rc-update -q add "$1" default >&2
    rc-service -q "$1" restart >&2
  fi
}

remove_service() {
  if has_systemd; then
    systemctl disable --now "$1" >/dev/null 2>&1 || true
  else
    rc-service -q "$1" stop >/dev/null 2>&1 || true
    rc-update -q del "$1" >/dev/null 2>&1 || true
  fi
  rm -f "$(service_file "$1")"
  ! has_systemd || systemctl daemon-reload
}

hub_is_healthy() { curl -fsS --noproxy '*' --max-time 3 "http://127.0.0.1:$HUB_PORT/api/health"; }

# Lets the account used by other servers reach the hub and nothing else.
limit_tunnel_account() {
  cat >"$SSHD_CONF" <<CONF
Match User beszel-tunnel
  AuthorizedKeysFile $HUB_CONF/tunnel_keys
  AuthenticationMethods publickey
  AllowTcpForwarding local
  PermitOpen 127.0.0.1:$HUB_PORT
  AllowStreamLocalForwarding no
  AllowAgentForwarding no
  X11Forwarding no
  PermitTTY no
  ForceCommand /bin/false
CONF
  local limits
  if ! limits=$(sshd -t 2>&1 && sshd -T -C user=beszel-tunnel,host=check,addr=192.0.2.1) ||
    ! grep -qx "permitopen 127.0.0.1:$HUB_PORT" <<<"$limits" || ! grep -qx 'allowtcpforwarding local' <<<"$limits"; then
    rm -f "$SSHD_CONF"
    die "sshd did not accept the limits for the tunnel account"
  fi
  systemctl reload ssh 2>/dev/null || systemctl reload sshd
}

undo_hub() {
  systemctl disable --now beszel-hub >/dev/null 2>&1 || true
  rm -f /etc/systemd/system/beszel-hub.service
  systemctl daemon-reload
  if [ -e "$SSHD_CONF" ]; then
    rm -f "$SSHD_CONF"
    systemctl reload ssh 2>/dev/null || systemctl reload sshd || true
  fi
  rm -rf "$HUB_DIR" "$HUB_CONF"
}

require_free_for_hub() {
  require_server
  has_systemd || die "The hub needs a server with systemd, such as Debian or Ubuntu"
  [ ! -e /etc/systemd/system/beszel-hub.service ] || die "A hub is already installed here"
  [ ! -e "$HUB_DATA" ] || die "$HUB_DATA already exists, move it away first"
  ! (exec 3<>"/dev/tcp/127.0.0.1/$HUB_PORT") 2>/dev/null || die "Port $HUB_PORT is already in use"
  grep -q '^Include /etc/ssh/sshd_config.d/' /etc/ssh/sshd_config || die "sshd does not read /etc/ssh/sshd_config.d"
}

# EMAIL and PASSWORD for a new hub, or FROM_ARCHIVE=yes to continue one that was packed elsewhere
install_hub() {
  local from_archive=${FROM_ARCHIVE:-no}
  # systemd would rewrite quotes and backslashes in the environment file.
  [ "$from_archive" = yes ] || [[ $PASSWORD =~ ^[A-Za-z0-9]{16,}$ ]] || die "The password must be at least 16 letters and digits"
  require_free_for_hub
  trap 'undo_hub; rm -rf "$HUB_DATA" "$ARCHIVE"' EXIT

  download beszel "$HUB_DIR"
  add_user beszel
  add_user beszel-tunnel
  # Accounts without a password count as locked for sshd when PAM is off. This one still has no usable password.
  usermod -p '*' beszel-tunnel
  install -d -m 755 "$HUB_CONF"
  install -m 644 /dev/null "$HUB_CONF/tunnel_keys"
  # DISABLE_SSH: servers connect to the hub, the hub never connects to them.
  (umask 077; echo 'DISABLE_SSH=true' >"$HUB_CONF/hub.env")
  if [ "$from_archive" = yes ]; then
    tar -xzf "$ARCHIVE" -C / --no-same-owner
    chown -R beszel: "$HUB_DATA"
  else
    printf 'USER_EMAIL=%s\nUSER_PASSWORD=%s\n' "$EMAIL" "$PASSWORD" >>"$HUB_CONF/hub.env"
  fi
  cat >/etc/systemd/system/beszel-hub.service <<UNIT
[Unit]
Description=Beszel hub
After=network-online.target
Wants=network-online.target

[Service]
User=beszel
EnvironmentFile=$HUB_CONF/hub.env
StateDirectory=beszel
StateDirectoryMode=0700
WorkingDirectory=$HUB_DATA
ExecStart=$HUB_DIR/beszel serve --http 127.0.0.1:$HUB_PORT
Restart=always
RestartSec=5
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes

[Install]
WantedBy=multi-user.target
UNIT
  systemctl daemon-reload
  systemctl enable --now beszel-hub >&2
  wait_for 60 hub_is_healthy || { journalctl -u beszel-hub -n 5 --no-pager -o cat >&2; die "The hub did not start"; }
  if [ "$from_archive" != yes ]; then
    # The first start created the account, the password is not needed on the server any more.
    echo 'DISABLE_SSH=true' >"$HUB_CONF/hub.env"
    systemctl restart beszel-hub
    wait_for 60 hub_is_healthy || die "The hub did not restart"
  fi
  limit_tunnel_account
  trap - EXIT
  rm -f "$ARCHIVE"
}

cancel_hub_return() {
  systemctl stop beszel-hub-back.timer 2>/dev/null || true
  systemctl reset-failed beszel-hub-back.service 2>/dev/null || true
}

# Stops the hub and packs everything it knows. It comes back by itself when the move is never finished.
pack_hub() {
  require_server
  [ -e /etc/systemd/system/beszel-hub.service ] || die "There is no hub here"
  cancel_hub_return
  systemd-run --quiet --unit=beszel-hub-back --on-active=15min systemctl start beszel-hub
  systemctl stop beszel-hub
  (umask 077; tar -czf "$ARCHIVE" -C / "${HUB_DATA#/}" "${HUB_CONF#/}/tunnel_keys")
}

resume_hub() {
  require_server
  cancel_hub_return
  rm -f "$ARCHIVE"
  systemctl start beszel-hub
}

# Keeps the data, in case it was not meant.
remove_hub() {
  require_server
  cancel_hub_return
  rm -f "$ARCHIVE"
  undo_hub
  userdel beszel-tunnel 2>/dev/null || true
  [ ! -e "$HUB_DATA" ] || mv "$HUB_DATA" "$HUB_DATA.removed-$(date +%Y%m%d%H%M%S)"
}

# NAME, PUBLIC_KEY. Prints the SSH key of this server, so the other side can recognize it.
allow_host() {
  require_server
  require_name "$NAME"
  require_key "$PUBLIC_KEY"
  forget_key
  echo "restrict,port-forwarding,permitopen=\"127.0.0.1:$HUB_PORT\" $PUBLIC_KEY $NAME" >>"$HUB_CONF/tunnel_keys"
  cut -d' ' -f1,2 /etc/ssh/ssh_host_ed25519_key.pub
}

forget_key() {
  local rest
  rest=$(awk -v name="$NAME" '$NF != name' "$HUB_CONF/tunnel_keys")
  printf '%s' "${rest:+$rest$'\n'}" >"$HUB_CONF/tunnel_keys"
}

# Prints the two letters of the country this server is in, as Cloudflare sees it.
country() { curl -fsS --max-time 8 https://1.1.1.1/cdn-cgi/trace | sed -n 's/^loc=//p'; }

# NAME
revoke_host() {
  require_server
  require_name "$NAME"
  [ ! -e "$HUB_CONF/tunnel_keys" ] || forget_key
}

# Prints the public key this server will use for its tunnel.
prepare_host() {
  ! command -v apk >/dev/null || apk add -q curl openssh-client shadow >&2
  require_server
  [ ! -e "$(service_file beszel-agent)" ] || die "An agent is already installed here"
  tunnel_key
}

tunnel_key() {
  add_user beszel-agent
  install -d -o root -g beszel-agent -m 750 "$AGENT_CONF"
  [ -e "$AGENT_CONF/tunnel_key" ] || ssh-keygen -q -t ed25519 -N '' -C beszel-tunnel -f "$AGENT_CONF/tunnel_key"
  chown beszel-agent: "$AGENT_CONF/tunnel_key"
  cut -d' ' -f1,2 "$AGENT_CONF/tunnel_key.pub"
}

tunnel_is_open() { curl -fsS --noproxy '*' --max-time 5 "http://127.0.0.1:$TUNNEL_PORT/api/health"; }

# HUB_ADDRESS, HUB_SSH_PORT, HUB_HOST_KEY
install_tunnel() {
  require_server
  require_name "$HUB_ADDRESS"
  [[ $HUB_SSH_PORT =~ ^[0-9]+$ ]] || die "Unexpected SSH port: $HUB_SSH_PORT"
  require_key "$HUB_HOST_KEY"
  echo "beszel-hub $HUB_HOST_KEY" >"$AGENT_CONF/known_hosts"
  chmod 644 "$AGENT_CONF/known_hosts"
  local options="-F none -NT -i $AGENT_CONF/tunnel_key -p $HUB_SSH_PORT -L 127.0.0.1:$TUNNEL_PORT:127.0.0.1:$HUB_PORT \
-o IdentitiesOnly=yes -o BatchMode=yes -o ExitOnForwardFailure=yes -o ConnectTimeout=15 \
-o ServerAliveInterval=30 -o ServerAliveCountMax=3 \
-o StrictHostKeyChecking=yes -o HostKeyAlias=beszel-hub -o HostKeyAlgorithms=ssh-ed25519 \
-o UserKnownHostsFile=$AGENT_CONF/known_hosts -o GlobalKnownHostsFile=/dev/null beszel-tunnel@$HUB_ADDRESS"
  if has_systemd; then
    cat >/etc/systemd/system/beszel-tunnel.service <<UNIT
[Unit]
Description=SSH tunnel to the Beszel hub
After=network-online.target
Wants=network-online.target

[Service]
User=beszel-agent
ExecStart=/usr/bin/ssh $options
Restart=always
RestartSec=10
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes

[Install]
WantedBy=multi-user.target
UNIT
  else
    openrc_service beszel-tunnel /usr/bin/ssh "$options" 10 ""
  fi
  start_service beszel-tunnel
  if ! wait_for 30 tunnel_is_open; then
    ! has_systemd || journalctl -u beszel-tunnel -n 3 --no-pager -o cat >&2
    die "This server could not reach the hub at $HUB_ADDRESS:$HUB_SSH_PORT"
  fi
}

# NAME, HUB_KEY, TOKEN, IS_HUB (yes when the hub runs on this same server)
install_agent() {
  require_server
  require_name "$NAME"
  require_key "$HUB_KEY"
  [[ $TOKEN =~ ^[A-Za-z0-9-]+$ ]] || die "Unexpected token format"
  local port=$TUNNEL_PORT
  [ "$IS_HUB" != yes ] || port=$HUB_PORT
  download beszel-agent "$AGENT_DIR"
  (umask 077; printf '%s\n' "KEY=\"$HUB_KEY\"" "TOKEN=$TOKEN" "HUB_URL=http://127.0.0.1:$port" "SYSTEM_NAME=$NAME" DISABLE_SSH=true >"$AGENT_CONF/agent.env")
  if has_systemd; then
    cat >/etc/systemd/system/beszel-agent.service <<UNIT
[Unit]
Description=Beszel agent
After=network-online.target beszel-tunnel.service
Wants=network-online.target

[Service]
User=beszel-agent
EnvironmentFile=$AGENT_CONF/agent.env
StateDirectory=beszel-agent
ExecStart=$AGENT_DIR/beszel-agent
Restart=always
RestartSec=5
AmbientCapabilities=CAP_NET_RAW
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=read-only
PrivateTmp=yes

[Install]
WantedBy=multi-user.target
UNIT
  else
    install -d -o beszel-agent -g beszel-agent /var/lib/beszel-agent
    openrc_service beszel-agent "$AGENT_DIR/beszel-agent" "" 5 "set -a; . $AGENT_CONF/agent.env; set +a; capabilities=^cap_net_raw"
  fi
  start_service beszel-agent
  # OpenRC only knows its supervisor. The app waits for the first data anyway.
  ! has_systemd || wait_for 5 systemctl is-active --quiet beszel-agent || { journalctl -u beszel-agent -n 5 --no-pager -o cat >&2; die "The agent did not start"; }
}

# Agents from before version 0.2 may not send a ping, which measures the delay.
allow_ping() {
  require_server
  local file
  file=$(service_file beszel-agent)
  [ -e "$file" ] || die "There is no agent here"
  ! grep -qi 'cap_net_raw' "$file" || return 0
  if has_systemd; then sed -i 's/^NoNewPrivileges=/AmbientCapabilities=CAP_NET_RAW\n&/' "$file"; else echo 'capabilities=^cap_net_raw' >>"$file"; fi
  start_service beszel-agent
}

# IS_HUB. Sends an installed agent to the hub on this server or through the tunnel.
point_agent() {
  require_server
  [ -e "$AGENT_CONF/agent.env" ] || die "There is no agent here"
  local port=$TUNNEL_PORT
  if [ "$IS_HUB" = yes ]; then
    port=$HUB_PORT
    remove_service beszel-tunnel
  fi
  sed -i "s#^HUB_URL=.*#HUB_URL=http://127.0.0.1:$port#" "$AGENT_CONF/agent.env"
  start_service beszel-agent
}

remove_agent() {
  require_server
  remove_service beszel-agent
  remove_service beszel-tunnel
  rm -rf "$AGENT_DIR" "$AGENT_CONF" /var/lib/beszel-agent
  userdel beszel-agent 2>/dev/null || true
}

# Takes the app's own key off the server. Prints "kept" instead when root could then no longer log in with a password.
remove_app_key() {
  require_key "$PUBLIC_KEY"
  local file=/root/.ssh/authorized_keys settings rest
  settings=$("$(command -v sshd || echo /usr/sbin/sshd)" -T 2>/dev/null) || { echo kept; return; }
  grep -qx 'permitrootlogin yes' <<<"$settings" && grep -qE '^(passwordauthentication|kbdinteractiveauthentication) yes$' <<<"$settings" || { echo kept; return; }
  [ -f "$file" ] || return 0
  rest=$(awk -v key="${PUBLIC_KEY#ssh-ed25519 }" '{ for (i = 1; i <= NF; i++) if ($i == key) next } 1' "$file")
  printf '%s' "${rest:+$rest$'\n'}" >"$file"
}
