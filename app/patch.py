import re, glob, os, sys
m = 'android/app/src/main/AndroidManifest.xml'
s = open(m).read()
# Each permission is added once, so running patch.py again on an already patched project (the local scratch project) adds nothing twice
for perm in ['android.permission.INTERNET"/>', 'android.permission.READ_MEDIA_IMAGES"/>', 'android.permission.READ_EXTERNAL_STORAGE" android:maxSdkVersion="32"/>']:
    if perm.split('"')[0] + '"' not in s:
        s = s.replace('<application', '<uses-permission android:name="' + perm + '\n    <application', 1)
# Android 14+: with READ_MEDIA_VISUAL_USER_SELECTED declared, "selected photos" is reported by photo_manager as limited (not full), so nothing is pruned; added once
if 'READ_MEDIA_VISUAL_USER_SELECTED' not in s:
    s = s.replace('<application', '<uses-permission android:name="android.permission.READ_MEDIA_VISUAL_USER_SELECTED"/>\n    <application', 1)
# The label comes from the smyLabel placeholder (Gradle file below): SmileyON in release, "SmileyON בדיקה" in the local debug/profile builds
s = re.sub(r'android:label="[^"]*"', 'android:label="${smyLabel}"', s, count=1)
# Checked before anything is written: a manifest without the label, or a project without an app Gradle file, would otherwise pass every check below (they only run on a Gradle file that exists) and build with the wrong label, without a word.
if 'android:label="${smyLabel}"' not in s:
    sys.exit('patch.py: FAILED to set android:label="${smyLabel}" in ' + m + ': no android:label="..." found; the Flutter template changed, update patch.py')
if not (os.path.exists('android/app/build.gradle') or os.path.exists('android/app/build.gradle.kts')):
    sys.exit('patch.py: FAILED: no android/app/build.gradle or build.gradle.kts found, so signing, minify and the .dev variant cannot be set; the Flutter template changed, update patch.py')
if 'android:scheme="smileyon"' not in s: s = s.replace('</activity>', '<intent-filter><action android:name="android.intent.action.VIEW"/><category android:name="android.intent.category.DEFAULT"/><category android:name="android.intent.category.BROWSABLE"/><data android:scheme="smileyon" android:host="auth"/></intent-filter>\n        </activity>', 1)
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
    # Local debug/profile builds (flutter run on a phone from this Mac) are a separate app, app.smileyon.smileyon_app.dev, labelled "SmileyON בדיקה": they are signed with
    # the Mac's own debug key, so they could never install over the Cloud Build release (other key), and the signing keystore must not leave GCP. Release is unchanged.
    # Flutter's plugin creates "profile" with initWith(debug) when it is applied, before this block runs, so debug's settings do not reach it: both are set here. Added once.
    if 'applicationIdSuffix' not in t:
        kts = g.endswith('.kts')
        bt = ('getByName("debug") { applicationIdSuffix = ".dev"; versionNameSuffix = "-dev"; manifestPlaceholders["smyLabel"] = "SmileyON בדיקה" }\n        getByName("profile") { applicationIdSuffix = ".dev"; versionNameSuffix = "-dev"; manifestPlaceholders["smyLabel"] = "SmileyON בדיקה" }' if kts else
              "debug { applicationIdSuffix '.dev'; versionNameSuffix '-dev'; manifestPlaceholders.smyLabel = 'SmileyON בדיקה' }\n        profile { applicationIdSuffix '.dev'; versionNameSuffix '-dev'; manifestPlaceholders.smyLabel = 'SmileyON בדיקה' }")
        t = re.sub(r'(\n([ \t]*)buildTypes \{[^\n]*\n)', lambda m: m.group(1) + m.group(2) + '    ' + bt.replace('\n        ', '\n' + m.group(2) + '    ') + '\n', t, count=1)
        dl = 'manifestPlaceholders["smyLabel"] = "SmileyON"' if kts else "manifestPlaceholders.smyLabel = 'SmileyON'"
        t = re.sub(r'(\n([ \t]*)defaultConfig \{[^\n]*\n)', lambda m: m.group(1) + m.group(2) + '    ' + dl + '\n', t, count=1)
    # All edits must be there: a changed template would otherwise leave the build signed with a new key, shrunk, or without the label, without a word. Stop the build instead.
    if 'smyLabel"] = "SmileyON"' not in t and "smyLabel = 'SmileyON'" not in t or 'applicationIdSuffix' not in t:
        sys.exit('patch.py: FAILED to add the .dev variant / smyLabel to ' + g + ': no "defaultConfig {" or "buildTypes {" found; the Flutter template changed, update patch.py')
    if 'SMY_KEYSTORE' not in t:
        sys.exit('patch.py: FAILED to add the signingConfigs entry (SMY_KEYSTORE) to ' + g + ': no "buildTypes {" found; the Flutter template changed, update patch.py')
    if ('isMinifyEnabled = false' if g.endswith('.kts') else 'minifyEnabled false') not in t:
        sys.exit('patch.py: FAILED to turn off minify/shrink in ' + g + ': no "release {" on the line after "buildTypes {"; the Flutter template changed, update patch.py')
    open(g, 'w').write(t)
p = 'ios/Runner/Info.plist'
t = open(p).read()
add = '<key>NSPhotoLibraryUsageDescription</key><string>SmileyON סורקת את הגלריה על המכשיר כדי לבחור את התמונות הטובות ביותר</string>\n\t<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLSchemes</key><array><string>smileyon</string></array></dict></array>\n\t'
if 'NSPhotoLibraryUsageDescription' not in t: t = t.replace('<key>CFBundleDevelopmentRegion</key>', add + '<key>CFBundleDevelopmentRegion</key>', 1)
open(p, 'w').write(t)
pf = 'ios/Podfile'
if os.path.exists(pf):
    t = open(pf).read(); t = re.sub(r"#?\s*platform :ios, '[^']*'", "platform :ios, '15.5'", t, count=1); open(pf, 'w').write(t)
gp = 'android/gradle.properties'
if os.path.exists(gp):
    t = open(gp).read()
    if 'flutterLitert.bundleGpuAccelerator' not in t:
        open(gp, 'w').write(t.rstrip('\n') + '\nflutterLitert.bundleGpuAccelerator=false\n')
