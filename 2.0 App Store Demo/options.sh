node backgrounds.cjs && for f in 0[789]*.jpg 1*.jpg; do sips -Z 790 "$f" --out "/tmp/$f" >/dev/null; done
