"""Compare runtime snapshot with local FModel reference files. Python 3 standard library."""
import argparse,json,math,sys
from pathlib import Path
p=argparse.ArgumentParser(description=__doc__)
p.add_argument('runtime',type=Path); p.add_argument('minerals',type=Path); p.add_argument('modifiers',type=Path)
a=p.parse_args(); live=json.loads(a.runtime.read_text(encoding='utf-8-sig'))
ref=json.loads(a.minerals.read_text(encoding='utf-8-sig'))[0]['Rows']; mod=json.loads(a.modifiers.read_text(encoding='utf-8-sig'))[0]['Rows']
issues=[]; notes=[]
def eq(x,y):
    if isinstance(x,bool) or isinstance(y,bool): return type(x)==type(y) and x==y
    if isinstance(x,(int,float)) and isinstance(y,(int,float)): return math.isclose(x,y,rel_tol=1e-5,abs_tol=1e-6)
    return x==y
def index(rows,ref,kind):
    actual={r['id']:r for r in rows}
    if len(actual)!=len(rows): issues.append(f'{kind}: duplicate IDs')
    for k in sorted(set(ref)-set(actual)): issues.append(f'{kind}: missing {k}')
    for k in sorted(set(actual)-set(ref)): issues.append(f'{kind}: unexpected {k}')
    return actual
minerals=index(live['minerals'],ref,'mineral'); modifiers=index(live['modifiers'],mod,'modifier')
keys=['MaterialIndex','GemRank','Hardness','Toughness','Price','PriceExponent','PhysicalMultiplier','AcidMultiplier','AwarenessGrowth','bHideInCodex','bExcludeFromDailyRequests','MeltingTemperature','ThermalConductivity','ToolDurabilityLossFactor']
for k in ref.keys() & minerals.keys():
    r,m=ref[k],minerals[k]
    for field in keys:
        if not eq(r[field],m.get(field)): issues.append(f'{k}.{field}: {m.get(field)!r} != {r[field]!r}')
    for field in ('Color','OpticalProperties','ExplosionProperty'):
        for sub,value in r[field].items():
            if sub=='Hex': continue # derived by FModel, not a runtime struct member
            if not eq(value,m.get(field,{}).get(sub)): issues.append(f'{k}.{field}.{sub} differs')
    for field in ('HeatStages','CrystalHabits'):
        if field not in m or len(m[field])!=len(r[field]): issues.append(f'{k}.{field}: count differs or unavailable')
    expected=r['MineralName'].get('LocalizedString') or r['MineralName'].get('CultureInvariantString')
    if expected and m.get('MineralName')!=expected: notes.append(f'{k}: display text differs (check game language)')
for k in mod.keys() & modifiers.keys():
    for field in ('Modifiers','AnomalyVariantModifiers'):
        source=next(v for key,v in mod[k].items() if key.startswith(field+'_'))
        dest=modifiers[k].get(field)
        if dest is None: issues.append(f'{k}.{field}: unavailable'); continue
        def values(entries): return {e.get('Key'):e.get('Value',{}).get('Value') for e in entries}
        av,bv=values(dest),values(source)
        if av.keys()!=bv.keys() or any(not eq(av[x],bv[x]) for x in av.keys() & bv.keys()): issues.append(f'{k}.{field}: modifier keys or values differ')
for field in ('rowErrors','modifierErrors','missingRequiredFields'):
    if live.get('diagnostics',{}).get(field): issues.append(f'Runtime diagnostics: {field} not empty')
print(f'Minerals {len(minerals)}/{len(ref)}, modifiers {len(modifiers)}/{len(mod)}')
print(f'{len(issues)} validation issues; {len(notes)} localisation notes')
for issue in issues[:100]: print('ERROR:',issue)
for note in notes[:20]: print('NOTE:',note)
print('Checked IDs, selected numeric/boolean properties, nested colour/optics/explosion fields, heat/habit counts, modifier keys/values. Not exhaustive or gameplay validation.')
sys.exit(bool(issues))
