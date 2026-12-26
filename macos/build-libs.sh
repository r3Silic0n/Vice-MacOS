#!/bin/bash
# Builds the static audio libraries and libusb for macOS arm64 into TC/out (see cross-build.sh).
# Unpacked in TC/audio: ogg v1.3.6, vorbis v1.3.7, flac 1.5.0 (github.com/xiph), libusb v1.0.30,
# mpg123 v1.33.8-SDL (github.com/libsdl-org) and lame-3.100. TC/tc.cmake is a CMake toolchain file.
set -e
: "${TC:?}"; export PATH=$TC/bin:$PATH; O=$TC/out; cd "$TC/audio"
C="cmake -G Ninja -DCMAKE_TOOLCHAIN_FILE=$TC/tc.cmake -DCMAKE_INSTALL_PREFIX=$O -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -Wno-dev"
b() { n=$1; shift; $C -S $1 -B b-$n "${@:2}" > $n.log 2>&1 && ninja -C b-$n install >> $n.log 2>&1 || { tail -15 $n.log; exit 1; }; echo $n ok; }
b ogg ogg -DINSTALL_DOCS=OFF -DBUILD_TESTING=OFF
b vorbis vorbis
b flac flac -DBUILD_CXXLIBS=OFF -DBUILD_PROGRAMS=OFF -DBUILD_EXAMPLES=OFF -DBUILD_TESTING=OFF -DBUILD_DOCS=OFF -DINSTALL_MANPAGES=OFF -DWITH_OGG=ON
b mpg123 mpg123/ports/cmake -DBUILD_LIBOUT123=OFF -DBUILD_PROGRAMS=OFF
# LAME 3.100: lame_3.100.orig.tar.gz of Ubuntu
rm -rf b-lame; mkdir b-lame; (cd b-lame; CC=aarch64-apple-darwin-clang AR=aarch64-apple-darwin-ar RANLIB=aarch64-apple-darwin-ranlib CFLAGS="-O3 -w" ../lame-3.100/configure --host=aarch64-apple-darwin --prefix=$O --disable-shared --enable-static --disable-frontend --disable-decoder --disable-gtktest && make -j2 install) > lame.log 2>&1; echo lame ok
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
