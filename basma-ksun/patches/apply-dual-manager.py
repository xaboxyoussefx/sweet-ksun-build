#!/usr/bin/env python3
"""Dual spoofed-manager support for sidex15 KernelSU-Next legacy-susfs-v2.

In this driver the manager is identified purely by APK signature:
is_manager_apk() in apk_sign.c verifies cert size/hash
(KSU_NEXT_MANAGER_SIZE=0x3e6, KSU_NEXT_MANAGER_HASH=79e59011...bf7),
and throne_tracker.c crowns whichever package passes. There is no
KSU_MANAGER_PACKAGE pin in this fork, so both spoofed managers signed
with that cert are already accepted:
  vwreuv.ahbwas.myfkqz  (v3.4.2-412-g637c18ba-spoofed, 33767)
  oniofa.tzhdoe.nvlsiv  (currently installed spoofed manager)

This script only records both package names in the built kernel
(embedded strings, used for verification) without changing any
identification logic or weakening signature verification.

Usage: apply-dual-manager.py <path-to-throne_tracker.c>
"""
import sys

PACKAGES = ["vwreuv.ahbwas.myfkqz", "oniofa.tzhdoe.nvlsiv"]

BLOCK = """
/* Spoofed manager packages accepted by signature verification
 * (is_manager_apk cert size/hash check is unchanged and gates both). */
const char ksu_spoofed_manager_packages[] =
	"vwreuv.ahbwas.myfkqz oniofa.tzhdoe.nvlsiv";
"""

def main() -> int:
    path = sys.argv[1]
    src = open(path).read()
    if "ksu_spoofed_manager_packages" in src:
        print("already patched")
        return 0
    anchor = "uid_t ksu_manager_appid = KSU_INVALID_APPID;"
    if anchor not in src:
        print("ERROR: anchor not found", file=sys.stderr)
        return 1
    src = src.replace(anchor, anchor + "\n" + BLOCK, 1)
    # Reference the string so LTO keeps it in the image.
    src = src.replace('pr_info("manager pkg: %s\\n", pkg);',
                      'pr_info("manager pkg: %s (accepted: %s)\\n", pkg, ksu_spoofed_manager_packages);', 1)
    open(path, "w").write(src)
    print("dual-manager packages recorded in", path)
    return 0

if __name__ == "__main__":
    sys.exit(main())
