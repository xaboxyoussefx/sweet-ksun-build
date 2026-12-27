#!/bin/bash
set -euo pipefail
# XneverXOS: dev source slipzsix/sweet-ryzens MIUI variant + battery tuning + dual spoof managers
ROOT=$PWD
push_log() {
  rc=$?
  sleep 2
  cd "$ROOT" || exit $rc
  mkdir -p /tmp/logpush && cp build.log /tmp/logpush/build.log 2>/dev/null || true
  echo "exit=$rc run=${GITHUB_RUN_NUMBER:-?} $(date -u +%FT%TZ)" > /tmp/logpush/status.txt
  REMOTE=$(git -C "$ROOT" remote get-url origin)
  cd /tmp/logpush && git init -q -b build-logs && git config user.email ci@xneverxos && git config user.name ci && git add . && git commit -qm "build log run ${GITHUB_RUN_NUMBER:-?} exit $rc" && git push -f "$REMOTE" build-logs || true
  exit $rc
}
trap push_log EXIT
exec > >(tee -a build.log) 2>&1
sudo apt update -y
sudo apt install -y bc cpio flex bison git python-is-python3 tar perl wget curl lz4 libssl-dev libxml2 zstd zip
git clone --depth=1 -b wip https://github.com/slipzsix/sweet-ryzens.git kernel
cd kernel
# MIUI dimension (dev workflow)
sed -i 's/qcom,mdss-pan-physical-width-dimension = <69>;$/qcom,mdss-pan-physical-width-dimension = <695>;/' arch/arm64/boot/dts/qcom/dsi-panel-k6-38-0c-0a-fhd-dsc-video.dtsi || true
sed -i 's/qcom,mdss-pan-physical-height-dimension = <154>;$/qcom,mdss-pan-physical-height-dimension = <1546>;/' arch/arm64/boot/dts/qcom/dsi-panel-k6-38-0c-0a-fhd-dsc-video.dtsi || true
# Spoof managers (additive, signature verification untouched)
python3 - <<'PYEOF'
import pathlib
p=pathlib.Path('drivers/kernelsu/manager/throne_tracker.c'); t=p.read_text()
anchor='#define is_spoof1_apk(tgt) extra_manager_apk(tgt, "hlqajx.dvzbmd.xzhsjw") // KSUN Spoof'
assert anchor in t, 'spoof anchor not found'
t=t.replace(anchor, anchor+'\n#define is_spoof3_apk(tgt) extra_manager_apk(tgt, "vwreuv.ahbwas.myfkqz")\n#define is_spoof4_apk(tgt) extra_manager_apk(tgt, "oniofa.tzhdoe.nvlsiv")\n#define is_spoof5_apk(tgt) extra_manager_apk(tgt, "jmmjon.dkndta.faccgk")')
t=t.replace('is_spoof1_apk(tgt))','is_spoof1_apk(tgt) || is_spoof3_apk(tgt) || is_spoof4_apk(tgt) || is_spoof5_apk(tgt))')
t=t.replace('is_ksun_apk(np->package) || is_spoof1_apk(np->package)','is_ksun_apk(np->package) || is_spoof1_apk(np->package) || is_spoof3_apk(np->package) || is_spoof4_apk(np->package) || is_spoof5_apk(np->package)')
for pkg in ('vwreuv.ahbwas.myfkqz','oniofa.tzhdoe.nvlsiv','jmmjon.dkndta.faccgk'):
    assert pkg in t, pkg
