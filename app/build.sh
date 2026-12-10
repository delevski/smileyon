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
if [ "$1" != "noapk" ]; then flutter build apk --release --target-platform android-arm,android-arm64; fi
mkdir -p /workspace/out && cp $HOME/.android/debug.keystore /workspace/out/debug.keystore 2>/dev/null || touch /workspace/out/debug.keystore; mkdir -p /workspace/out && [ -f build/app/outputs/flutter-apk/app-release.apk ] && cp build/app/outputs/flutter-apk/app-release.apk /workspace/out/smileyon.apk || true
rm -rf build .dart_tool && cd /workspace && tar czf out/smileyon-flutter-project.tgz -C app --exclude=.git . && ls -la out
