#!/bin/bash
# 拡張C ↔ 拡張SC パーザのテスト
#
#   [1] 往復変換   src/*.tc を C→SC→C→SC と変換し、SC が一致すること (不動点)。
#   [2] 意味の検証 tests/expr.tc を gcc で直接ビルドした結果を正解とし、
#                  「C→SC→sc2c→gcc」「C→SC→C→gcc」の実行結果が一致すること。
#   [3] ランダム   tests/Fuzz.java でランダムなプログラムを生成し、[2] と同じ 3 通りを比べる。
#                  シードは FUZZ_SEEDS、関数の数は FUZZ_COUNT で変えられる。
#   [4] サンプル   src/*.tc をすべて Tascell のルールで sc2c に通し、
#                  sc2c がエラーを埋め込んでいないこと、gcc でコンパイルできることを確かめる。
#                  ファイル中の「// RUN: <引数> => <期待値>」の行ごとに、
#                  ワーカランタイムとリンクして 1, 2, 4 ワーカで実行し、結果を確かめる。
#   [5] 拒否       tests/reject/ の入力 (未対応・不正な構文) が、黙って変換されずに
#                  パースエラーになること。*.tc は C→SC、*.sc は SC→C で試す。
#
# 注意: sc2c はルールに合わない入力でも終了コード 0 を返し、生成した C の中に
#       「/* Error ... */」や「no_match」を埋め込むだけなので、それを検査している。
#
# 必要なもの: Java, Rats! (rats.jar), gcc, clisp, ビルド済みの sc-tascell (c2scpp)
# 環境変数 SC_PREFIX で sc-tascell の場所を指定する (既定: /opt/sc-tascell)。

set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/tests/out"
SC_PREFIX="${SC_PREFIX:-/opt/sc-tascell}"
export SC_PREFIX SC_PATH="$SC_PREFIX/bin" SC_CMDLINE="$SC_PREFIX/src/sc-cmdline.lsp"
export SC_LISP="${SC_LISP:-clisp}" SC_LISP_PATH="${SC_LISP_PATH:-$(command -v clisp)}"
export PATH="$SC_PREFIX/bin:$PATH"
RATS_CP="${RATS_CP:-/usr/share/java/rats-runtime.jar:/usr/share/java/rats.jar}"
FUZZ_SEEDS="${FUZZ_SEEDS:-1 2 3 4 5}"
FUZZ_COUNT="${FUZZ_COUNT:-60}"
unset JAVA_TOOL_OPTIONS

PASS=0; FAIL=0
ok() { echo "  ok   $*"; PASS=$((PASS + 1)); }
ng() { echo "  FAIL $*"; FAIL=$((FAIL + 1)); }

rm -rf "$OUT/build" "$OUT/work"; mkdir -p "$OUT/build" "$OUT/work"

# ---- パーザのビルド ----
echo "== build"
cp "$ROOT"/src/{TascellC.rats,SCParser.rats,Main.java,SCMain.java} "$ROOT/tests/Fuzz.java" "$OUT/build/"
(
  cd "$OUT/build" &&
  java -cp "$RATS_CP" xtc.parser.Rats TascellC.rats >/dev/null &&
  java -cp "$RATS_CP" xtc.parser.Rats SCParser.rats >/dev/null &&
  javac -nowarn -encoding UTF-8 -cp "$RATS_CP" TascellC.java Main.java SCParser.java SCMain.java Fuzz.java 2>&1 | grep -v '^Note'
)
for c in Main SCMain Fuzz; do [ -f "$OUT/build/$c.class" ] || { echo "build failed"; exit 1; }; done
CP="$RATS_CP:$OUT/build"
c2sc()  { java -cp "$CP" Main; }
sc2tc() { java -cp "$CP" SCMain; }

# sc2c で SC → C。入力と同じディレクトリに出力される。clisp が標準入力を読まないよう /dev/null をつなぐ
run_sc2c() { (cd "$(dirname "$1")" && sc2c "$@" >"$(basename "$1").log" 2>&1 </dev/null); }

# sc2c が生成した C にエラーが埋め込まれていないか
SC2C_ERR='/\* ?Error|no_match|no-match'

