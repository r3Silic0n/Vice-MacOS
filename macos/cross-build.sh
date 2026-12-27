#!/bin/bash
# Cross-builds the macOS (arm64) version on Linux and packs the applications.
#
#   TC=<toolchain> OUT=<work directory> macos/cross-build.sh
#
# TC is made by toolchain.sh and build-libs.sh, run them first.
# Also needed: autoconf, automake, bison, flex, xa65, rsvg-convert, ImageMagick,
# png2icns, texinfo, xmllint, zip and rcodesign (ad-hoc signature).
set -e
SRC=$(cd "$(dirname "$0")/.." && pwd); : "${TC:?}" "${OUT:?}"
export PATH=$TC/bin:$PATH TZ=${TZ:-Europe/Budapest}
VERSION=${VERSION:-$(cat "$SRC/macos/BUILD")}; O=$TC/out
mkdir -p "$OUT/build" "$OUT/tmp"

[ -x "$SRC/configure" ] || (cd "$SRC" && ./autogen.sh)
cd "$OUT/build"
[ -f Makefile ] || AR=aarch64-apple-darwin-ar RANLIB=aarch64-apple-darwin-ranlib CC=aarch64-apple-darwin-clang CXX=aarch64-apple-darwin-clang++ OBJC=aarch64-apple-darwin-clang CFLAGS="-O3" CXXFLAGS="-O3" OBJCFLAGS="-O2" CPPFLAGS="-I$O/include" LDFLAGS="-L$O/lib" LIBS="$O/lib/libcompat.a -framework IOKit -framework CoreFoundation -framework Security" PKG_CONFIG_LIBDIR=$O/lib/pkgconfig PKG_CONFIG_PATH= PKG_CONFIG="pkg-config --static" ac_cv_file__opt_local_include=no ac_cv_file__opt_local_include_libomp=no ac_cv_file__opt_local_lib=no ac_cv_file__opt_local_lib_libomp=no ac_cv_file__opt_homebrew_include=no ac_cv_file__opt_homebrew_include_libomp=no ac_cv_file__opt_homebrew_lib=no ac_cv_file__opt_homebrew_lib_libomp=no ac_cv_file__usr_local_include=no ac_cv_file__usr_local_include_libomp=no ac_cv_file__usr_local_lib=no ac_cv_file__usr_local_lib_libomp=no \
  "$SRC/configure" --host=aarch64-apple-darwin20 --build=x86_64-pc-linux-gnu --enable-macos-minimum-version=11.0 --enable-sdl2ui --enable-cocoaui --with-fastsid --with-residfp --enable-midi --disable-html-docs --disable-openmp --disable-shared --enable-static --with-flac --with-mpg123 --with-lame --with-static-lame --with-vorbis --with-libcurl
make -j"$(nproc)"

