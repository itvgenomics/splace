#!/bin/sh
# MrBayes with MPI (its chains run in parallel, one process each) and the
# MPI launcher, both static, into GUI/tools/<platform>, so the app carries
# everything (nothing to install):
#   - MPICH (BSD-like licence, https://www.mpich.org): built static with its
#     own launcher (Hydra: mpiexec and hydra_pmi_proxy);
#   - MrBayes 3.2.10 (GPL-3) built with that MPICH: `mb_mpi`.
# The app runs `mpiexec -n <runs × chains> mb_mpi splace.nex` when both are
# there, and the plain `mb` otherwise.
#
#   sh tool/dating/build_mpi.sh linux     (gcc, make)
#   sh tool/dating/build_mpi.sh mac       (Xcode tools; one architecture: the
#                                          machine's)
#   sh tool/dating/build_mpi.sh windows   (cross, conda-forge mingw-w64): MrBayes
#                                          linked with Microsoft MPI, plus its
#                                          mpiexec.exe, smpd.exe and msmpi.dll
#                                          (conda-forge msmpi; MIT licence)
# WORK=<dir> builds there (a Linux folder is much faster than /mnt/c).
set -e
target=${1:-linux}
here=$(cd "$(dirname "$0")" && pwd)
gui=$(cd "$here/../.." && pwd)
work=${WORK:-$here/work}
MPICH=4.2.3
MB=3.2.10
jobs=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)
mkdir -p "$work" && cd "$work"
get() { [ -f "$2" ] || curl -fsSL -o "$2" "$1"; }
get "https://www.mpich.org/static/downloads/$MPICH/mpich-$MPICH.tar.gz" "mpich-$MPICH.tar.gz"
get "https://github.com/NBISweden/MrBayes/releases/download/v$MB/mrbayes-$MB.tar.gz" "mrbayes-$MB.tar.gz"

if [ "$target" = windows ]; then
  out="$gui/tools/win"; mkdir -p "$out"
  [ -x tc-win/bin/x86_64-w64-mingw32-gcc ] || mamba create -y -q -p "$work/tc-win" -c conda-forge gcc_win-64 make
  TC="$work/tc-win/bin"
  get "https://conda.anaconda.org/conda-forge/win-64/msmpi-10.1.1-h3502643_7.tar.bz2" msmpi.tar.bz2
  rm -rf msmpi sdk && mkdir -p msmpi sdk && tar -xjf msmpi.tar.bz2 -C msmpi
  cp msmpi/Library/include/*.h msmpi/Library/bin/msmpi.dll sdk/
  (cd sdk && "$TC/gendef" msmpi.dll >/dev/null && "$TC/x86_64-w64-mingw32-dlltool" -d msmpi.def -l libmsmpi.a -D msmpi.dll)
  rm -rf "mrbayes-$MB" && tar -xzf "mrbayes-$MB.tar.gz"
  # Cross-building: the CPU features are given (SSE, which every x86-64 has)
  # instead of probed.
  (cd "mrbayes-$MB" && PATH="$TC:$PATH" ./configure -q --host=x86_64-w64-mingw32 CC=x86_64-w64-mingw32-gcc \
     CFLAGS="-O3 -I$work/sdk" LDFLAGS="-static -s -L$work/sdk" LIBS=-lmsmpi \
     --with-mpi=yes --with-beagle=no --with-readline=no --enable-sse --disable-avx --disable-fma \
     ax_cv_gcc_x86_cpuid_0x00000000=0:0:0:0 ax_cv_gcc_x86_cpuid_0x00000001=0:0:00000001:06000000 \
     ax_cv_gcc_x86_cpuid_0x00000007=0:0:0:0 ax_cv_gcc_x86_cpuid_0x80000000=0:0:0:0 ax_cv_gcc_x86_cpuid_0x80000001=0:0:0:0 \
     >/dev/null && PATH="$TC:$PATH" make -j"$jobs" >/dev/null && cp src/mb.exe "$out/mb_mpi.exe")
  cp msmpi/Library/bin/mpiexec.exe msmpi/Library/bin/smpd.exe msmpi/Library/bin/msmpi.dll "$out/"
  ls -la "$out/mb_mpi.exe" "$out/mpiexec.exe" "$out/smpd.exe" "$out/msmpi.dll"
  exit 0
fi

case "$target" in
  linux) out="$gui/tools/linux"; static="-static" ;;
  mac) out="$gui/tools/mac"; static="" ;;   # macOS has no fully static binaries
  *) echo "usage: build_mpi.sh linux|mac" >&2; exit 1 ;;
esac
mkdir -p "$out"
prefix="$work/mpich-install"

# 1. MPICH: static libraries, the ch3:nemesis device (shared memory and
# TCP, no network fabric libraries), no Fortran.
if [ ! -x "$prefix/bin/mpicc" ]; then
  rm -rf "mpich-$MPICH" && tar -xzf "mpich-$MPICH.tar.gz"
  (cd "mpich-$MPICH" && ./configure -q --prefix="$prefix" --disable-shared --enable-static \
     --disable-fortran --disable-cxx --with-device=ch3:nemesis --with-pm=hydra \
     LDFLAGS="$static" >/dev/null && make -j"$jobs" >/dev/null && make install >/dev/null)
  # The launcher static too (libtool drops -static; -all-static keeps it), so
  # it runs on any distribution (no glibc version needed).
  if [ "$target" = linux ]; then
    (cd "mpich-$MPICH/src/pm/hydra" && make clean >/dev/null && make -j"$jobs" LDFLAGS=-all-static >/dev/null \
       && strip mpiexec.hydra hydra_pmi_proxy && cp mpiexec.hydra hydra_pmi_proxy "$prefix/bin/")
  fi
fi

# 2. MrBayes with MPI, linked with that MPICH.
rm -rf "mrbayes-$MB" && tar -xzf "mrbayes-$MB.tar.gz"
(cd "mrbayes-$MB" && ./configure -q CC="$prefix/bin/mpicc" CFLAGS=-O3 LDFLAGS="$static -s" \
   --with-mpi=yes --with-beagle=no --with-readline=no >/dev/null && make -j"$jobs" >/dev/null && cp src/mb "$out/mb_mpi")

# 3. The launcher.
cp "$prefix/bin/mpiexec.hydra" "$out/mpiexec"
cp "$prefix/bin/hydra_pmi_proxy" "$out/hydra_pmi_proxy"
tar -xzf "mpich-$MPICH.tar.gz" "mpich-$MPICH/COPYRIGHT" && cp "mpich-$MPICH/COPYRIGHT" "$out/mpich.LICENSE.txt"
ls -la "$out/mb_mpi" "$out/mpiexec" "$out/hydra_pmi_proxy"
