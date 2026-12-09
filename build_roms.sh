#!/bin/bash
# Build ROM untuk Redmi Note 12 4G (tapas) dengan manifest Rexons-AOSP-Projects

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

# Bisa diubah lewat environment, contoh: SYNC_JOBS=4 ./build_roms.sh
WORKDIR="${WORKDIR:-$PWD}"
SYNC_JOBS="${SYNC_JOBS:-8}"
BUILD_JOBS="${BUILD_JOBS:-$(nproc --all)}"
MANIFEST_URL="git@github.com:Codename-riho/topaz_manifest.git"
MAINTAINER_NAME="${MAINTAINER_NAME:-Dyatz-Snezhnaya}"
UNUSED_BOARDS="msm8953 msm8996 msm8998 sdm660 sdm845 sm8150 sm8250 sm8350 sm8450 sm8450-6.6 sm8550 sm8650 sm8750 sm8850"

print_header() {
    echo -e "\n${CYAN}${BOLD}======================================================${NC}"
    echo -e "${CYAN}${BOLD}  $1 ${NC}"
    echo -e "${CYAN}${BOLD}======================================================${NC}\n"
}

info() { echo -e "${BLUE}[*]${NC} $1"; }
success() { echo -e "${GREEN}[✔]${NC} $1"; }
warn() { echo -e "${YELLOW}[!]${NC} $1"; }
error() { echo -e "${RED}[✖]${NC} $1"; }
pause() { echo ""; read -r -p "Tekan Enter untuk kembali ke menu..."; }

check_tools() {
    local missing=0 tool
    for tool in git git-lfs repo ssh ssh-keygen python3; do
        command -v "$tool" >/dev/null 2>&1 || { error "'$tool' belum terpasang."; missing=1; }
    done
    [ "$missing" -eq 0 ] || exit 1
    [ -n "$TMUX$STY" ] || warn "Tidak di dalam tmux/screen. Build bisa mati kalau SSH putus."
}

setup_ssh() {
    print_header "SSH Setup"
    local key="$HOME/.ssh/id_ed25519"
    if [ ! -f "$key" ]; then
        mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"
        ssh-keygen -t ed25519 -C "rom-build@$(hostname)" -f "$key" -N "" >/dev/null || exit 1
        echo -e "\n${YELLOW}Tambahkan public key ini ke GitHub (Settings > SSH keys):${NC}"
        cat "$key.pub"
        echo ""
        read -r -p "Tekan Enter kalau sudah ditambahkan..."
    fi
    eval "$(ssh-agent -s)" >/dev/null
    trap 'ssh-agent -k >/dev/null 2>&1' EXIT
    ssh-add "$key" >/dev/null 2>&1

    # ssh -T ke GitHub selalu exit 1, jadi yang dicek teksnya
    local out
    out=$(ssh -T git@github.com 2>&1)
    if [[ "$out" == *"successfully authenticated"* ]]; then
        success "Koneksi SSH ke GitHub OK."
    else
        error "SSH ke GitHub gagal: $out"
        error "Manifest Rexons memakai remote SSH, jadi sync tidak bisa jalan tanpa ini."
        exit 1
    fi
}

setup_git() {
    git config --global user.name "Codename-riho"
    git config --global user.email "186273539+Codename-riho@users.noreply.github.com"
    git lfs install >/dev/null
    success "Git: $(git config --global user.name) <$(git config --global user.email)>"
}

set_project_env() {
    case $1 in
        1)
            PROJECT="axion"
            INIT_ARGS=(-u https://github.com/AxionAOSP/android.git -b lineage-23.2 --git-lfs)
            BUILD_CMD="axion tapas user core && ax -br -j$BUILD_JOBS"
            ;;
        2)
            PROJECT="lunaris"
            INIT_ARGS=(-u https://github.com/Lunaris-AOSP/android -b 16.2 --git-lfs)
            BUILD_CMD="lunch lineage_tapas-bp4a-user && m bacon -j$BUILD_JOBS"
            ;;
        3)
            PROJECT="evolution"
            INIT_ARGS=(-u https://github.com/Evolution-X/manifest -b cnb --git-lfs)
            BUILD_CMD="lunch lineage_tapas-cp2a-user && m evolution -j$BUILD_JOBS"
            ;;
        4)
            PROJECT="infinity"
            INIT_ARGS=(--no-repo-verify --git-lfs -u https://github.com/ProjectInfinity-X/manifest -b 17 -g "default,-mips,-darwin,-notdefault")
            BUILD_CMD="lunch infinity_tapas-user && m bacon -j$BUILD_JOBS"
            ;;
        5)
            PROJECT="mist"
            INIT_ARGS=(-u https://github.com/Project-Mist-OS/manifest -b 16.2 --git-lfs)
            BUILD_CMD="mistify tapas user && mist b"
            ;;
        *)
            return 1
            ;;
    esac
    MANIFEST_BRANCH="$PROJECT"
}

