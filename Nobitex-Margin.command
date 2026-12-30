#!/bin/zsh -f
cd "${0:A:h}" || exit 1
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
echo 'LIVE margin | 1x | max 10 USDT | Press Enter at confirmation to cancel'
read -rs 'pub?API Key (hidden): ' || exit 1
echo
read -rs 'seed?Secret Key (hidden): ' || exit 1
echo
printf '%s\n%s\n' "$pub" "$seed" | node nobitex-margin.mjs --manual
unset pub seed
read -r '?Press Enter to close.'
