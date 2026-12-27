#!/usr/bin/env python3
"""Read-only benchmark of one running Mend, or separate WindowServer-only baseline.
No process is launched, terminated or configured except the native read-only sampler.
Outputs reproducible JSON to stdout; redirect to a file if desired.
"""
import argparse, datetime, json, math, os, plistlib, re, statistics, subprocess, sys, time

ROW = re.compile(r'^\s*(\d+)\s+(\d+(?:\.\d+)?)%?\s+(\S+)\s+(\S+)\s+(\d+)(?:/\d+)?\s*$')
MEM = re.compile(r'^(\d+(?:\.\d+)?)([KMGTPE]?)(?:B)?[+-]?$')

def run(args):
    p = subprocess.run(args, capture_output=True, text=True)
    if p.returncode: raise RuntimeError(f'{args[0]} returned {p.returncode}: {p.stderr.strip()}')
    return p.stdout.strip()

def pids(name):
    p = subprocess.run(['/usr/bin/pgrep','-x',name], capture_output=True,text=True)
    if p.returncode == 1: return []
    if p.returncode: raise RuntimeError(f'Could not identify {name}: {p.stderr.strip()}')
    return [int(x) for x in p.stdout.split()]

def memory_bytes(s):
    m = MEM.fullmatch(s)
    if not m: return None
    n, unit = m.groups()
    return round(float(n)*1024**(' KMGTPE'.index(unit or ' ')))

def parse(lines, ids):
    out = {pid:[] for pid in ids}
    for line in lines.splitlines():
        match = ROW.match(line)
        if not match: continue
        pid,cpu,mem,rss,threads = match.groups(); pid=int(pid)
        if pid in out:
            out[pid].append({'cpu_pct':float(cpu),'physical_memory_bytes':memory_bytes(mem),'resident_bytes':memory_bytes(rss),'threads':int(threads)})
    return {pid:a[1:] for pid,a in out.items()} # first top CPU sample lacks valid delta

def summarize(rows):
    out={}
    for field in ('cpu_pct','physical_memory_bytes','resident_bytes','threads'):
        a=[r[field] for r in rows if r[field] is not None]
        if a:
            out[field]={'mean':round(statistics.mean(a),2),'median':statistics.median(a),'p95':sorted(a)[max(0,math.ceil(.95*len(a))-1)],'max':max(a),'last':a[-1]}
    return out

def identity(pid):
    return run(['/bin/ps','-p',str(pid),'-o','lstart=,comm='])

def mend_metadata(pid):
    path=run(['/bin/ps','-p',str(pid),'-o','comm='])
    if path == 'Mend' or not path.endswith('/Contents/MacOS/Mend'):
        raise RuntimeError('Could not verify exact Mend binary path and build.')
    plist=os.path.join(os.path.dirname(os.path.dirname(path)),'Info.plist')
    with open(plist,'rb') as f: info=plistlib.load(f)
    return {k:info.get(k) for k in ('CFBundleIdentifier','CFBundleVersion','CFBundleShortVersionString')}

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--baseline',action='store_true')
    parser.add_argument('--expected-build')
    parser.add_argument('--scenario',default='idle')
    parser.add_argument('--warmup',type=int,default=30)
    parser.add_argument('--duration',type=int,default=120)
    parser.add_argument('--interval',type=int,default=5)
    parser.add_argument('--self-test',action='store_true')
    args=parser.parse_args()
    if args.self_test:
        r=parse('12 99.0 12M 15M 4\n12 0.3 13M+ 16M- 5/1\n12 0.2 14M 17M 5', [12])[12]
        assert len(r)==2 and r[0]['physical_memory_bytes']==13*1024**2
        assert summarize(r)['cpu_pct']['median']==.25
        print('Parser and statistics: PASS'); return
    if args.duration < 60 or args.interval < 2 or args.warmup < 0: parser.error('Use >=60s duration, >=2s interval.')
    mend=pids('Mend'); ws=pids('WindowServer')
    if len(ws)!=1: raise RuntimeError('Expected exactly one WindowServer process.')
    if args.baseline and mend: raise RuntimeError('Close Mend manually before the WindowServer baseline.')
    if not args.baseline and len(mend)!=1: raise RuntimeError('Start exactly one desired Mend build first.')
    labels={ws[0]:'WindowServer'}
    metadata=None
    if mend:
        labels[mend[0]]='Mend'; metadata=mend_metadata(mend[0])
        if args.expected_build and str(metadata['CFBundleVersion'])!=args.expected_build: raise RuntimeError(f'Wrong Mend build: {metadata["CFBundleVersion"]}')
    starts={pid:identity(pid) for pid in labels}
    time.sleep(args.warmup)
    cmd=['/usr/bin/top','-l',str(args.duration//args.interval+1),'-s',str(args.interval),'-F','-stats','pid,cpu,mem,rsize,threads']
    for pid in labels: cmd+=['-pid',str(pid)]
    rows=parse(run(cmd),labels)
    if any(identity(pid)!=starts[pid] for pid in labels) or pids('Mend')!=mend: raise RuntimeError('Process changed during measurement; test invalid.')
    count=args.duration//args.interval
    if any(len(rows[pid]) < count*.95 for pid in labels): raise RuntimeError('Insufficient samples; test invalid.')
    result={'utc':datetime.datetime.now(datetime.timezone.utc).isoformat(),'scenario':args.scenario,'baseline':args.baseline,'build':metadata,'machine_arch':os.uname().machine,'warmup_sec':args.warmup,'sample_interval_sec':args.interval,'duration_sec':count*args.interval,'processes':{labels[pid]:{'samples':len(rows[pid]),'stats':summarize(rows[pid]),'raw':rows[pid]} for pid in labels},'caution':'WindowServer measures all windows; compare only under matching conditions.'}
    print(json.dumps(result,indent=2))
if __name__=='__main__':
    try: main()
    except (RuntimeError, OSError, ValueError) as e:
        print(f'Benchmark stopped: {e}',file=sys.stderr); sys.exit(1)
