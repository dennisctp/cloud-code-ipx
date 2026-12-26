#!/bin/bash
# Build the iPhone app. Add -DHC_TEST for a build that data/snap.req can drive (see main.m). Result: build/CloudCode.app
set -e; cd "$(dirname "$0")"; SDK="${SDK:-/opt/theos/sdks/iPhoneOS16.5.sdk}"; LLVM="${LLVM:-/usr/lib/llvm-18/bin}"; A=../build/CloudCode.app
rm -rf $A; mkdir -p $A; cp Info.plist Icon*.png $A/
clang-18 -target arm64-apple-ios15.0 -isysroot "$SDK" -fobjc-arc -Os -Wall -Wno-deprecated-declarations "$@" main.m -o $A/CloudCode \
  -fuse-ld="$LLVM/ld64.lld" -Wl,-platform_version,ios,15.0,16.5 -Wl,-arch,arm64 -Wl,-syslibroot,"$SDK" \
  -framework UIKit -framework Foundation -framework CoreGraphics -framework SafariServices -framework PhotosUI -framework AudioToolbox -framework UserNotifications -framework UniformTypeIdentifiers -framework AVFoundation -framework Speech
"${LDID:-ldid}" -Sapp.entitlements $A/CloudCode
clang-18 -target arm64-apple-ios15.0 -isysroot "$SDK" -fobjc-arc -Os -Wall attention.m -o $A/Attention \
  -fuse-ld="$LLVM/ld64.lld" -Wl,-platform_version,ios,15.0,16.5 -Wl,-arch,arm64 -Wl,-syslibroot,"$SDK" -framework Foundation -framework AudioToolbox -framework UserNotifications
"${LDID:-ldid}" -Sattention.entitlements $A/Attention
S=$A/PlugIns/Share.appex; mkdir -p $S; cp share/Info.plist $S/       # the entry in the share menu
clang-18 -target arm64-apple-ios15.0 -isysroot "$SDK" -fobjc-arc -fapplication-extension -Os -Wall share/main.m -o $S/Share \
  -fuse-ld="$LLVM/ld64.lld" -Wl,-platform_version,ios,15.0,16.5 -Wl,-arch,arm64 -Wl,-syslibroot,"$SDK" -Wl,-e,_NSExtensionMain \
  -framework UIKit -framework Foundation -framework UniformTypeIdentifiers
"${LDID:-ldid}" -Sshare/entitlements.plist $S/Share
if [ -f ../build/Widget ]; then W=$A/PlugIns/Widget.appex; mkdir -p $W; cp widget/Info.plist ../build/Widget $W/; "${LDID:-ldid}" -Swidget/entitlements.plist $W/Widget; fi       # made by widget/build.sh
clang-18 -target arm64-apple-ios15.0 -isysroot "$SDK" -fobjc-arc -Os -Wall -dynamiclib homescreen/refresh.m -o ../build/CloudCodeRefresh.dylib -install_name @rpath/CloudCodeRefresh.dylib \
  -fuse-ld="$LLVM/ld64.lld" -Wl,-platform_version,ios,15.0,16.5 -Wl,-arch,arm64 -Wl,-syslibroot,"$SDK" -framework UIKit -framework Foundation       # optional add-on, see homescreen/refresh.m
"${LDID:-ldid}" -S ../build/CloudCodeRefresh.dylib; cp homescreen/CloudCodeRefresh.plist ../build/
ls -l $A $A/PlugIns
