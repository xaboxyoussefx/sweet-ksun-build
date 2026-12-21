#!/bin/bash
# Build sweet test kernel: tbyool MIUI-buildout + KSUN legacy-susfs-v2 (SuSFS mandatory)
# Balanced battery/smoothness, dual spoofed-manager support, thermals untouched.
# Image-only AnyKernel3 ZIP (existing ramdisk + dtbo preserved).
set -euo pipefail

# On failure, push tail of build.log to logs branch for diagnosis (workflow masks exit via tee).
trap "rc=\$?; if [ \$rc -ne 0 ]; then cd \"$GITHUB_WORKSPACE\" 2>/dev/null || true; { grep -inE \"error:|undefined symbol|fatal error\" build.log | head -50; echo ---TAIL---; tail -n 500 build.log; } > /tmp/last-failure.txt 2>/dev/null || true; git config user.email actions@github.com; git config user.name github-actions; git checkout -B logs 2>/dev/null || true; cp /tmp/last-failure.txt last-failure.txt 2>/dev/null || true; git add last-failure.txt; git commit -m \"build failure log\" || true; git push -f origin logs || true; fi; exit \$rc" EXIT

KERNEL_REPO="${KERNEL_REPO:-https://github.com/tbyool/android_kernel_xiaomi_sm6150.git}"
KERNEL_BRANCH="${KERNEL_BRANCH:-MIUI-buildout}"
KSUN_REPO="${KSUN_REPO:-https://github.com/sidex15/KernelSU-Next.git}"
KSUN_BRANCH="${KSUN_BRANCH:-legacy-susfs-v2}"
# New spoofed manager (33767). Cert size/hash default in KSUN Kbuild:
#   KSU_NEXT_MANAGER_SIZE=0x3e6
#   KSU_NEXT_MANAGER_HASH=79e590113c4c4c0c222978e413a5faa801666957b1212a328e46c00c69821bf7
# Secondary package oniofa.tzhdoe.nvlsiv is added by patches/apply-dual-manager.py.
export KSU_MANAGER_PACKAGE="vwreuv.ahbwas.myfkqz"
export ARCH=arm64
export KBUILD_BUILD_USER="aboanas"
export KBUILD_BUILD_HOST="github-actions"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/.."
WORK="$ROOT/work"
mkdir -p "$WORK" "$PWD/out-zip"
OUTZIP="$PWD/out-zip"
cd "$WORK"

echo "== Clone kernel ($KERNEL_BRANCH) =="
[ -d kernel ] || git clone --depth 1 --branch "$KERNEL_BRANCH" "$KERNEL_REPO" kernel
cd kernel
git log -1 --format='kernel HEAD %H %cs %s'
# fs/nomount Kconfig comes from the NoMount submodule; init only that one
# (KernelSU submodule is replaced below).
[ -d NoMount ] && git submodule update --init --depth 1 NoMount || echo 'no NoMount submodule in MIUI tree (ok)'
head -5 Makefile

echo "== Replace BakaSU submodule with KSUN legacy driver =="
# Remove whatever drivers/kernelsu points to, if anything.
if [ -L drivers/kernelsu ] || [ -e drivers/kernelsu ]; then
  git submodule deinit -f drivers/kernelsu 2>/dev/null || true
  rm -rf drivers/kernelsu .git/modules/drivers/kernelsu 2>/dev/null || true
fi
[ -d KernelSU-Next ] || git clone --branch "$KSUN_BRANCH" "$KSUN_REPO" KernelSU-Next
git -C KernelSU-Next log -1 --format='ksun HEAD %H %cs %s'
ln -s ../KernelSU-Next/kernel drivers/kernelsu
grep -q 'kernelsu' drivers/Makefile || echo 'obj-$(CONFIG_KSU) += kernelsu/' >> drivers/Makefile
grep -q 'drivers/kernelsu/Kconfig' drivers/Kconfig || \
  sed -i '/endmenu/i source "drivers/kernelsu/Kconfig"' drivers/Kconfig

# 4.14 compat: tracepoint priority registration API does not exist yet.
sed -i -E 's/register_trace_prio_sys_enter\(([^,]+), NULL, [^)]+\)/register_trace_sys_enter(\1, NULL)/; s/register_trace_prio_sys_exit\(([^,]+), NULL, [^)]+\)/register_trace_sys_exit(\1, NULL)/' \
  KernelSU-Next/kernel/hook/hook_manager.c
grep -n 'register_trace.*sys_' KernelSU-Next/kernel/hook/hook_manager.c || true

