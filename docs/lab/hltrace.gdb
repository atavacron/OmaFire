set pagination off
set confirm off
set breakpoint pending on
set print thread-events off
handle SIGPIPE SIGUSR1 SIGUSR2 nostop noprint pass
dprintf 'Render::IHyprRenderer::damageSurface',"damageSurface x=%f y=%f scale=%f\n",$d0,$d1,$d2
dprintf 'Render::IHyprRenderer::damageBox(Hyprutils::Math::CBox const&, bool)',"damageBox\n"
dprintf 'Monitor::CMonitor::addDamage(Hyprutils::Math::CBox const&)',"mon.addDamage(box)\n"
dprintf 'Monitor::CMonitor::addDamage(pixman_region32 const*)',"mon.addDamage(rg)\n"
dprintf 'Monitor::CMonitor::scheduleFrame',"mon.scheduleFrame reason=%d\n",$w1
dprintf 'Aquamarine::CDRMOutput::scheduleFrame',"aq.scheduleFrame reason=%d\n",$w1
dprintf 'Aquamarine::CDRMOutput::commit',"aq.commit\n"
dprintf 'Aquamarine::CDRMBackend::handlePageFlip',"aq.pf seq=%u\n",$w2
continue
detach
quit
