set pagination off
set confirm off
set breakpoint pending on
set print thread-events off
handle SIGPIPE SIGUSR1 SIGUSR2 nostop noprint pass
dprintf 'Aquamarine::CDRMOutput::scheduleFrame',"schedule reason=%d\n",$w1
dprintf 'Aquamarine::CDRMOutput::commit',"output.commit\n"
dprintf 'Aquamarine::CDRMOutput::test',"output.test\n"
dprintf 'Aquamarine::CDRMBackend::handlePageFlip',"pf flip=%lu seq=%u\n",$x1,$w2
dprintf drmModeAtomicCommit,"ioctl atomic flags=%#x flip=%lu\n",$w2,$x3
dprintf drmHandleEvent,"drmHandleEvent\n"
continue
detach
quit
