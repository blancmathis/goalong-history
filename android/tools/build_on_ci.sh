#!/usr/bin/env bash
# Build de Goalong Android sur ci (depuis le Mac). Rien ne se construit sur le Mac.
#   android/tools/build_on_ci.sh LANCEMENT [tâches gradle…]
# Défaut : testDebugUnitTest assembleDebug assembleRelease.
# Espace : /data/stock2t/work/goalong/c1-android/LANCEMENT (place_ok avant). JDK et SDK de Folio en lecture seule.
# La clé (~/.config/goalong-companion) est copiée sur ci le temps du build, puis effacée.
set -euo pipefail
LAUNCH=${1:?lancement}
shift || true
TASKS=${*:-testDebugUnitTest assembleDebug assembleRelease}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
W=/data/stock2t/work/goalong/c1-android
L=$W/$LAUNCH
KEYDIR="$HOME/.config/goalong-companion"

ssh ci "/data/work/bin/place_ok $W >/dev/null && mkdir -p $L/keys && chmod 700 $L/keys"
rsync -a --delete --exclude .gradle --exclude build --exclude app/build --exclude captures "$ROOT/" "ci:$L/android/"
if [ -f "$KEYDIR/goalong-companion.p12" ]; then
  scp -q "$KEYDIR/goalong-companion.p12" "ci:$L/keys/"
  # shellcheck disable=SC1091
  . "$KEYDIR/signing.env"
  printf 'storeFile=%s\nstorePassword=%s\nkeyAlias=%s\nkeyPassword=%s\n' \
    "$L/keys/goalong-companion.p12" "$STORE_PASSWORD" "$KEY_ALIAS" "$STORE_PASSWORD" |
    ssh ci "umask 077; cat > $L/keys/signing.properties"
fi

ssh ci "bash -s" <<EOF
set -uo pipefail
trap 'rm -rf $L/keys' EXIT
F=/data/stock2t/folio-dev
export JAVA_HOME=\$(ls -d \$F/jdk/jdk-17* | head -1)
export PATH=\$JAVA_HOME/bin:\$PATH
export ANDROID_HOME=$W/sdk ANDROID_SDK_ROOT=$W/sdk ANDROID_USER_HOME=$W/androidhome
export GRADLE_USER_HOME=$W/gradle-home GRADLE_RO_DEP_CACHE=\$F/gradle/caches TMPDIR=$W/tmp
export JAVA_TOOL_OPTIONS="-Djava.io.tmpdir=$W/tmp -Djava.net.preferIPv4Stack=true"
[ -f $L/keys/signing.properties ] && export GOALONG_COMPANION_SIGNING=$L/keys/signing.properties
export ROBOLECTRIC_DEPS_DIR=$W/robolectric-jars GOALONG_CAPTURES_DIR=$L/captures
mkdir -p $L/captures
cd $L/android
./gradlew --no-daemon --console=plain $TASKS
rc=\$?
ls -la app/build/outputs/apk/*/ 2>/dev/null
echo "GRADLE_EXIT=\$rc"
exit \$rc
EOF
