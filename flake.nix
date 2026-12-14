{
  description = "ddcutil as a single self-contained binary";

  nixConfig = {
    extra-substituters = [ "https://unpins.cachix.org" ];
    extra-trusted-public-keys = [ "unpins.cachix.org-1:DDaShjbZ8VvcqxeTcAU3kV9vxZQBlyb7V/uLBHfTynI=" ];
  };

  inputs.unpins-lib.url = "github:unpins/nix-lib";

  # Query/change monitor settings via DDC/CI + USB. Linux-only (i2c-dev +
  # libudev device enumeration are kernel-locked).
  outputs = { self, unpins-lib }:
    unpins-lib.lib.mkStandaloneFlake {
      inherit self;
      name = "ddcutil";

      # Build via the unpin-llvm engine + emit a bitcode multicall module.
      engine = "unpin-llvm";
      multicall = {
        programs = [{ name = "ddcutil"; }];
        # ddcutil links glib (core containers), libX11 (XRandR display names) and
        # dbus (post-sleep display re-detection). Each static lib inlines its own
        # baked datadir/helper-path constants into ddcutil — glib's localedir +
        # GIO module dir, libX11's locale/compose/XErrorDB/XKeysymDB dirs, dbus's
        # `dbus-launch` — and ddcutil bakes its own install libdir. None are
        # reached at runtime by this self-contained binary (the code is statically
        # linked; the paths don't even exist on the target), yet Nix counts them
        # as runtime refs and drags a ~676 MB build closure (glib -dev → python3,
        # gettext, …). Scrub those dead refs so the binary is truly 0-ref, exactly
        # as the other tier-1 packages. All features stay intact (verified: smoke
        # green after the scrub); this removes build-host path strings, not
        # functionality.
        removeReferences = [ "glib-static" "libx11-static" "dbus-static" "ddcutil-static" ];
      };
      linuxOnly = true;
      smoke = [ "--version" ];
      smokePattern = "ddcutil";
      build = pkgs:
        let
          # Keeping X11 is a deliberate call: it maps DDC displays to XRandR screen names.
          p = pkgs.pkgsStatic;
        in
        p.ddcutil.overrideAttrs (old: {
          # `--enable-systemd` (upstream default yes) turns itself off here, because
          # libsystemd is not in the static set. Nothing is lost: it only compiles
          # src/util/systemd_util.c, whose journal reader is called from a single
          # `#ifdef ALT` block that 2.2.7 never defines -- the live path shells out
          # to `journalctl --no-pager --boot` instead.
          #
          # ddcutil's autoconf checks `malloc(0) == NULL` and, since musl returns
          # NULL there, flips on `#define malloc rpl_malloc` — but no gnulib supplies
          # rpl_malloc, so the build breaks on implicit-decl. Tell autoconf the
          # system malloc is fine (musl is POSIX-correct: NULL for size 0 is legal).
          # Same for realloc.
          configureFlags = (old.configureFlags or [ ]) ++ [
            "ac_cv_func_malloc_0_nonnull=yes"
            "ac_cv_func_realloc_0_nonnull=yes"
          ];
          # Upstream links ddcutil from convenience archives only (`ddcutil_SOURCES =`
          # is empty, main() comes out of libapp.a). The engine records a link,
          # for the module and for the license check, only when it names an
          # object, so name main's.
          makeFlags = (old.makeFlags or [ ]) ++ [ "ddcutil_OBJECTS=app_ddcutil/main.lo" ];
          # libexecinfo — ddcutil 2.2.7 hard-includes <execinfo.h> in linux_util.c
          # for its crash-backtrace helper, a glibc extension absent from musl
          # ("execinfo.h: No such file"); libexecinfo provides the header + a
          # musl-compatible backtrace, linked via -lexecinfo (ddcutil's link line
          # assumes backtrace lives in libc).
          buildInputs = (old.buildInputs or [ ]) ++ [ p.libexecinfo ];
          NIX_LDFLAGS = (old.NIX_LDFLAGS or "") + " -lexecinfo";
        });
    };
}
