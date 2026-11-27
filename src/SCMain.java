import java.io.*;

public class SCMain {
    public static void main(String[] args) throws Exception {
        Reader in = new InputStreamReader(System.in, "UTF-8");
        SCParser parser = new SCParser(in, "<stdin>");
        // 出力は環境の既定文字コードではなく常に UTF-8 (ロケール未設定だと非 ASCII が ? になる)
        PrintStream out = new PrintStream(new FileOutputStream(FileDescriptor.out), true, "UTF-8");
        try {
            out.println(parser.value(parser.pstart(0)));
        } catch (xtc.parser.ParseException e) {
            System.err.println(e.getMessage());
            System.exit(1);
        }
    }
}
