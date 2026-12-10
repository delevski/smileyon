import re, glob, os, sys
m = 'android/app/src/main/AndroidManifest.xml'
s = open(m).read()
s = s.replace('<application', '<uses-permission android:name="android.permission.INTERNET"/>\n    <uses-permission android:name="android.permission.READ_MEDIA_IMAGES"/>\n    <uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE" android:maxSdkVersion="32"/>\n    <application', 1)
# Android 14+: with READ_MEDIA_VISUAL_USER_SELECTED declared, "selected photos" is reported by photo_manager as limited (not full), so nothing is pruned; added once
if 'READ_MEDIA_VISUAL_USER_SELECTED' not in s:
    s = s.replace('<application', '<uses-permission android:name="android.permission.READ_MEDIA_VISUAL_USER_SELECTED"/>\n    <application', 1)
s = re.sub(r'android:label="[^"]*"', 'android:label="SmileyON"', s, count=1)
s = s.replace('</activity>', '<intent-filter><action android:name="android.intent.action.VIEW"/><category android:name="android.intent.category.DEFAULT"/><category android:name="android.intent.category.BROWSABLE"/><data android:scheme="smileyon" android:host="auth"/></intent-filter>\n        </activity>', 1)
open(m, 'w').write(s)
for g in ['android/app/build.gradle', 'android/app/build.gradle.kts']:
  if os.path.exists(g):
    t = open(g).read(); t = re.sub(r'minSdk(Version)?\s*=?\s*flutter\.minSdkVersion', 'minSdk = 24' if g.endswith('.kts') else 'minSdkVersion 24', t)
    # Sign with the keystore build.sh restored from the bucket (SMY_KEYSTORE). Without this Gradle looks under Java's user.home, not $HOME, finds nothing and makes a new debug key on every build, so no build installs over the previous one.
    if 'SMY_KEYSTORE' not in t:
        sc = ('signingConfigs { getByName("debug") { val ks = System.getenv("SMY_KEYSTORE"); if (ks != null && file(ks).exists()) { storeFile = file(ks); storePassword = "android"; keyAlias = "androiddebugkey"; keyPassword = "android" } } }'
              if g.endswith('.kts') else
              "signingConfigs { debug { def ks = System.getenv('SMY_KEYSTORE'); if (ks && file(ks).exists()) { storeFile file(ks); storePassword 'android'; keyAlias 'androiddebugkey'; keyPassword 'android' } } }")
        t = re.sub(r'(\n[ \t]*)buildTypes \{', lambda m: m.group(1) + sc + m.group(1) + 'buildTypes {', t, count=1)
    # No R8 minification and no resource shrinking in release (Flutter's Gradle plugin turns both on for every release build). 0.11.1 reported no face on any photo and nobody
    # could see why; ML Kit's AARs ship their own keep rules, but whether they cover everything its bundled face detector needs was not established, so this rules shrinking out.
    # The plugin sets both when it is applied, before the android block is evaluated, so the values set here win. Added once.
    if 'isMinifyEnabled = false' not in t and 'minifyEnabled false' not in t:
        off = 'isMinifyEnabled = false; isShrinkResources = false' if g.endswith('.kts') else 'minifyEnabled false; shrinkResources false'
        t = re.sub(r'(buildTypes \{\s*\n([ \t]*)release \{[^\n]*\n)', lambda m: m.group(1) + m.group(2) + '    ' + off + '\n', t, count=1)
    # Both edits must be there: a changed template would otherwise leave the build signed with a new key or shrunk, without a word. Stop the build instead.
    if 'SMY_KEYSTORE' not in t:
        sys.exit('patch.py: FAILED to add the signingConfigs entry (SMY_KEYSTORE) to ' + g + ': no "buildTypes {" found; the Flutter template changed, update patch.py')
    if ('isMinifyEnabled = false' if g.endswith('.kts') else 'minifyEnabled false') not in t:
        sys.exit('patch.py: FAILED to turn off minify/shrink in ' + g + ': no "release {" on the line after "buildTypes {"; the Flutter template changed, update patch.py')
    open(g, 'w').write(t)
p = 'ios/Runner/Info.plist'
t = open(p).read()
add = '<key>NSPhotoLibraryUsageDescription</key><string>SmileyON סורקת את הגלריה על המכשיר כדי לבחור את התמונות הטובות ביותר</string>\n\t<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLSchemes</key><array><string>smileyon</string></array></dict></array>\n\t'
t = t.replace('<key>CFBundleDevelopmentRegion</key>', add + '<key>CFBundleDevelopmentRegion</key>', 1)
open(p, 'w').write(t)
pf = 'ios/Podfile'
if os.path.exists(pf):
    t = open(pf).read(); t = re.sub(r"#?\s*platform :ios, '[^']*'", "platform :ios, '15.5'", t, count=1); open(pf, 'w').write(t)
gp = 'android/gradle.properties'
if os.path.exists(gp):
    t = open(gp).read()
    if 'flutterLitert.bundleGpuAccelerator' not in t:
        open(gp, 'w').write(t.rstrip('\n') + '\nflutterLitert.bundleGpuAccelerator=false\n')
