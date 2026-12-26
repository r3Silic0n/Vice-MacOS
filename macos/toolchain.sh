#!/bin/bash
# Sets up the toolchain for cross-build.sh and build-libs.sh in the folder TC, on Linux with
# LLVM (clang, lld and the llvm- tools). The macOS SDK is Apple's and not part of the source:
#   TC=<folder> SDK=<path of MacOSX11.3.sdk> macos/toolchain.sh
set -e
: "${TC:?}" "${SDK:?}"; V=${LLVM:-18}; SRC=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$TC/bin" "$TC/out/lib"; cd "$TC/bin"
for c in clang clang++; do
cat > aarch64-apple-darwin-$c <<S
#!/bin/bash
a=(); for x in "\$@"; do [ "\$x" = "-march=native" ] || a+=("\$x"); done
exec /usr/bin/$c-$V --target=arm64-apple-macos11.0 -mcpu=apple-m1 -isysroot $SDK -mlinker-version=711 -fuse-ld=/usr/lib/llvm-$V/bin/ld64.lld -Wno-unused-command-line-argument "\${a[@]}"
S
chmod +x aarch64-apple-darwin-$c; done
for t in ar lipo nm otool strip install-name-tool; do ln -sf /usr/bin/llvm-$t-$V aarch64-apple-darwin-${t//install-name-tool/install_name_tool}; done
cat > aarch64-apple-darwin-ranlib <<S
#!/bin/bash
a=(); for x in "\$@"; do [ "\$x" = "-no_warning_for_no_symbols" ] || a+=("\$x"); done
exec /usr/bin/llvm-ranlib-$V "\${a[@]}"
S
chmod +x aarch64-apple-darwin-ranlib
for f in aarch64-apple-darwin-*; do ln -sf $f ${f/darwin-/darwin20-}; done
cat > "$TC/tc.cmake" <<S
set(CMAKE_SYSTEM_NAME Darwin)
set(CMAKE_SYSTEM_PROCESSOR arm64)
set(CMAKE_OSX_ARCHITECTURES arm64)
set(CMAKE_OSX_SYSROOT $SDK)
set(CMAKE_OSX_DEPLOYMENT_TARGET 11.0)
set(CMAKE_C_COMPILER $TC/bin/aarch64-apple-darwin-clang)
set(CMAKE_CXX_COMPILER $TC/bin/aarch64-apple-darwin-clang++)
set(CMAKE_OBJC_COMPILER $TC/bin/aarch64-apple-darwin-clang)
set(CMAKE_AR $TC/bin/aarch64-apple-darwin-ar CACHE FILEPATH "")
set(CMAKE_RANLIB $TC/bin/aarch64-apple-darwin-ranlib CACHE FILEPATH "")
set(CMAKE_INSTALL_NAME_TOOL $TC/bin/aarch64-apple-darwin-install_name_tool CACHE FILEPATH "")
set(CMAKE_FIND_ROOT_PATH $TC/out $SDK)
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
S
./aarch64-apple-darwin-clang -O2 -c "$SRC/compat.c" -o "$TC/compat.o"
rm -f "$TC/out/lib/libcompat.a"; ./aarch64-apple-darwin-ar rcs "$TC/out/lib/libcompat.a" "$TC/compat.o"
# libcurl is that of macOS
mkdir -p "$TC/out/lib/pkgconfig"
cat > "$TC/out/lib/pkgconfig/libcurl.pc" <<S
Name: libcurl
Description: macOS system libcurl
Version: 7.66.0
Libs: -lcurl
Cflags: -Dcurl_multi_poll=curl_multi_wait
S
