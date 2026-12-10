#!/bin/bash
# src/ の文法からパーザ (Main: 拡張C→SC, SCMain: SC→拡張C) をビルドして build/ に置く
#
#   bash build.sh
#   java -cp $CLASSPATH:build Main < src/hello.tc
set -e
cd "$(dirname "$0")"
RATS_CP="${RATS_CP:-/usr/share/java/rats-runtime.jar:/usr/share/java/rats.jar}"
rm -rf build && mkdir build
cp src/TascellC.rats src/SCParser.rats src/Main.java src/SCMain.java build/
cd build
java -cp "$RATS_CP" xtc.parser.Rats TascellC.rats >/dev/null
java -cp "$RATS_CP" xtc.parser.Rats SCParser.rats >/dev/null
javac -nowarn -encoding UTF-8 -cp "$RATS_CP" TascellC.java SCParser.java Main.java SCMain.java
echo 'build/ にビルドしました (例: java -cp $CLASSPATH:build Main < src/hello.tc)'
