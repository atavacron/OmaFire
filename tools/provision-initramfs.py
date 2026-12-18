#!/usr/bin/env python3
"""provision-initramfs.py - fill linux/initramfs/ from the declarations in
PROVENANCE.toml, so a fresh clone can build the p20 initramfs.

  tools/provision-initramfs.py [--firmware DIR] [--snapshot] [--check]

  --firmware DIR  also copy the device-provided vendor blobs (lib/firmware/*)
                  from DIR, verifying each against firmware.sha256. Without it
                  the blobs are left alone and reported.
  --snapshot      fetch the EXACT Debian uploads from snapshot.debian.org
                  instead of the live suite (same source, current rebuilds).
  --check         verify the tree against the manifests; fetch nothing.

Fetches .debs from Debian (arm64), extracts with `ar` + `tar` (no dpkg needed),
copies each declared file from its Debian `source` path to the initramfs `dest`.
Idempotent: files that already exist are left alone. Every binary is GPL/LGPL
from Debian; the firmware is the owner's own and is only ever copied."""
import argparse, gzip, hashlib, os, subprocess, sys, tarfile, tempfile, tomllib, urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, 'linux', 'initramfs')
MANIFEST = os.path.join(SRC, 'PROVENANCE.toml')
FW_LIST = os.path.join(SRC, 'firmware.sha256')

def die(msg: str) -> None:
    print(f'provision-initramfs: {msg}', file=sys.stderr); sys.exit(1)
def log(msg): print(f'  {msg}')

def sha256(path):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        for chunk in iter(lambda: f.read(1 << 20), b''): h.update(chunk)
    return h.hexdigest()

def package_index(base, suite, component='main'):
    """(name, version) -> .deb URL."""
    url = f'{base}/dists/{suite}/{component}/binary-arm64/Packages.gz'
    with urllib.request.urlopen(url, timeout=60) as r: data = r.read()
    idx, pkg, ver = {}, None, None
    for line in gzip.decompress(data).decode('utf-8', 'replace').split('\n'):
        if line.startswith('Package: '): pkg, ver = line[9:].strip(), None
        elif line.startswith('Version: ') and pkg: ver = line[9:].strip()
        elif line.startswith('Filename: ') and pkg and ver:
            idx[(pkg, ver)] = f'{base}/{line[10:].strip()}'
    return idx

def fetch(url, dest):
    with urllib.request.urlopen(url, timeout=180) as r, open(dest, 'wb') as f:
        f.write(r.read())

def extract_deb(deb, outdir):
    """ar x -> data.tar.* -> tar x (no dpkg, no root)."""
    subprocess.run(['ar', 'x', os.path.abspath(deb)], cwd=outdir, check=True)
    member = next(m for m in os.listdir(outdir) if m.startswith('data.tar'))
    with tarfile.open(os.path.join(outdir, member)) as t:
        if hasattr(tarfile, 'data_filter'): t.extractall(outdir, filter='data')
        else: t.extractall(outdir)
    os.remove(os.path.join(outdir, member))

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--firmware', metavar='DIR')
    ap.add_argument('--snapshot', action='store_true')
    ap.add_argument('--check', action='store_true')
    a = ap.parse_args()
    m = tomllib.load(open(MANIFEST, 'rb'))
    base = m['debian']['snapshot'] if a.snapshot else m['debian']['mirror']
    suite = 'sid' if a.snapshot else m['debian']['suite']   # the snapshot archive is keyed by date under dists/sid

    # ---- declared files: present / missing ----
    present, missing = 0, []
    for pkg in m['package']:
        ver = pkg.get('snapshot_version', pkg['version']) if a.snapshot else pkg['version']
        for f in pkg['files']:
            dst = os.path.join(SRC, f['dest'].lstrip('/'))
            if os.path.exists(dst): present += 1
            else: missing.append((pkg['name'], ver, f['source'], dst, f['dest']))
    log(f'declared files: {present + len(missing)}, present: {present}, missing: {len(missing)}')

    # ---- firmware (device-provided) ----
    fw_all = [l.split() for l in open(FW_LIST) if l.strip()]
    fw_need = [(w, n, os.path.join(SRC, 'lib', 'firmware', n)) for w, n in fw_all
               if not (os.path.exists(os.path.join(SRC, 'lib', 'firmware', n)) and sha256(os.path.join(SRC, 'lib', 'firmware', n)) == w)]
    log(f'firmware: {len(fw_all) - len(fw_need)} verified, {len(fw_need)} missing or mismatched')
    if a.firmware and fw_need:
        os.makedirs(os.path.join(SRC, 'lib', 'firmware'), exist_ok=True)
        for want, name, dst in fw_need:
            src = next((c for c in (os.path.join(a.firmware, v) for v in (name, name.lower(), name.upper())) if os.path.exists(c)), None)
            if not src: die(f'firmware {name} not found in {a.firmware}')
            if sha256(src) != want: die(f'firmware {name} in {a.firmware} does not match firmware.sha256 (got {sha256(src)[:16]})')
            subprocess.run(['cp', '--preserve=timestamps', src, dst], check=True); log(f'firmware {name}: copied')
        fw_need = []

    if a.check:
        if missing: die(f'{len(missing)} declared file(s) missing (run without --check to fetch)')
        if fw_need: die(f'{len(fw_need)} firmware blob(s) missing (run with --firmware DIR)')
        log('OK: every declared file present, every firmware blob verified'); return

    # ---- fetch + install ----
    if missing:
        pkgs = sorted({(n, v) for n, v, *_ in missing})
        log(f'fetching {len(pkgs)} package(s) from {base} ({suite})')
        idx = package_index(base, suite)
        with tempfile.TemporaryDirectory() as tmp:
            for name, ver in pkgs:
                if (name, ver) not in idx:
                    die(f'{name} {ver} not in the {suite} index' + ('' if a.snapshot else ' (try --snapshot)'))
                deb = os.path.join(tmp, f'{name}_{ver}.deb')
                log(f'{name} {ver}'); fetch(idx[(name, ver)], deb)
                x = os.path.join(tmp, 'x')
                if os.path.exists(x):
                    import shutil; shutil.rmtree(x)
                os.makedirs(x); extract_deb(deb, x)
                for n, v, source, dst, _ in missing:
                    if (n, v) != (name, ver): continue
                    s = os.path.join(x, source.lstrip('/'))
                    if not os.path.exists(s): die(f'{name} does not contain {source}')
                    os.makedirs(os.path.dirname(dst), exist_ok=True)
                    subprocess.run(['cp', '--preserve=mode,timestamps', s, dst], check=True)
                    log(f'  {source} -> {os.path.relpath(dst, SRC)}')
    for pkg in m['package']:
        for app in pkg.get('applets', []):
            link = os.path.join(SRC, 'bin', app)
            if not (os.path.islink(link) or os.path.exists(link)): os.symlink('busybox', link)
    log('applet symlinks in place')
    # mountpoints git cannot track (empty dirs); /init mounts proc/sys/dev here, tmp is scratch
    for d in ('dev', 'proc', 'sys', 'tmp'):
        os.makedirs(os.path.join(SRC, d), exist_ok=True)
    if fw_need: log(f'NOTE: {len(fw_need)} firmware blob(s) still missing; extract them from your own Fire OS and re-run with --firmware DIR')

if __name__ == '__main__':
    main()
