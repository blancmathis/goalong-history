#!/usr/bin/env bash
# Captures de chaque écran sur un émulateur sans fenêtre, sur ci (lancé par ssh, jamais sur le Mac).
#   ssh ci 'bash -s' < android/tools/emulator_captures.sh LANCEMENT   (ou : bash emulator_captures.sh LANCEMENT sur ci)
# Serveur adb à part (port 5137) et appareil nommé (-s emulator-5580) : aucun autre appareil n'est touché.
set -uo pipefail
LAUNCH=${1:?lancement}
W=/data/stock2t/work/goalong/c1-android
L=$W/$LAUNCH
OUT=$L/captures
APK=$L/android/app/build/outputs/apk/debug/app-debug.apk
/data/work/bin/place_ok $W >/dev/null || exit 1
F=/data/stock2t/folio-dev
export JAVA_HOME=$(ls -d $F/jdk/jdk-17* | head -1)
export ANDROID_HOME=$W/sdk ANDROID_SDK_ROOT=$W/sdk ANDROID_USER_HOME=$W/androidhome ANDROID_AVD_HOME=$W/avd TMPDIR=$W/tmp
export ANDROID_ADB_SERVER_PORT=5137
ADB="$W/sdk/platform-tools/adb -P 5137 -s emulator-5580"
PKG=ai.goalong.companion
rm -rf "$OUT"; mkdir -p "$OUT" "$W/avd/goalong.avd"

cat > $W/avd/goalong.ini <<EOF
avd.ini.encoding=UTF-8
path=$W/avd/goalong.avd
target=android-35
EOF
cat > $W/avd/goalong.avd/config.ini <<EOF
AvdId=goalong
avd.ini.displayname=goalong
abi.type=x86_64
hw.cpu.arch=x86_64
image.sysdir.1=system-images/android-35/google_apis/x86_64/
tag.id=google_apis
tag.display=Google APIs
hw.lcd.width=1080
hw.lcd.height=2400
hw.lcd.density=420
hw.ramSize=3072
disk.dataPartition.size=4G
hw.keyboard=yes
hw.gpu.enabled=yes
hw.gpu.mode=swiftshader_indirect
hw.initialOrientation=portrait
showDeviceFrame=no
EOF

python3 $L/android/tools/mock_mac.py --port 47731 --mac-name "MacBook de test" > $OUT/mock.log 2>&1 &
MOCK=$!
$W/sdk/emulator/emulator -avd goalong -port 5580 -no-window -no-audio -no-boot-anim -no-snapshot -wipe-data \
  -gpu swiftshader_indirect -accel on > $OUT/emulator.log 2>&1 &
EMU=$!
cleanup() {
  $ADB emu kill >/dev/null 2>&1 || true
  sleep 3; kill $EMU 2>/dev/null || true
  kill $MOCK 2>/dev/null || true
  $W/sdk/platform-tools/adb -P 5137 kill-server >/dev/null 2>&1 || true
}
trap cleanup EXIT

timeout 300 $ADB wait-for-device || { echo "émulateur absent"; tail -30 $OUT/emulator.log; exit 2; }
for i in $(seq 1 150); do
  [ "$($ADB shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ] && break; sleep 2
done
echo "démarré après ~$((i*2)) s"
for k in window_animation_scale transition_animation_scale animator_duration_scale; do $ADB shell settings put global $k 0; done
$ADB shell settings put system screen_off_timeout 1800000
$ADB shell input keyevent KEYCODE_WAKEUP; $ADB shell wm dismiss-keyguard 2>/dev/null || true

shot() { sleep ${2:-2}; $ADB exec-out screencap -p > "$OUT/$1.png"; echo "capture $1"; }
tap_text() {
  $ADB shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  $ADB pull /sdcard/ui.xml $OUT/ui.xml >/dev/null 2>&1
  xy=$(python3 - "$1" "$OUT/ui.xml" <<'PY'
import re, sys, xml.etree.ElementTree as ET
want, path = sys.argv[1], sys.argv[2]
hits = [n for n in ET.parse(path).iter("node") if n.get("text") == want or n.get("content-desc") == want]
if hits:
    x1, y1, x2, y2 = map(int, re.findall(r"\d+", hits[-1].get("bounds")))
    print((x1 + x2) // 2, (y1 + y2) // 2)
PY
)
  if [ -z "$xy" ]; then echo "introuvable : $1"; return 1; fi
  $ADB shell input tap $xy
}

$ADB install -r "$APK" >/dev/null && echo "apk installée"
$ADB shell appops set $PKG GET_USAGE_STATS allow
# Un peu d'usage sur l'émulateur, pour l'envoi.
$ADB shell am start -a android.settings.SETTINGS >/dev/null; sleep 3
$ADB shell am start -n $PKG/.MainActivity >/dev/null
shot 01-relier 4
$ADB shell "am start -a android.intent.action.VIEW -d 'goalong-link://pair?v=1&host=10.0.2.2&port=47731&code=ABCDEFGH&mac=MacBook%20de%20test' $PKG" >/dev/null
shot 02-relier-confirmer 3
tap_text "Relier"
shot 03-aujourdhui 5
$ADB shell am start -n $PKG/.MainActivity --es goalong.tab LIMITS >/dev/null
shot 04-limites 3
tap_text "Pause 5 min"
shot 05-pause-mot-de-passe 2
tap_text "Mot de passe Goalong"; sleep 1
$ADB shell input text Test123
$ADB shell input keyevent KEYCODE_BACK; sleep 1
tap_text "Valider"
shot 06-mot-de-passe-faux 3
tap_text "Annuler"; sleep 1
tap_text "Pause 15 min"; sleep 2
tap_text "Mot de passe Goalong"; sleep 1
$ADB shell input text test123
$ADB shell input keyevent KEYCODE_BACK; sleep 1
tap_text "Valider"
shot 07-pause-appliquee 3
$ADB shell am start -n $PKG/.MainActivity --es goalong.tab PLAN >/dev/null
shot 08-a-faire 3
$ADB shell am start -n $PKG/.MainActivity --es goalong.tab SETTINGS >/dev/null
sleep 2
tap_text "Envoyer maintenant"
shot 09-reglages 5
curl -s http://127.0.0.1:47731/__mock/usage > $OUT/usage-recu.json
python3 - $OUT/usage-recu.json <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
days = d.get("days", [])
print("usage reçu par le faux Mac :", d.get("device"), len(days), "jour(s)", [(x["day"], x.get("screenOnSeconds"), len(x.get("apps", []))) for x in days[-2:]])
PY
$ADB shell am start -n $PKG/.MainActivity --es goalong.tab TODAY >/dev/null
tap_text "Actualiser" || true
shot 10-aujourdhui-avec-telephone 4
tap_text "Retirer la liaison" || true
$ADB shell am start -n $PKG/.MainActivity --es goalong.tab SETTINGS >/dev/null; sleep 2
$ADB shell input swipe 540 1800 540 600 300; sleep 1
tap_text "Retirer la liaison"
shot 11-retirer-confirmer 2
tap_text "Annuler"
$ADB shell "cmd uimode night yes"; sleep 2
$ADB shell am start -n $PKG/.MainActivity --es goalong.tab LIMITS >/dev/null
shot 12-limites-sombre 4
$ADB shell "cmd uimode night no"
$ADB logcat -d -b crash > $OUT/crash.log 2>&1
echo "plantages : $(grep -c "$PKG" $OUT/crash.log || true)"
ls -la $OUT
