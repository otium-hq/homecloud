# Mercury's greeting and first conversation have no {placeholder} left, whatever the agents repo calls it. Run it in the
# repo's folder with the agents repo's.
set -euo pipefail
. server/first-words.sh
for language in en es; do
  for name in "Ada Lovelace" ""; do
    hello=$(first_words "$1" $language "$name" hello)
    [[ -z $name || $hello == *Ada* ]] || { echo "$language: the greeting has no name"; exit 1; }
    for what in say said; do
      text=$(first_words "$1" $language "$name" $what)
      [[ $hello$text != *"{"* ]] || { echo "$language, name '$name', $what: a { is left"; exit 1; }
      [[ $text == *"   > ${hello%%$'\n'*}"* ]] || { echo "$language, $what: the greeting isn't in it"; exit 1; }
    done
  done
done
