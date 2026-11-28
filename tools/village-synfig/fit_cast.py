"""Measured per-character cutout boundaries. Does not repaint or rescale source art."""
import copy
import json
from pathlib import Path

HERE = Path(__file__).resolve().parent

# Shoulder/elbow/neck positions and garment boundaries are in each 1024x1536 master.
# Long hair is kept with the upper body; neck rotation is disabled for those rigs
# so braids/curls are never severed by a generic head mask.
CAST = {
 'eva': dict(neck=280, shoulder=[351,365], elbow=[320,557], cuff=[299,735],
             waist=688, hem=765, inner=[391,526,360,693], leg=[350,660], longHair=True, foot=1500,
             shoulderSpan=[270,754], headCut=250, bodyTop=230),
 'luna': dict(neck=316, shoulder=[354,367], elbow=[315,582], cuff=[286,775],
             waist=710, hem=770, inner=[386,515,368,695], leg=[347,674], longHair=False, foot=1510,
             shoulderSpan=[310,714], headCut=311, bodyTop=291),
 'iris': dict(neck=325, shoulder=[353,372], elbow=[322,585], cuff=[289,792],
             waist=689, hem=810, inner=[389,514,372,700], leg=[350,674], longHair=True, foot=1518,
             shoulderSpan=[342,682], headCut=304, bodyTop=284),
 'nova': dict(neck=324, shoulder=[365,365], elbow=[330,555], cuff=[311,740],
             waist=634, hem=657, inner=[399,485,370,633], leg=[346,674], longHair=False, foot=1511,
             shoulderSpan=[340,684], headCut=302, bodyTop=284),
 'saga': dict(neck=314, shoulder=[363,364], elbow=[326,560], cuff=[283,760],
             waist=611, hem=646, inner=[403,491,384,588], leg=[265,753], longHair=True, foot=1516,
             shoulderSpan=[345,679], headCut=295, bodyTop=279, skirt=True),
 'lumi': dict(neck=311, shoulder=[361,368], elbow=[326,565], cuff=[291,755],
             waist=628, hem=655, inner=[403,496,386,605], leg=[259,756], longHair=True, foot=1516,
             shoulderSpan=[343,681], headCut=290, bodyTop=276, skirt=True),
 'atlas': dict(neck=296, shoulder=[322,335], elbow=[267,555], cuff=[232,778],
             waist=679, hem=727, inner=[346,472,336,620], leg=[296,714], longHair=False, foot=1525,
             shoulderSpan=[285,739], headCut=268, bodyTop=249, upperWidth=82, foreWidth=65),
 'milo': dict(neck=308, shoulder=[347,359], elbow=[308,585], cuff=[298,773],
             waist=750, hem=815, inner=[382,501,362,688], leg=[348,666], longHair=False, foot=1512,
             shoulderSpan=[320,704], headCut=284, bodyTop=269),
 'noah': dict(neck=287, shoulder=[348,350], elbow=[300,570], cuff=[265,771],
             waist=660, hem=1056, inner=[380,493,347,687], leg=[351,672], longHair=False, foot=1515,
             shoulderSpan=[318,706], headCut=260, bodyTop=244, coatWide=True),
 'theo': dict(neck=298, shoulder=[347,353], elbow=[310,569], cuff=[285,788],
             waist=736, hem=821, inner=[382,500,360,710], leg=[350,670], longHair=True, foot=1510,
             shoulderSpan=[325,699], headCut=273, bodyTop=256),
}

