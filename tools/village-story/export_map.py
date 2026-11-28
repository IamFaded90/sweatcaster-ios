"""One-time editable Tiled object map matching the existing village painting."""
import json
from pathlib import Path
root=Path(__file__).resolve().parents[2]
w,h=1150,1367
points={"plaza":(.5,.455),"cemetery":(.79,.77),"creator":(.5,.425),
"research":(.5,.385),"video":(.68,.475),"cafe":(.32,.475),"sleep":(.35,.58),
"building.research":(.5,.265),"building.video":(.835,.415),"building.cafe":(.18,.415),"building.sleep":(.505,.585)}
objects=[]
for i,(name,(x,y)) in enumerate(points.items(),1):
    objects.append(dict(id=i,name=name,x=x*w,y=y*h,point=True,type="",rotation=0,visible=True,width=0,height=0))
paths=[]
for i,name in enumerate(["research","video","cafe","sleep"],len(objects)+1):
    x,y=points[name]; px,py=points["plaza"]
    paths.append(dict(id=i,name=name,x=x*w,y=y*h,type="",rotation=0,visible=True,width=0,height=0,
       polyline=[dict(x=0,y=0),dict(x=(px-x)*w,y=(py-y)*h)]))
data=dict(type="map",version="1.10",tiledversion="1.11.2",orientation="orthogonal",renderorder="right-down",
width=w,height=h,tilewidth=1,tileheight=1,infinite=False,nextlayerid=4,nextobjectid=len(objects)+len(paths)+1,
tilesets=[],layers=[
dict(id=1,name="Artwork",type="imagelayer",image="../final/map-day.png",x=0,y=0,opacity=1,visible=True),
dict(id=2,name="anchors",type="objectgroup",draworder="topdown",opacity=1,visible=True,objects=objects),
dict(id=3,name="paths",type="objectgroup",draworder="topdown",opacity=1,visible=True,objects=paths)])
target=root/"App/Assets/Village/layout/village.tmj";target.parent.mkdir(parents=True,exist_ok=True)
target.write_text(json.dumps(data,indent=2)+"\n",encoding="utf-8")
print("Tiled map written:",target.name)
