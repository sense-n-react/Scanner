#!/bin/sh
# Command Line Tools だけの環境では Testing.framework の場所を明示する必要がある。
# アプリのビルドと同時に実行できるよう、出力先を分けている。
set -eu
cd "$(dirname "$0")/.."
D="$(xcode-select -p)/Library/Developer"
F="$D/Frameworks"
if [ -d "$F/Testing.framework" ]; then
    set -- -Xswiftc -F -Xswiftc "$F" -Xlinker -F -Xlinker "$F" \
        -Xlinker -rpath -Xlinker "$F" -Xlinker -rpath -Xlinker "$D/usr/lib" "$@"
fi
exec swift test --build-system native --scratch-path .build/tests "$@"
