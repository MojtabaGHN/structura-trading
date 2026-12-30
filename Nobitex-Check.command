#!/bin/zsh -f
cd "${0:A:h}" || exit 1
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
node nobitex-read.mjs --public-check || { read -r '?Press Enter to close.'; exit 1; }
read -rs 'pub?API Key from Structura details (hidden): ' || exit 1
echo
read -rs 'seed?Saved Secret Key (hidden): ' || exit 1
echo
printf '%s\n%s\n' "$pub" "$seed" | node nobitex-read.mjs
unset pub seed
read -r '?Press Enter to close.'