# ---- [1] 往復変換 ----
echo "== [1] round trip (C -> SC -> C -> SC)"
for src in "$ROOT"/src/*.tc; do
  n=$(basename "$src" .tc); w="$OUT/work/$n"
  if ! c2sc <"$src" >"$w.sc" 2>"$w.err"; then ng "$n: C->SC: $(head -1 "$w.err")"; continue; fi
  if ! sc2tc <"$w.sc" >"$w.rt.tc" 2>"$w.err"; then ng "$n: SC->C: $(head -1 "$w.err")"; continue; fi
  if ! c2sc <"$w.rt.tc" >"$w.sc2" 2>"$w.err"; then ng "$n: 再パース: $(head -1 "$w.err")"; continue; fi
  if cmp -s "$w.sc" "$w.sc2"; then
    d=$(diff -w "$src" "$w.rt.tc" | grep -c '^[<>]')
    if [ "$d" -gt 0 ]; then
      ok "$n (元の .tc との差分 $d 行: diff -w src/$n.tc tests/out/work/$n.rt.tc)"
    else
      ok "$n"
    fi
  else
    ng "$n: SC が一致しない"; diff "$w.sc" "$w.sc2" | head -5
  fi
done

# ---- 3 通りのビルドを比べる ([2] と [3] で使う) ----
# $1: ラベル  $2: 拡張C のファイル
# 正解 = gcc で直接ビルドした実行結果
compare3() {
  local label="$1" src="$2" w="$OUT/work/$1"
  mkdir -p "$w"
  { echo '#include <stdio.h>'; cat "$src"; } >"$w/ref.c"
  if ! gcc -w -o "$w/ref" "$w/ref.c" 2>"$w/ref.err" || ! "$w/ref" >"$w/expected"; then
    ng "$label: gcc で直接ビルド・実行できない ($w/ref.err)"; return
  fi
  if ! c2sc <"$src" >"$w/body.sc" 2>"$w/err"; then ng "$label: C->SC: $(head -1 "$w/err")"; return; fi

  # (1) C -> SC -> sc2c -> gcc
  { echo '(c-exp "#include <stdio.h>")'; cat "$w/body.sc"; } >"$w/prog.sc"
  if ! run_sc2c "$w/prog.sc" || [ ! -f "$w/prog.c" ]; then
    ng "$label: sc2c が失敗 ($w/prog.sc.log)"
  elif grep -qE "$SC2C_ERR" "$w/prog.c"; then
    ng "$label: sc2c がエラーを埋め込んだ: $(grep -m1 -E "$SC2C_ERR" "$w/prog.c" | cut -c1-100)"
  elif ! gcc -w -o "$w/viasc" "$w/prog.c" 2>"$w/viasc.err"; then
    ng "$label: sc2c の出力を gcc でビルドできない: $(grep -m1 error "$w/viasc.err")"
  elif ! "$w/viasc" >"$w/viasc.out" || ! cmp -s "$w/expected" "$w/viasc.out"; then
    ng "$label: C -> SC -> sc2c -> gcc の結果が違う"; diff "$w/expected" "$w/viasc.out" | head -6
  else
    ok "$label: C -> SC -> sc2c -> gcc"
  fi

  # (2) C -> SC -> C -> gcc
  if ! sc2tc <"$w/body.sc" >"$w/rt.tc" 2>"$w/err"; then
    ng "$label: SC->C: $(head -1 "$w/err")"
  elif ! { echo '#include <stdio.h>'; cat "$w/rt.tc"; } >"$w/rt.c" || ! gcc -w -o "$w/rt" "$w/rt.c" 2>"$w/rt.err"; then
    ng "$label: SC->C の出力を gcc でビルドできない: $(grep -m1 error "$w/rt.err")"
  elif ! "$w/rt" >"$w/rt.out" || ! cmp -s "$w/expected" "$w/rt.out"; then
    ng "$label: C -> SC -> C -> gcc の結果が違う"; diff "$w/expected" "$w/rt.out" | head -6
  else
    ok "$label: C -> SC -> C -> gcc"
  fi
}

# ---- [2] 意味の検証 ----
echo "== [2] semantics (tests/expr.tc)"
compare3 expr "$ROOT/tests/expr.tc"

# ---- [3] ランダム差分テスト ----
echo "== [3] random programs (seeds: $FUZZ_SEEDS, $FUZZ_COUNT functions each)"
for seed in $FUZZ_SEEDS; do
  f="$OUT/work/fuzz$seed.tc"
  java -cp "$CP" Fuzz "$seed" "$FUZZ_COUNT" >"$f"
  compare3 "fuzz$seed" "$f"
done

# ---- [4] サンプルを Tascell として sc2c に通し、実行する ----
echo "== [4] samples through sc2c (tcell rules)"
T="$OUT/tcell"
if [ ! -d "$SC_PREFIX/src/sample/tcell" ]; then
  ng "sc-tascell が見つからない (SC_PREFIX=$SC_PREFIX)"
else
  # sc-tascell を汚さないよう、サンプルディレクトリを作業用にコピーして使う
  if [ ! -f "$T/runtime.ok" ]; then
    rm -rf "$T"; cp -r "$SC_PREFIX/src/sample/tcell" "$T"
    if run_sc2c "$T/worker.sc" -D NF-TYPE=GCC && run_sc2c "$T/cmd-serial.sc" -D NF-TYPE=GCC \
       && [ -f "$T/worker-gcc.c" ] && [ -f "$T/cmd-serial-gcc.c" ]; then
      touch "$T/runtime.ok"
    fi
  fi
  if [ ! -f "$T/runtime.ok" ]; then
    ng "ワーカランタイム (worker.sc) のビルドに失敗"
  else
    rm -f "$T/run.pass" "$T/run.fail"
    for src in "$ROOT"/src/*.tc; do
      n=$(basename "$src" .tc)
      rm -f "$T/$n.bin"
      if ! c2sc <"$src" >"$T/$n.body.sc" 2>"$T/$n.err"; then ng "$n: C->SC: $(head -1 "$T/$n.err")"; continue; fi
      cat >"$T/$n.tcell" <<'HDR'
(c-exp "#include<sys/time.h>")
(%defconstant COUNT-NTASK 0)
(%defconstant USE-PROBGUARD 0)
(%ifndef* NF-TYPE (%defconstant NF-TYPE GCC))
(%include "rule/tcell-setrule.sh")
(%include "clib.sh")
HDR
      cat "$T/$n.body.sc" >>"$T/$n.tcell"
      gen="$T/$n-gcc.c"; rm -f "$gen"
      if ! run_sc2c "$T/$n.tcell" -D NF-TYPE=GCC || [ ! -f "$gen" ]; then
        ng "$n: sc2c が失敗 ($T/$n.tcell.log)"; continue
      fi
      if grep -qE "$SC2C_ERR" "$gen"; then
        ng "$n: sc2c がエラーを埋め込んだ: $(grep -m1 -E "$SC2C_ERR" "$gen" | cut -c1-100)"; continue
      fi
      if ! gcc -c -w -Werror=implicit-function-declaration -o "$T/$n.o" "$gen" 2>"$T/$n.gcc.err"; then
        ng "$n: gcc でコンパイルできない: $(grep -m1 error "$T/$n.gcc.err")"; continue
      fi
      ok "$n: sc2c + gcc"

      # Windows で取り出したファイルは改行が CRLF なので \r を除く
      grep -E '^// RUN:' "$src" | tr -d '\r' | while IFS= read -r line; do
        args=$(echo "$line" | sed -E 's|^// RUN:(.*)=>.*$|\1|')
        expect=$(echo "$line" | sed -E 's|^.*=>[[:space:]]*||')
        echo "$args" >"$T/$n.args"
        if [ ! -x "$T/$n.bin" ]; then
          gcc -O2 -w -o "$T/$n.bin" "$T/worker-gcc.c" "$T/cmd-serial-gcc.c" "$T/sendrecv.c" "$T/sock.c" \
              "$T/$n.o" -lpthread -lm 2>"$T/$n.ld.err" || { echo "  FAIL $n: リンクに失敗"; echo x >>"$T/run.fail"; break; }
        fi
        for nw in 1 2 4; do
          r=$(cd "$T" && eval "timeout 120 ./$n.bin -n $nw $args" </dev/null 2>&1 | grep -E '^-?[0-9]+$' | tail -1)
          if [ "$r" = "$expect" ]; then
            echo "  ok   $n:$args, $nw worker(s) = $r"; echo x >>"$T/run.pass"
          else
            echo "  FAIL $n:$args, $nw worker(s) = '$r' (期待値 $expect)"; echo x >>"$T/run.fail"
          fi
        done
      done
      rm -f "$T/$n.bin"
    done
    # パイプ内 (サブシェル) で数えた結果を合算する
    PASS=$((PASS + $(cat "$T/run.pass" 2>/dev/null | wc -l)))
    FAIL=$((FAIL + $(cat "$T/run.fail" 2>/dev/null | wc -l)))
    rm -f "$T/run.pass" "$T/run.fail"
  fi
fi

# ---- [5] 不正な入力をエラーにすること ----
echo "== [5] rejected inputs (tests/reject)"
for f in "$ROOT"/tests/reject/*.tc "$ROOT"/tests/reject/*.sc; do
  [ -f "$f" ] || continue
  n=$(basename "$f")
  case "$f" in
    *.tc) c2sc  <"$f" >/dev/null 2>"$OUT/work/reject.err"; rc=$? ;;
    *.sc) sc2tc <"$f" >/dev/null 2>"$OUT/work/reject.err"; rc=$? ;;
  esac
  if [ "$rc" -ne 0 ]; then ok "$n: $(head -1 "$OUT/work/reject.err" | cut -c1-70)"; else ng "$n: エラーにならずに変換された"; fi
done

echo
echo "passed: $PASS  failed: $FAIL"
[ "$FAIL" -eq 0 ]
