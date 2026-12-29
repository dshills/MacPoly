from metrics import measure,root
import statistics as stats, json, sys, csv
groups={
    'eyes':['eye','ew','eh','tilt','brow'],
    'midface':['nose','tip','base'],
    'mouth':['lip','lw','lh'],
    'outline':['height','width','cheek','jaw','angle','chin']}
rows=[]
all={}
for actor in sys.argv[2:]:
    ref=measure('refs',actor)
    print(actor)
    for folder in ['before','after']:
        comp=measure(folder,actor)
        err={}
        # Keep this diagnostic to front measurements. Hair can obscure
        # the profile silhouette, so inspect those views side by side.
        for k in sum(groups.values(),[]):
            x,y=ref[k],comp[k]
            err[k]=abs(x-y)
            rows.append([actor,folder,k,x,y,err[k]])
        avg={g:stats.mean(err[k] for k in keys) for g,keys in groups.items()}
        avg['all']=stats.mean(err.values())
        print(folder,' '.join('%s %.2f'%(a,b) for a,b in avg.items()))
        all.setdefault(actor,{})[folder]=avg
with (root/'metrics.csv').open('w') as f:
    w=csv.writer(f);w.writerow(['name','stage','measurement','target','observed','absolute difference']); w.writerows(rows)
print('Overall',[(folder,stats.mean(p[folder]['all'] for p in all.values())) for folder in ['before','after']])
(root/'evaluations.json').write_text(json.dumps(all,indent=2))
