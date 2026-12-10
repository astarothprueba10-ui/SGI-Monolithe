import {useEffect,useMemo,useRef,useState} from 'react';
import {ArrowRightIcon,MapIcon,ZoomInIcon,ZoomOutIcon,RotateCcwIcon,RefreshCwIcon,SearchIcon,MapPinIcon,CheckCircle2Icon,MessageCircleIcon} from 'lucide-react';
import {obtenerPlanoPublico,type InventarioPublico,type LotePublico,type EstadoLotePublico} from '../../services/api';
import {Modal} from '../ui/Primitives';
import {LeadForm} from './LeadForm';

const status:Record<EstadoLotePublico,{label:string;fill:string;ink:string;swatch:string}>={
 DISPONIBLE:{label:'Disponible',fill:'#53ba83',ink:'#092a1e',swatch:'#53ba83'},
 RESERVADO:{label:'Separado',fill:'#e9bd5d',ink:'#382704',swatch:'#e9bd5d'},
 VENDIDO:{label:'Vendido',fill:'#a5adba',ink:'#263142',swatch:'#a5adba'},
 NO_DISPONIBLE:{label:'No disponible',fill:'#576576',ink:'#ffffff',swatch:'#576576'}
};
const formatArea=(v:number)=>new Intl.NumberFormat('es-PE',{maximumFractionDigits:2}).format(v)+' m²';
const action='inline-flex h-10 w-10 items-center justify-center rounded-xl border border-white/15 bg-white/10 text-white transition hover:bg-white/20 disabled:opacity-40 focus-visible:outline focus-visible:outline-2 focus-visible:outline-emerald-300';

