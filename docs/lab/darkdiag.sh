#!/bin/bash
# Read-only snapshot of a live (possibly dark) session for uid ${1:-1000}.
U=${1:-1000}
export XDG_RUNTIME_DIR=/run/user/$U
export HYPRLAND_INSTANCE_SIGNATURE=$(ls -t $XDG_RUNTIME_DIR/hypr | head -1)
H="timeout 5 hyprctl"
echo "== monitors"; $H monitors | grep -E 'Monitor|dpms|disabled|scale|transform|currentFormat|at '
echo "== layers"; $H layers | grep -E 'namespace|Monitor|Layer level' | head -30
echo "== clients"; $H clients | grep -E 'class|title' | head -20
irq() { grep disp_ovl /proc/interrupts | awk '{s=0; for(i=2;i<=9;i++) s+=$i; print s}' | head -1; }
a=$(irq); sleep 3; b=$(irq); echo "== vblank irqs in 3s: $((b-a))"
echo "== procs"; ps -eo pid,user,stat,etime,args | grep -vE '\[|ps -eo|grep' | tail -40 | cut -c1-120
L=$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/hyprland.log
echo "== hyprland.log errors"; grep -iE 'err|fail|crit|warn|dpms|lock' $L | tail -25 | cut -c1-160
echo "== hyprland.log tail"; tail -15 $L | cut -c1-160
echo "== session log"; tail -20 /var/log/hyprland-session.log | cut -c1-160
echo "== dmesg"; dmesg | tail -15
