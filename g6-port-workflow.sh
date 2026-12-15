#!/usr/bin/env bash
set -euo pipefail

REPO_URL="https://github.com/joshcayo/iOS-h873.git"
DEFAULT_XNU_DIR="./xnu"
DEFAULT_PATCH_GLOB="../patches/01[0-1][0-8]-sweet-g6-*.patch"
DEFAULT_SHIM_DIR="./shim"

pause_step() {
  echo ""
  read -r -p "Press Enter to continue (or Ctrl+C to abort)..." _
}

check_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "[!] Missing required command: $1"
    return 1
  fi
}

step_push_repo() {
  echo "=== [1] Push Local Repository to GitHub ==="
  check_cmd git || return 1

  if [ ! -d .git ]; then
    read -r -p "No .git directory here. Initialize a new git repo? [y/N]: " init_ans
    [[ "${init_ans,,}" == "y" ]] || return 0
    git init
    git branch -M main || true
  fi

  read -r -p "Remote URL [${REPO_URL}]: " remote_url
  remote_url="${remote_url:-$REPO_URL}"

  if git remote get-url origin >/dev/null 2>&1; then
    git remote set-url origin "$remote_url"
  else
    git remote add origin "$remote_url"
  fi

  git status -s
  read -r -p "Commit message [Add LG G6 (H873) XNU patches 0100-0118 and build workflow]: " commit_msg
  commit_msg="${commit_msg:-Add LG G6 (H873) XNU patches 0100-0118 and build workflow}"

  git add -A
  if git diff --cached --quiet; then
    echo "[i] No staged changes to commit."
  else
    git commit -m "$commit_msg"
  fi

  read -r -p "Branch name to push [main]: " branch_name
  branch_name="${branch_name:-main}"

  git push -u origin "$branch_name" --force
  echo "[OK] Pushed to ${remote_url} (${branch_name})."
}

step_apply_patches() {
  echo "=== [2] Apply G6 Patches (0100-0118) to XNU ==="
  check_cmd git || return 1

  read -r -p "Path to XNU source directory [${DEFAULT_XNU_DIR}]: " xnu_dir
  xnu_dir="${xnu_dir:-$DEFAULT_XNU_DIR}"

  read -r -p "Patch glob pattern relative to XNU dir [${DEFAULT_PATCH_GLOB}]: " patch_glob
  patch_glob="${patch_glob:-$DEFAULT_PATCH_GLOB}"

  if [ ! -d "$xnu_dir" ]; then
    echo "[!] Directory not found: $xnu_dir"
    return 1
  fi

  (
    cd "$xnu_dir"
    shopt -s nullglob
    patches=( $patch_glob )
    if [ "${#patches[@]}" -eq 0 ]; then
      echo "[!] No patches matched: $patch_glob"
      exit 1
    fi

    echo "Found ${#patches[@]} patch(es):"
    printf '  - %s\n' "${patches[@]}"
    read -r -p "Dry-run check and apply these patches? [y/N]: " ans
    [[ "${ans,,}" == "y" ]] || exit 0

    for p in "${patches[@]}"; do
      echo "Checking $p..."
      git apply --check "$p"
      git apply "$p"
      echo "Applied $p"
    done
  )
  echo "[OK] Patch step finished."
}

step_pull_blobs() {
  echo "=== [3] Pull Firmware Blobs from Device via ADB ==="
  check_cmd adb || return 1

  read -r -p "Output directory for firmware blobs [./blobs]: " blob_dir
  blob_dir="${blob_dir:-./blobs}"
  mkdir -p "$blob_dir"

  adb wait-for-device
  adb shell "id" >/dev/null 2>&1 || true

  blobs=(
    "/vendor/firmware/a530_pm4.fw"
    "/vendor/firmware/a530_pfp.fw"
    "/vendor/firmware/a530_zap.fw"
    "/vendor/firmware/WCNSS_qcom_cfg.ini"
    "/vendor/firmware/wlan_mac.bin"
  )

  for remote_path in "${blobs[@]}"; do
    echo "Pulling $remote_path -> $blob_dir/"
    adb pull "$remote_path" "$blob_dir/" || echo "[!] Failed to pull $remote_path (check path/permissions)"
  done

  read -r -p "Pull any extra remote paths (space-separated, or Enter to skip): " extra_paths
  for remote_path in $extra_paths; do
    echo "Pulling $remote_path -> $blob_dir/"
    adb pull "$remote_path" "$blob_dir/" || echo "[!] Failed to pull $remote_path"
  done

  echo "[OK] Blob pull complete in $blob_dir."
}

