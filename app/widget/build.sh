#!/bin/bash
# Compile the home screen widget. It needs Swift, so this runs on the phone itself (apt install swift-5.9.2, about a
# minute). Result: build/Widget, which app/build.sh then puts in the app. Without it the app is built without a widget.
#   PHONE=<ssh name> app/widget/build.sh
set -eo pipefail; cd "$(dirname "$0")"; PHONE="${PHONE:-iphone-x}"
tar -cf - Widget.swift | ssh "$PHONE" 'set -e; rm -rf /tmp/cloud-code-widget; mkdir /tmp/cloud-code-widget; cd /tmp/cloud-code-widget; tar -xf -
/var/jb/usr/lib/llvm-16/bin/swiftc -O -parse-as-library -application-extension -module-name CloudCodeWidget -target arm64-apple-ios15.0 -sdk /var/jb/usr/share/SDKs/iPhoneOS.sdk -module-cache-path cache Widget.swift -o Widget -Xlinker -e -Xlinker _NSExtensionMain'
mkdir -p ../../build; scp -q "$PHONE:/tmp/cloud-code-widget/Widget" ../../build/Widget; ssh "$PHONE" 'rm -rf /tmp/cloud-code-widget'; ls -l ../../build/Widget
