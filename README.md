# 拡張C ↔ 拡張SC パーザ

Tascell の並列構文（`worker`、`do_two`、並列 `for`、`dynamic_wind` など）を含む **拡張C** と、
Tascell コンパイラ（sc-tascell の `sc2c`）が処理する **拡張SC（S式）** を相互変換するパーザです。

```
拡張C (.tc)  ──[Main]──▶  拡張SC (S式)  ──[sc2c]──▶  C
拡張SC (S式) ──[SCMain]──▶  拡張C (.tc)
```

文法は Rats!（パックラットパーザ生成系）で書いています。

## セットアップ

Docker Desktop が必要です。

```bash
git clone https://github.com/asahisuzuki1146-blip/tascell-parser.git
cd tascell-parser
docker compose build      # 初回は 5〜10 分かかります
```

イメージには Java 8、Rats!、gcc、clisp、sc-tascell（`/opt/sc-tascell`、コミット固定）が入ります。
リポジトリ全体がコンテナの `/workspace` にマウントされるので、ホスト側で編集したファイルを
コンテナからそのまま使えます。

## 使い方

コンテナに入ってパーザをビルドします。文法（`.rats`）を変更したときも同じ手順でビルドし直します。

```bash
docker compose run --rm tascell-parser   # コンテナに入る
bash build.sh                            # build/ にパーザができる
```

### 拡張C → 拡張SC

```bash
java -cp $CLASSPATH:build Main < src/hello.tc
```

### 拡張SC → 拡張C

```bash
java -cp $CLASSPATH:build Main < src/fib.tc > /tmp/fib.sc
java -cp $CLASSPATH:build SCMain < /tmp/fib.sc
```

### Tascell のプログラムとしてビルドする

変換した SC の先頭に Tascell 用のヘッダを付けて `sc2c` に通し、ワーカランタイムとリンクします。
`tests/run_tests.sh` の [4] がこの手順を自動で行っているので、具体的なコマンドはそちらを参照してください。

## 対応している構文

**型**：`void` `int` `long` `double` `char` `float` と、それらのポインタ（`int **p` など）。

**トップレベル**：関数定義、関数プロトタイプ（`T f(...);`）、グローバル変数、
`worker` 関数、`decl`（worker 関数の前方宣言）、`task`、`task_body`、`task_exec`、
`task_sender`、`task_receiver`、`rslt_sender`、`rslt_receiver`。

**文**：変数宣言（1 文に 1 つ）、`if`/`else`、`while`、`for (初期化; 条件; 更新)`、`return`、
`break`、`continue`、ブロック、式文、`do_two`、並列 `for`、`dynamic_wind`。

**式**：`=` `+=` `-=` `*=` `/=` `%=`、`||` `&&`、`==` `!=` `<` `<=` `>` `>=`、`+` `-` `*` `/` `%`、
単項の `-` `+` `!` `*` `&` `++` `--`、後置の `++` `--` `[]` `()` `.`、キャスト、`csym::名前`、`this`、
整数・小数のリテラル、文字列リテラル（エスケープは `\n` `\t` `\\` `\"` `\'`）。

**未対応**（パースエラーになります）：`struct` `typedef` `switch` `do-while`、配列の宣言、
`int a, b;`、ビット演算とシフト、`?:`、`->`、文字リテラル、16 進数やサフィックス付きの数値、
`for (;;)`、プリプロセッサ指令。

### Tascell の構文と SC の対応

| 拡張C | 拡張SC |
|-------|--------|
| `worker T f(...) { ... }` | `(def (f ...) (wfn T ...) ...)` |
| `task t { in: T x; out: T r; };` | `(def (task t) (def x T :in) (def r T :out))` |
| `task_exec t { ... }`（`task_body` も可） | `(def (task-body t) ...)` |
| `do_two S1 S2 handles t { put: {...} get: {...} }` | `(do-two S1 S2 (handles t (:put ...) (:get ...)))` |
| `for (int i : A, B) S handles t (int i1, int i2) { put: {...} get: {...} }` | `(do-many for i from A to B S (handles t (:put from i1 to i2 ...) (:get ...)))` |
| `dynamic_wind S1 S2 S3` | `(dynamic-wind (:before S1) (:body S2) (:after S3))` |

`do_two` と並列 `for` の `handles` 節は必須です（Tascell のルールが要求するため）。
`task_exec` は PPoPP 2009 §4.2 の構文で、現行の sc-tascell では `task-body` に当たります。

## 変換の注意点

- **括弧**：SC→C では複合式を常に括弧付きで出力します（`(* 2 (+ a b))` → `2 * (a + b)`）。
  文・条件・右辺・引数など外側の括弧が不要な位置では、一番外の括弧だけ外します。