def author():
    base = json.loads((HERE/'rigs/adam.json').read_text())
    for index, (name, c) in enumerate(CAST.items()):
        sx,sy=c['shoulder']; ex,ey=c['elbow']; cx,cy=c['cuff']
        ix,iy,ix2,iy2=c['inner']; outer=c.get('upperWidth',58); fw=c.get('foreWidth',50)
        top=c['bodyTop']; cut=c['headCut']; span=c['shoulderSpan']; hem=c['hem']
        # Mask forearms below the sleeve fold, with a small overlap at the elbow.
        left_upper=[[sx-30,sy-26],[sx+34,sy-22],[ix,iy],[ex+fw,ey+30],
                    [ex-fw,ey+30],[ex-outer,ey-35],[sx-outer,sy+65]]
        left_fore=[[ex-fw-3,ey-20],[ex+fw+3,ey-20],[cx+45,cy-15],
                   [cx+60,cy+170],[cx-65,cy+170],[cx-65,cy-10]]
        body_left = 303 if c.get('coatWide') else (378 if c.get('skirt') else ix2-8)
        torso=[[span[0],top],[span[1],top],[span[1],sy],[1024-ix,iy],
               [1024-ix2,iy2],[1024-body_left,hem],[body_left,hem],
               [ix2,iy2],[ix,iy],[span[0],sy]]
        if c['longHair'] and name=='eva':
            # Preserve the full curl silhouette above the elbows, not just the neck.
            torso=[[230,top],[790,top],[790,500],[1024-ix,iy],
                   [1024-ix2,iy2],[1024-body_left,hem],[body_left,hem],
                   [ix2,iy2],[ix,iy],[230,500]]
        legs=[[c['leg'][0],hem-20],[c['leg'][1],hem-20],[780 if c.get('skirt') else c['leg'][1],1536],
              [240 if c.get('skirt') else c['leg'][0]-15,1536]]
        rig={'source':f'artwork/{name}-master-v2.png', 'visibleHeight':c['foot']-24,'footY':c['foot'],
             'joints':{'waist':[512,c['waist']],'neck':[512,c['neck']],
                       'left_shoulder':[sx,sy],'left_elbow':[ex,ey],
                       'right_shoulder':[1024-sx,sy],'right_elbow':[1024-ex,ey]},
             'parts':{'head':[[200,0],[824,0],[824,cut],[200,cut]],'torso':torso,'legs':legs,
                      'left_upper':left_upper,'left_forearm':left_fore,
                      'right_upper':[[1024-x,y] for x,y in reversed(left_upper)],
                      'right_forearm':[[1024-x,y] for x,y in reversed(left_fore)]},
             'motions':copy.deepcopy(base['motions'])}
        if c.get('skirt'):
            # Follow the skirt's flared silhouette. A rectangular legs mask would
            # also retain the relaxed hands when the separate arms are raised.
            rig['parts']['legs'] = [[373,hem-20],[637,hem-20],[676,790],[700,890],[710,907],[728,950],
                [758,1138],[653,1170],[653,1536],[350,1536],[350,1170],
                [258,1138],[290,950],[307,907],[314,890],[334,790]]
            rig['parts']['left_forearm'] = [[ex-60,ey-25],[ex+55,ey-25],[354,700],
                [323,756],[317,847],[306,905],[226,905],[220,746],[240,665]]
            rig['parts']['right_forearm'] = [[644,ey-25],[755,ey-25],[780,665],
                [788,746],[780,905],[723,905],[698,847],[680,756],[658,700]]
            if name == 'lumi':
                rig['parts']['left_forearm'] = [[ex-60,ey-25],[ex+55,ey-25],[354,700],
                    [323,756],[317,847],[306,886],[226,886],[220,746],[240,665]]
                rig['parts']['right_forearm'] = [[644,ey-25],[755,ey-25],[780,665],
                    [788,746],[780,886],[711,886],[690,847],[680,756],[658,700]]
        if name == 'nova':
            rig['parts']['legs'] = [[385,hem-20],[639,hem-20],[674,800],
                [674,1536],[331,1536],[346,800]]
        if name == 'noah':
            # Keep the long coat out of the raised hand's mask.
            fore = [[ex-53,ey-20],[ex+53,ey-20],[310,710],[307,775],
                    [310,930],[205,930],[200,775],[212,710]]
            rig['parts']['left_forearm'] = fore
            rig['parts']['right_forearm'] = [[1024-x,y] for x,y in reversed(fore)]
        for mode, motion in rig['motions'].items():
            # Each figure has a small distinct gesture amplitude. Long hair stays
            # intact; only elbows move beneath the curls/braid in those characters.
            for joint, keys in motion.items():
                factor=0 if (joint=='neck' and c['longHair']) or (joint.endswith('shoulder') and name=='eva') else 0.8+(index%3)*0.1
                motion[joint]=[[frame,round(angle*factor,3)] for frame,angle in keys]
        if name == 'eva':
            rig['motions']['greeting']['right_elbow'] = [[0,0],[8,115],[12,130],[16,115],[20,130],[24,115],[32,0]]
        (HERE/'rigs'/f'{name}.json').write_text(json.dumps(rig,indent=2)+'\n')
        print('Fitted',name)

if __name__=='__main__': author()
