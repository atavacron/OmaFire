set pagination off
set confirm off
set print thread-events off
handle SIGPIPE SIGUSR1 SIGUSR2 nostop noprint pass
break *('Monitor::CMonitor::scheduleFrame'+244)
commands
silent
printf "mon.tailcall target=%#lx output=%#lx\n", $x16, $x0
info symbol $x16
continue
end
dprintf 'Aquamarine::CDRMOutput::scheduleFrame',"aq.scheduleFrame reason=%d this=%#lx\n",$w1,$x0
continue
detach
quit