# Pilih varian GApps: vanilla / core / gapps. Dipanggil setelah ROM dipilih.
select_gapps() {
    echo -e "\n${BOLD}Varian GApps untuk $PROJECT:${NC}"
    echo -e "  ${BOLD}1.${NC} Vanilla (tanpa GApps)"
    echo -e "  ${BOLD}2.${NC} Core"
    echo -e "  ${BOLD}3.${NC} GApps (full)"
    local g
    read -r -p "Pilihan [1-3]: " g
    case $g in
        1) GAPPS="vanilla" ;;
        2) GAPPS="core" ;;
        3) GAPPS="gapps" ;;
        *) return 1 ;;
    esac
    apply_gapps
    success "Varian GApps: $GAPPS"
}

# Terjemahkan pilihan GApps ke flag build masing-masing ROM.
# Flag dikirim lewat environment; kalau device tree mengunci flag dengan ":=",
# nilai di device tree yang menang (cek file lineage_/evolution_/infinity_tapas.mk).
apply_gapps() {
    GAPPS_EXPORTS=""
    case $PROJECT in
        axion)
            # Axion memilih varian lewat argumen: va | core | gms
            local arg
            case $GAPPS in
                vanilla) arg="va" ;;
                core)    arg="core" ;;
                gapps)   arg="gms" ;;
            esac
            BUILD_CMD="axion tapas user $arg && { writeFlag AXION_MAINTAINER \"$MAINTAINER_NAME\" || true; } && ax -br -j$BUILD_JOBS"
            ;;
        evolution)
            # Evolution X tidak punya "core": varian terkecilnya adalah pico
            case $GAPPS in
                vanilla) GAPPS_EXPORTS="export WITH_GMS=false TARGET_USES_MINI_GAPPS=false TARGET_USES_PICO_GAPPS=false" ;;
                core)    GAPPS_EXPORTS="export WITH_GMS=true TARGET_USES_MINI_GAPPS=false TARGET_USES_PICO_GAPPS=true" ;;
                gapps)   GAPPS_EXPORTS="export WITH_GMS=true TARGET_USES_MINI_GAPPS=false TARGET_USES_PICO_GAPPS=false" ;;
            esac
            ;;
        *)
            case $GAPPS in
                vanilla) GAPPS_EXPORTS="export WITH_GMS=false TARGET_CORE_GMS=false" ;;
                core)    GAPPS_EXPORTS="export WITH_GMS=true TARGET_CORE_GMS=true" ;;
                gapps)   GAPPS_EXPORTS="export WITH_GMS=true TARGET_CORE_GMS=false" ;;
            esac
            ;;
    esac
}

