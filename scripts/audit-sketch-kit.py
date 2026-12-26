"""Compare a local iOS 26 Sketch library and an OpenSketch native snapshot. No bitmap uploads."""
import argparse
import collections
import csv
import json
from pathlib import Path
import zipfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('source', type=Path)
parser.add_argument('native', type=Path)
parser.add_argument('output', type=Path)
args = parser.parse_args()
args.output.mkdir(parents=True, exist_ok=True)

with zipfile.ZipFile(args.source) as archive:
    def member(name):
        if archive.getinfo(name).file_size > 16 * 1024**2:
            raise ValueError(name)
        return json.loads(archive.read(name))

    pages = [member(p['_ref'] + '.json') for p in member('document.json')['pages']]

native = json.loads(args.native.read_bytes())
assert len(native['pages']) == len(pages)
masters = {}
definitions = {}
for source, target in zip(pages, native['pages']):
    assert source['name'] == target['name'] and len(source['layers']) == len(target['nodes'])
    for layer, node in zip(source['layers'], target['nodes']):
        assert layer['name'] == node['name']
        if layer['_class'] == 'symbolMaster':
            masters[layer['symbolID']] = layer
            definitions[layer['symbolID']] = node['componentDefinitionID']
assert len(masters) == len(native['componentDefinitions'])
assert set(definitions.values()) == {d['id'] for d in native['componentDefinitions']}

def box(layer):
    return tuple(layer['frame'][k] for k in ('x', 'y', 'width', 'height'))

def enabled(style, key):
    return [x for x in style.get(key, []) if x.get('isEnabled', True)]

def error(code, layer, expected, actual):
    stats[code] += 1
    issues.append(dict(page=page['name'], board=root['name'], layer=layer['name'],
                       objectID=layer['do_objectID'], issue=code, source=expected, imported=actual))

