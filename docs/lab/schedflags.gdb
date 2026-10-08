set pagination off
set confirm off
set print thread-events off
handle SIGPIPE SIGUSR1 SIGUSR2 nostop noprint pass
dprintf *('Monitor::CMonitor::scheduleFrame'+156),"mon.flags aq_session_active=%d\n",$w1
dprintf *('Monitor::CMonitor::scheduleFrame'+176),"mon.flags hl_sessionActive=%d\n",$w0
dprintf *('Monitor::CMonitor::scheduleFrame'+184),"mon.flags m_enabled=%d\n",$w0
dprintf 'Monitor::CMonitor::scheduleFrame',"mon.scheduleFrame reason=%d\n",$w1
dprintf 'Aquamarine::CDRMOutput::scheduleFrame',"aq.scheduleFrame reason=%d\n",$w1
continue
detach
quit
