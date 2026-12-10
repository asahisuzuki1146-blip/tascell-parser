import java.util.*;

/**
 * ランダム差分テスト用のプログラム生成器。
 *
 *   java Fuzz <seed> <関数の数>  >  fuzz.tc
 *
 * パーザが受け付ける範囲の C で、ランダムな式・文を含む関数を多数生成し、
 * main ですべての結果を表示する。tests/run_tests.sh はこれを
 *   gcc で直接 / 拡張C→SC→sc2c→gcc / 拡張C→SC→拡張C→gcc
 * の 3 通りでビルドして、出力が一致するかを確かめる。
 *
 * 生成するプログラムには未定義動作が入らないようにしている:
 *   - 引数・定数はすべて小さい正の数、式の深さは 4 まで (long で溢れない)
 *   - 除算・剰余の右辺は 0 にならない式に限る
 *   - 1 つの式の中で同じ変数を 2 回書き換えない (++/-- は文としてだけ使う)
 */
public class Fuzz {
    final Random rnd;
    final StringBuilder out = new StringBuilder();

    /* SC が特別扱いする名前のうち、C の識別子として正しいもの (C のキーワードは除く) */
    static final String[] SC_NAMES = {
        "and", "aref", "array", "begin", "cast", "dec", "def", "defs", "deftype",
        "exps", "fn", "fref", "inc", "init", "label", "mref", "nil", "not", "or", "ptr", "wfn",
    };
    static final String[] PLAIN_NAMES = { "a", "b", "c", "x", "y", "t", "from", "to", "n", "k", "_p", "__x", "x_" };

    /* 補助関数: 名前はすべて SC の特別な名前にしてある */
    static final String[][] HELPERS = {
        { "inc",   "v + 3" },
        { "not",   "v * 2 - 1" },
        { "init",  "(v % 7) + 1" },
        { "label", "v - 4" },
        { "exps",  "-v" },
    };

    Fuzz(long seed) { rnd = new Random(seed); }

    int pick(int n) { return rnd.nextInt(n); }
    boolean chance(int percent) { return rnd.nextInt(100) < percent; }
    <T> T pick(T[] xs) { return xs[pick(xs.length)]; }

    /* 1 関数の中で使う名前 (引数 3 つ + ポインタ 1 つ + 結果 + ループ変数) */
    String[] names() {
        List<String> pool = new ArrayList<String>();
        pool.addAll(Arrays.asList(SC_NAMES));
        pool.addAll(Arrays.asList(PLAIN_NAMES));
        for (String[] h : HELPERS) pool.remove(h[0]);  /* 補助関数の名前は変数に使わない (隠れてしまう) */
        Collections.shuffle(pool, rnd);
        return pool.subList(0, 6).toArray(new String[0]);
    }

    String[] vars;   /* 読める long 変数 (0 にならないもの) */
    String ptr;      /* long * の引数 (指す値は 0 にならない) */
    String loopVar;  /* ループ中だけ読める変数 (0 になりうる) */

    String atom() {
        switch (pick(loopVar != null ? 5 : 4)) {
            case 0:  return String.valueOf(pick(10));
            case 1:  return pick(vars);
            case 2:  return "*" + ptr;
            case 3:  return pick(vars);
            default: return loopVar;
        }
    }

    /* 0 にならない式 (除算・剰余の右辺用) */
    String nonzero() {
        String base;
        switch (pick(4)) {
            case 0:  base = String.valueOf(1 + pick(9)); break;
            case 1:  base = "*" + ptr; break;
            default: base = pick(vars);
        }
        return chance(30) ? "-" + base : base;
    }

    static final String[] ARITH = { "+", "-", "*", "/", "%" };
    static final String[] CMP = { "<", "<=", ">", ">=", "==", "!=" };

    String expr(int depth) {
        if (depth <= 0 || chance(20)) return atom();
        switch (pick(9)) {
            case 0: case 1: case 2: {
                String op = pick(ARITH);
                String r = (op.equals("/") || op.equals("%")) ? nonzero() : expr(depth - 1);
                return paren(expr(depth - 1) + " " + op + " " + r);
            }
            case 3:  return paren(expr(depth - 1) + " " + pick(CMP) + " " + expr(depth - 1));
            case 4:  return paren(expr(depth - 1) + (chance(50) ? " && " : " || ") + expr(depth - 1));
            case 5: {
                /* 単項演算子。二項演算子の直後に来ると sc2c が記号を連結しやすい */
                String[] u = { "-", "!", "*&" };
                String op = pick(u);
                String e = op.equals("*&") ? pick(vars) : expr(depth - 1);
                return op + (op.equals("-") && e.startsWith("-") ? " " : "") + (isAtomic(e) ? e : "(" + e + ")");
            }
            case 6:  return "(long)(" + expr(depth - 1) + ")";
            case 7: {
                String[] h = pick(HELPERS);
                return h[0] + "(" + expr(depth - 1) + ")";
            }
            default: {
                /* 演算子の後ろに単項演算子が並ぶ形を意図的に作る */
                String[] glue = { " - -", " / *", " + -", " - !", " * *", " - *" };
                String g = pick(glue);
                String left = expr(depth - 1);
                if (g.equals(" / *")) return paren(left + " / *" + ptr);
                if (g.endsWith("*")) return paren(left + g + ptr);
                return paren(left + g + atomOrParen(expr(depth - 1)));
            }
        }
    }

