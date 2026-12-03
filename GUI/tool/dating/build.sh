#!/bin/sh
# The programs of SPLACE's Bayesian inference and molecular dating, into
# GUI/tools/<platform>:
#   - MrBayes 3.2.10 (Ronquist et al. 2012; GPL-3): the official Windows
#     and Apple-silicon binaries; built from the release source elsewhere
#     (static on Linux, x86_64 + arm64 merged with lipo on a Mac);
#   - MCMCtree and BASEML of PAML 4.10.10 (Yang 2007; GPL-3): the official
#     Linux and Windows binaries; built universal from the release source
#     on a Mac (the release has an arm64 build only);
#   - r8s 1.81 (Sanderson 2003; GPL, with Stephen Nash's public-domain
#     truncated-Newton Fortran code): no binaries are released, so it is
#     always built from the SourceForge release (C + Fortran).
#
#   sh tool/dating/build.sh linux     static x86-64 (conda-forge gcc/gfortran)
#   sh tool/dating/build.sh windows   .exe files (conda-forge mingw-w64 gcc/gfortran, cross)
#   sh tool/dating/build.sh mac       universal binaries (clang + gfortran, on a Mac)
#
# Linux and Windows need conda/mamba (a throwaway toolchain environment is
# made in work/tc); a Mac needs the Xcode tools and gfortran (brew install gcc).
set -e
target=${1:-linux}
here=$(cd "$(dirname "$0")" && pwd)
gui=$(cd "$here/../.." && pwd)
work=${WORK:-$here/work}
PAML=4.10.10
MB=3.2.10
mkdir -p "$work" && cd "$work"

get() { [ -f "$2" ] || curl -fsSL -o "$2" "$1"; }
get "https://github.com/NBISweden/MrBayes/releases/download/v$MB/mrbayes-$MB.tar.gz" "mrbayes-$MB.tar.gz"
get "https://sourceforge.net/projects/r8s/files/r8s1.81.tar.gz/download" r8s1.81.tar.gz

# r8s's objects (src/makefile; continuousML is not part of 1.81).
R8S_OBJS="DrawTree TreeSim moment ConstrOpt MyUtilities WuLi DistrFuncs NRCvectorUtils distance penalty ObjFunc main
relativeRates ReadNexusFile2 memory root3taxa TimeAlgorithms nextToken2 storeNexusFile MinND TreeUtils structures
ancestral covarion TNwrapper"
build_r8s() { # cc fc out [extra link flags]
  rm -rf r8s-build && mkdir r8s-build && tar -xzf r8s1.81.tar.gz -C r8s-build --strip-components=1
  (cd r8s-build/src && rm -f r8s *.o
   for f in $R8S_OBJS; do $1 -O2 -w -std=gnu89 -fcommon -c "$f.c" -o "$f.o"; done
   for f in blas tn; do $2 -O2 -w -std=legacy -c "$f.f" -o "$f.o"; done
   $2 -o "$3" *.o -lm $4)
}
licenses() { # out
  tar -xzf "mrbayes-$MB.tar.gz" "mrbayes-$MB/COPYING" && cp "mrbayes-$MB/COPYING" "$1/mrbayes.LICENSE.txt"
  tar -xzf r8s1.81.tar.gz r8s1.81/LICENSE
  { echo "r8s 1.81 (M. J. Sanderson), built by SPLACE's tool/dating/build.sh from the release at sourceforge.net/projects/r8s."
    echo "The C code is distributed under the GNU GPL (below). The truncated-Newton Fortran code (tn.f, blas.f) is by Stephen Nash and was left in the public domain."
    echo; cat r8s1.81/LICENSE; } > "$1/r8s.LICENSE.txt"
}
toolchain() {
  [ -x tc/bin/x86_64-w64-mingw32-gfortran ] || mamba create -y -q -p "$work/tc" -c conda-forge gcc_linux-64 gfortran_linux-64 gcc_win-64 gfortran_win-64 make
  TC="$work/tc/bin"
}

