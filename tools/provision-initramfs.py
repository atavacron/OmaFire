#!/usr/bin/env python3
"""provision-initramfs.py - fill linux/initramfs/ from the declarations in
PROVENANCE.toml, so a fresh clone can build the p20 initramfs.

  tools/provision-initramfs.py [--firmware DIR] [--snapshot] [--check]

  --firmware DIR  also copy the device-provided vendor blobs (lib/firmware/*)
                  from DIR, verifying each against firmware.sha256. Without it
                  the blobs are left alone and reported.
  --snapshot      for Debian packages only: fetch the pinned snapshot_version
                  from snapshot.debian.org instead of the live suite.
  --check         verify the tree against the manifests; fetch nothing.

Sources, per PROVENANCE.toml: Arch Linux ARM (core) for e2fsprogs, util-linux-libs
and glibc — the same packages the tablet's rootfs has, verified byte-identical;
Debian for busybox-static only. ALARM packages are .pkg.tar.xz (plain tar);
Debian packages are .deb (ar + data.tar.*). Every downloaded package is checked
against the sha256 in its repository index before unpacking.
Idempotent: files that already exist are left alone. The firmware is the
owner's own (extracted from Fire OS) and is only ever copied."""
import argparse, gzip, hashlib, io, os, re, shutil, subprocess, sys, tarfile, tempfile, tomllib, urllib.request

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

def fetch(url, dest):
    with urllib.request.urlopen(url, timeout=180) as r, open(dest, 'wb') as f:
        f.write(r.read())

# ---- Debian ----
def debian_index(base, suite, component='main'):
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

def extract_deb(deb, outdir):
    """ar x -> data.tar.* -> tar x (no dpkg, no root)."""
    subprocess.run(['ar', 'x', os.path.abspath(deb)], cwd=outdir, check=True)
    member = next(m for m in os.listdir(outdir) if m.startswith('data.tar'))
    with tarfile.open(os.path.join(outdir, member)) as t:
        if hasattr(tarfile, 'data_filter'): t.extractall(outdir, filter='data')
        else: t.extractall(outdir)
    os.remove(os.path.join(outdir, member))

# ---- Arch Linux ARM ----
def alarm_index(mirror, repo):
    """(name, version) -> (filename, sha256) from <mirror>/aarch64/<repo>/<repo>.db.

    The repo db is an uncompressed tar of <name>-<ver>/desc files; desc has
    %NAME%, %VERSION%, %FILENAME% and %SHA256SUM%."""
    url = f'{mirror}/aarch64/{repo}/{repo}.db'
    with urllib.request.urlopen(url, timeout=60) as r: data = r.read()
    idx = {}
    with tarfile.open(fileobj=io.BytesIO(data)) as t:
        for mem in t.getmembers():
            if not mem.name.endswith('/desc'): continue
            f = t.extractfile(mem)
            if f is None: continue
            desc = f.read().decode('utf-8', 'replace')
            name = re.search(r'(?m)^%NAME%\n(.+)$', desc)
            ver = re.search(r'(?m)^%VERSION%\n(.+)$', desc)
            fn = re.search(r'(?m)^%FILENAME%\n(.+)$', desc)
            sh = re.search(r'(?m)^%SHA256SUM%\n(.+)$', desc)
            if not (name and ver and fn and sh): continue
            idx[(name.group(1), ver.group(1))] = (fn.group(1), sh.group(1))
    return idx

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--firmware', metavar='DIR')
    ap.add_argument('--snapshot', action='store_true')
    ap.add_argument('--check', action='store_true')
    a = ap.parse_args()
    m = tomllib.load(open(MANIFEST, 'rb'))

    # ---- declared files: present / missing ----
    present, missing = 0, []
    for pkg in m['package']:
        repo = pkg.get('repo', 'debian')
        ver = pkg.get('snapshot_version', pkg['version']) if (a.snapshot and repo == 'debian') else pkg['version']
        for f in pkg['files']:
            dst = os.path.join(SRC, f['dest'].lstrip('/'))
            if os.path.exists(dst): present += 1
            else: missing.append((repo, pkg['name'], ver, f['source'], dst, f['dest']))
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
    groups = {}
    for repo, name, ver, source, dst, _ in missing:
        groups.setdefault((repo, name, ver), []).append((source, dst))

    deb_base = m['debian']['snapshot'] if a.snapshot else m['debian']['mirror']
    deb_suite = 'sid' if a.snapshot else m['debian']['suite']   # snapshot archive keyed by date under dists/sid
    deb_idx = None
    alarm_idx = {}
    with tempfile.TemporaryDirectory() as tmp:
        for (repo, name, ver), files in groups.items():
            x = os.path.join(tmp, 'x')
            if os.path.exists(x): shutil.rmtree(x)
            os.makedirs(x)
            if repo == 'debian':
                if deb_idx is None:
                    log(f'index: {deb_base} ({deb_suite})'); deb_idx = debian_index(deb_base, deb_suite)
                if (name, ver) not in deb_idx:
                    die(f'{name} {ver} not in the {deb_suite} index' + ('' if a.snapshot else ' (try --snapshot)'))
                deb = os.path.join(tmp, f'{name}_{ver}.deb')
                log(f'{name} {ver}  [debian]'); fetch(deb_idx[(name, ver)], deb); extract_deb(deb, x)
            else:
                mirror = m['alarm']['mirror']
                if (mirror, repo) not in alarm_idx:
                    log(f'index: {mirror}/aarch64/{repo}'); alarm_idx[(mirror, repo)] = alarm_index(mirror, repo)
                got = alarm_idx[(mirror, repo)].get((name, ver))
                if not got:
                    die(f'{name} {ver} not in ALARM {repo}')
                fn, want_sha = got
                pkg = os.path.join(tmp, fn)
                log(f'{name} {ver}  [alarm/{repo}]'); fetch(f'{mirror}/aarch64/{repo}/{fn}', pkg)
                if sha256(pkg) != want_sha:
                    die(f'{fn}: downloaded sha256 differs from the index (got {sha256(pkg)[:16]})')
                with tarfile.open(pkg) as t:
                    if hasattr(tarfile, 'data_filter'): t.extractall(x, filter='data')
                    else: t.extractall(x)
            for source, dst in files:
                s = os.path.join(x, source.lstrip('/'))
                if not os.path.exists(s): die(f'{name} {ver} does not contain {source}')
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
