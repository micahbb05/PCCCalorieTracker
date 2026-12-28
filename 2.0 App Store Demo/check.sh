node alpine.cjs && for f in 0[456]*.jpg; do sips -Z 940 "$f" --out "/tmp/$f" >/dev/null; done