# Tree backport lacks do_bpf_send_signal() (only its irq_work init, under
# CONFIG_MODULES); add the missing handler.
python3 - <<'PYEOF'
import pathlib
f = pathlib.Path("kernel/trace/bpf_trace.c")
t = f.read_text()
if "static void do_bpf_send_signal" not in t:
    handler = """
static void do_bpf_send_signal(struct irq_work *entry)
{
	struct send_signal_irq_work *work =
		container_of(entry, struct send_signal_irq_work, irq_work);

	group_send_sig_info(work->sig, SEND_SIG_PRIV, work->task, work->type);
}

"""
    t = t.replace("static int __init send_signal_irq_work_init(void)",
                  handler + "static int __init send_signal_irq_work_init(void)", 1)
    f.write_text(t)
    print("do_bpf_send_signal handler added")
PYEOF

# Tree carries BakaSU manual-hook call sites; provide the missing symbols
# (static keys + no-op handlers) so linking succeeds in kprobes mode.
cat >> KernelSU-Next/kernel/extras.c <<'EOF'

#include <linux/jump_label.h>
DEFINE_STATIC_KEY_FALSE(ksu_is_init_rc_hook_enabled);
DEFINE_STATIC_KEY_FALSE(ksu_is_input_hook_enabled);
void ksu_handle_vfs_fstat(int fd, loff_t *kstat_size_ptr) { }
int ksu_handle_post_execveat_sucompat(int *fd, struct filename **filename_ptr,
				      void *argv, void *envp, int *flags,
				      int *retval)
{
	return 0;
}
EOF

echo "== Apply dual spoofed-manager patch =="

# MIUI tree SuSFS is v1.5.12; legacy-susfs-v2 driver needs SuSFS v2 API.
# Port SuSFS v2.4.0 core files from staging-buildout; SuSFS is mandatory.
echo "== Port SuSFS v2.4.0 core into MIUI tree =="
for f in fs/susfs.c include/linux/susfs.h include/linux/susfs_def.h; do
  curl -fsSL "https://raw.githubusercontent.com/tbyool/android_kernel_xiaomi_sm6150/staging-buildout/$f" -o "$f"
done
grep -m1 'SUSFS_VERSION' include/linux/susfs.h
grep -q 'v2.4.0' include/linux/susfs.h || { echo "ERROR: SuSFS v2.4.0 port failed"; exit 1; }




# MIUI tree has new kernel_read signature
sed -i '1i #define SUSFS_KERNEL_READ_NEW' fs/susfs.c

# Compat defines for MIUI hook files using SuSFS v1 names, mapped to v2 flags
cat >> include/linux/susfs_def.h <<'EOF2'
#ifndef BIT_SUS_PATH
#define BIT_SUS_PATH (1UL << AS_FLAGS_SUS_PATH)
#define BIT_SUS_MOUNT (1UL << AS_FLAGS_SUS_MOUNT)
#define BIT_SUS_KSTAT (1UL << AS_FLAGS_SUS_KSTAT)
#define BIT_OPEN_REDIRECT (1UL << AS_FLAGS_OPEN_REDIRECT)
#define BIT_SUS_MAPS (1UL << AS_FLAGS_SUS_MAP)
#define ND_STATE_LAST_SDCARD_SUS_PATH 128
#define DEFAULT_SUS_MNT_ID DEFAULT_KSU_MNT_ID
#define DEFAULT_SUS_MNT_GROUP_ID DEFAULT_KSU_MNT_GROUP_ID
#define DEFAULT_SUS_MNT_ID_FOR_KSU_PROC_UNSHARE 1000000
static inline bool susfs_is_current_non_root_user_app_proc(void) { return susfs_is_current_proc_umounted_app(); }
#endif
EOF2


# MIUI avc.c defines bool susfs_is_avc_log_spoofing_enabled; SuSFS v2 uses static key
python3 - <<'PYEOF3'
import pathlib
f=pathlib.Path("security/selinux/avc.c"); s=f.read_text()
s=s.replace("bool susfs_is_avc_log_spoofing_enabled = false;",
"extern struct static_key_false susfs_is_avc_log_spoofing_enabled;")
s=s.replace("susfs_is_avc_log_spoofing_enabled))",
"static_branch_unlikely(&susfs_is_avc_log_spoofing_enabled)))")
f.write_text(s); print("avc.c adapted")
PYEOF3


