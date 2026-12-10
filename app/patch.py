import re, glob, os
m = 'android/app/src/main/AndroidManifest.xml'
s = open(m).read()
s = s.replace('<application', '<uses-permission android:name="android.permission.INTERNET"/>\n    <uses-permission android:name="android.permission.READ_MEDIA_IMAGES"/>\n    <uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE" android:maxSdkVersion="32"/>\n    <application', 1)
s = re.sub(r'android:label="[^"]*"', 'android:label="SmileyON"', s, count=1)
s = s.replace('</activity>', '<intent-filter><action android:name="android.intent.action.VIEW"/><category android:name="android.intent.category.DEFAULT"/><category android:name="android.intent.category.BROWSABLE"/><data android:scheme="smileyon" android:host="auth"/></intent-filter>\n        </activity>', 1)
open(m, 'w').write(s)
for g in ['android/app/build.gradle', 'android/app/build.gradle.kts']:
  if os.path.exists(g):
    t = open(g).read(); t = re.sub(r'minSdk(Version)?\s*=?\s*flutter\.minSdkVersion', 'minSdk = 24' if g.endswith('.kts') else 'minSdkVersion 24', t); open(g, 'w').write(t)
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
