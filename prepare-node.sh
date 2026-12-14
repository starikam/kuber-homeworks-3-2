#!/usr/bin/env bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
minor=v1.36

swapoff -a
sed -i '/^[^#].*[[:space:]]swap[[:space:]]/s/^/# /' /etc/fstab
cat > /etc/modules-load.d/kubernetes.conf <<'MODULES'
overlay
br_netfilter
MODULES
modprobe overlay
modprobe br_netfilter
cat > /etc/sysctl.d/99-kubernetes-cri.conf <<'SYSCTL'
net.bridge.bridge-nf-call-iptables = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward = 1
SYSCTL
sysctl -p /etc/sysctl.d/99-kubernetes-cri.conf

apt-get -o Acquire::Retries=3 update
apt-get -o Acquire::Retries=3 -o DPkg::Lock::Timeout=180 install -y --no-install-recommends ca-certificates curl gpg containerd haproxy
install -d -m 0755 /etc/apt/keyrings /etc/containerd
curl -fsSL --retry 4 --connect-timeout 8 --max-time 25 "https://pkgs.k8s.io/core:/stable:/${minor}/deb/Release.key" |
  gpg --dearmor --batch --yes --output /etc/apt/keyrings/kubernetes-apt-keyring.gpg
printf 'deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/%s/deb/ /\n' "$minor" > /etc/apt/sources.list.d/kubernetes.list
apt-get -o Acquire::Retries=3 update
apt-get -o Acquire::Retries=3 -o DPkg::Lock::Timeout=180 install -y --no-install-recommends kubelet kubeadm kubectl
apt-mark hold kubelet kubeadm kubectl

pause_image=$(kubeadm config images list --kubernetes-version "$(kubeadm version -o short)" | awk '/\/pause:/ {print; exit}')
test -n "$pause_image"
containerd config default > /etc/containerd/config.toml
sed -i -e 's/SystemdCgroup = false/SystemdCgroup = true/' -e "s#sandbox_image = .*#sandbox_image = \"$pause_image\"#" /etc/containerd/config.toml
# Use a local account for kubelet's user-namespace lookup on Ubuntu 20.04.
if ! getent -s files passwd kubelet >/dev/null; then
  useradd --system --no-create-home --shell /usr/sbin/nologin kubelet
fi
systemctl enable kubelet containerd
systemctl restart containerd
apt-get clean
containerd --version
kubeadm version -o short
df -h /
