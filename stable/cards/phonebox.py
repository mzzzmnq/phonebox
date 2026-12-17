"""Local PhoneBox home cards. Default mode is read-only."""
import argparse, json, time
from pathlib import Path
from urllib.request import build_opener, ProxyHandler, Request, HTTPRedirectHandler
from copy import deepcopy

class LocalOnly(HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--port', type=int, default=8765)
    p.add_argument('--page', default='home')
    mode = p.add_mutually_exclusive_group()
    mode.add_argument('--apply', action='store_true')
    mode.add_argument('--restore', type=Path)
    args = p.parse_args()
    if not 1 <= args.port <= 65535:
        p.error('Invalid port')
    http = build_opener(ProxyHandler({}), LocalOnly())
    def request(route, payload=None, version=None):
        req = Request('http://127.0.0.1:%d/api/%s' % (args.port, route))
        if payload is not None:
            req.method = 'PUT'
            req.data = json.dumps(payload, ensure_ascii=False, allow_nan=False).encode()
            req.add_header('Content-Type', 'application/json; charset=utf-8')
            req.add_header('X-Config-Version', version)
        with http.open(req, timeout=10) as response:
            return json.load(response), response.headers.get('X-Config-Version')
    def one(items):
        if len(items) != 1:
            raise SystemExit('Missing or ambiguous page/card. Inspect target layout first.')
        return items[0]
    def widgets(config):
        return one([x for x in config['pages'] if x['id']==args.page])['widgets']
    config, version = request('settings')
    cards = widgets(config)
    originals = []
    folder = Path(__file__).resolve().parent
    reverting = args.restore is not None
    if reverting:
        saved = json.loads(args.restore.read_text(encoding='utf-8'))
        if saved['page'] != args.page or saved['port'] != args.port:
            raise SystemExit('Backup belongs to a different page or port.')
    else:
        pc = request('state')[0].get('pc') or {}
        cores = [x['clockMhz'] for x in (pc.get('cpuCores') or []) if (x.get('clockMhz') or 0)>0]
        gpu = pc.get('gpu') or next(iter(pc.get('gpus') or []), {})
        print('CPU GHz:', round(sum(cores)/len(cores)/1000,2) if cores else None, 'GPU MHz:',gpu.get('clock'))
        if not cores or not (gpu.get('clock') or 0)>0:
            raise SystemExit('Clock data unavailable. Check Agent, LibreHardwareMonitor and GPU driver.')
    def lines(source):
        return [line.rstrip() for line in (source or '').splitlines()]
    for key in ('cpu','gpu'):
        html = (folder/(key+'.html')).read_text(encoding='utf-8')
        matches = [w for w in cards if (w['type']=='stat' and w.get('options',{}).get('metric')==key)
                   or (w['type']=='html' and lines(w.get('options',{}).get('html'))==lines(html))]
        card = one(matches)
        print(key, card['id'], card['type'])
        if reverting:
            old = one([w for w in saved['cards'] if w['id']==card['id']])
            if card==old:
                continue
            if card['type']!='html' or old['type']!='stat' or old['options']['metric']!=key:
                raise SystemExit('Card changed since installation.')
            card['type'],card['options']='stat',old['options']
        else:
            originals.append(deepcopy(card))
            if card['type']=='stat':
                card['type'],card['options']='html',{'html':html}
    if not reverting and not args.apply:
        print('Check only. No changes.')
        return
    if not version:
        raise SystemExit('Missing version guard.')
    if not reverting:
        if all(c['type']=='html' for c in originals):
            print('Already installed.')
            return
        if any(c['type']=='html' for c in originals):
            raise SystemExit('Partial installation. Inspect first.')
        backup = Path.home()/'.codex'/'phonebox-backups'/('cards-%d.json'%time.time_ns())
        backup.parent.mkdir(parents=True, exist_ok=True)
        with backup.open('x',encoding='utf-8') as f:
            json.dump(dict(port=args.port,page=args.page,cards=originals),f,ensure_ascii=False,indent=2)
        print('Backup:',backup)
    request('settings',config,version)
    public = widgets(request('config')[0]['config'])
    for c in cards:
        if c['id'] not in [x['id'] for x in (saved['cards'] if reverting else originals)]:
            continue
        actual = one([x for x in public if x['id']==c['id']])
        field = 'metric' if reverting else 'html'
        if actual['type']!=c['type'] or actual['options'].get(field)!=c['options'][field]:
            raise SystemExit('Readback mismatch. Inspect the saved configuration.')
    print('Verified on the panel API.')

if __name__=='__main__':
    main()