step_build_payload() {
  echo "=== [4] Generate ADT (g6.adt) and Payload (payload.bin) ==="
  check_cmd python3 || return 1

  read -r -p "Path to tools/mkadt.py [./tools/mkadt.py]: " mkadt
  mkadt="${mkadt:-./tools/mkadt.py}"

  read -r -p "Path to tools/mkpayload.py [./tools/mkpayload.py]: " mkpayload
  mkpayload="${mkpayload:-./tools/mkpayload.py}"

  read -r -p "Output ADT path [./g6.adt]: " adt_out
  adt_out="${adt_out:-./g6.adt}"

  read -r -p "Kernel path [./out-g6/mach_kernel]: " kernel_path
  kernel_path="${kernel_path:-./out-g6/mach_kernel}"

  read -r -p "Ramdisk image path [./g6-ramdisk.img]: " ramdisk_path
  ramdisk_path="${ramdisk_path:-./g6-ramdisk.img}"

  read -r -p "Blob directory [./blobs]: " blob_dir
  blob_dir="${blob_dir:-./blobs}"

  read -r -p "Boot cmdline [rd=md0 debug=0x144 -v display=g6_panel root=ufs0 touch=rmi4]: " cmdline
  cmdline="${cmdline:-rd=md0 debug=0x144 -v display=g6_panel root=ufs0 touch=rmi4}"

  read -r -p "Output payload path [./payload.bin]: " payload_out
  payload_out="${payload_out:-./payload.bin}"

  python3 "$mkadt" ADT --g6 > "$adt_out"
  echo "[OK] Generated $adt_out"

  blob_args=()
  for f in "$blob_dir/a530_pm4.fw" "$blob_dir/a530_pfp.fw" "$blob_dir/a530_zap.fw"; do
    if [ -f "$f" ]; then
      blob_args+=(--blob "$f")
    else
      echo "[!] Missing blob file: $f"
    fi
  done

  python3 "$mkpayload" \
    --kernel "$kernel_path" \
    --adt "$adt_out" \
    --ramdisk "$ramdisk_path" \
    "${blob_args[@]}" \
    --cmdline "$cmdline" \
    > "$payload_out"

  echo "[OK] Generated $payload_out"
}

step_build_shim() {
  echo "=== [5] Build Shim and Boot Image (g6-boot.img) ==="
  read -r -p "Path to shim directory [${DEFAULT_SHIM_DIR}]: " shim_dir
  shim_dir="${shim_dir:-$DEFAULT_SHIM_DIR}"

  read -r -p "Path to stock_boot.img: " stock_boot
  read -r -p "Path to payload.bin [./payload.bin]: " payload_bin
  payload_bin="${payload_bin:-./payload.bin}"

  if [ ! -d "$shim_dir" ]; then
    echo "[!] Shim directory not found: $shim_dir"
    return 1
  fi
  if [ ! -f "$stock_boot" ]; then
    echo "[!] Stock boot image not found: $stock_boot"
    return 1
  fi
  if [ ! -f "$payload_bin" ]; then
    echo "[!] Payload file not found: $payload_bin"
    return 1
  fi

  # Resolve payload path relative to shim_dir if needed
  payload_abs="$(realpath "$payload_bin")"
  stock_abs="$(realpath "$stock_boot")"

  (
    cd "$shim_dir"
    ./build-g6.sh "$stock_abs" "$payload_abs"
  )
  echo "[OK] Shim build finished (expected output: ${shim_dir}/out/g6-boot.img)."
}

step_flash_twrp() {
  echo "=== [6] Flash via TWRP (ADB Shell dd) ==="
  echo "WARNING: Flashing raw block devices can overwrite boot or userdata partitions."
  check_cmd adb || return 1

  read -r -p "Path to g6-boot.img [./shim/out/g6-boot.img]: " boot_img
  boot_img="${boot_img:-./shim/out/g6-boot.img}"

  read -r -p "Flash g6-userdata.img too? [y/N]: " flash_ud
  ud_img=""
  if [[ "${flash_ud,,}" == "y" ]]; then
    read -r -p "Path to g6-userdata.img [./g6-userdata.img]: " ud_img
    ud_img="${ud_img:-./g6-userdata.img}"
  fi

  echo ""
  echo "Commands that will run in TWRP:"
  echo "  adb push \"$boot_img\" /tmp/g6-boot.img"
  echo "  adb shell \"dd if=/tmp/g6-boot.img of=/dev/block/bootdevice/by-name/boot\""
  if [ -n "$ud_img" ]; then
    echo "  adb push \"$ud_img\" /tmp/g6-userdata.img"
    echo "  adb shell \"dd if=/tmp/g6-userdata.img of=/dev/block/bootdevice/by-name/userdata\""
  fi
  echo ""

  read -r -p "Type FLASH to execute these dd commands: " confirm
  if [ "$confirm" != "FLASH" ]; then
    echo "[i] Flashing cancelled."
    return 0
  fi

  adb wait-for-device
  adb push "$boot_img" /tmp/g6-boot.img
  adb shell "dd if=/tmp/g6-boot.img of=/dev/block/bootdevice/by-name/boot"

  if [ -n "$ud_img" ]; then
    adb push "$ud_img" /tmp/g6-userdata.img
    adb shell "dd if=/tmp/g6-userdata.img of=/dev/block/bootdevice/by-name/userdata"
  fi

  echo "[OK] Flash commands completed."
}

while true; do
  echo ""
  echo "=========================================="
  echo " LG G6 (H873) XNU Port Interactive Runner "
  echo "=========================================="
  echo "  1) Push repo to https://github.com/joshcayo/iOS-h873"
  echo "  2) Apply patches 0100-0118 to XNU"
  echo "  3) Pull firmware blobs via ADB"
  echo "  4) Build g6.adt and payload.bin"
  echo "  5) Build shim + g6-boot.img"
  echo "  6) Flash boot (and optional userdata) via TWRP"
  echo "  7) Run all steps (1 -> 6) interactively"
  echo "  0) Exit"
  echo "=========================================="
  read -r -p "Select an option: " choice

  case "$choice" in
    1) step_push_repo ;;
    2) step_apply_patches ;;
    3) step_pull_blobs ;;
    4) step_build_payload ;;
    5) step_build_shim ;;
    6) step_flash_twrp ;;
    7)
      step_push_repo && pause_step
      step_apply_patches && pause_step
      step_pull_blobs && pause_step
      step_build_payload && pause_step
      step_build_shim && pause_step
      step_flash_twrp
      ;;
    0) echo "Exiting."; exit 0 ;;
    *) echo "[!] Invalid choice: $choice" ;;
  esac
done