# Hapus entry <project> board qcom-caf yang tidak dipakai, termasuk yang multi-baris
trim_manifest() {
    python3 - "$UNUSED_BOARDS" <<'PY'
import pathlib, re, sys
boards = "|".join(map(re.escape, sys.argv[1].split()))
pat = re.compile(
    r'[ \t]*<project\b[^>]*?\bpath="hardware/qcom-caf/(?:%s)(?:/[^"]*)?"[^>]*?'
    r'(?:/>|>.*?</project>)[ \t]*\n?' % boards, re.S)
total = 0
for f in pathlib.Path(".repo/manifests").rglob("*.xml"):
    if f.is_symlink():
        continue
    text = f.read_text()
    new, n = pat.subn("", text)
    if n:
        f.write_text(new)
        total += n
print(f"{total} entry board tidak terpakai dihapus dari manifest")
PY
}
# Hapus WITH_GMS := ... di device tree agar tidak menimpa pilihan GApps dari apply_gapps
patch_device_gms() {
    local f changed=0
    for f in device/xiaomi/tapas/*.mk; do
        [ -f "$f" ] || continue
        if grep -qE '^[[:space:]]*WITH_GMS[[:space:]]*:=' "$f"; then
            sed -i -E '/^[[:space:]]*WITH_GMS[[:space:]]*:=/d' "$f"
            changed=1
        fi
    done
    [ "$changed" -eq 1 ] && success "Hapus WITH_GMS hardcoded di device/xiaomi/tapas/*.mk."
    return 0
}

# Tambahkan makro partisi TME/XBL_AC_CFG pada gpt-utils.h untuk bootctrl terbaru
patch_gpt_utils() {
    local header="device/xiaomi/tapas/gpt-utils/gpt-utils.h"
    [ -f "$header" ] || { warn "gpt-utils.h tidak ditemukan: $header"; return 0; }
    python3 - "$header" <<'PY'
import pathlib, sys

path = pathlib.Path(sys.argv[1])
content = path.read_text()
if "PTN_XBL_AC_CFG" in content:
    sys.exit(0)

patch = """
#ifndef PTN_XBL_AC_CFG
#define PTN_XBL_AC_CFG          "xbl_ac_cfg"
#endif
#ifndef PTN_TME_CFG
#define PTN_TME_CFG             "tme_cfg"
#endif
#ifndef PTN_TME_FW
#define PTN_TME_FW              "tme_fw"
#endif
#ifndef PTN_TME_SEQ_PATCH
#define PTN_TME_SEQ_PATCH       "tme_seq_patch"
#endif
"""

idx = content.rfind("#endif")
if idx != -1:
    content = content[:idx] + patch + "\n" + content[idx:]
else:
    content += patch

path.write_text(content)
print("Patch PTN_XBL_AC_CFG & PTN_TME_* diterapkan ke gpt-utils.h")
PY
}

# Evolution: turunkan sdk_version 37.0 -> 36.1 kalau prebuilts/sdk belum punya 37
patch_sdk_version() {
    ls -d prebuilts/sdk/37* >/dev/null 2>&1 && return 0
    local f
    for f in packages/apps/Canvas/app/Android.bp packages/apps/Etar/app/Android.bp; do
        [ -f "$f" ] && sed -i '/^[[:space:]]*sdk_version:/ s/"37\(\.0\)\?"/"36.1"/' "$f"
    done
    return 0
}

# Android 17: dexpreopt qti-telephony-common gagal karena DataServiceCallbackWrapper
# di frameworks/opt/telephony bersifat private final, padahal blob QTI mewarisinya.
# Dibuat public supaya subclass QtiCellularDataServiceCallback bisa di-verify.
patch_telephony_wrapper() {
    local f="frameworks/opt/telephony/src/java/com/android/internal/telephony/data/DataServiceManager.java"
    [ -f "$f" ] || { warn "DataServiceManager.java tidak ditemukan: $f"; return 0; }
    grep -q '^    public class DataServiceCallbackWrapper' "$f" && return 0
    sed -i \
        -e 's/^    private final class DataServiceCallbackWrapper extends/    public class DataServiceCallbackWrapper extends/' \
        -e 's/^        DataServiceCallbackWrapper(String tag) {/        public DataServiceCallbackWrapper(String tag) {/' "$f"
    if grep -q '^    public class DataServiceCallbackWrapper' "$f"; then
        success "Patch DataServiceCallbackWrapper diterapkan."
    else
        warn "Patch DataServiceCallbackWrapper tidak cocok, cek $f"
    fi
}

# Set nama maintainer di device tree (device/xiaomi) pada setiap build.
# Mengubah nilai tiap flag *_MAINTAINER, baik `X_MAINTAINER := nama` maupun
# `X_MAINTAINER="nama" \` (di dalam daftar overrides). Hanya file yang benar-benar
# berubah yang dihitung, jadi aman dan cepat dijalankan berulang.
patch_maintainer() {
    [ -d device/xiaomi ] || { warn "device/xiaomi tidak ditemukan, maintainer tidak diubah."; return 0; }
    command -v perl >/dev/null || { warn "perl tidak ada, maintainer tidak diubah."; return 0; }
    local files f tmp found=0 changed=0
    files=$(grep -rlE '[A-Za-z0-9_.]*(MAINTAINER|maintainer)[[:space:]]*[:?+]?=' device/xiaomi --include='*.mk' --include='*.prop' 2>/dev/null)
    if [ -z "$files" ]; then
        [ "$1" = "quiet" ] || warn "Tidak ada flag/properti maintainer di device/xiaomi."
        return 0
    fi
    tmp=$(mktemp)
    while IFS= read -r f; do
        found=$((found + 1))
        cp "$f" "$tmp"
        MNAME="$MAINTAINER_NAME" perl -pi -e '
            next if /^\s*#/;
            s/([A-Za-z0-9_.]*(?:MAINTAINER|maintainer)\s*[:?+]?=\s*)"[^"]*"/$1"$ENV{MNAME}"/;
            s/([A-Za-z0-9_.]*(?:MAINTAINER|maintainer)\s*[:?+]?=[ \t]*)(?!")[^\\#\r\n]+?([ \t]*\\?[ \t]*)$/$1$ENV{MNAME}$2/;
        ' "$f"
        cmp -s "$f" "$tmp" || changed=$((changed + 1))
    done <<< "$files"
    rm -f "$tmp"
    if [ "$changed" -gt 0 ]; then
        success "Maintainer diset ke '$MAINTAINER_NAME' ($changed dari $found file diubah)."
    else
        info "Maintainer sudah '$MAINTAINER_NAME' ($found file dicek)."
    fi
}

# Android 17: platform sudah melabeli sysfs /class/typec (sysfs_typec), jadi aturan
# vendor yang sama (vendor_sysfs_usb_c) bentrok saat compile sepolicy.recovery.
# Hanya baris /class/typec persis yang dikomentari; /class/typec/usbc0 dibiarkan.
patch_typec_genfs() {
    local f="device/qcom/sepolicy_vndr/sm6225/generic/vendor/common/genfs_contexts"
    [ -f "$f" ] || { warn "genfs_contexts tidak ditemukan: $f"; return 0; }
    grep -qE '^genfscon[[:space:]]+sysfs[[:space:]]+/class/typec[[:space:]]+u:object_r:vendor_sysfs_usb_c:s0' "$f" || return 0
    sed -i -E '/^genfscon[[:space:]]+sysfs[[:space:]]+\/class\/typec[[:space:]]+u:object_r:vendor_sysfs_usb_c:s0/ s/^/# /' "$f"
    success "Patch genfscon /class/typec diterapkan."
}

# Mist/LineageOS: modul protobuf vendorcompat terdefinisi dua kali (hardware/lineage/compat
# dan prebuilts/misc/protobuf_vendorcompat) -> soong gagal "already defined".
# Versi di hardware/lineage/compat dipertahankan; salinan prebuilts dihapus.
# Aktif hanya jika kedua definisi memang ada (repo sync mengembalikannya, jadi dijalankan tiap build).
patch_protobuf_dup() {
    local d="prebuilts/misc/protobuf_vendorcompat" c="hardware/lineage/compat/Android.bp"
    [ -d "$d" ] && [ -f "$c" ] || return 0
    grep -q 'libprotobuf-cpp-full-3.9.1-vendorcompat' "$c" || return 0
    rm -rf "$d"
    success "Hapus duplikat $d (sudah didefinisikan di hardware/lineage/compat)."
}

# Mist: ContactsProvider memakai SQLiteTokenizer.OPTION_CHECK_BRACKETS, tetapi
# frameworks/base di source ini belum punya konstanta itu (versi repo tidak sejajar).
# Hanya diterapkan jika simbolnya memang tidak ada dan OPTION_NONE tersedia.
# Catatan: ini melewati pengecekan tanda kurung pada selection ContactsProvider.
patch_contacts_tokenizer() {
    local sb="packages/providers/ContactsProvider/src/com/android/providers/contacts/util/SelectionBuilder.java"
    local tk="frameworks/base/core/java/android/database/sqlite/SQLiteTokenizer.java"
    [ -f "$sb" ] && [ -f "$tk" ] || return 0
    grep -q 'OPTION_CHECK_BRACKETS' "$sb" || return 0
    grep -q 'OPTION_CHECK_BRACKETS' "$tk" && return 0
    grep -q 'OPTION_NONE' "$tk" || { warn "OPTION_NONE tidak ada di SQLiteTokenizer, patch dilewati."; return 0; }
    sed -i 's/SQLiteTokenizer\.OPTION_CHECK_BRACKETS/SQLiteTokenizer.OPTION_NONE/g' "$sb"
    success "Patch ContactsProvider: OPTION_CHECK_BRACKETS -> OPTION_NONE."
}

# Evolution-X: About Phone membaca R.string.build_maintainer_summary dari overlay Settings
patch_evolution_maintainer() {
    local tree="device/xiaomi/tapas"
    [ -d "$tree" ] || return 0
    local xml="$tree/overlay/packages/apps/Settings/res/values/evolution_strings.xml"
    mkdir -p "$(dirname "$xml")"
    cat > "$xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <string name="build_maintainer_summary" translatable="false">$MAINTAINER_NAME</string>
</resources>
EOF
    success "Overlay maintainer Evolution-X diset ke '$MAINTAINER_NAME'."
}

# Tambahkan shim & sepolicy MIUI Camera jika belum terdaftar di tree
patch_miuicamera() {
    local cam_dir="device/xiaomi/tapas-miuicamera"
    local dev_mk="$cam_dir/device.mk"
    local sepolicy_dir="$cam_dir/sepolicy/vendor"
    local board_cfg="device/xiaomi/tapas/BoardConfig.mk"
    [ -d "$cam_dir" ] || return 0

    if [ -f "$dev_mk" ] && ! grep -rq --include='*.mk' 'libgui_shim_miuicamera' "$cam_dir" vendor/xiaomi/tapas-miuicamera 2>/dev/null; then
        printf '\n# Shims\nPRODUCT_PACKAGES += \\\n    libgui_shim_miuicamera\n' >> "$dev_mk"
        success "Tambahkan libgui_shim_miuicamera ke $dev_mk."
    fi

    if [ -d "$sepolicy_dir" ] && [ -f "$board_cfg" ] && ! grep -rq --include='BoardConfig*.mk' 'tapas-miuicamera/sepolicy/vendor' device/xiaomi/tapas "$cam_dir" 2>/dev/null; then
        printf '\n# MIUI Camera SELinux\nBOARD_VENDOR_SEPOLICY_DIRS += %s\n' "$sepolicy_dir" >> "$board_cfg"
        success "Tambahkan $sepolicy_dir ke $board_cfg."
    fi
}

# Maintainer per ROM:
#   infinity  -> INFINITY_MAINTAINER + *.mk/*.prop
#   mist      -> MISTOS_MAINTAINER + *.mk/*.prop
#   axion     -> AXION_MAINTAINER (via BUILD_CMD) + *.mk/*.prop
#   lunaris   -> ro.lunaris.maintainer di system.prop
#   evolution -> overlay build_maintainer_summary di Settings
apply_maintainer() {
    MAINT_EXPORTS=""
    case $PROJECT in
        infinity)  MAINT_EXPORTS="export INFINITY_MAINTAINER=\"$MAINTAINER_NAME\"" ;;
        mist)      MAINT_EXPORTS="export MISTOS_MAINTAINER=\"$MAINTAINER_NAME\"" ;;
        evolution) patch_evolution_maintainer ;;
    esac
    patch_maintainer
    [ -n "$MAINT_EXPORTS" ] && success "Maintainer '$MAINTAINER_NAME' akan dikirim ke build ($PROJECT)."
}

sync_source() {
    # Kembalikan manifest ke aslinya supaya repo init tidak bentrok dengan editan sebelumnya
    if [ -d .repo/manifests ]; then
        git -C .repo/manifests checkout -q -- . || return 1
    fi

    print_header "repo init: $PROJECT"
    repo init "${INIT_ARGS[@]}" || return 1

    print_header "Local manifest: $MANIFEST_BRANCH"
    if [ -d .repo/local_manifests/.git ]; then
        git -C .repo/local_manifests pull --ff-only || return 1
    else
        git clone "$MANIFEST_URL" -b "$MANIFEST_BRANCH" .repo/local_manifests || return 1
    fi

    trim_manifest || return 1

    print_header "repo sync"
    local try
    for try in 1 2 3; do
        repo sync -c --no-clone-bundle --no-tags --optimized-fetch --prune --force-sync -j"$SYNC_JOBS" && break
        [ "$try" -eq 3 ] && return 1
        warn "Sync gagal (percobaan $try/3). Coba lagi dalam 60 detik..."
        sleep 60
    done

    local board
    for board in $UNUSED_BOARDS; do
        rm -rf "hardware/qcom-caf/$board"
    done
    patch_device_gms
    { [ "$PROJECT" = "infinity" ] || [ "$PROJECT" = "evolution" ]; } && patch_gpt_utils
    { [ "$PROJECT" = "infinity" ] || [ "$PROJECT" = "evolution" ]; } && patch_typec_genfs
    patch_telephony_wrapper
    patch_miuicamera
    success "Sync dan cleanup selesai."
}

run_build() {
    if [ ! -f build/envsetup.sh ]; then
        error "Source belum lengkap. Jalankan sync dulu (menu 1-5)."
        return 1
    fi
    patch_device_gms
    { [ "$PROJECT" = "infinity" ] || [ "$PROJECT" = "evolution" ]; } && patch_gpt_utils
    { [ "$PROJECT" = "infinity" ] || [ "$PROJECT" = "evolution" ]; } && patch_typec_genfs
    [ "$PROJECT" = "evolution" ] && patch_sdk_version
    patch_telephony_wrapper
    patch_miuicamera
    patch_protobuf_dup
    [ "$PROJECT" = "mist" ] && patch_contacts_tokenizer
    apply_maintainer
    local log="build-$(date +%Y%m%d-%H%M%S).log"
    local last=""
    [ -f .gapps_variant ] && last=$(cat .gapps_variant)
    if [ -n "$last" ] && [ "$last" != "$GAPPS" ]; then
        warn "Varian sebelumnya '$last', sekarang '$GAPPS'. Disarankan clean: rm -rf out/target/product/tapas/system*"
    fi
    echo "$GAPPS" > .gapps_variant
    print_header "Build: $PROJECT [$GAPPS] (log: $log)"
    local pre=""
    [ -n "$GAPPS_EXPORTS" ] && pre+="$GAPPS_EXPORTS && "
    [ -n "$MAINT_EXPORTS" ] && pre+="$MAINT_EXPORTS && "
    ( . build/envsetup.sh && eval "${pre}${BUILD_CMD}" ) 2>&1 | tee "$log"
    local status=${PIPESTATUS[0]}
    if [ "$status" -eq 0 ]; then
        success "Build $PROJECT berhasil. Hasil di out/target/product/tapas/"
    else
        error "Build $PROJECT gagal (kode $status). Cek $log atau out/error.log"
    fi
    return "$status"
}

check_tools
setup_ssh
setup_git
sleep 2

while true; do
    clear
    print_header "Android ROM Build Menu"
    echo -e "  ${BOLD}1.${NC} Axion"
    echo -e "  ${BOLD}2.${NC} Lunaris"
    echo -e "  ${BOLD}3.${NC} Evolution"
    echo -e "  ${BOLD}4.${NC} Infinity"
    echo -e "  ${BOLD}5.${NC} Mist"
    echo -e "  ${BOLD}6.${NC} Build ulang saja (tanpa sync)"
    echo -e "  ${BOLD}7.${NC} ${RED}Keluar${NC}"
    echo ""
    read -r -p "Pilihan [1-7]: " CHOICE || exit 0

    SKIP_SYNC=false
    case $CHOICE in
        [1-5]) set_project_env "$CHOICE" ;;
        6)
            echo -e "\n  1. Axion\n  2. Lunaris\n  3. Evolution\n  4. Infinity\n  5. Mist"
            read -r -p "Pilihan [1-5]: " RESTART_CHOICE
            set_project_env "$RESTART_CHOICE" || { error "Pilihan tidak valid."; sleep 2; continue; }
            SKIP_SYNC=true
            ;;
        7) success "Keluar."; exit 0 ;;
        *) error "Pilihan tidak valid."; sleep 2; continue ;;
    esac

    select_gapps || { error "Pilihan GApps tidak valid."; sleep 2; continue; }

    DIR="$WORKDIR/$PROJECT"
    if [ "$SKIP_SYNC" = true ] && [ ! -d "$DIR" ]; then
        error "Folder $DIR belum ada."
        sleep 3
        continue
    fi
    mkdir -p "$DIR" && cd "$DIR" || exit 1

    if [ "$SKIP_SYNC" = true ] || sync_source; then
        run_build
    else
        error "Sync gagal, build dibatalkan."
    fi

    pause
    cd "$WORKDIR" || exit 1
done
