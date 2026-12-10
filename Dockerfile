FROM ubuntu:22.04

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y \
    openjdk-8-jdk \
    libxtc-rats-java \
    git \
    gcc \
    cpp \
    curl \
    make \
    clisp \
    indent \
    && apt-get clean

ENV JAVA_HOME=/usr/lib/jvm/java-8-openjdk-amd64
ENV PATH="${JAVA_HOME}/bin:${PATH}"

# SuperC (xtc含む) をクローン
WORKDIR /opt
RUN git clone --depth=1 https://github.com/appleseedlab/superc.git

# CLASSPATHを設定
ENV CLASSPATH="/usr/share/java/rats-runtime.jar:/usr/share/java/rats.jar"

# sc-tascellをクローンしてc2scppをビルド
# (テスト結果が上流の変更で変わらないよう、動作確認したコミットに固定している)
RUN git clone https://github.com/tascell/sc-tascell.git /opt/sc-tascell && \
    git -C /opt/sc-tascell checkout 4082e39b782292078388e40c0030f6acc0fd7f24
WORKDIR /opt/sc-tascell/src/c2scpp
RUN ./configure && make

# sc2c環境変数
ENV SC_PREFIX=/opt/sc-tascell
ENV SC_PATH=/opt/sc-tascell/bin
ENV SC_CMDLINE=/opt/sc-tascell/src/sc-cmdline.lsp
ENV SC_LISP=clisp
ENV SC_LISP_PATH=/usr/bin/clisp
ENV PATH="/opt/sc-tascell/bin:${PATH}"

# パーザはイメージには含めず、マウントしたリポジトリで build.sh を使ってビルドする
# (イメージ内でビルドすると、マウントで隠れたり古いままになったりするため)
WORKDIR /workspace
CMD ["/bin/bash"]
