// Synthetic scenario and boundary assertions only. No campaign state or production authority.
export const scenarios = function scenarios(k,p,adapters){
 const assert=(v,m)=>{if(!v)throw Error(m)},nat=x=>{assert(typeof x==="string"&&/^(0|[1-9]\d*)$/.test(x),"exact unsigned");return BigInt(x)},min=(x,y)=>x<y?x:y,N=1000000000n;
 function calendar({anchor,from,to,maxTick,reserved=null,admin=false,events=[]}){
  let f=nat(from),t=nat(to),limit=nat(maxTick),stop=reserved===null?t:min(t,nat(reserved));
  assert(t>=f&&t<=limit&&stop>=f&&(!admin||f===t),"time authority");
  let y=nat(anchor.year),m=anchor.month,d=anchor.day,minute=anchor.minute;
  assert(y>0n&&Number.isInteger(m)&&m>=1&&m<=12&&Number.isInteger(d)&&d>=1&&Number.isInteger(minute)&&minute>=0&&minute<1440,"anchor");
  const days=(y,m)=>m===2?(y%4n===0n&&(y%100n!==0n||y%400n===0n)?29:28):[4,6,9,11].includes(m)?30:31;
  const date=()=>`${y}-${String(m).padStart(2,"0")}-${String(d).padStart(2,"0")}`;
  assert(d<=days(y,m),"anchor day");
  const seen=new Set(),out=[];
  for(const e of events){let at=nat(e.tick);assert(typeof e.id==="string"&&e.id.length>0&&!seen.has(e.id)&&["world","objective","reserved"].includes(e.kind),"event identity");seen.add(e.id);if(e.kind==="reserved"&&at>f&&at<stop)stop=at}
  const first=1440n-BigInt(minute);
  // Iterate actual midnight boundaries; daily checks cannot be dropped on a long skip.
  for(let at=first;at<=stop;at+=1440n){let prior=date(),closed=d===days(y,m);if(closed){d=1;if(m===12){m=1;y++}else m++}else d++;
   if(at>f){if(closed)out.push({tick:at.toString(),kind:"period",id:"period:"+prior.slice(0,-3),priority:20});out.push({tick:at.toString(),kind:"daily",id:"day:"+date(),priority:30})}
  }
  for(const e of events){let at=nat(e.tick);if(at>f&&at<=stop)out.push({...e,priority:e.kind==="reserved"?40:10})}
  out.sort((a,b)=>nat(a.tick)<nat(b.tick)?-1:nat(a.tick)>nat(b.tick)?1:a.priority-b.priority||(a.id<b.id?-1:a.id>b.id?1:0));
  return {stop:stop.toString(),interrupted:stop<t,boundaries:out};
 }
 function mission(state,event,roll){
  let r=nat(roll);assert(r<N&&typeof event.id==="string"&&event.id.length>0&&Array.isArray(event.tags),"mission input");
  if(state.seen.includes(event.id))return state;
  let daily=event.kind==="daily",p0=daily?30:Math.max(0,...event.tags.map(tag=>({opportunity:40,accomplishment:50,discovery:60}[tag]??0)));
  assert(daily||p0>0,"unqualified mission trigger");
  let days=state.daysSinceIssue+(daily?1:0),issue=(daily&&days>=7)||r<BigInt(p0)*N/100n;
  return {seen:[...state.seen,event.id],daysSinceIssue:issue?0:days,offers:issue?[...state.offers,{id:"offer:"+event.id,delivery:"pending",optional:true}]:state.offers};
 }
 function fortuneVariant(luck,roll){
  let r=nat(roll);assert(r<N,"fortune roll");
  // Three disjoint outcomes, frozen independent event-variant roll; never change base gift.
  const permanent=k.binary(1n,1000n,luck);
  const tail=min(N-1n,k.binary(51n,1000n,luck));
  const threshold=tail<=permanent?min(N-1n,permanent+1n):tail;
  // Reserve one integer for the temporary outcome and one for ordinary.
  const high=permanent>threshold-1n?threshold-1n:permanent;
  return r<high?"permanent":r<threshold?"temporary":"ordinary";
 }
 function mandate(records,id,action,account,tick){
  let seen=new Set(),prev=null,record=records[id];const t=nat(tick);
  if(!record)return false;
  while(record){if(seen.has(record.id))return false;seen.add(record.id);
   if(!Array.isArray(record.actions)||!Array.isArray(record.accounts)||!Array.isArray(record.reserved)||!record.actions.includes(action)||!record.accounts.includes(account)||record.reserved.includes(action)||t<nat(record.effectiveTick)||(record.revokedTick!==null&&t>=nat(record.revokedTick)))return false;
   if(prev&&(!prev.actions.every(x=>record.actions.includes(x))||!prev.accounts.every(x=>record.accounts.includes(x))))return false;
   if(record.parent===null)return true;
   prev=record;record=records[record.parent];
  }return false;
 }
 function independentBest(items){assert(items.every(x=>Number.isInteger(x.quality)&&x.accessible!==undefined),"market facts");return items.filter(x=>x.accessible).sort((a,b)=>b.quality-a.quality||(a.id<b.id?-1:1))[0]??null}
 function grantRoute(id){let e=p.entries.find(e=>e.id===id),a=adapters.entries.find(a=>a.id===id);assert(e&&a&&e.quantity===a.quantity&&e.repeat===a.repeat,"exact source effect");return {entryId:id,adapter:a.adapter,quantity:e.quantity,automatic:a.delivery_policy,mechanical:a.mechanical_effects,source:e.effect}}
 function spendUnit(state,route,grantId,ordinal,{consent,qualitativeVerified}){
  assert(typeof consent==="boolean"&&typeof qualitativeVerified==="boolean"&&Number.isInteger(ordinal)&&ordinal>=1&&ordinal<=route.quantity,"unit/consent");
  let key=grantId+":"+ordinal;
  if(state.used.includes(key))return state;
  if(!consent||!qualitativeVerified)return state; // no partial consumption or weakening.
  const fields={...state.fields};
  for(let e of route.mechanical){let key=e.domain+"."+e.target;assert(/^[1-9]\d*$/.test(e.value),"exact effect integer");let current=BigInt(fields[key]??(e.operation==="multiply"?"1":"0")),v=BigInt(e.value);fields[key]=(e.operation==="multiply"?current*v:current+v).toString()}
  return {used:[...state.used,key],fields};
 }
 let tests=0;const ok=(x,m)=>{tests++;assert(x,m)},reject=(f,m)=>{let failed=false;try{f()}catch{failed=true}ok(failed,m)};
 const anchor={year:"2000",month:2,day:28,minute:1200};
 let result=calendar({anchor,from:"0",to:"4000",maxTick:"4000",events:[{id:"w",kind:"world",tick:"1000"},{id:"decision",kind:"reserved",tick:"2000"},{id:"late",kind:"world",tick:"3000"}]});
 ok(result.stop==="2000"&&result.interrupted,"reserved boundary");
 ok(result.boundaries.map(x=>x.kind).join()==="daily,world,period,daily,reserved","calendar order and leap month");
 ok(result.boundaries.filter(x=>x.kind==="daily").length===2,"no initial partial credit");
 let resume=calendar({anchor,from:"2000",to:"4000",maxTick:"4000",events:[{id:"late",kind:"world",tick:"3000"}]});
 ok(resume.boundaries.map(x=>x.kind).join()==="world,daily","no duplicate day on resume");
 reject(()=>calendar({anchor,from:"0",to:"1",maxTick:"1",admin:true}),"admin time");reject(()=>calendar({anchor,from:"0",to:"2",maxTick:"1"}),"time ceiling");
 let year=calendar({anchor:{year:"1900",month:12,day:31,minute:1439},from:"0",to:"1",maxTick:"1"});
 ok(year.boundaries[0].kind==="period"&&year.boundaries[1].id==="day:1901-01-01","year rollover");
 let st={seen:[],daysSinceIssue:0,offers:[]};
 for(let i=1;i<=7;i++)st=mission(st,{id:"daily"+i,kind:"daily",tags:[]},"999999999");
 ok(st.offers.length===1&&st.daysSinceIssue===0&&st.offers[0].delivery==="pending","persistent backstop");
 ok(mission(st,{id:"daily7",kind:"daily",tags:[]},"0")===st,"dedup");
 st=mission(st,{id:"event",kind:"event",tags:["opportunity","accomplishment","discovery"]},"599999999");
 ok(st.offers.length===2&&st.offers[1].optional,"highest probability no forced acceptance");
 ok(k.binary(10n,100n,"100")===100000000n,"ordinary event odds");
 ok(fortuneVariant("100","0")==="permanent"&&fortuneVariant("100","999999")==="permanent"&&fortuneVariant("100","1000000")==="temporary"&&fortuneVariant("100","51000000")==="ordinary","rare fortune boundaries");
 for(let luck of ["0.000000000001","100","100000000000000000000000000000000"])ok(fortuneVariant(luck,"0")==="permanent"&&fortuneVariant(luck,"999999999")==="ordinary","rare enhancement remains possible");
 let records={root:{id:"root",parent:null,actions:["buy","delegate"],accounts:["A","B"],reserved:["delegate"],effectiveTick:"0",revokedTick:null},child:{id:"child",parent:"root",actions:["buy"],accounts:["A"],reserved:[],effectiveTick:"1",revokedTick:null}};
 ok(mandate(records,"child","buy","A","1")&&!mandate(records,"child","buy","B","1")&&!mandate(records,"root","delegate","A","1"),"scope, funds-account and reserved decision");
 ok(!mandate({...records,root:{...records.root,revokedTick:"2"}},"child","buy","A","2"),"ancestor revocation");
 ok(!mandate({...records,child:{...records.child,actions:["buy","sell"]}},"child","buy","A","1"),"no expanded scope");
 ok(!mandate({...records,root:{...records.root,parent:"child"}},"child","buy","A","1"),"cyclic delegation");
 const market=[{id:"quality",quality:9,price:"1000000",accessible:true},{id:"budget",quality:5,price:"10",accessible:true}];
 ok(independentBest(market).id==="quality","market independent of funds");
 reject(()=>k.payment({amount:"1000000",available:"10",rate:"2",obligation:"0",settled:true,controlled:true,internal:false,self:false,circular:false,fabricated:false}),"best can exceed funds");
 ok(independentBest(market).id==="quality","unfunded does not change best");
 let routed=0;for(const e of p.entries){let r=grantRoute(e.id);ok(r.quantity===e.quantity&&r.source===e.effect&&r.adapter.length>0,"complete exact source routing");routed++}
 let numeric=adapters.entries.find(a=>a.mechanical_effects.length>0),route=grantRoute(numeric.id),initial={used:[],fields:{}};
 ok(spendUnit(initial,route,"synthetic-grant",1,{consent:false,qualitativeVerified:true})===initial,"no forced use");
 ok(spendUnit(initial,route,"synthetic-grant",1,{consent:true,qualitativeVerified:false})===initial,"no partial effect");
 let activated=spendUnit(initial,route,"synthetic-grant",1,{consent:true,qualitativeVerified:true});ok(activated.used.length===1&&spendUnit(activated,route,"synthetic-grant",1,{consent:true,qualitativeVerified:true})===activated,"unit replay");
 ok(k.advanceMinor({realm:1,stage:1,work:"10000"}).majorBoundary,"rapid progress stop before major");
 ok(k.apStage("999999999999999999999999999999").stage>50,"uncapped advanced evolution");
 ok(k.realmFactor(100,10,"luck")===1000000000000n,"Luck invariant");
 return {assertions:tests,adapter_routes:routed,scenarios:["early objective/market/authority","intermediate delegated milestone/period/cadence","advanced reward activation/overshoot/consent"],calendar:"leap/year/resume/decision verified"}
};