    /* 括弧を付けるかどうかもランダムにして、優先順位の扱いを試す */
    String paren(String e) { return chance(70) ? "(" + e + ")" : e; }
    String atomOrParen(String e) { return isAtomic(e) ? e : "(" + e + ")"; }
    boolean isAtomic(String e) { return e.matches("[A-Za-z_0-9]+"); }

    void line(int ind, String s) {
        for (int i = 0; i < ind; i++) out.append("    ");
        out.append(s).append("\n");
    }

    void function(int id) {
        String[] n = names();
        String a = n[0], b = n[1], c = n[2];
        ptr = n[3];
        String r = n[4];
        String i = n[5];
        vars = new String[] { a, b, c };
        loopVar = null;

        line(0, "long f" + id + "(long " + a + ", long " + b + ", long " + c + ", long *" + ptr + ") {");
        line(1, "long " + r + " = " + expr(4) + ";");
        int stmts = 3 + pick(4);
        for (int s = 0; s < stmts; s++) {
            switch (pick(9)) {
                case 0: line(1, r + " = " + expr(4) + ";"); break;
                case 1: line(1, r + (chance(50) ? " += " : " -= ") + expr(3) + ";"); break;
                case 2: line(1, r + " %= " + nonzero() + ";"); break;
                case 3: line(1, chance(50) ? r + "++;" : "--" + r + ";"); break;
                case 4:
                    line(1, "if (" + expr(3) + ") {");
                    line(2, r + " += " + expr(3) + ";");
                    line(1, "} else {");
                    line(2, r + " -= " + expr(3) + ";");
                    line(1, "}");
                    break;
                case 5:
                    line(1, "for (long " + i + " = 0; " + i + " < 3; " + i + "++) {");
                    loopVar = i;
                    line(2, r + " += " + expr(3) + ";");
                    if (chance(40)) {
                        line(2, "if (" + expr(2) + ") {");
                        line(3, chance(50) ? "continue;" : "break;");
                        line(2, "}");
                    }
                    loopVar = null;
                    line(1, "}");
                    break;
                case 6:
                    line(1, "while (" + r + " > 100) {");
                    line(2, r + " = " + r + " / 3;");
                    line(1, "}");
                    break;
                case 7: line(1, r + " *= " + (1 + pick(3)) + ";"); break;
                default: line(1, r + " = " + r + " % 100000;"); break;
            }
            /* 値が大きくなりすぎないように毎回丸める (負の値はそのまま) */
            line(1, r + " = " + r + " % 100000;");
        }
        line(1, "return " + r + ";");
        line(0, "}");
        line(0, "");
    }

    /* 文字列: SC の ~ や %、エスケープ、非 ASCII を混ぜる */
    String randomString() {
        String[] parts = { "a", "Z", " ", "~", "~~", "%", "\\n", "\\t", "\\\"", "\\\\", "'", "あ", "漢字", "(", ")", ";", "*/", "/*" };
        StringBuilder sb = new StringBuilder();
        int len = 1 + pick(8);
        for (int k = 0; k < len; k++) sb.append(pick(parts));
        return sb.toString();
    }

    String generate(int count) {
        line(0, "// tests/Fuzz.java が生成したプログラム (編集しない)");
        for (String[] h : HELPERS) {
            line(0, "long " + h[0] + "(long v) {");
            line(1, "return " + h[1] + ";");
            line(0, "}");
            line(0, "");
        }
        for (int id = 0; id < count; id++) function(id);
        line(0, "int main() {");
        line(1, "long _p = 4;");
        for (int id = 0; id < count; id++) {
            line(1, "_p = 4;");
            line(1, "printf(\"f" + id + " %ld\\n\", f" + id + "(" + (1 + pick(9)) + ", " + (1 + pick(9)) + ", " + (1 + pick(9)) + ", &_p));");
        }
        for (int k = 0; k < 10; k++) line(1, "printf(\"s" + k + " [%s]\\n\", \"" + randomString() + "\");");
        line(1, "return 0;");
        line(0, "}");
        return out.toString();
    }

    public static void main(String[] args) throws Exception {
        long seed = Long.parseLong(args[0]);
        int count = Integer.parseInt(args[1]);
        java.io.PrintStream ps = new java.io.PrintStream(System.out, true, "UTF-8");
        ps.print(new Fuzz(seed).generate(count));
    }
}
