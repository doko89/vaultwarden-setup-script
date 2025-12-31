#!/bin/sh

# ==============================================================================
# USER CONFIGURATION (PLEASE EDIT THIS SECTION)
# ==============================================================================
# Domain di mana Vaultwarden akan diakses
VW_DOMAIN="https://vaultwarden.example.com"

# Token Admin (Gunakan 'openssl rand -base64 48' untuk generate)
VW_ADMIN_TOKEN="CHANGE_ME_TO_A_LONG_RANDOM_STRING"

# Konfigurasi SMTP (Email)
VW_SMTP_HOST="smtp.example.com"
VW_SMTP_PORT="587"
VW_SMTP_SECURITY="starttls"
VW_SMTP_USER="smtp_username_here"
VW_SMTP_PASS="smtp_password_here"
VW_SMTP_FROM="no-reply@example.com"
VW_SMTP_FROM_NAME="Vaultwarden"

# Port aplikasi (Disarankan >1024 agar tidak butuh root)
VW_PORT="8000"

# ==============================================================================
# VERSION & CHECKSUM (Updated: 1.35.1)
# ==============================================================================
VW_VERSION="1.35.1"
BASE_URL="https://github.com/czyt/vaultwarden-binary/releases/download/${VW_VERSION}-extracted"

# Checksums (SHA256)
SHA_AMD64="c588b8dcf2e12e421f8760e6837e1cae8fe9749edc6957f8c14a987417df5a7f"
SHA_ARM64="6a5efebef793beef9ae936ce31fe50f3786674af5ca7455c55e1b0a6fee7686c"
SHA_ARMV6="cff076a175af10a1437f084f3a4e8d8199fce1a62179d2ec49e68bce0b6575d7"
SHA_ARMV7="0e88a009afbd24bd503e2b2d63ff1b23cf96daa6c9c0b7d8b1e8404f050c9d18"

# ==============================================================================
# SYSTEM DETECTION
# ==============================================================================
ARCH=$(uname -m)
if [ -f /etc/alpine-release ]; then
    OS="alpine"
elif [ -f /etc/debian_version ]; then
    OS="debian"
else
    echo "Error: OS not supported automatically (Only Alpine/Debian/Ubuntu)."
    exit 1
fi

echo "### System Detected: OS=$OS | Arch=$ARCH"

# Map Architecture
case $ARCH in
    x86_64)  FILE="vaultwarden-linux-amd64-extracted.zip"; SHA_EXPECTED=$SHA_AMD64 ;;
    aarch64) FILE="vaultwarden-linux-arm64-extracted.zip"; SHA_EXPECTED=$SHA_ARM64 ;;
    armv7l)  FILE="vaultwarden-linux-armv7-extracted.zip"; SHA_EXPECTED=$SHA_ARMV7 ;;
    armv6l)  FILE="vaultwarden-linux-armv6-extracted.zip"; SHA_EXPECTED=$SHA_ARMV6 ;;
    *)       echo "Error: Architecture $ARCH not supported."; exit 1 ;;
esac

# ==============================================================================
# INSTALL DEPENDENCIES
# ==============================================================================
echo "### Installing dependencies..."
if [ "$OS" = "alpine" ]; then
    apk update && apk add --no-cache curl unzip
else
    apt-get update && apt-get install -y curl unzip
fi

# ==============================================================================
# DOWNLOAD & VERIFY
# ==============================================================================
echo "### Downloading ${FILE}..."
curl -L -o "$FILE" "${BASE_URL}/${FILE}"

echo "### Verifying Checksum..."
echo "${SHA_EXPECTED}  ${FILE}" | sha256sum -c -
if [ $? -ne 0 ]; then
    echo "!!! CHECKSUM MISMATCH! File corrupted or manipulated."
    exit 1
fi

echo "### Installing Binary..."
unzip -o "$FILE"
rm "$FILE"
chmod +x vaultwarden
mv vaultwarden /usr/local/bin/

# ==============================================================================
# SETUP USER & DIRECTORIES
# ==============================================================================
echo "### Setting up User & Directories..."

if [ "$OS" = "alpine" ]; then
    if ! getent group vaultwarden >/dev/null; then addgroup -S vaultwarden; fi
    if ! getent passwd vaultwarden >/dev/null; then
        adduser -S -D -H -h /var/lib/vaultwarden -s /sbin/nologin -G vaultwarden vaultwarden
    fi
else
    if ! getent group vaultwarden >/dev/null; then groupadd vaultwarden; fi
    if ! getent passwd vaultwarden >/dev/null; then
        useradd -r -d /var/lib/vaultwarden -s /usr/sbin/nologin -g vaultwarden vaultwarden
    fi
fi

mkdir -p /var/lib/vaultwarden
chown -R vaultwarden:vaultwarden /var/lib/vaultwarden
chmod 750 /var/lib/vaultwarden

# ==============================================================================
# SETUP SERVICE
# ==============================================================================

# --- ALPINE (OpenRC) ---
if [ "$OS" = "alpine" ]; then
    echo "### Configuring OpenRC (Alpine)..."

    # Config File
    cat > /etc/conf.d/vaultwarden <<EOF
