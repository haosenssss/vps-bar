ARG BASE
FROM $BASE
RUN apt-get update && apt-get install -y --no-install-recommends systemd systemd-sysv openssh-server curl ca-certificates iproute2 netcat-openbsd \
 && sed -i 's/^#\?PermitRootLogin.*/PermitRootLogin yes/' /etc/ssh/sshd_config && echo 'Port 2222' >> /etc/ssh/sshd_config \
 && echo 'root:Throwaway pass"word' | chpasswd \
 && (systemctl disable ssh.socket || true) && systemctl enable ssh.service \
 && rm -f /etc/ssh/ssh_host_* && printf '[Unit]\nBefore=ssh.service\n[Service]\nType=oneshot\nExecStart=/usr/bin/ssh-keygen -A\n[Install]\nWantedBy=multi-user.target\n' > /etc/systemd/system/host-keys.service && systemctl enable host-keys
COPY --chmod=600 key.pub /root/.ssh/authorized_keys
CMD ["/sbin/init"]
