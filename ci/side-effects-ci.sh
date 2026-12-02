#!/usr/bin/env bash
set -euo pipefail

export CC="$(brew --prefix llvm)/bin/clang"
export CXX="$(brew --prefix llvm)/bin/clang++"
export CXXFLAGS="-fexperimental-library"
export PATH="$(brew --prefix bison)/bin:$(brew --prefix flex)/bin:$PATH"
export CMAKE_PREFIX_PATH="$(brew --prefix qt);$(brew --prefix icu4c@78)"
export PKG_CONFIG_PATH="$(brew --prefix libarchive)/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
export QT_QPA_PLATFORM=offscreen

cmake -S . -B build-ci -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_OSX_SYSROOT="$(xcrun --sdk macosx --show-sdk-path)" \
  -DCMAKE_OSX_DEPLOYMENT_TARGET="$(sw_vers -productVersion | cut -d. -f1).0" \
  -DICU_ROOT="$(brew --prefix icu4c@78)" \
  -DLibArchive_ROOT="$(brew --prefix libarchive)" \
  -DBUILD_TESTING=ON -DBUILD_SENSITIVE_TESTING=OFF \
  -DBUILD_CCACHE=OFF -DBUILD_PCH=OFF -DFETCH_PROJECTM=OFF \
  -DPLUGIN_SELECTION=sdl,tageditor -DINSTALL_FHS=OFF
cmake --build build-ci -j 3
ctest --test-dir build-ci --output-on-failure --no-tests=error -j 3