# /etc/conf.d/vaultwarden
VAULTWARDEN_BIN="/usr/local/bin/vaultwarden"
VAULTWARDEN_USER="vaultwarden"
VAULTWARDEN_GROUP="vaultwarden"
DATA_FOLDER="/var/lib/vaultwarden"

# Environment Variables
ROCKET_PROFILE=release
ROCKET_ADDRESS=0.0.0.0
ROCKET_PORT=${VW_PORT}
DOMAIN=${VW_DOMAIN}
ADMIN_TOKEN="${VW_ADMIN_TOKEN}"
SIGNUPS_ALLOWED=false

# SMTP Settings
SMTP_HOST=${VW_SMTP_HOST}
SMTP_PORT=${VW_SMTP_PORT}
SMTP_SECURITY=${VW_SMTP_SECURITY}
SMTP_USERNAME=${VW_SMTP_USER}
SMTP_PASSWORD=${VW_SMTP_PASS}
SMTP_FROM=${VW_SMTP_FROM}
SMTP_FROM_NAME=${VW_SMTP_FROM_NAME}
EOF

    # Init Script
    cat > /etc/init.d/vaultwarden <<'EOF'
#!/sbin/openrc-run
name="Vaultwarden"
description="Unofficial Bitwarden compatible server written in Rust"

: ${VAULTWARDEN_BIN:=/usr/local/bin/vaultwarden}
: ${VAULTWARDEN_USER:=vaultwarden}
: ${VAULTWARDEN_GROUP:=vaultwarden}
: ${DATA_FOLDER:=/var/lib/vaultwarden}

supervisor="supervise-daemon"
command="$VAULTWARDEN_BIN"
command_user="$VAULTWARDEN_USER:$VAULTWARDEN_GROUP"
directory="$DATA_FOLDER"
output_log="/var/log/vaultwarden.log"
error_log="/var/log/vaultwarden.log"

depend() {
    need net
    use dns logger
    after firewall mariadb postgresql
}

start_pre() {
    checkpath -d -o "$VAULTWARDEN_USER:$VAULTWARDEN_GROUP" -m 0750 "$DATA_FOLDER"
    checkpath -f -o "$VAULTWARDEN_USER:$VAULTWARDEN_GROUP" -m 0640 "$output_log"
    if [ -f /etc/vaultwarden.sh ]; then . /etc/vaultwarden.sh; fi

    export ROCKET_PROFILE ROCKET_ADDRESS ROCKET_PORT ROCKET_WORKERS
    export DOMAIN SSL_CERT_DIR DATA_FOLDER
    export SIGNUPS_ALLOWED ADMIN_TOKEN INVITATIONS_ALLOWED
    export SHOW_PASSWORD_HINT WEBSOCKET_ENABLED
    export SMTP_HOST SMTP_PORT SMTP_SECURITY
    export SMTP_USERNAME SMTP_PASSWORD SMTP_FROM SMTP_FROM_NAME
    export DATABASE_URL
}
EOF
    
    chmod +x /etc/init.d/vaultwarden
    rc-update add vaultwarden default
    echo "### Done. Run 'rc-service vaultwarden start' to begin."

# --- DEBIAN/UBUNTU (Systemd) ---
else
    echo "### Configuring Systemd (Debian/Ubuntu)..."

    cat > /etc/vaultwarden.env <<EOF
ROCKET_PROFILE=release
ROCKET_ADDRESS=0.0.0.0
ROCKET_PORT=${VW_PORT}
DOMAIN=${VW_DOMAIN}
ADMIN_TOKEN="${VW_ADMIN_TOKEN}"
SIGNUPS_ALLOWED=false

SMTP_HOST=${VW_SMTP_HOST}
SMTP_PORT=${VW_SMTP_PORT}
SMTP_SECURITY=${VW_SMTP_SECURITY}
SMTP_USERNAME=${VW_SMTP_USER}
SMTP_PASSWORD=${VW_SMTP_PASS}
SMTP_FROM=${VW_SMTP_FROM}
SMTP_FROM_NAME=${VW_SMTP_FROM_NAME}
EOF
    chmod 600 /etc/vaultwarden.env
    chown vaultwarden:vaultwarden /etc/vaultwarden.env

    cat > /etc/systemd/system/vaultwarden.service <<EOF
[Unit]
Description=Vaultwarden Server
Documentation=https://github.com/dani-garcia/vaultwarden
After=network.target

[Service]
User=vaultwarden
Group=vaultwarden
EnvironmentFile=/etc/vaultwarden.env
ExecStart=/usr/local/bin/vaultwarden
WorkingDirectory=/var/lib/vaultwarden
ReadWriteDirectories=/var/lib/vaultwarden
PrivateTmp=true
PrivateDevices=true
ProtectHome=true
ProtectSystem=strict
AmbientCapabilities=CAP_NET_BIND_SERVICE

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload
    systemctl enable vaultwarden
    echo "### Done. Run 'systemctl start vaultwarden' to begin."
fi
