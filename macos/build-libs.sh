#!/bin/bash
# Builds the static libraries for macOS arm64 into TC/out, after toolchain.sh and before
# cross-build.sh. Their sources, unchanged, have to be in TC/src: SDL2 2.32.10, SDL2_image 2.8.8,
# libpng 1.6.50, ogg 1.3.6, vorbis 1.3.7, flac 1.5.0, mpg123 1.33.8, lame 3.100 and libusb 1.0.30.
# That is what libraries-src.tar.xz of the release contains.
#   TC=<folder> macos/build-libs.sh
set -e
: "${TC:?}"; export PATH=$TC/bin:$PATH; O=$TC/out; cd "$TC/src"
C="cmake -G Ninja -DCMAKE_TOOLCHAIN_FILE=$TC/tc.cmake -DCMAKE_INSTALL_PREFIX=$O -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -Wno-dev"
b() { n=$1; shift; $C -S $1 -B b-$n "${@:2}" > $n.log 2>&1 && ninja -C b-$n install >> $n.log 2>&1 || { tail -15 $n.log; exit 1; }; echo $n ok; }
b sdl2 SDL2 -DSDL_SHARED=OFF -DSDL_STATIC=ON -DSDL_TEST=OFF
cp $O/bin/sdl2-config $TC/bin/
b png libpng -DPNG_SHARED=OFF -DPNG_STATIC=ON -DPNG_TESTS=OFF -DPNG_TOOLS=OFF -DPNG_FRAMEWORK=OFF -DPNG_ARM_NEON=on
b image SDL2_image -DSDL2_DIR=$O/lib/cmake/SDL2 -DSDL2IMAGE_SAMPLES=OFF -DSDL2IMAGE_TESTS=OFF -DSDL2IMAGE_VENDORED=OFF -DSDL2IMAGE_AVIF=OFF -DSDL2IMAGE_JXL=OFF -DSDL2IMAGE_TIF=OFF -DSDL2IMAGE_WEBP=OFF
b ogg ogg -DINSTALL_DOCS=OFF -DBUILD_TESTING=OFF
b vorbis vorbis
b flac flac -DBUILD_CXXLIBS=OFF -DBUILD_PROGRAMS=OFF -DBUILD_EXAMPLES=OFF -DBUILD_TESTING=OFF -DBUILD_DOCS=OFF -DINSTALL_MANPAGES=OFF -DWITH_OGG=ON
b mpg123 mpg123/ports/cmake -DBUILD_LIBOUT123=OFF -DBUILD_PROGRAMS=OFF
rm -rf b-lame; mkdir b-lame; (cd b-lame; CC=aarch64-apple-darwin-clang AR=aarch64-apple-darwin-ar RANLIB=aarch64-apple-darwin-ranlib CFLAGS="-O3 -w" ../lame/configure --host=aarch64-apple-darwin --prefix=$O --disable-shared --enable-static --disable-frontend --disable-decoder --disable-gtktest && make -j2 install) > lame.log 2>&1; echo lame ok
rm -rf b-usb; mkdir b-usb
for f in core descriptor hotplug io strerror sync os/darwin_usb os/events_posix os/threads_posix; do
 aarch64-apple-darwin-clang -O2 -w -std=gnu11 -Ilibusb/Xcode -Ilibusb/libusb -Ilibusb/libusb/os -c libusb/libusb/$f.c -o b-usb/$(basename $f).o; done
rm -f $O/lib/libusb-1.0.a; aarch64-apple-darwin-ar rcs $O/lib/libusb-1.0.a b-usb/*.o; mkdir -p $O/include/libusb-1.0; cp libusb/libusb/libusb.h $O/include/libusb-1.0/
cat > $O/lib/pkgconfig/libusb-1.0.pc <<P
prefix=$O
Name: libusb-1.0
Description: USB device access
Version: 1.0.30
Libs: -L$O/lib -lusb-1.0 -framework IOKit -framework CoreFoundation -framework Security
Cflags: -I$O/include/libusb-1.0
P
echo libusb ok
