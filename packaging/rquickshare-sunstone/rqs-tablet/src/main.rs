//! rqs-tablet: Quick Share on the sunstone tablet, headless.
//!
//!   rqs-tablet serve [--auto-accept]   be visible as "<hostname>"; on an incoming transfer show an
//!                                     Omarchy notification (tap = accept; the PIN is in the body),
//!                                     then another when the files have landed in ~/Downloads
//!   rqs-tablet accept|reject <id>     answer a pending transfer (what the notification's tap runs)
//!   rqs-tablet devices [seconds]      list the Quick Share devices in range (name, id, address)
//!   rqs-tablet send <device> <file>...  send files to a device by name or id (discovery first)
//!
//! Everything protocol-side is rquickshare's core library (rqs_lib); this is the tablet's glue.
//! The receiver listens on TCP 41337 (fixed, for the firewall) and answers mDNS on 5353/udp.
//! The receiver listens on a Unix datagram socket, $XDG_RUNTIME_DIR/rqs-tablet.sock, for the
//! accept/reject answers. Received text goes to the clipboard (wl-copy) with a notification.

use std::collections::HashMap;
use std::path::PathBuf;
use std::time::Duration;

use anyhow::{anyhow, Context};
use rqs_lib::channel::{ChannelAction, ChannelDirection, ChannelMessage, TransferType};
use rqs_lib::{EndpointInfo, OutboundPayload, SendInfo, State, Visibility, RQS};
use tokio::net::UnixDatagram;
use tokio::sync::broadcast;

fn socket_path() -> PathBuf {
    let dir = std::env::var("XDG_RUNTIME_DIR").unwrap_or_else(|_| "/tmp".to_string());
    PathBuf::from(dir).join("rqs-tablet.sock")
}

fn download_dir() -> PathBuf {
    let home = std::env::var("HOME").unwrap_or_else(|_| "/tmp".to_string());
    PathBuf::from(home).join("Downloads")
}

async fn notify(glyph: &str, summary: &str, body: &str, exec: Option<&str>, urgency: &str) {
    let mut cmd = tokio::process::Command::new("omarchy-notification-send");
    cmd.arg("-g").arg(glyph).arg("-u").arg(urgency);
    if let Some(e) = exec {
        cmd.arg("--exec").arg(e);
    }
    cmd.arg(summary).arg(body);
    let _ = cmd.status().await;
}

fn source_name(m: &ChannelMessage) -> String {
    m.meta
        .as_ref()
        .and_then(|meta| meta.source.as_ref())
        .map(|s| s.name.clone())
        .unwrap_or_else(|| "A nearby device".to_string())
}

fn file_names(m: &ChannelMessage) -> Vec<String> {
    m.meta
        .as_ref()
        .and_then(|meta| meta.files.clone())
        .unwrap_or_default()
        .iter()
        .map(|f| {
            PathBuf::from(f)
                .file_name()
                .map(|n| n.to_string_lossy().to_string())
                .unwrap_or_else(|| f.clone())
        })
        .collect()
}

fn describe(files: &[String]) -> String {
    match files.len() {
        0 => "something".to_string(),
        1 => files[0].clone(),
        n => format!("{} files ({}, …)", n, files[0]),
    }
}

/// The receiver's TCP port, fixed so a firewall rule can name it (the tablet's ufw denies
/// incoming by default): allow this port and mDNS (5353/udp) from the local network.
pub const PORT: u32 = 41337;

