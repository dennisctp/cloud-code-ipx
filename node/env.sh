# Shared by setup.sh and make.sh: compile on Linux (x64), run on iOS (arm64).
SDK="${SDK:-/opt/theos/sdks/iPhoneOS16.5.sdk}"       # 16.5 is needed: older SDKs have a libc++ too old for Node 22
SDK_VER="${SDK_VER:-16.5}"
IOS_MIN=15.0
LLVM="${LLVM:-/usr/lib/llvm-18/bin}"
BUILD="${BUILD:-$HOME/node-build}"                   # keep this on a Linux disk, not under /mnt
NODE_VERSION=v22.19.0
[ -d "$SDK" ] || { echo "iOS SDK not found: $SDK (set SDK=...)"; exit 1; }
export IPHONEOS_DEPLOYMENT_TARGET="$IOS_MIN" CCACHE_DIR="${CCACHE_DIR:-$HOME/.ccache}" CCACHE_MAXSIZE=5G
export CC="ccache clang-18 -target arm64-apple-ios$IOS_MIN -isysroot $SDK"
export CXX="ccache clang++-18 -target arm64-apple-ios$IOS_MIN -isysroot $SDK -std=gnu++20 -stdlib=libc++"
export CC_host="ccache clang-18 -D_GNU_SOURCE" CXX_host="ccache clang++-18 -std=gnu++20 -D_GNU_SOURCE"
export AR="llvm-ar-18" AR_host="ar" RANLIB="llvm-ranlib-18"      # GNU ar writes no index for iOS objects
export LDFLAGS="-target arm64-apple-ios$IOS_MIN -isysroot $SDK -stdlib=libc++ -fuse-ld=$LLVM/ld64.lld -Wl,-platform_version,ios,$IOS_MIN,$SDK_VER -Wl,-arch,arm64 -Wl,-syslibroot,$SDK"
export LDFLAGS_host="-fuse-ld=$LLVM/ld.lld"          # lld accepts static libraries in any order; GNU ld does not
export GYP_DEFINES="target_arch=arm64 host_arch=x64 host_os=linux target_os=ios"
