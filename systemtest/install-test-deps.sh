#!/bin/bash
set -x

packages=(
  "git-core"
  "golang"
  "logrotate"
  "meson"
  "mosquitto"
  "podman"
  "python3-pip"
  "python3-pytest"
  "yggdrasil"
)

source /etc/os-release

VERSION_MAJOR=$(echo "${VERSION_ID}" | cut -d '.' -f 1)

if [ "$ID" == "rhel" ]; then
  packages+=(
    "insights-client"
  )
fi

install_epel() {
  if [[ "$ID" == "centos" ]] || [[ "$ID" == "rhel" ]]; then
    if [[ "$VERSION_MAJOR" == "10" ]]; then
      dnf config-manager --set-enabled crb || true
      dnf -y install https://dl.fedoraproject.org/pub/epel/epel-release-latest-10.noarch.rpm
      dnf config-manager --set-enabled epel || true
    fi
    if [[ "$VERSION_MAJOR" == "9" ]]; then
      if ! rpm -qa | grep epel-release; then
        echo "The epel-release not installed"
        if [[ "${ID}" == "centos" ]]; then
          echo "Enabled CRB"
          dnf config-manager --set-enabled crb || true
        fi
        if [[ "${ID}" == "rhel" ]]; then
          echo "Enabled CodeReady repository"
          subscription-manager repos --enable "codeready-builder-for-rhel-9-$(arch)-rpms" || true
        fi
        dnf -y install https://dl.fedoraproject.org/pub/epel/epel-release-latest-9.noarch.rpm
        dnf config-manager --set-enabled epel || true
      else
        echo "The epel-release already installed"
      fi
    fi
  fi
  dnf --setopt install_weak_deps=False install -y "${packages[@]}"

  # Workaround: recent Fedora mosquitto packages ship
  # /etc/mosquitto/mosquitto.conf as a %ghost and no longer run any
  # scriptlet to create it, while the systemd unit still hard-codes it in
  # ExecStart — a fresh install cannot start the service at all. Seed a
  # default config from the shipped example (no-op where the package
  # ships the file, e.g. RHEL / CentOS Stream).
  #
  # Workaround: on some composes (e.g. RHEL-10.4 Beta) the "mosquitto"
  # user is created only at the end of the dnf transaction (systemd
  # sysusers file trigger), after RPM file extraction. /etc/mosquitto
  # (0750) and its contents (0640) are then installed root:root instead
  # of mosquitto:mosquitto, and the mosquitto daemon (User=mosquitto)
  # cannot read its config file, failing to start with exit code 3.
  # Repair the ownership either way; this also covers the config file
  # seeded above.
  if [ -d /etc/mosquitto ]; then
    if [ ! -f /etc/mosquitto/mosquitto.conf ] && [ -f /etc/mosquitto/mosquitto.conf.example ]; then
      install -p -m 0640 /etc/mosquitto/mosquitto.conf.example /etc/mosquitto/mosquitto.conf
    fi
    chown mosquitto:mosquitto /etc/mosquitto /etc/mosquitto/* || true
  fi
}

setup_yggdrasil() {
  echo "yggd version"
  yggd --version

  echo "yggdrasil RPM installed:"
  rpm -qi yggdrasil

  cat << 'EOF' > /etc/yggdrasil/config.toml
# yggdrasil global configuration settings
protocol = "mqtt"
server = ["tcp://localhost:1883"]
log-level = "debug"
path-prefix = "yggdrasil"
EOF

  # Install the Echo worker for downstream tests.
  # Note: The Echo worker is not currently built  in yggdrasil,
  # but it is available in upstream COPR builds as part of the packaged distribution.
  if [ ! -x /usr/libexec/yggdrasil/echo ]; then
    mkdir -p /usr/libexec/yggdrasil
    TEMP_HOME=$(mktemp -d)
    HOME=$TEMP_HOME go install github.com/redhatinsights/yggdrasil/worker/echo@latest
    cp $TEMP_HOME/go/bin/echo /usr/libexec/yggdrasil/echo
    rm -rf $TEMP_HOME

    yggctl generate worker-data --name echo --program /usr/libexec/yggdrasil/echo --user yggdrasil --output dbusfile_worker
    cp dbusfile_worker/dbus-1/system.d/com.redhat.Yggdrasil1.Worker1.echo.conf /usr/share/dbus-1/system.d/
    cp dbusfile_worker/systemd/system/com.redhat.Yggdrasil1.Worker1.echo.service /usr/lib/systemd/system/com.redhat.Yggdrasil1.Worker1.echo.service
    cp dbusfile_worker/dbus-1/system-services/com.redhat.Yggdrasil1.Worker1.echo.service /usr/share/dbus-1/system-services/com.redhat.Yggdrasil1.Worker1.echo.service
  fi
}

install_epel
setup_yggdrasil
