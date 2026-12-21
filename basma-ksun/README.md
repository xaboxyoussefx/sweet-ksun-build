# Sweet kernel — GitHub Actions fallback

Test kernel for Redmi Note 10 Pro (sweet, M2101K6G) on ported HyperOS
Android 16 (OS 3.0.1.0.WNRIDXM). Priorities: battery, smoothness
(balanced — no aggressive frequency caps), KSUN driver update.
Thermals untouched. Image-only AnyKernel3 ZIP: existing ramdisk and
dtbo are preserved.

## What it builds

- Base: `tbyool/android_kernel_xiaomi_sm6150`, branch `staging-buildout`
  (4.14.357, SuSFS v2.4.0 in tree).
- Driver: BakaSU submodule replaced with `sidex15/KernelSU-Next`
  branch `legacy-susfs-v2` (KSUN legacy + SuSFS v2 for 4.14 non-GKI).
- Dual spoofed-manager support, signature verification intact
  (cert size 0x3e6, sha256
  `79e590113c4c4c0c222978e413a5faa801666957b1212a328e46c00c69821bf7`):
  - `vwreuv.ahbwas.myfkqz` — new spoofed manager 33767
    (v3.4.2-412-g637c18ba-spoofed), via `KSU_MANAGER_PACKAGE`.
  - `oniofa.tzhdoe.nvlsiv` — currently installed spoofed manager,
    added by `patches/apply-dual-manager.py`.
  Spoofed packages are build-specific: another spoofed APK with a
  different random package will not be recognized unless rebuilt.
- Config: `sweet_defconfig` + `config/balanced.config`
  (power-efficient workqueues, ZRAM LZ4, Simple LMK 192/150,
  safe debug/log trim, PREEMPT/HZ=300/schedutil kept).
- Thermal check in the build fails if any thermal/dt file differs
  from base.

## How to run in your fork (aboanas-dev)

1. Create a repo (or use an existing one) in your `aboanas-dev`
   account, e.g. `sweet-ksun-build`.
2. Copy the contents of this folder into the repo root, keeping paths:
   - `.github/workflows/build-sweet-ksun.yml`
   - `scripts/build.sh`
   - `patches/apply-dual-manager.py`
   - `config/balanced.config`
   - `README.md`
3. Push to GitHub.
4. Open the repo → **Actions** tab → enable workflows if asked →
   **Build sweet kernel (KSUN legacy + SuSFS v2.4.0, balanced)** →
   **Run workflow** (defaults are fine).
5. When it finishes, download the `sweet-ksun-test-kernel` artifact:
   it contains the AnyKernel3 ZIP, its `.sha256`, `build.log` and
   `verify.txt` (kernel version, embedded manager packages, IKCONFIG
   KSUN/SuSFS options).

No secrets or tokens are needed; the workflow only clones public repos
and uploads an artifact.

## Before flashing

- Backup `boot` and `dtbo` (you confirmed you have a backup).
- This is a TEST build: CI success is not proof it boots on the
  HyperOS port. Keep the current working kernel/boot image ready to
  restore from recovery/fastboot.
- The ZIP checks the device is `sweet`/`sweetin` and only replaces
  the kernel Image inside your existing boot image.