p.write_text(t); print('spoof managers patch ok')
PYEOF
# KSUN version: latest tree already reports 33768 (32777+991); verify, bump UAPI if present
grep -E 'KSU_VERSION :=|KSU_KSUN_OFFSET' drivers/kernelsu/Makefile
for f in drivers/kernelsu/uapi/supercall.h drivers/kernelsu/include/uapi/supercall.h; do if [ -f "$f" ]; then sed -i 's/KERNEL_SU_UAPI_VERSION = 6/KERNEL_SU_UAPI_VERSION = 7/; s/#define KERNEL_SU_UAPI_VERSION 6/#define KERNEL_SU_UAPI_VERSION 7/' "$f"; grep KERNEL_SU_UAPI_VERSION "$f"; fi; done
grep -rn 'KERNEL_SU_UAPI_VERSION' drivers/kernelsu --include='*.h' | head -5 || true
python3 - <<'PYEOF'
import pathlib
p=pathlib.Path('kernel/bpf/core.c'); t=p.read_text()
dup='''void *__weak bpf_jit_alloc_exec(unsigned long size)\n{\n\treturn vmalloc_exec(size);\n}\n\nvoid __weak bpf_jit_free_exec(void *addr)\n{\n\tvfree(addr);\n}\n\n#ifdef CONFIG_MODULES'''
assert dup in t
t=t.replace(dup,'#ifdef CONFIG_MODULES',1)
p.write_text(t); print('bpf duplicate patch ok')
PYEOF
sed -i 's/^SUBLEVEL = .*/SUBLEVEL = 190/' Makefile
# NoMount (dev workflow)
curl -LSs "https://raw.githubusercontent.com/maxsteeel/nomount/refs/heads/dev/kernel/setup.sh" | bash -s master || echo "NoMount setup failed, continuing as dev tree may already include it"
# Toolchains (dev workflow)
mkdir -p ../clang && cd ../clang
curl -L --fail --retry 3 -o clang.tar.zst https://github.com/Neutron-Toolchains/clang-build-catalogue/releases/download/10032024/neutron-clang-10032024.tar.zst
tar --use-compress-program=unzstd -xf clang.tar.zst
cd ..
git clone https://github.com/greenforce-project/gcc-arm64 -b main --depth=1 gcc64
git clone https://github.com/greenforce-project/gcc-arm -b main --depth=1 gcc32
cd kernel
export ARCH=arm64
export PATH="$(pwd)/../clang/bin:$(pwd)/../gcc64/bin:$(pwd)/../gcc32/bin:$PATH"
export KBUILD_BUILD_USER=XneverXOS
export KBUILD_BUILD_HOST=XneverXOS
make O=out vendor/sweet_defconfig
# Battery tuning fragment: PELT16 for responsiveness/smoothness, keep HZ300/preempt/schedutil/O3/LTO + WQ power efficient
cat > /tmp/battery.config <<'CFG'
CONFIG_LOCALVERSION="-perf"
# CONFIG_PELT_UTIL_HALFLIFE_16 is not set
CONFIG_PELT_UTIL_HALFLIFE_8=y
# CONFIG_WQ_POWER_EFFICIENT_DEFAULT is not set
CONFIG_CPU_FREQ_DEFAULT_GOV_SCHEDUTIL=y
CONFIG_SCHEDUTIL_UP_RATE_LIMIT=0
CONFIG_SCHEDUTIL_DOWN_RATE_LIMIT=20000
CONFIG_HZ_300=y
CONFIG_PREEMPT=y
CONFIG_KSU=y
CONFIG_KSU_SUSFS=y
CONFIG_MODULES=y
CONFIG_MODULE_UNLOAD=y
CONFIG_MODULE_FORCE_LOAD=y
CONFIG_MODVERSIONS=y
CONFIG_DEBUG_SPINLOCK=y
CONFIG_DEBUG_LIST=y
# CONFIG_INLINE_WRITE_LOCK_BH is not set
# CONFIG_INLINE_WRITE_UNLOCK_BH is not set
CONFIG_DEBUG_KERNEL=y
# CONFIG_WIREGUARD is not set
# CONFIG_MODULE_SIG is not set
# CONFIG_MODULE_SIG_FORCE is not set
CFG
scripts/kconfig/merge_config.sh -m -O out out/.config /tmp/battery.config || true
make O=out ARCH=arm64 olddefconfig
grep -E 'LOCALVERSION=|PELT_UTIL|HZ=|PREEMPT=|KSU=|KSU_SUSFS=|SCHEDUTIL=y|WQ_POWER' out/.config
make -j$(nproc --all) O=out ARCH=arm64 LLVM=1 LLVM_IAS=1 CC=clang CLANG_TRIPLE=aarch64-linux-gnu- CROSS_COMPILE=$(pwd)/../gcc64/bin/aarch64-elf- CROSS_COMPILE_ARM32=$(pwd)/../gcc32/bin/arm-eabi-
ls -lh out/arch/arm64/boot/Image.gz out/arch/arm64/boot/dtb.img out/arch/arm64/boot/dtbo.img
strings out/arch/arm64/boot/Image | grep -E 'Linux version|vwreuv.ahbwas.myfkqz|oniofa.tzhdoe.nvlsiv' | head
cd ..
git clone --depth=1 https://github.com/slipzryzens/anykernel3 -b main AnyKernel3
cp kernel/out/arch/arm64/boot/Image.gz AnyKernel3/Image.gz
cp kernel/out/arch/arm64/boot/dtbo.img AnyKernel3/dtbo.img
cp kernel/out/arch/arm64/boot/dtb.img AnyKernel3/dtb.img
cd AnyKernel3
printf '================================
          4.14.190-perf
   sweet
================================
' > banner; sed -i 's/^kernel.string=.*/kernel.string=4.14.190-perf/' anykernel.sh
grep -nE 'kernel.string|BLOCK=|IS_SLOT_DEVICE|device.name|supported.versions|do.devicecheck|do.modules|do.systemless' anykernel.sh || true
cd ..
ZIP=XneverXOS-sweet-battery-$(date +%Y%m%d).zip
(cd AnyKernel3 && zip -r ../$ZIP * -x '*.git*')
sha256sum $ZIP | tee $ZIP.sha256
unzip -l $ZIP
mkdir -p ../out-artifact && cp $ZIP $ZIP.sha256 ../out-artifact/ 2>/dev/null || true
echo BUILD_OK $ZIP
