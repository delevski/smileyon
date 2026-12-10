#!/bin/bash
# Builds the Flutter project: generates android/ios scaffolding, patches permissions and deep link, builds a release APK.
set -e
SRC=$(pwd); W=/workspace/app; mkdir -p $W && cd $W
flutter create --platforms=android,ios --org app.smileyon --project-name smileyon_app . > /dev/null
rm -rf lib && cp -r $SRC/lib lib && cp $SRC/pubspec.yaml pubspec.yaml
rm -rf assets && cp -r $SRC/assets assets
python3 $SRC/patch.py
flutter pub get
mkdir -p $HOME/.android; if [ -s /workspace/ks/debug.keystore ]; then cp /workspace/ks/debug.keystore $HOME/.android/debug.keystore; else keytool -genkey -v -keystore $HOME/.android/debug.keystore -storepass android -alias androiddebugkey -keypass android -keyalg RSA -keysize 2048 -validity 10000 -dname 'CN=Android Debug,O=Android,C=US' > /dev/null 2>&1 || true; fi
export SMY_KEYSTORE=$HOME/.android/debug.keystore
if [ "$1" != "noapk" ]; then flutter build apk --release --target-platform android-arm,android-arm64; fi
# The APK must be signed with the restored keystore, or it will not install over the previous build. Compare the public certificate fingerprints and stop the build (nothing is published) when they differ.
APK=build/app/outputs/flutter-apk/app-release.apk
if [ -f $APK ]; then
  KF=$(keytool -list -v -keystore $SMY_KEYSTORE -storepass android -alias androiddebugkey 2>/dev/null | grep 'SHA256:' | head -1 | sed 's/.*SHA256://' | tr -d ': \t' | tr 'A-F' 'a-f')
  AS=$(ls ${ANDROID_HOME:-${ANDROID_SDK_ROOT:-/opt/android-sdk-linux}}/build-tools/*/apksigner 2>/dev/null | tail -1)
  AF=$([ -n "$AS" ] && $AS verify --print-certs $APK 2>/dev/null | grep 'Signer #1 certificate SHA-256' | awk '{print $NF}' | tr 'A-F' 'a-f')
  echo "signing check: keystore cert sha256=$KF apk cert sha256=$AF"
  if [ -z "$KF" ] || [ -z "$AF" ] || [ "$KF" != "$AF" ]; then echo "signing check FAILED: the APK is not signed with the restored keystore"; exit 1; fi
fi
mkdir -p /workspace/out && cp $HOME/.android/debug.keystore /workspace/out/debug.keystore 2>/dev/null || touch /workspace/out/debug.keystore; mkdir -p /workspace/out && [ -f build/app/outputs/flutter-apk/app-release.apk ] && cp build/app/outputs/flutter-apk/app-release.apk /workspace/out/smileyon.apk || true
rm -rf build .dart_tool && cd /workspace && tar czf out/smileyon-flutter-project.tgz -C app --exclude=.git . && ls -la out