# Compat symbols: MIUI hooks (SuSFS v1 names) + SuSFS v2 needs
cat >> fs/statfs.c <<'EOF4'
int statfs_by_dentry_wrapper(struct dentry *dentry, struct kstatfs *buf) { return statfs_by_dentry(dentry, buf); }
int calculate_f_flags_wrapper(struct vfsmount *mnt) { return calculate_f_flags(mnt); }
EOF4
cat >> fs/susfs.c <<'EOF5'
u32 susfs_kernel_sid;
bool susfs_is_base_dentry_android_data_dir(struct dentry *dentry) { return false; }
bool susfs_is_base_dentry_sdcard_dir(struct dentry *dentry) { return false; }
bool susfs_is_sus_android_data_d_name_found(unsigned long ino) { return false; }
bool susfs_is_sus_sdcard_d_name_found(unsigned long ino) { return false; }
struct filename *susfs_get_redirected_path(unsigned long ino) { return ERR_PTR(-ENOENT); }
void susfs_sus_ino_for_show_map_vma(unsigned long ino, dev_t *out_dev, unsigned long *out_ino) { }
EOF5
cat >> KernelSU-Next/kernel/extras.c <<'EOF6'
void ksu_handle_vfs_read(struct file *file, char __user *buf, size_t count, loff_t *pos) { }
EOF6


cat >> fs/namespace.c <<'EOF7'
int susfs_get_non_sus_mnt_id_from_mnt(struct mount *orig_mnt) { return orig_mnt->mnt_id; }
struct vfsmount *susfs_get_non_sus_vfsmnt_from_vfsmnt(struct vfsmount *vfsmnt) { mntget(vfsmnt); return vfsmnt; }
EOF7
cat >> KernelSU-Next/kernel/extras.c <<'EOF8'
bool susfs_starts_with(const char *str, const char *prefix) { while (*prefix) { if (*str++ != *prefix++) return false; } return true; }
EOF8

# Adapt MIUI fs/stat.c sus_kstat hook to SuSFS v2 API
python3 - <<'PYEOF2'
import pathlib, re
f=pathlib.Path("fs/stat.c"); s=f.read_text()
s=s.replace("extern void susfs_sus_ino_for_generic_fillattr(unsigned long ino, struct kstat *stat);",
"extern bool susfs_is_inode_sus_kstat(struct inode *inode, bool *out_is_fuse);\nextern void susfs_sus_kstat_spoof_generic_fillattr(struct inode *inode, struct kstat *stat, u32 result_mask);")
s=re.sub(r"\tif \(likely\(susfs_is_current_non_root_user_app_proc\(\)\).*?\n\t\}\n#endif",
"\tif (susfs_is_current_app_uid()) { bool is_fuse=false; if (susfs_is_inode_sus_kstat(inode,&is_fuse)) susfs_sus_kstat_spoof_generic_fillattr(inode, stat, is_fuse ? STATX_SUS_KSTAT_FUSE : STATX_SUS_KSTAT); }\n#endif",s,flags=re.S)
if '#include <linux/susfs_def.h>' not in s:
    s=s.replace('#include <linux/fs.h>','#include <linux/fs.h>\n#ifdef CONFIG_KSU_SUSFS\n#include <linux/susfs_def.h>\n#endif',1)
f.write_text(s); print("stat.c adapted")
PYEOF2

python3 "$ROOT/patches/apply-dual-manager.py" KernelSU-Next/kernel/manager/throne_tracker.c
grep -n 'vwreuv.ahbwas.myfkqz\|oniofa.tzhdoe.nvlsiv\|KSU_MANAGER_PACKAGE' \
  KernelSU-Next/kernel/manager/throne_tracker.c || true

echo "== Toolchain: crDroid clang r547379 + Eva GCC (same as tree compile.sh) =="
[ -d clang ] || git clone --depth 1 -b 15.0 \
  https://gitlab.com/crdroidandroid/android_prebuilts_clang_host_linux-x86_clang-r547379.git clang
if [ ! -d gcc64 ] || [ ! -d gcc32 ]; then
  ASSET_URLS=$(curl -s "https://api.github.com/repos/mvaisakh/gcc-build/releases/latest" \
    | grep browser_download_url | cut -d '"' -f 4 | grep -E 'eva-gcc-arm.*\.xz')
  for url in $ASSET_URLS; do wget -q --content-disposition -L "$url"; done
  for f in eva-gcc-arm*.xz; do
    if [[ "$f" == *arm64* ]]; then tar -xf "$f" && mv gcc-arm64 gcc64;
    else tar -xf "$f" && mv gcc-arm gcc32; fi
    rm -f "$f"
  done