async fn serve(auto_accept: bool) -> anyhow::Result<()> {
    let mut rqs = RQS::new(Visibility::Visible, Some(PORT), Some(download_dir()));
    let (_send_tx, _ble) = rqs.run().await?;
    let mut messages = rqs.message_sender.subscribe();
    // Discovery runs in the receiver too: with the `ble` feature it is what starts the BLE
    // advertiser, and phones look for that advertisement before they scan the network.
    let (endpoints_tx, _endpoints_rx) = broadcast::channel::<EndpointInfo>(16);
    if let Err(e) = rqs.discovery(endpoints_tx) {
        log::warn!("discovery (and the BLE advertiser) could not start: {e}");
    }

    let sock_path = socket_path();
    let _ = std::fs::remove_file(&sock_path);
    let sock = UnixDatagram::bind(&sock_path).with_context(|| format!("bind {}", sock_path.display()))?;
    log::info!("rqs-tablet: visible, answers on {}", sock_path.display());

    // Transfers waiting for the user, by id, with what they are, so the answer can be checked
    // and the notification after the fact can say what arrived.
    let mut pending: HashMap<String, Vec<String>> = HashMap::new();
    let mut announced: HashMap<String, bool> = HashMap::new();
    let mut buf = vec![0u8; 512];
    // systemd stops the service with SIGTERM; leave no stale socket behind.
    let mut term = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate())?;

    loop {
        tokio::select! {
            r = messages.recv() => {
                let m = match r {
                    Ok(m) => m,
                    Err(broadcast::error::RecvError::Lagged(_)) => continue,
                    Err(_) => break,
                };
                if m.direction != ChannelDirection::LibToFront { continue; }
                let inbound = m.rtype.as_ref().map(|t| *t == TransferType::Inbound).unwrap_or(true);
                let state = m.state.clone().unwrap_or_default();
                let files = file_names(&m);
                match state {
                    State::WaitingForUserConsent if inbound => {
                        let who = source_name(&m);
                        let pin = m.meta.as_ref().and_then(|x| x.pin_code.clone()).unwrap_or_default();
                        let is_text = m.meta.as_ref().and_then(|x| x.text_payload.as_ref()).is_some();
                        let what = if is_text { "some text".to_string() } else { describe(&files) };
                        if auto_accept {
                            let _ = rqs.message_sender.send(ChannelMessage {
                                id: m.id.clone(), direction: ChannelDirection::FrontToLib,
                                action: Some(ChannelAction::AcceptTransfer), ..Default::default()
                            });
                            pending.insert(m.id.clone(), files.clone());
                            notify("󰒗", &format!("{who} is sending {what}"), "Receiving…", None, "normal").await;
                        } else {
                            pending.insert(m.id.clone(), files.clone());
                            let exec = format!("rqs-tablet accept {}", m.id);
                            let body = if pin.is_empty() { "Tap to accept".to_string() } else { format!("Code {pin}. Tap to accept") };
                            notify("󰒗", &format!("{who} wants to send {what}"), &body, Some(&exec), "critical").await;
                        }
                    }
                    State::Finished if inbound => {
                        if announced.insert(m.id.clone(), true).is_some() { continue; }
                        let text = m.meta.as_ref().and_then(|x| x.text_payload.clone());
                        if let Some(t) = text {
                            let mut c = tokio::process::Command::new("wl-copy");
                            c.arg(&t);
                            let _ = c.status().await;
                            let shown: String = t.chars().take(80).collect();
                            notify("󰅍", "Received text (copied)", &shown, None, "normal").await;
                        } else {
                            let names = pending.remove(&m.id).unwrap_or(files);
                            let exec = format!("xdg-open {}", download_dir().display());
                            notify("󰇚", &format!("Received {}", describe(&names)), "In Downloads. Tap to open", Some(&exec), "normal").await;
                        }
                    }
                    State::Rejected | State::Cancelled | State::Disconnected if inbound => {
                        if pending.remove(&m.id).is_some() && state != State::Rejected {
                            notify("󰅖", "Transfer did not finish", &format!("{} ({:?})", source_name(&m), state), None, "normal").await;
                        }
                    }
                    _ => {}
                }
            }
            r = sock.recv(&mut buf) => {
                let n = match r { Ok(n) => n, Err(_) => continue };
                let line = String::from_utf8_lossy(&buf[..n]).trim().to_string();
                let mut parts = line.splitn(2, ' ');
                let verb = parts.next().unwrap_or("");
                let id = parts.next().unwrap_or("").to_string();
                if id.is_empty() || !pending.contains_key(&id) && verb != "ping" { log::warn!("ignored: {line}"); continue; }
                let action = match verb {
                    "accept" => ChannelAction::AcceptTransfer,
                    "reject" => ChannelAction::RejectTransfer,
                    _ => continue,
                };
                if action == ChannelAction::RejectTransfer { pending.remove(&id); }
                let _ = rqs.message_sender.send(ChannelMessage {
                    id, direction: ChannelDirection::FrontToLib, action: Some(action), ..Default::default()
                });
            }
            _ = tokio::signal::ctrl_c() => break,
            _ = term.recv() => break,
        }
    }
    rqs.stop().await;
    let _ = std::fs::remove_file(&sock_path);
    Ok(())
}

async fn answer(verb: &str, id: &str) -> anyhow::Result<()> {
    let sock = UnixDatagram::unbound()?;
    sock.send_to(format!("{verb} {id}").as_bytes(), socket_path())
        .await
        .context("is rqs-tablet serve running?")?;
    Ok(())
}