case "$target" in
  linux)
    out="$gui/tools/linux"; mkdir -p "$out"; toolchain
    build_r8s "$TC/x86_64-conda-linux-gnu-gcc" "$TC/x86_64-conda-linux-gnu-gfortran" "$out/r8s" "-static -s"
    rm -rf "mrbayes-$MB" && tar -xzf "mrbayes-$MB.tar.gz"
    (cd "mrbayes-$MB" && ./configure -q CC="$TC/x86_64-conda-linux-gnu-gcc" CFLAGS=-O3 LDFLAGS="-static -s" \
       --with-beagle=no --with-mpi=no --with-readline=no && make -j4 >/dev/null && cp src/mb "$out/mb")
    get "https://github.com/abacus-gene/paml/releases/download/v$PAML/paml-$PAML-linux-x86_64.tar.gz" paml-linux.tar.gz
    tar -xzf paml-linux.tar.gz && cp "paml-$PAML-linux-x86_64/bin/mcmctree" "paml-$PAML-linux-x86_64/bin/baseml" "$out/"
    cp "paml-$PAML-linux-x86_64/LICENSE" "$out/paml.LICENSE.txt" ;;
  windows)
    out="$gui/tools/win"; mkdir -p "$out"; toolchain
    build_r8s "$TC/x86_64-w64-mingw32-gcc" "$TC/x86_64-w64-mingw32-gfortran" "$out/r8s.exe" "-static -s"
    get "https://github.com/NBISweden/MrBayes/releases/download/v$MB/mb_${MB}_win_x64.exe" "$out/mb.exe"
    get "https://github.com/abacus-gene/paml/releases/download/v$PAML/paml-$PAML-win-x86_64.tar.gz" paml-win.tar.gz
    tar -xzf paml-win.tar.gz && cp "paml-$PAML-win-x86_64/bin/mcmctree.exe" "paml-$PAML-win-x86_64/bin/baseml.exe" "$out/"
    cp "paml-$PAML-win-x86_64/LICENSE" "$out/paml.LICENSE.txt" ;;
  mac)
    out="$gui/tools/mac"; mkdir -p "$out"
    FC=${FC:-gfortran}
    # r8s: gfortran builds one architecture, so each is built and merged.
    for arch in arm64 x86_64; do
      build_r8s "clang -arch $arch -mmacosx-version-min=11.0" "$FC -arch $arch" "$work/r8s-$arch" "-static-libgfortran -static-libgcc" \
        || echo "r8s for $arch not built (gfortran for $arch missing?)"
    done
    lipo -create $(ls "$work"/r8s-arm64 "$work"/r8s-x86_64 2>/dev/null) -output "$out/r8s"
    rm -rf "mrbayes-$MB" && tar -xzf "mrbayes-$MB.tar.gz"
    for arch in arm64 x86_64; do
      (cd "mrbayes-$MB" && make distclean >/dev/null 2>&1 || true
       ./configure -q --host="$arch-apple-darwin" CC="clang -arch $arch -mmacosx-version-min=11.0" CFLAGS=-O3 \
         --with-beagle=no --with-mpi=no --with-readline=no $( [ $arch = arm64 ] && echo --disable-sse --disable-avx --disable-fma ) \
         && make -j4 >/dev/null && cp src/mb "$work/mb-$arch")
    done
    lipo -create "$work/mb-arm64" "$work/mb-x86_64" -output "$out/mb"
    get "https://github.com/abacus-gene/paml/archive/refs/tags/v$PAML.tar.gz" paml-src.tar.gz
    rm -rf paml-src && mkdir paml-src && tar -xzf paml-src.tar.gz -C paml-src --strip-components=1
    (cd paml-src/src && for p in mcmctree baseml; do
       clang -O3 -w -arch arm64 -arch x86_64 -mmacosx-version-min=11.0 -o "$out/$p" "$p.c" tools.c -lm; done)
    cp paml-src/LICENSE "$out/paml.LICENSE.txt" ;;
  *) echo "usage: $0 linux|windows|mac" >&2; exit 1 ;;
esac
licenses "$out"
echo "Built into $out: mb, mcmctree, baseml, r8s"
