#!/bin/bash
# bands.sh - linearity test card in a terminal: ten equal-width colour bands and a
# black column at the centre. Run full screen: foot -F bash bands.sh
sleep 0.5
cols=$(tput cols) lines=$(tput lines)
colors=(41 42 44 43 47 45 46 101 100 103)
row=""
for ((c = 0; c < cols; c++)); do
	if ((c == cols / 2)); then
		row+=$'\e[40m '
	else
		row+=$'\e['"${colors[c * 10 / cols]}"'m '
	fi
done
printf '\e[?25l\e[H'
for ((l = 0; l < lines; l++)); do
	printf '%s' "$row"
done
printf '\e[0m'
sleep infinity
