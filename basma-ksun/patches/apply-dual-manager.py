#!/usr/bin/env python3
"""Additive dual spoofed-manager support for KernelSU-Next throne_tracker.c.

Upstream supports a single pinned manager package via KSU_MANAGER_PACKAGE.
This script keeps that (new spoofed manager) and additionally accepts the
currently installed spoofed manager package. Signature verification
(EXPECTED_MANAGER_HASH / EXPECTED_MANAGER_SIZE, checked in apk_sign.c via
is_manager_apk) is NOT touched or weakened: both packages must still pass
the same cert hash/size check.

Packages (both signed with the KSUN default cert, size 0x3e6,
sha256 79e590113c4c4c0c222978e413a5faa801666957b1212a328e46c00c69821bf7):
  primary   vwreuv.ahbwas.myfkqz   (v3.4.2-412-g637c18ba-spoofed, 33767)
  secondary oniofa.tzhdoe.nvlsiv   (currently installed spoofed manager)

Usage: apply-dual-manager.py <path-to-throne_tracker.c>
Fails loudly if the expected upstream patterns are not found.
"""
import re
import sys

SECONDARY = "oniofa.tzhdoe.nvlsiv"

HELPER = '''
/* Dual spoofed-manager support (additive): also accept the previously
 * installed spoofed manager package. Signature hash/size verification
 * in is_manager_apk() is unchanged and still applies to both. */
#define KSU_MANAGER_PACKAGE_2 "%s"

static bool ksu_is_manager_package(const char *pkg)
{
#ifdef KSU_MANAGER_PACKAGE
	return strcmp(pkg, KSU_MANAGER_PACKAGE) == 0 ||
	       strcmp(pkg, KSU_MANAGER_PACKAGE_2) == 0;
#else
	return strcmp(pkg, KSU_MANAGER_PACKAGE_2) == 0;
#endif
}
''' % SECONDARY


def main() -> int:
    path = sys.argv[1]
    src = open(path).read()
    if "KSU_MANAGER_PACKAGE_2" in src:
        print("already patched")
        return 0

    # 1) Insert helper after the manager_pkg declaration.
    anchor = "static char manager_pkg[KSU_MAX_PACKAGE_NAME];"
    if anchor not in src:
        print("ERROR: anchor not found", file=sys.stderr)
        return 1
    src = src.replace(anchor, anchor + "\n" + HELPER, 1)

    # 2) crown_manager(): match either package, crown the matched one.
    old = """	list_for_each_entry (np, list, list) {
		if (strncmp(np->package, target_pkg, KSU_MAX_PACKAGE_NAME) == 0) {
			pr_info("Crowning manager: %s(uid=%d)\\n", target_pkg, np->uid);
			strscpy(manager_pkg, target_pkg, sizeof(manager_pkg));"""
    new = """	list_for_each_entry (np, list, list) {
		if (strncmp(np->package, target_pkg, KSU_MAX_PACKAGE_NAME) == 0 ||
		    ksu_is_manager_package(np->package)) {
			pr_info("Crowning manager: %s(uid=%d)\\n", np->package, np->uid);
			strscpy(manager_pkg, np->package, sizeof(manager_pkg));"""
    if old not in src:
        print("ERROR: crown_manager pattern not found", file=sys.stderr)
        return 1
    src = src.replace(old, new, 1)

    # 3) maybe_manager_apk_dir(): accept either package directory.
    old = """	// pkg is `<real package>`
	return strncmp(pkg, KSU_MANAGER_PACKAGE, sizeof(KSU_MANAGER_PACKAGE)) == 0;"""
    new = """	// pkg is `<real package>`
	return ksu_is_manager_package(pkg);"""
    if old not in src:
        print("ERROR: maybe_manager_apk_dir pattern not found", file=sys.stderr)
        return 1
    src = src.replace(old, new, 1)

    # 4) track_throne(): manager uid lookup accepts either package.
    old = """#ifdef KSU_MANAGER_PACKAGE
		if (strcmp(np->package, KSU_MANAGER_PACKAGE) == 0) {"""
    new = """#ifdef KSU_MANAGER_PACKAGE
		if (ksu_is_manager_package(np->package)) {"""
    if old not in src:
        print("ERROR: track_throne pattern not found", file=sys.stderr)
        return 1
    src = src.replace(old, new, 1)

    open(path, "w").write(src)
    print("dual-manager patch applied to", path)
    return 0


if __name__ == "__main__":
    sys.exit(main())