fi
export PATH="$PWD/clang/bin:$PWD/gcc64/bin:$PWD/gcc32/bin:/usr/bin:$PATH"
clang --version | head -1

echo "== Config: sweet_defconfig + balanced fragment =="
make O=out ARCH=arm64 sweet_defconfig
cp out/.config "$OUTZIP/base.config"
if [ -f arch/arm64/configs/vendor/ksun.config ]; then
  ARCH=arm64 scripts/kconfig/merge_config.sh -m -O out out/.config arch/arm64/configs/vendor/ksun.config
fi
ARCH=arm64 scripts/kconfig/merge_config.sh -m -O out out/.config "$ROOT/config/balanced.config"
# Syscall-table hook needs >=4.17 and manual-hook integration is absent in
# this tree; use tracepoint+kretprobe hook (KPROBES needs DEBUG_KERNEL).
scripts/config --file out/.config \
  --enable DEBUG_KERNEL --enable MODULES --enable KPROBES --enable BPF_SYSCALL --disable BPF_KPROBE_OVERRIDE --enable BPF_EVENTS --enable KPROBE_EVENTS --enable UPROBE_EVENTS --enable KRETPROBES \
  --enable KSU_KPROBES_HOOK \
  --disable KSU_MANUAL_HOOK --disable KSU_SYSCALL_TABLE_HOOK
# Align with working SUperRyzeNS config (bootloop fix): no forced module
# signatures (vendor modules rejected), larger log buffer, dev cmdline,
# static usermodehelper path, KPTI on.
scripts/config --file out/.config \
  --disable MODULE_SIG_FORCE --disable MODULE_SIG_ALL --disable MODULE_SIG \
  --set-val LOG_BUF_SHIFT 21 \
  --set-str CMDLINE "ramoops_memreserve=4M" \
  --set-str STATIC_USERMODEHELPER_PATH "/system/bin/micd" \
  --enable UNMAP_KERNEL_AT_EL0 --enable DYNAMIC_DEBUG \
  --disable PAGE_OWNER --disable DEBUG_FS
make O=out ARCH=arm64 olddefconfig
grep -E '^CONFIG_(KSU_MANUAL_HOOK|KSU_KPROBES_HOOK|KSU_SYSCALL_TABLE_HOOK)=' out/.config || true
if grep -q '^CONFIG_KSU_SYSCALL_TABLE_HOOK=y' out/.config; then
  echo "ERROR: syscall-table hook still selected (needs >=4.17)"; exit 1
fi
grep -q '^CONFIG_KSU=y' out/.config || { echo "ERROR: CONFIG_KSU not enabled"; exit 1; }
grep -q '^CONFIG_KSU_SUSFS=y' out/.config || { echo "ERROR: SuSFS mandatory but CONFIG_KSU_SUSFS not enabled"; exit 1; }
echo "SuSFS: enabled in config"
grep -m1 'SUSFS_VERSION' include/linux/susfs.h || true
diff -u "$OUTZIP/base.config" out/.config > "$OUTZIP/config.diff" || true
grep -E '^CONFIG_(KSU|SUSFS|KSU_SUSFS|PREEMPT=|HZ=|CPU_FREQ_DEFAULT|ZRAM|ANDROID_SIMPLE_LMK|WQ_POWER)' out/.config || true

echo "== Thermal untouched check (must be empty) =="
git diff --stat -- '*thermal*' 'arch/arm64/boot/dts/*' > "$OUTZIP/thermal.diff" || true
if [ -s "$OUTZIP/thermal.diff" ]; then
  echo "ERROR: thermal/dt files modified:"; cat "$OUTZIP/thermal.diff"; exit 1
fi
echo "thermal/dt: untouched vs base"

echo "== Build =="
make -j"$(nproc)" O=out ARCH=arm64 LLVM=1 LLVM_IAS=1 \
  CROSS_COMPILE="$PWD/gcc64/bin/aarch64-elf-" \
  CROSS_COMPILE_COMPAT="$PWD/gcc32/bin/arm-eabi-"

ls -lh out/arch/arm64/boot/
IMAGE=""
for c in Image.gz Image; do
  [ -f "out/arch/arm64/boot/$c" ] && IMAGE="$c" && break
done
[ -n "$IMAGE" ] || { echo "ERROR: no Image produced"; exit 1; }