cd "$OUT"
"$SRC/macos/make-manual.sh" "$OUT/manual"
N=VICE-3.11-macOS-arm64-Aqua-$VERSION; rm -rf pkg; mkdir -p pkg/$N/tools; D=pkg/$N
mk() { # exe dir icon "Name" exts
 A=$D/$1.app/Contents; mkdir -p $A/MacOS $A/Resources/share/vice
 cp "$OUT"/build/src/$1 $A/MacOS/$1; aarch64-apple-darwin-strip -x -S $A/MacOS/$1 2>/dev/null
 mkdir -p $A/Resources/share/vice/common; for d in $2 DRIVES PRINTER hotkeys joymaps; do cp -r "$SRC/data/$d" $A/Resources/share/vice/; done; cp "$SRC"/data/common/*.ttf "$SRC"/data/common/*.txt $A/Resources/share/vice/common/
 cp -r "$OUT/manual" $A/Resources/
 find $A/Resources -name "Makefile*" -delete
 L=""; for s in 16 32 48 128 256 512 1024; do i=$((s*824/1024)); rsvg-convert -w $i -h $i "$SRC"/data/common/vice-$3_1024.svg -o "$OUT"/tmp/i.png; convert "$OUT"/tmp/i.png -background none -gravity center -extent ${s}x${s} PNG32:"$OUT"/tmp/ic_$s.png; L="$L "$OUT"/tmp/ic_$s.png"; done
 png2icns $A/Resources/VICE.icns $L >/dev/null
 X=""; for e in $5; do X="$X<string>$e</string>"; done
 printf 'APPL????' > $A/PkgInfo
 cat > $A/Info.plist <<E
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleExecutable</key><string>$1</string>
<key>CFBundleIconFile</key><string>VICE</string>
<key>CFBundleIdentifier</key><string>com.r3silic0n.vice.$1</string>
<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>CFBundleName</key><string>$1</string>
<key>CFBundleDisplayName</key><string>$1</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>3.11</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>VICEBuildDate</key><string>$(date -u +%Y-%m-%dT%H:%M:%SZ)</string>
<key>CFBundleGetInfoString</key><string>VICE 3.11 $4 emulator, macOS build $VERSION</string>
<key>LSApplicationCategoryType</key><string>public.app-category.games</string>
<key>LSMinimumSystemVersion</key><string>11.0</string>
<key>LSArchitecturePriority</key><array><string>arm64</string></array>
<key>NSHighResolutionCapable</key><true/>
<key>NSSupportsAutomaticGraphicsSwitching</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSMicrophoneUsageDescription</key><string>Sound input for the emulated sampler devices.</string>
<key>NSDesktopFolderUsageDescription</key><string>To open disk and tape images and to save screenshots.</string>
<key>NSDocumentsFolderUsageDescription</key><string>To open disk and tape images.</string>
<key>NSDownloadsFolderUsageDescription</key><string>To open disk and tape images.</string>
<key>NSRemovableVolumesUsageDescription</key><string>To open disk and tape images.</string>
<key>NSNetworkVolumesUsageDescription</key><string>To open disk and tape images.</string>
<key>CFBundleDocumentTypes</key><array><dict>
<key>CFBundleTypeName</key><string>Commodore image</string>
<key>CFBundleTypeRole</key><string>Viewer</string>
<key>LSHandlerRank</key><string>Alternate</string>
<key>CFBundleTypeExtensions</key><array>$X</array>
</dict></array>
</dict></plist>
E
 xmllint --noout $A/Info.plist
}
C="d64 d71 d81 d80 d82 g64 g71 p64 x64 t64 tap prg p00 m3u"
mk x64sc C64 x64 "Commodore 64" "$C crt"
mk x128 C128 x128 "Commodore 128" "$C crt"
mk xvic VIC20 xvic "VIC-20" "$C"
mk xplus4 PLUS4 xplus4 "Plus/4" "$C"
mk xpet PET xpet "PET" "$C"
mk xcbm2 CBM-II xcbm2 "CBM-II 6x0/7x0" "$C"
mk xcbm5x0 CBM-II xcbm2 "CBM-II 5x0" "$C"
mk xscpu64 SCPU64 xscpu64 "C64 with SuperCPU" "$C crt"
mk x64dtv C64DTV x64dtv "C64 DTV" "$C"
mk vsid C64 vsid "SID player" "sid psid"
for t in c1541 tools/petcat/petcat tools/cartconv/cartconv; do cp "$OUT"/build/src/$t $D/tools/; aarch64-apple-darwin-strip -x -S $D/tools/$(basename $t); done
for t in $D/tools/*; do rcodesign sign $t >/dev/null 2>&1; done
for a in $D/*.app; do rcodesign sign $a > "$OUT"/tmp/sign.log 2>&1 || { cat "$OUT"/tmp/sign.log; exit 1; }; done
cp "$SRC"/COPYING $D/COPYING.txt; cp "$SRC"/NEWS $D/NEWS.txt; cp "$SRC"/macos/README.txt "$SRC"/macos/THIRD-PARTY.txt $D/
sed -i "2s/.*/&, build $VERSION/" $D/README.txt
cp "$SRC"/README $D/VICE-README.txt; mkdir -p $D/source
# the source; what differs from the first commit, the original 3.11, is the patch
if first=$(git -C "$SRC" rev-list --max-parents=0 HEAD 2>/dev/null); then
 git -C "$SRC" archive --prefix=vice-3.11-macos-$VERSION/ HEAD | xz -9e > $D/source/vice-src.tar.xz
 git -C "$SRC" diff "$first" HEAD -- . ':!macos' ':!README.md' ':!TODO.md' ':!.gitignore' ':!.github' > $D/source/vice-3.11-aqua.patch
fi
[ ! -f "$TC/libraries-src.tar.xz" ] || cp "$TC/libraries-src.tar.xz" $D/source/
find pkg -exec touch -h {} +
rm -f $N.zip; (cd pkg && zip -qry -9 ../$N.zip $N); ls -la $N.zip