def visit(layer, node, overrides, comparable):
    stats['nodes'] += 1
    prefix = layer['do_objectID']
    instance = layer['_class'] == 'symbolInstance'
    source = layer
    if instance:
        stats['instances'] += 1
        symbol = overrides.get(prefix + '_symbolID', layer['symbolID'])
        if not symbol:
            stats['hiddenSwaps'] += 1
            if node['isVisible'] or node['children']:
                error('linkMismatch', layer, 'hidden', 'visible')
            return
        if symbol not in masters:
            error('unknownSwap', layer, symbol, 'default master')
            symbol = layer['symbolID']
        source = masters[symbol]
        if definitions[symbol] != node.get('componentDefinitionID'):
            error('linkMismatch', layer, symbol, node.get('componentDefinitionID'))
    if comparable:
        stats['frameChecks'] += 1
        a, b = box(layer), tuple(node['frame'][0] + node['frame'][1])
        if max(abs(x-y) for x,y in zip(a,b)) > 0.01:
            error('frameMismatch', layer, a, b)
    else:
        stats['contextualFrames'] += 1
    if layer['_class'] == 'text':
        expected = overrides.get(prefix + '_stringValue', layer['attributedString']['string'])
        if node['text'] != expected:
            error('textMismatch', layer, len(expected), len(node['text']))
    if node['isVisible'] != bool(overrides.get(prefix + '_isVisible', layer.get('isVisible', True))):
        error('visibilityMismatch', layer, layer.get('isVisible', True), node['isVisible'])
    style, base, actual = layer.get('style', {}), source.get('style', {}), node['style']
    shadows = lambda s: enabled(s, 'shadows') + enabled(s, 'innerShadows')
    backdrop = lambda s: [v for v in enabled(s, 'blurs') if v['type'] in (3, 4)]
    effects = shadows(style) or shadows(base)
    blurs = backdrop(style) or backdrop(base)
    def paints_for(item, mode):
        container = item['_class'] in ('group', 'artboard', 'symbolMaster', 'symbolInstance')
        return [v for v in enabled(item.get('style', {}), 'fills')
                if (v.get('layeringType', 0) if container else 0) == mode]
    inherited = [] if instance and source.get('includeBackgroundColorInInstance') is False else paints_for(source, 0)
    fills = paints_for(layer, 0) or inherited
    tints = paints_for(layer, 1) or paints_for(source, 1)
    stats['contentTints'] += len(tints)
    if len(tints) != len(actual.get('contentTints', [])):
        error('tintMismatch', layer, len(tints), len(actual.get('contentTints', [])))
    stats['shadows'] += len(effects)
    stats['backdrops'] += len(blurs)
    stats['glass'] += sum(v['type'] == 4 for v in blurs)
    stats['patterns'] += sum(v['fillType'] == 4 for v in fills)
    if len(effects) != len(actual.get('shadows', [])):
        error('shadowMismatch', layer, len(effects), len(actual.get('shadows', [])))
    if [(v['type'] == 4, v['radius']) for v in blurs] != [(v['glass'], v['radius']) for v in actual.get('backdrops', [])]:
        error('blurMismatch', layer, len(blurs), len(actual.get('backdrops', [])))
    paints = len(actual.get('lowerFills', [])) + int(any(k in actual for k in ['fill', 'linearGradient', 'fillPattern']))
    if (fills or layer['_class'] in ('group', 'symbolMaster', 'symbolInstance')) and paints != len(fills):
        error('paintMismatch', layer, len(fills), paints)
    radii = (style.get('corners') or base.get('corners') or {}).get('radii', [])
    if len(radii) in (1, 4):
        expected = radii * (4 // len(radii))
        imported = actual.get('cornerRadii') or [actual['cornerRadius']] * 4
        if expected != imported:
            error('cornerMismatch', layer, expected, imported)
    if layer.get('hasClippingMask'):
        stats['maskSources'] += 1
    if instance:
        local = {e['overrideName']: e['value'] for e in layer.get('overrideValues', [])}
        local.update({k[len(prefix)+1:]: v for k,v in overrides.items() if k.startswith(prefix + '/')})
        overrides = local
        comparable = comparable and not local and box(layer)[2:] == box(source)[2:]
    children = source.get('layers', [])
    if len(children) != len(node['children']):
        error('childrenMismatch', layer, len(children), len(node['children']))
        return
    for child, imported in zip(children, node['children']):
        visit(child, imported, overrides, comparable)

rows, issues, summary = [], [], []
for index, (page, output) in enumerate(zip(pages, native['pages']), 1):
    totals = collections.Counter()
    for root, node in zip(page['layers'], output['nodes']):
        stats = collections.Counter()
        visit(root, node, {}, True)
        rows.append(dict(number=index, page=page['name'], board=root['name'], kind=root['_class'],
                         objectID=root['do_objectID'], **stats))
        totals.update(stats)
    summary.append(dict(number=index, page=page['name'], roots=len(page['layers']), **totals))

def write(name, data, keys):
    with (args.output / (name + '.csv')).open('w',encoding='utf-8-sig',newline='') as f:
        out = csv.DictWriter(f, fieldnames=keys, restval=0)
        out.writeheader()
        for row in data:
            out.writerow({k: "'" + v if isinstance(v,str) and v.startswith(('=', '+', '-', '@')) else v for k,v in row.items()})

fields = 'nodes instances hiddenSwaps unknownSwap linkMismatch frameChecks frameMismatch contextualFrames textMismatch visibilityMismatch shadows backdrops glass patterns contentTints tintMismatch shadowMismatch blurMismatch paintMismatch cornerMismatch maskSources childrenMismatch'.split()
write('boards', rows, ['number','page','board','kind','objectID'] + fields)
write('pages', summary, ['number','page','roots'] + fields)
write('differences', issues, ['page','board','layer','objectID','issue','source','imported'])
print('pages',len(summary),'roots',len(rows),{k:sum(r.get(k,0) for r in rows) for k in fields})
for k in ['frameMismatch','cornerMismatch','unknownSwap','paintMismatch']:
    print(k,collections.Counter(r['page'] for r in issues if r['issue']==k).most_common(5))
