"""Join numeric logs by sequence. First two edits are synchronization warm-ups."""
from pathlib import Path
from math import ceil
from statistics import median
import sys

def p95(values):
    return sorted(values)[ceil(0.95 * len(values)) - 1]

def read(path):
    return [line.split() for line in path.read_text().splitlines() if line.strip()]

def timing(mac, pad):
    probes = [(float(end) - float(start), (float(start) + float(end)) / 2, float(server))
              for kind, *row in pad if kind == 'clock' for start, end, server in [row]]
    total = sum(row[0] in ('clock', 'lost') for row in pad)
    if total != 100 or len(probes) < 2:
        raise ValueError('Incomplete calibration')
    rtts = [item[0] for item in probes]
    clock = [row for row in pad if row[0] in ("clock", "lost")]
    batches = [clock[:50], clock[50:]]
    def estimate(batch):
        samples = [(float(t1) - float(t0), (float(t0) + float(t1))/2, float(t2))
                   for tag, *row in batch if tag == 'clock' for t0,t1,t2 in [row]]
        rtt, mid, stamp = min(samples)
        return mid, stamp - mid, 1 + rtt/2
    a, b = map(estimate, batches)
    print('UDP probes, lost, median RTT, P95 RTT', total, total-len(probes), round(median(rtts),2), round(p95(rtts),2))
    print('Mac minus iPad ms, uncertainty', *[(round(x[1],2),round(x[2],2)) for x in (a,b)])
    def normalize(device, stamp):
        if device == 'mac':
            return stamp
        weight = (stamp - a[0]) / (b[0] - a[0])
        return stamp + a[1] + (b[1] - a[1]) * weight
    data = {}
    for device, log in [('mac',mac),('pad',pad)]:
        for tag, *fields in log:
            if tag not in ('commit','frame','arrive'):
                continue
            n, kind, time = fields
            if int(n) <= 2:
                continue
            source = 'pad' if int(n)%2 else 'mac'
            if (tag == 'commit') != (source == device):
                raise ValueError('Unexpected device for sequence ' + n)
            item = data.setdefault((source, kind, int(n)), {})
            if tag in item:
                raise ValueError('Duplicate ' + tag + ' for sequence ' + n)
            item[tag] = normalize(device, float(time))
    if not data or sorted(n for _,_,n in data) != list(range(3, len(data) + 3)):
        raise ValueError('Sequence gap')
    for device, log in [('mac',mac),('pad',pad)]:
        recovered = [row[1] for row in log if row[0] == 'offline']
        merged = [row[1:3] for row in log if row[0] == 'merged']
        if recovered != [str(len(data)+3)] or merged != [[str(len(data)+4),str(len(data)//2+2)]]:
            raise ValueError('Incomplete offline merge on ' + device)
    for source in ('pad','mac'):
        for kind in ('ink', 'text'):
            group = [v for (d,k,_),v in data.items() if (d,k) == (source,kind)]
            if len(group) < 100 or any(set(v) != {'commit','arrive','frame'} for v in group):
                raise ValueError('Insufficient complete samples for ' + source + ' ' + kind)
            for event in ('arrive','frame'):
                values = [v[event] - v['commit'] for v in group if event in v and 'commit' in v]
                if min(values) < 0:
                    raise ValueError('Negative delay, review calibration')
                print(source,kind,event,len(values),'of',len(group),'median/P95/max ms',
                      [round(x,2) for x in (median(values),p95(values),max(values))] if values else 'unavailable')

def scale(log):
    for tag, *fields in log:
        if tag in ('open','mode','reconnect'):
            print(tag, *[x if x.isalpha() else round(float(x),2) for x in fields])

if __name__ == '__main__':
    folder = Path(sys.argv[1])
    logs = {p.stem: read(p) for p in folder.glob('*.txt') if p.stem in ('mac','pad')}
    if not logs or any(not log or log[-1][0] != 'done' for log in logs.values()):
        raise ValueError('Missing or incomplete run')
    if len(logs) == 2:
        timing(**logs)
    else:
        log = next(iter(logs.values()))
        if not any(row[0] == 'mode' for row in log):
            raise ValueError('Missing peer log')
        scale(log)