async fn discover(seconds: u64, want: Option<&str>) -> anyhow::Result<(RQS, Vec<EndpointInfo>, tokio::sync::mpsc::Sender<SendInfo>)> {
    let mut rqs = RQS::new(Visibility::Invisible, None, Some(download_dir()));
    let (send_tx, _ble) = rqs.run().await?;
    let (tx, mut rx) = broadcast::channel::<EndpointInfo>(32);
    rqs.discovery(tx)?;
    let mut found: Vec<EndpointInfo> = Vec::new();
    let deadline = tokio::time::Instant::now() + Duration::from_secs(seconds);
    loop {
        let left = deadline.saturating_duration_since(tokio::time::Instant::now());
        if left.is_zero() { break; }
        match tokio::time::timeout(left, rx.recv()).await {
            Ok(Ok(e)) => {
                if e.present == Some(false) {
                    found.retain(|f| f.id != e.id);
                    continue;
                }
                if e.ip.is_none() || e.port.is_none() { continue; }
                found.retain(|f| f.id != e.id);
                found.push(e.clone());
                if let Some(w) = want {
                    let name = e.name.clone().unwrap_or_default();
                    if name.eq_ignore_ascii_case(w) || e.id == w { break; }
                }
            }
            Ok(Err(broadcast::error::RecvError::Lagged(_))) => continue,
            _ => break,
        }
    }
    rqs.stop_discovery();
    Ok((rqs, found, send_tx))
}

async fn devices(seconds: u64) -> anyhow::Result<()> {
    let (mut rqs, found, _tx) = discover(seconds, None).await?;
    for e in &found {
        println!("{}\t{}\t{}:{}", e.id, e.name.clone().unwrap_or_default(), e.ip.clone().unwrap_or_default(), e.port.clone().unwrap_or_default());
    }
    rqs.stop().await;
    Ok(())
}

async fn send(device: &str, files: Vec<String>) -> anyhow::Result<()> {
    for f in &files {
        let p = std::fs::canonicalize(f).with_context(|| format!("{f}"))?;
        if !p.is_file() { return Err(anyhow!("{f}: not a file")); }
    }
    let files: Vec<String> = files.iter().map(|f| std::fs::canonicalize(f).unwrap().to_string_lossy().to_string()).collect();
    let (mut rqs, found, send_tx) = discover(15, Some(device)).await?;
    let target = found
        .iter()
        .find(|e| e.name.as_deref().map(|n| n.eq_ignore_ascii_case(device)).unwrap_or(false) || e.id == device)
        .cloned()
        .ok_or_else(|| anyhow!("{device}: not found; devices in range: {}", found.iter().map(|e| e.name.clone().unwrap_or_default()).collect::<Vec<_>>().join(", ")))?;
    let mut messages = rqs.message_sender.subscribe();
    let name = target.name.clone().unwrap_or_default();
    eprintln!("Sending {} to {name}…", describe(&files));
    send_tx
        .send(SendInfo {
            id: target.id.clone(),
            name: name.clone(),
            addr: format!("{}:{}", target.ip.unwrap_or_default(), target.port.unwrap_or_default()),
            ob: OutboundPayload::Files(files.clone()),
        })
        .await?;
    let result = tokio::time::timeout(Duration::from_secs(600), async {
        loop {
            match messages.recv().await {
                Ok(m) => {
                    if m.rtype.as_ref().map(|t| *t != TransferType::Outbound).unwrap_or(false) { continue; }
                    match m.state.clone().unwrap_or_default() {
                        State::WaitingForUserConsent => eprintln!("Waiting for {name} to accept…"),
                        State::SendingFiles => {
                            if let Some(meta) = &m.meta {
                                if meta.total_bytes > 0 { eprint!("\r{}%", meta.ack_bytes * 100 / meta.total_bytes); }
                            }
                        }
                        State::Finished => { eprintln!("\rSent."); return Ok(()); }
                        State::Rejected => return Err(anyhow!("{name} declined")),
                        State::Cancelled | State::Disconnected => return Err(anyhow!("transfer did not finish ({:?})", m.state)),
                        _ => {}
                    }
                }
                Err(broadcast::error::RecvError::Lagged(_)) => continue,
                Err(_) => return Err(anyhow!("service stopped")),
            }
        }
    })
    .await
    .unwrap_or_else(|_| Err(anyhow!("timed out")));
    rqs.stop().await;
    result
}

fn usage() -> ! {
    eprintln!("usage: rqs-tablet serve [--auto-accept] | accept <id> | reject <id> | devices [seconds] | send <device> <file>...");
    std::process::exit(2)
}

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    if std::env::var("RUST_LOG").is_err() {
        std::env::set_var("RUST_LOG", "WARN,rqs_tablet=INFO,mdns_sd=ERROR,polling=ERROR");
    }
    tracing_subscriber::fmt::init();
    let args: Vec<String> = std::env::args().skip(1).collect();
    match args.first().map(String::as_str) {
        Some("serve") => serve(args.iter().any(|a| a == "--auto-accept")).await,
        Some("accept") => answer("accept", args.get(1).map(String::as_str).unwrap_or_else(|| usage())).await,
        Some("reject") => answer("reject", args.get(1).map(String::as_str).unwrap_or_else(|| usage())).await,
        Some("devices") => devices(args.get(1).and_then(|s| s.parse().ok()).unwrap_or(6)).await,
        Some("send") if args.len() >= 3 => send(&args[1], args[2..].to_vec()).await,
        _ => usage(),
    }
}