- **sc2c の出力で記号がつながる問題**：sc2c は二項演算子と右辺の単項演算子を空白なしで出力するため、
  `a - (-b)` が `a--b`、`a / *p` が `a/*p`（コメント開始）になってしまいます。
  C→SC では、右辺の先頭が単項演算子になる場合に `(exps ...)` で包んで回避しています。
- **SC が特別扱いする名前**：`inc` `not` `nil` `init` `label` など 42 語は、C の名前として使うと sc2c が
  別の演算に変換したり関数ごとエラーにしたりします。C→SC ではこれらに `csym::` を付けます。
  一覧は、sc-tascell のルールと処理系に現れる約 1360 語を 1 語ずつ sc2c に通して調べたものです
  （`src/TascellC.rats` の `SC_SPECIAL`）。`_` や `__` のように `_` だけからなる名前は、
  `csym::` を付けても sc2c が扱えないため、パースエラーにしています。
- **文字列**：`\n` は SC の `~%` に、`~` は `~~` に変換します（逆変換では元に戻します）。
- **ポインタ**：`*p` は `(mref p)`、`&x` は `(ptr x)` に変換します。
- **`%=`**：`x %= e` は `(= x (% x e))` に展開します。SC の `(%= ...)` は SC プリプロセッサの
  `%` 指令と衝突するためです（左辺に副作用がある場合は 2 回評価されます）。
- **識別子のハイフン**：SC→C では `fib-start` を `fib_start` に変換します。

## サンプル

`src/` にあるサンプルは、すべて Tascell のプログラムとして sc2c と gcc を通ります。
`// RUN:` の行があるものは、テストで実際に実行して結果を確かめています。

| ファイル | 内容 |
|----------|------|
| `hello.tc` | `do_two` の最小例 |
| `fib.tc` | `do_two` による並列フィボナッチ |
| `fib_full.tc` | グローバル変数・通常の関数も含むフィボナッチ |
| `nq.tc` | 並列 `for` と `dynamic_wind` を使った並列 N クイーン |
| `task_test.tc` | `task` と `task_exec` の最小構成 |
| `ctest.tc` | 通常の関数と worker 関数の混在 |
| `ctest2.tc` | ポインタ・配列参照・文字列リテラルを含む worker |

## テスト

```bash
docker compose run --rm tascell-parser bash tests/run_tests.sh
```

| | 内容 |
|---|------|
| [1] 往復変換 | `src/*.tc` を C→SC→C→SC と変換し、SC が一致すること |
| [2] 意味の検証 | `tests/expr.tc` を gcc で直接ビルドした実行結果を正解とし、「C→SC→sc2c→gcc」「C→SC→C→gcc」の結果が一致すること |
| [3] ランダム差分テスト | `tests/Fuzz.java` が生成したランダムなプログラムで [2] と同じ比較をすること |
| [4] サンプル | `src/*.tc` を Tascell のルールで sc2c に通してエラーがないこと、`// RUN:` の行の期待値どおりに 1・2・4 ワーカで実行できること |
| [5] 拒否 | `tests/reject/` の不正な入力が、黙って変換されずにパースエラーになること |

sc2c はルールに合わない入力でも終了コード 0 を返し、生成した C に `/* Error */` などを埋め込むだけなので、
テストでは生成された C の中身も検査しています。

### ランダム差分テストについて

手で書いたテストでは、思いつかなかった組み合わせを確かめられません。[3] では、ランダムな式・文・
SC が特別扱いする名前・変わった文字列を組み合わせた関数を大量に生成し、gcc で直接ビルドした結果と
パーザ経由の結果を比べます。生成するプログラムには未定義動作が入らないようにしています。

シードと関数の数は環境変数で変えられます（既定は 5 シード × 60 関数）。

```bash
FUZZ_SEEDS="$(seq -s ' ' 1 40)" FUZZ_COUNT=80 bash tests/run_tests.sh
```

失敗したときは、`tests/out/work/fuzz<シード>/` に生成したプログラムと各段階の出力が残ります。

なお、ランダムテストが対象にしているのは通常の C の式と文です。Tascell の並列構文は [4] のサンプルで確かめています。

## ファイル構成

| 場所 | 内容 |
|------|------|
| `src/TascellC.rats` | 拡張C → 拡張SC の文法 |
| `src/SCParser.rats` | 拡張SC → 拡張C の文法 |
| `src/Main.java` / `src/SCMain.java` | それぞれの入口（標準入力を読んで標準出力に書く） |
| `src/*.tc` | サンプル |
| `src/C.rats`, `src/xtc/` | xtc の C 文法（参考用。現在のパーザでは使っていません） |
| `tests/` | テスト一式 |
| `build.sh` | パーザのビルド |

`src/C.rats` と `src/xtc/` は xtc（Robert Grimm）のファイルで、GPL v2 で配布されています。