echo "== Verify built kernel =="
{
  echo "image: $IMAGE"
  strings "out/arch/arm64/boot/Image" 2>/dev/null | grep -m1 'Linux version' || true
  echo "-- manager packages embedded --"
  strings "out/arch/arm64/boot/Image" | grep -E 'vwreuv\.ahbwas\.myfkqz|oniofa\.tzhdoe\.nvlsiv' || \
    echo "WARNING: manager package strings not found in Image"
  echo "-- IKCONFIG --"
  if [ -x scripts/extract-ikconfig ]; then
    scripts/extract-ikconfig "out/arch/arm64/boot/Image" > "$OUTZIP/ikconfig.txt" || true
    grep -E '^CONFIG_(KSU|SUSFS)' "$OUTZIP/ikconfig.txt" || true
  fi
} | tee "$OUTZIP/verify.txt"

echo "== Package AnyKernel3 (Image-only, ramdisk + dtbo preserved) =="
cd "$WORK"
[ -d AnyKernel3 ] || git clone --depth 1 https://github.com/osm0sis/AnyKernel3.git
cd AnyKernel3
git checkout -- . 2>/dev/null || true
rm -f Image Image.gz dtbo.img
cp "$WORK/kernel/out/arch/arm64/boot/$IMAGE" "./$IMAGE"
# dtb + dtbo from MIUI tree build output (mandatory, like SUperRyzeNS zip)
for f in dtb.img dtbo.img; do
  [ -f "$WORK/kernel/out/arch/arm64/boot/$f" ] || { echo "ERROR: $f not built"; exit 1; }
  cp "$WORK/kernel/out/arch/arm64/boot/$f" "./$f"
done
cp dtb.img dtb
ls -lh Image* dtb.img dtbo.img
rm -rf .github README.md modules ramdisk patch dtb
cat > banner <<'BANNEREOF'
======================================================
                     XneverXOS
======================================================
              Sweet MIUI KSUN + SuSFS
              ==========================
                  kernel by XneverXOS
======================================================
processing...

BANNEREOF
cat > anykernel.sh <<'AK3EOF'
### AnyKernel3 Ramdisk Mod Script
## osm0sis @ xda-developers

### AnyKernel setup
# global properties
properties() { '
kernel.string=XneverXOS
do.devicecheck=1
do.modules=0
do.systemless=1
do.cleanup=1
do.cleanuponabort=0
device.name1=sweet
device.name2=sweetin
device.name3=
device.name4=
device.name5=
supported.versions=11 - 17
supported.patchlevels=
supported.vendorpatchlevels=
'; } # end properties

### AnyKernel install
## boot files attributes
boot_attributes() {
set_perm_recursive 0 0 755 644 $RAMDISK/*;
set_perm_recursive 0 0 750 750 $RAMDISK/init* $RAMDISK/sbin;
} # end attributes

# boot shell variables
BLOCK=/dev/block/bootdevice/by-name/boot;
IS_SLOT_DEVICE=0;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=auto;

# import functions/variables and setup patching - see for reference (DO NOT REMOVE)
. tools/ak3-core.sh;

ui_print " ";
ui_print "Sweet MIUI KSUN legacy SuSFS balanced TEST by Basma";
ui_print "Checking device...";
ui_print "$(getprop ro.product.device)";
ui_print "Checking Android version...";
ANDROID_VER=$(getprop ro.build.version.release);
ui_print "$ANDROID_VER";
if [ "$ANDROID_VER" != "16" ]; then
  abort "Unsupported Android version: $ANDROID_VER (need 16). Aborting...";
fi;

# boot install
# Replace kernel + dtb, flash dtbo partition, preserve existing ramdisk.
dump_boot;
write_boot;
## end boot install
AK3EOF
grep -E '^(kernel.string|do.devicecheck|device.name|supported.versions|BLOCK|IS_SLOT)' anykernel.sh
grep -q 'BLOCK=/dev/block/bootdevice/by-name/boot' anykernel.sh || { echo "ERROR: AK3 boot path wrong"; exit 1; }
grep -q 'ExampleKernel\|omap_hsmmc' anykernel.sh && { echo "ERROR: AK3 template leftovers"; exit 1; } || true
ZIPNAME="XneverXOS-sweet-miui-ksun-susfs-$(date +%Y%m%d).zip"
zip -r9 "$OUTZIP/$ZIPNAME" . -x '.git/*' > /dev/null
cd "$OUTZIP"
sha256sum "$ZIPNAME" | tee "$ZIPNAME.sha256"
unzip -l "$ZIPNAME"
echo "DONE: $ZIPNAME"
echo "NOTE: local/CI build success is not proof it boots on the HyperOS port. Backup boot+dtbo before flashing."
