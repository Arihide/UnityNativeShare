#!/bin/bash
# Rebuilds Plugins/NativeShare/Android/NativeShare.aar from the sources in this folder.
#
# Upstream builds this AAR in Android Studio. This script exists so the fork can be rebuilt without
# it: it recompiles classes.jar and keeps AndroidManifest.xml / res / R.txt / proguard.txt from the
# AAR already committed to the repo, so it is only valid as long as no resources are added, removed
# or renamed. If you touch anything under res/, rebuild with Gradle instead and refresh R.txt.
#
# Usage:  ./build-aar.sh
# Override the toolchain if needed:
#   JAVA_HOME=... ANDROID_JAR=/path/to/android.jar ./build-aar.sh
set -euo pipefail

SRC="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
REPO="$( cd "$SRC/../.." && pwd )"
AAR="$REPO/Plugins/NativeShare/Android/NativeShare.aar"
WORK="$SRC/.build"

# Unity ships a JDK; fall back to whatever is on PATH.
if [ -z "${JAVA_HOME:-}" ]; then
	for CANDIDATE in /Applications/Unity/Hub/Editor/*/PlaybackEngines/AndroidPlayer/OpenJDK; do
		[ -x "$CANDIDATE/bin/javac" ] && JAVA_HOME="$CANDIDATE" && break
	done
fi
JAVAC="${JAVA_HOME:+$JAVA_HOME/bin/}javac"
JAR="${JAVA_HOME:+$JAVA_HOME/bin/}jar"

if [ -z "${ANDROID_JAR:-}" ]; then
	SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
	ANDROID_JAR="$( ls -1 "$SDK"/platforms/android-*/android.jar 2>/dev/null | sort -V | tail -1 )"
fi
[ -f "$ANDROID_JAR" ] || { echo "android.jar not found; set ANDROID_JAR" >&2; exit 1; }

echo "javac:       $($JAVAC -version 2>&1)"
echo "android.jar: $ANDROID_JAR"

rm -rf "$WORK"
mkdir -p "$WORK/classes" "$WORK/gen/com/yasirkula/unity" "$WORK/aar"

# Unpack the committed AAR so that everything except classes.jar is carried over untouched.
unzip -q -o "$AAR" -d "$WORK/aar"

# The AAR intentionally ships no R class: the consuming app regenerates it from R.txt. Synthesize one
# just for compilation and drop it from the jar afterwards.
# The fields MUST NOT be final. A library's resource ids aren't known until the app is built, so AGP
# emits non-final fields and call sites reference them with getstatic. Declaring them final would let
# javac inline the placeholder ids below into the call sites, and every lookup would then resolve to
# the wrong resource at runtime.
{
	echo "package com.yasirkula.unity;"
	echo "public final class R {"
	for TYPE in $( awk '{print $2}' "$WORK/aar/R.txt" | sort -u ); do
		echo "	public static final class $TYPE {"
		awk -v t="$TYPE" '$2 == t { print "		public static int " $3 " = " $4 ";" }' "$WORK/aar/R.txt"
		echo "	}"
	done
	echo "}"
} > "$WORK/gen/com/yasirkula/unity/R.java"

# Java 8 bytecode, matching what upstream's build.gradle produces (sourceCompatibility 1.8).
"$JAVAC" \
	-source 8 -target 8 -encoding UTF-8 -nowarn \
	-bootclasspath "$ANDROID_JAR" \
	-classpath "$ANDROID_JAR" \
	-d "$WORK/classes" \
	"$SRC"/java/com/yasirkula/unity/*.java \
	"$WORK/gen/com/yasirkula/unity/R.java"

rm -f "$WORK/classes/com/yasirkula/unity/R.class" "$WORK/classes/com/yasirkula/unity/R\$"*.class

# cfM: no META-INF/MANIFEST.MF, matching the jar AGP produces for this AAR.
rm -f "$WORK/aar/classes.jar"
( cd "$WORK/classes" && "$JAR" cfM "$WORK/aar/classes.jar" com )

rm -f "$AAR"
( cd "$WORK/aar" && zip -q -r -X "$AAR" . )
rm -rf "$WORK"

echo "Built $AAR"