export function PublicLotMap({idProyecto}:{idProyecto:number}){
 const [data,setData]=useState<InventarioPublico|null>(null);
 const [failed,setFailed]=useState(false);
 const [loading,setLoading]=useState(true);
 const [revision,setRevision]=useState(0);
 const [chosenPlan,setChosenPlan]=useState<number|null>(null);
 const [selectedId,setSelectedId]=useState<number|null>(null);
 const [quoteId,setQuoteId]=useState<number|null>(null);
 const [zoom,setZoom]=useState(1);
 const [search,setSearch]=useState('');
 const [onlyAvailable,setOnlyAvailable]=useState(false);
 const scrollRef=useRef<HTMLDivElement>(null);
 useEffect(()=>{
   let alive=true, running=false;let controller:AbortController|undefined;
   async function refresh(){
     if(!alive||running)return;
     running=true;controller=new AbortController();
     try{const next=await obtenerPlanoPublico(idProyecto,controller.signal);if(alive){setData(next);setFailed(false);}}
     catch{if(alive&&!controller.signal.aborted)setFailed(true);}
     finally{running=false;if(alive)setLoading(false);}
   }
   void refresh();
   const visible=()=>{if(document.visibilityState==='visible')void refresh();};
   const timer=window.setInterval(visible,15000);
   window.addEventListener('focus',visible);document.addEventListener('visibilitychange',visible);
   return()=>{alive=false;controller?.abort();window.clearInterval(timer);window.removeEventListener('focus',visible);document.removeEventListener('visibilitychange',visible);};
 },[idProyecto,revision]);
 const current=data?.idProyecto===idProyecto?data:null;
 const lots=current?.lotes??[];
 const selected=lots.find(l=>l.idLote===selectedId);
 const quote=lots.find(l=>l.idLote===quoteId);
 const plan=current?.planos.find(p=>p.idPlano===chosenPlan)??current?.planos[0];
 const byId=useMemo(()=>new Map((current?.lotes??[]).map(l=>[l.idLote,l])),[current]);
 const figures=(plan?.figuras??[]).filter(g=>byId.has(g.idLote)&&g.puntos.length>=3&&g.puntos.every(p=>Number.isFinite(p.x)&&Number.isFinite(p.y)));
 const available=lots.filter(l=>l.estado==='DISPONIBLE').length;
 const filtered=lots.filter(l=>(!onlyAvailable||l.estado==='DISPONIBLE')&&[l.codigo,l.manzana,l.numero,l.etapa].join(' ').toLocaleLowerCase('es-PE').includes(search.trim().toLocaleLowerCase('es-PE')));
 const reset=()=>{setZoom(1);scrollRef.current?.scrollTo({left:0,top:0});};
 const changePlan=(value:number)=>{setChosenPlan(value);reset();};
 const refreshNow=()=>{setFailed(true);setRevision(x=>x+1);};
 function choose(lot:LotePublico){setSelectedId(lot.idLote);}
 function quoteLot(){if(selected&&selected.estado==='DISPONIBLE'&&!failed)setQuoteId(selected.idLote);}
 // Ajuste del lienzo con los polígonos reales; nunca generamos posiciones.
 const bounds=(()=>{let minX=Infinity,minY=Infinity,maxX=-Infinity,maxY=-Infinity;
   for(const f of figures)for(const p of f.puntos){minX=Math.min(minX,p.x);minY=Math.min(minY,p.y);maxX=Math.max(maxX,p.x);maxY=Math.max(maxY,p.y);}
   if(!Number.isFinite(minX))return null;
   const pad=Math.max(10,Math.max(maxX-minX,maxY-minY)*0.025);
   return {x:minX-pad,y:minY-pad,w:Math.max(1,maxX-minX+2*pad),h:Math.max(1,maxY-minY+2*pad)};
 })();
 const groups=new Map<string,LotePublico[]>();
 for(const l of filtered){const k=l.etapa+' · Manzana '+l.manzana;const a=groups.get(k)??[];a.push(l);groups.set(k,a);}
 return <section id="plano-lotes" className="scroll-mt-24 bg-[#111e24] py-14 text-white lg:py-20">
  <div className="shell">
   <div className="flex flex-wrap items-end justify-between gap-5">
    <div><p className="flex items-center gap-2 text-xs font-semibold uppercase tracking-[.2em] text-emerald-300"><MapIcon size={16}/> Explora el proyecto</p><h2 className="mt-3 font-display text-3xl sm:text-4xl">Encuentra tu terreno ideal</h2><p className="mt-3 max-w-2xl text-sm leading-relaxed text-slate-300">Consulta la disponibilidad real y selecciona un lote para recibir una cotización personalizada.</p></div>
    <button type="button" onClick={refreshNow} className="flex items-center gap-2 rounded-full border border-white/15 px-4 py-2 text-sm text-slate-200 hover:bg-white/10"><RefreshCwIcon size={16}/> Actualizar disponibilidad</button>
   </div>
   {loading&&!current?<p role="status" className="mt-8 rounded-2xl border border-white/10 p-6 text-slate-300">Consultando lotes disponibles…</p>:!current?<p role="alert" className="mt-8 rounded-2xl border border-white/10 p-6 text-slate-300">No pudimos consultar los lotes. Intenta actualizar.</p>:<>
   {failed&&<p role="status" className="mt-6 rounded-xl bg-amber-200/10 p-4 text-sm text-amber-200">Estamos verificando la disponibilidad. Las cotizaciones se habilitarán al recuperar la conexión.</p>}
   <div className="mt-7 flex flex-wrap items-center gap-3">
    <span className="rounded-full bg-emerald-400 px-4 py-2 text-sm font-bold text-[#092a1e]">{available} disponibles</span>
    <span className="text-sm text-slate-300">{lots.length} lotes activos</span>
    {Object.entries(status).map(([k,v])=><span key={k} className="inline-flex items-center gap-2 text-xs text-slate-200"><span className="h-3 w-3 rounded-full" style={{background:v.swatch}}/>{v.label}</span>)}
   </div>
   <div className="mt-6 grid gap-5 lg:grid-cols-[minmax(0,1.8fr)_minmax(270px,1fr)] lg:items-start">
    <div className="min-w-0 overflow-hidden rounded-[26px] border border-white/10 bg-[#1c2c33]">
     {bounds&&plan?<><div className="flex flex-wrap items-center justify-between gap-3 border-b border-white/10 p-4">
      <div className="min-w-0"><p className="text-sm font-semibold">{plan.nombre}</p><p className="text-xs text-slate-400">{figures.length} lotes representados · Plano referencial</p></div>
      <div className="flex flex-wrap gap-2">
       {current.planos.length>1&&<select aria-label="Plano del proyecto" value={plan.idPlano} onChange={e=>changePlan(Number(e.target.value))} className="max-w-[180px] rounded-xl border border-white/20 bg-[#22373e] px-2 text-xs text-white">{current.planos.map(p=><option key={p.idPlano} value={p.idPlano}>{p.nombre}</option>)}</select>}
       <button type="button" aria-label="Acercar plano" className={action} disabled={zoom>=4} onClick={()=>setZoom(v=>Math.min(4,v+0.5))}><ZoomInIcon size={18}/></button>
       <button type="button" aria-label="Alejar plano" className={action} disabled={zoom<=1} onClick={()=>setZoom(v=>Math.max(1,v-0.5))}><ZoomOutIcon size={18}/></button>
       <button type="button" aria-label="Restablecer plano" className={action} onClick={reset}><RotateCcwIcon size={18}/></button>
      </div>
     </div>
     <div ref={scrollRef} className="max-h-[580px] min-h-[240px] overflow-auto bg-[#142328] p-3 sm:p-5" tabIndex={0} aria-label="Plano desplazable de lotes">
      <svg viewBox={[bounds.x,bounds.y,bounds.w,bounds.h].join(' ')} style={{width:(zoom*100)+'%',minWidth:480,height:'auto',display:'block'}} aria-label="Distribución referencial del proyecto">
       {figures.map(f=>{const l=byId.get(f.idLote)!;const st=status[l.estado]??status.NO_DISPONIBLE;
        const xs=f.puntos.map(p=>p.x),ys=f.puntos.map(p=>p.y);const w=Math.max(...xs)-Math.min(...xs),h=Math.max(...ys)-Math.min(...ys);const x=f.etiquetaX??(Math.max(...xs)+Math.min(...xs))/2,y=f.etiquetaY??(Math.max(...ys)+Math.min(...ys))/2;const rotation=f.rotacion||0;
        const code=l.codigo;const size=Math.max(1,Math.min(14,w/(Math.max(3,code.length)*0.68),h*0.42));
        return <g key={f.idLote} role="button" tabIndex={0} aria-label={'Lote '+code+', '+st.label} aria-pressed={selectedId===l.idLote} onClick={()=>choose(l)} onKeyDown={e=>{if(e.key==='Enter'||e.key===' '){e.preventDefault();choose(l);}}} className="cursor-pointer outline-none focus-visible:opacity-75">
         <title>{code+' · '+st.label+' · '+formatArea(l.areaM2)}</title>
         <polygon points={f.puntos.map(p=>p.x+','+p.y).join(' ')} fill={st.fill} stroke={selectedId===l.idLote?'#ffffff':'#142328'} strokeWidth={selectedId===l.idLote?3:1.2} vectorEffect="non-scaling-stroke" className="transition-opacity hover:opacity-75"/>
         <text x={x} y={y} transform={'rotate('+rotation+' '+x+' '+y+')'} textAnchor="middle" dominantBaseline="central" fontSize={size} fill={st.ink} fontWeight={600} pointerEvents="none">{code}</text>
        </g>;
       })}
      </svg>
     </div><p className="border-t border-white/10 px-4 py-3 text-xs text-slate-300">Toca un lote para ver sus datos. Usa el zoom y desplázate por el plano. La distribución es referencial.</p></>:<div className="px-5 py-8"><MapIcon className="mb-3 text-emerald-300" size={28}/><h3 className="text-lg font-semibold">Catálogo de lotes</h3><p className="mt-2 text-sm text-slate-300">El plano interactivo de este proyecto aún no está disponible. Puedes explorar sus lotes reales en el listado.</p></div>}
     <div className="border-t border-white/10 p-4 sm:p-5">
      <div className="flex flex-wrap items-center gap-3">
       <label className="flex min-w-0 flex-1 items-center gap-2 rounded-xl border border-white/15 bg-[#142328] px-3"><SearchIcon size={16} className="shrink-0 text-slate-400"/><input value={search} onChange={e=>setSearch(e.target.value)} placeholder="Buscar lote o manzana" aria-label="Buscar lote o manzana" className="w-full bg-transparent py-2.5 text-sm text-white outline-none"/></label>
       <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={onlyAvailable} onChange={e=>setOnlyAvailable(e.target.checked)} className="accent-emerald-500"/> Solo disponibles</label>
      </div>
      <div className="mt-4 max-h-[280px] space-y-4 overflow-y-auto">
       {!filtered.length&&<p className="py-3 text-sm text-slate-300">No hay lotes que coincidan con la búsqueda.</p>}
       {[...groups.entries()].map(([label,items])=><div key={label}><p className="mb-2 text-xs font-semibold text-slate-400">{label}</p><div className="flex flex-wrap gap-2">{items.map(l=><button type="button" key={l.idLote} onClick={()=>choose(l)} aria-pressed={selectedId===l.idLote} className={'flex items-center gap-2 rounded-lg border px-3 py-2 text-xs font-medium transition '+(selectedId===l.idLote?'border-white bg-white/20':'border-white/10 bg-white/5 hover:bg-white/10')}><span style={{background:(status[l.estado]??status.NO_DISPONIBLE).swatch}} className="h-2.5 w-2.5 rounded-full"/>{l.codigo}<span className="sr-only">{(status[l.estado]??status.NO_DISPONIBLE).label}</span></button>)}</div></div>)}
      </div>
     </div>
    </div>
    <aside className="rounded-[26px] border border-white/10 bg-[#20352f] p-5 sm:p-7">
     {selected?<><div className="flex items-center gap-2 text-sm text-emerald-200"><MapPinIcon size={17}/> Manzana {selected.manzana} · {selected.etapa}</div><h3 className="mt-3 text-3xl font-bold">Lote {selected.codigo}</h3><p className="mt-2 flex items-center gap-2 text-sm"><span className="h-3 w-3 rounded-full" style={{background:(status[selected.estado]??status.NO_DISPONIBLE).swatch}}/>{(status[selected.estado]??status.NO_DISPONIBLE).label}</p>
      <div className="my-6 rounded-2xl border border-white/10 bg-black/10 p-4"><p className="text-xs uppercase tracking-wide text-slate-300">Área del lote</p><p className="mt-1 text-2xl font-semibold">{formatArea(selected.areaM2)}</p></div>
      <div className="space-y-3 text-sm text-slate-200"><p className="flex gap-2"><CheckCircle2Icon size={17} className="shrink-0 text-emerald-300"/> Consulta el precio y las condiciones vigentes con un asesor.</p><p className="flex gap-2"><CheckCircle2Icon size={17} className="shrink-0 text-emerald-300"/> Recibe información personalizada por WhatsApp.</p></div>
      <button type="button" disabled={selected.estado!=='DISPONIBLE'||failed} onClick={quoteLot} className="mt-6 flex min-h-12 w-full items-center justify-center gap-2 rounded-full bg-emerald-400 px-4 py-3 text-sm font-bold text-[#092a1e] hover:bg-emerald-300 disabled:cursor-not-allowed disabled:opacity-40"><MessageCircleIcon size={19}/>{selected.estado==='DISPONIBLE'?'Cotizar lote '+selected.codigo:'Lote no disponible'}<ArrowRightIcon size={16}/></button>
      <p className="mt-3 text-xs leading-relaxed text-slate-300">La cotización no reserva el lote. Su disponibilidad puede cambiar.</p>
     </>:<div className="py-7 text-center"><MapPinIcon size={35} className="mx-auto text-emerald-300"/><h3 className="mt-4 text-xl font-semibold">Elige un lote</h3><p className="mt-3 text-sm leading-relaxed text-slate-300">Selecciona un terreno en el plano o en el catálogo para conocer su área, estado y solicitar una cotización.</p></div>}
    </aside>
   </div>
   </>}
   <Modal open={quoteId!==null} onClose={()=>setQuoteId(null)} title={quote?'Cotización · Lote '+quote.codigo:'Cotización'} size="sm">
    {quote&&quote.estado==='DISPONIBLE'&&!failed?<LeadForm key={quote.idLote} compact idProyecto={idProyecto} idLote={quote.idLote} codigoLote={quote.codigo} onLoteNoDisponible={refreshNow}/>:<p role="status" className="py-4 text-sm text-night">No podemos confirmar la disponibilidad de este lote. Cierra esta ventana y selecciona otro o actualiza el plano.</p>}
   </Modal>
  </div>
 </section>;
}
