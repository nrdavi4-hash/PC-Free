
#!/usr/bin/env bash
set -Eeuo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
DISK="$DIR/windows11.qcow2"
ISO="$DIR/windows11.iso"
TPM_STATE="$DIR/tpm-state"
TPM_SOCKET="$DIR/tpm-socket"
TPM_CTRL="$DIR/tpm-control"

# SSD virtual
DISK_SIZE="512G"

# RAM desejada
RAM="${RAM:-16G}"
CPUS="${CPUS:-4}"

mkdir -p "$TPM_STATE"

echo "=================================="
echo "       WINDOWS 11 QEMU VM"
echo "=================================="

# Verificar memória disponível
HOST_GIB=$(awk '/MemTotal/ {printf "%d", $2/1024/1024}' /proc/meminfo)

if [ "$HOST_GIB" -lt 20 ] && [ "$RAM" = "16G" ]; then
    echo "[AVISO] Host com ${HOST_GIB} GB."
    echo "[AVISO] Reduzindo RAM da VM para 12 GB."
    RAM="12G"
fi

# Criar SSD virtual
if [ ! -f "$DISK" ]; then
    echo "[INFO] Criando SSD virtual de $DISK_SIZE..."
    qemu-img create -f qcow2 "$DISK" "$DISK_SIZE"
fi

# Encontrar firmware UEFI
OVMF_CODE="/usr/share/OVMF/OVMF_CODE_4M.fd"
OVMF_VARS="/usr/share/OVMF/OVMF_VARS_4M.fd"

if [ ! -f "$OVMF_CODE" ]; then
    OVMF_CODE="/usr/share/OVMF/OVMF_CODE.fd"
    OVMF_VARS="/usr/share/OVMF/OVMF_VARS.fd"
fi

if [ ! -f "$OVMF_CODE" ] || [ ! -f "$OVMF_VARS" ]; then
    echo "[ERRO] Firmware OVMF não encontrado."
    exit 1
fi

if [ ! -f "$DIR/OVMF_VARS.fd" ]; then
    cp "$OVMF_VARS" "$DIR/OVMF_VARS.fd"
fi

# TPM 2.0
rm -f "$TPM_SOCKET" "$TPM_CTRL"

swtpm socket \
    --tpm2 \
    --tpmstate dir="$TPM_STATE" \
    --server type=unixio,path="$TPM_SOCKET" \
    --ctrl type=unixio,path="$TPM_CTRL" \
    --flags not-need-init \
    --daemon

cleanup() {
    pkill -f "swtpm.*$TPM_SOCKET" 2>/dev/null || true
}

trap cleanup EXIT

# Aceleração
if [ -e /dev/kvm ] && [ -r /dev/kvm ] && [ -w /dev/kvm ]; then
    ACCEL="kvm"
    CPU="host"
    echo "[OK] KVM disponível"
else
    ACCEL="tcg"
    CPU="max"
    echo "[AVISO] KVM indisponível: usando emulação TCG."
    echo "[AVISO] O Windows poderá ficar bastante lento."
fi

# Modo de instalação
if [ "${1:-}" = "install" ]; then
    if [ ! -f "$ISO" ]; then
        echo "[ERRO] Coloque windows11.iso em $DIR"
        exit 1
    fi
    BOOT="d"
else
    BOOT="c"
fi

echo "[INFO] RAM: $RAM"
echo "[INFO] CPU: $CPUS"
echo "[INFO] SSD: $DISK_SIZE"
echo "[INFO] VNC: porta 5901"

qemu-system-x86_64 \
    -machine "q35,accel=$ACCEL" \
    -cpu "$CPU" \
    -smp "$CPUS" \
    -m "$RAM" \
    -drive if=pflash,format=raw,readonly=on,file="$OVMF_CODE" \
    -drive if=pflash,format=raw,file="$DIR/OVMF_VARS.fd" \
    -chardev socket,id=chrtpm,path="$TPM_SOCKET" \
    -tpmdev emulator,id=tpm0,chardev=chrtpm \
    -device tpm-tis,tpmdev=tpm0 \
    -drive "file=$DISK,format=qcow2,if=ide,index=0" \
    -drive "file=$ISO,media=cdrom,if=ide,index=1" \
    -boot "menu=on,order=$BOOT" \
    -netdev user,id=net0 \
    -device e1000,netdev=net0 \
    -vnc 0.0.0.0:1 \
    -monitor stdio \
    -name "Windows 11 Codespaces"

