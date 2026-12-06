import {useEffect,useMemo,useRef,useState,type PointerEvent} from 'react';
import {MapPinnedIcon,MinusIcon,PlusIcon,LocateFixedIcon,MaximizeIcon,MinimizeIcon} from 'lucide-react';
import {portalCoreGet} from '../../lib/portalCoreApi';
import {Card,CardHeader} from '../ui/Card';
import type {PortalLoteDetalle} from '../../types/portal-lotes-contratos';
import {formatArea} from '../../utils/format';

type Caja=[number,number,number,number];
type Elemento={tipo:string;codigoLote:string|null;atributos:Record<string,string|number>};
type Plano={disponible:boolean;viewBox?:number[];elementos?:Elemento[]};
const cajaValida=(a:unknown):a is Caja=>Array.isArray(a)&&a.length===4&&a.every(x=>typeof x==='number'&&Number.isFinite(x))&&a[2]>0&&a[3]>0;
const numero=(a:Elemento,k:string)=>{const n=Number(a.atributos[k]);return Number.isFinite(n)&&Math.abs(n)<1e7?n:undefined};
function puntos(a:Elemento):number[][]{
 const str=String(a.atributos.points??'').trim();
 if(!str||str.length>30000||!/^[0-9eE+.,\s-]+$/.test(str))return [];
 const n=str.split(/[\s,]+/).map(Number);
 if(n.length<6||n.length%2||n.some(v=>!Number.isFinite(v)||Math.abs(v)>=1e7))return [];
 return Array.from({length:n.length/2},(_,i)=>[n[i*2],n[i*2+1]]);
}
function encuadre(pts:number[][]):Caja|null{
 if(!pts.length)return null;
 const xs=pts.map(p=>p[0]),ys=pts.map(p=>p[1]);
 const x=Math.min(...xs),y=Math.min(...ys),w=Math.max(...xs)-x,h=Math.max(...ys)-y;
 if(w<=0||h<=0)return null;
 const margen=Math.max(w,h)*.28;
 return [x-margen,y-margen,w+2*margen,h+2*margen];
}
function Figura({e,seleccionado=false}:{e:Elemento;seleccionado?:boolean}){
 const stroke=seleccionado?'#A67F34':'#A1B2C0',fill=seleccionado?'#EACB83':'#E0E8ED';
 if(e.tipo==='polygon'){const p=puntos(e);return p.length?<polygon points={p.map(v=>v.join(',')).join(' ')} fill={fill} stroke={stroke} strokeWidth={seleccionado?2.5:.8} vectorEffect="non-scaling-stroke"/>:null}
 if(e.tipo==='rect')return <rect x={numero(e,'x')} y={numero(e,'y')} width={numero(e,'width')} height={numero(e,'height')} fill="#F4F7FA" stroke={stroke} strokeWidth=".5" vectorEffect="non-scaling-stroke"/>;
 if(e.tipo==='circle')return <circle cx={numero(e,'cx')} cy={numero(e,'cy')} r={numero(e,'r')} fill="#D7E6DA" stroke={stroke} strokeWidth=".5" vectorEffect="non-scaling-stroke"/>;
 if(e.tipo==='path'){const d=String(e.atributos.d??'');return d.length<=50000&&/^[MmZzLlHhVvCcSsQqTtAa0-9eE+.,\s-]+$/.test(d)?<path d={d} fill="none" stroke="#94A7B5" strokeWidth=".6" vectorEffect="non-scaling-stroke"/>:null}
 return null;
}
export function VisorPlanoLote({idProyecto,lote}:{idProyecto:number;lote:PortalLoteDetalle}){
 const [plano,setPlano]=useState<Plano|null>(null),[error,setError]=useState(''),[cargando,setCargando]=useState(true),[revision,setRevision]=useState(0);
 const [caja,setCaja]=useState<Caja|null>(null),[ampliado,setAmpliado]=useState(false);
 const svg=useRef<SVGSVGElement>(null),arrastre=useRef<{x:number;y:number;caja:Caja}|null>(null);
 useEffect(()=>{const abort=new AbortController();setPlano(null);setCaja(null);setError('');setCargando(true);
  void portalCoreGet<Plano>('/portal-cliente/proyectos/'+idProyecto+'/plano',abort.signal)
   .then(r=>{if(!abort.signal.aborted)setPlano(r)})
   .catch((e:unknown)=>{if(!abort.signal.aborted)setError(e instanceof Error?e.message:'No se pudo consultar el plano.')})
   .finally(()=>{if(!abort.signal.aborted)setCargando(false)});
  return()=>abort.abort();
 },[idProyecto,revision]);
 const general=cajaValida(plano?.viewBox)?plano.viewBox:null;
 const elementos=plano?.elementos??[];
 const figuras=useMemo(()=>elementos.filter(e=>e.tipo==='polygon'&&e.codigoLote===lote.codigo),[elementos,lote.codigo]);
 const seleccionado=figuras.length===1?figuras[0]:null;
 const cerca=useMemo(()=>seleccionado?encuadre(puntos(seleccionado)):null,[seleccionado]);
 useEffect(()=>{setCaja(null);arrastre.current=null},[lote.idLote,idProyecto]);
 const vista=caja??general;
 const zoom=(factor:number)=>{if(!vista||!general)return;const [x,y,w,h]=vista;const nw=w*factor,nh=h*factor;if(nw<general[2]/80||nw>general[2]*4||nh<general[3]/80||nh>general[3]*4)return;setCaja([x+(w-nw)/2,y+(h-nh)/2,nw,nh])};
 const iniciar=(e:PointerEvent<SVGSVGElement>)=>{if(!vista||e.button!==0)return;arrastre.current={x:e.clientX,y:e.clientY,caja:vista};e.currentTarget.setPointerCapture(e.pointerId)};
 const mover=(e:PointerEvent<SVGSVGElement>)=>{const a=arrastre.current,matriz=svg.current?.getScreenCTM();if(!a||!matriz)return;const inv=matriz.inverse();const dx=e.clientX-a.x,dy=e.clientY-a.y;setCaja([a.caja[0]-dx*inv.a-dy*inv.c,a.caja[1]-dx*inv.b-dy*inv.d,a.caja[2],a.caja[3]])};
 const fin=()=>{arrastre.current=null};
 const metros=(n:number|null)=>n==null?'No registrado':n.toLocaleString('es-PE',{maximumFractionDigits:2})+' m';
 return <Card as="section" className="min-w-0 overflow-hidden">
  <CardHeader title="Ubicación y dimensiones de mi lote" description="Plano registrado del proyecto · visualización referencial" icon={<MapPinnedIcon className="h-5 w-5"/>}/>
  {cargando&&<p role="status" className="p-5 text-sm text-slateux-600">Cargando plano…</p>}
  {error&&<div role="alert" className="p-5 text-sm text-warn-700">{error} <button type="button" onClick={()=>setRevision(v=>v+1)} className="font-semibold underline">Reintentar</button></div>}
  {!cargando&&!error&&(!general||!cerca||!seleccionado)&&<p className="p-5 text-sm text-slateux-600">No hay una geometría identificada de forma inequívoca para este lote. Las medidas registradas se mantienen disponibles en su ficha.</p>}
  {general&&vista&&cerca&&seleccionado&&<div className="grid gap-4 p-4 xl:grid-cols-[minmax(0,1fr)_minmax(0,1.35fr)]">
   <div className="min-w-0 rounded-xl border border-slateux-200 p-4">
    <h3 className="text-sm font-semibold text-ink-800">Mi lote · {lote.codigo}</h3>
    <div className="mt-3 rounded-lg border border-slateux-100 bg-slateux-50 px-2 py-3 sm:px-3">
     <p className="mb-3 text-center text-[11px] font-medium text-slateux-600">Esquema de medidas · orientación ilustrativa</p>
     <div role="group" aria-label="Medidas registradas del lote" className="grid grid-cols-[minmax(0,1fr)_minmax(0,2fr)_minmax(0,1fr)] items-center gap-x-1 gap-y-2 text-center sm:gap-x-2">
      <div className="col-start-2"><p className="text-[11px] font-medium text-slateux-600">Fondo</p><p className="break-words text-xs font-semibold tabular-nums text-ink-800">{metros(lote.fondoM)}</p><div aria-hidden="true" className="mx-auto mt-1 h-px w-3/4 bg-brass-500"/></div>
      <div className="col-start-1 row-start-2 min-w-0"><p className="text-[10px] font-medium leading-tight text-slateux-600 sm:text-xs">Lateral izquierdo</p><p className="mt-1 break-words text-[11px] font-semibold tabular-nums text-ink-800 sm:text-xs">{metros(lote.lateralIzquierdoM)}</p></div>
      <svg viewBox={cerca.join(' ')} className="col-start-2 row-start-2 h-32 min-w-0 w-full sm:h-44" role="img" aria-label={'Geometría registrada de '+lote.codigo}><Figura e={seleccionado} seleccionado/></svg>
      <div className="col-start-3 row-start-2 min-w-0"><p className="text-[10px] font-medium leading-tight text-slateux-600 sm:text-xs">Lateral derecho</p><p className="mt-1 break-words text-[11px] font-semibold tabular-nums text-ink-800 sm:text-xs">{metros(lote.lateralDerechoM)}</p></div>
      <div className="col-start-2 row-start-3"><div aria-hidden="true" className="mx-auto mb-1 h-px w-3/4 bg-brass-500"/><p className="text-[11px] font-medium text-slateux-600">Frente</p><p className="break-words text-xs font-semibold tabular-nums text-ink-800">{metros(lote.frenteM)}</p></div>
     </div>
    </div>
    <div className="mt-3 rounded-lg bg-brass-50 p-3"><p className="text-xs text-slateux-600">Área registrada</p><p className="text-xl font-bold text-ink-800">{formatArea(lote.areaM2)}</p></div>
   </div>
   <div className={ampliado?'fixed inset-0 z-50 flex flex-col gap-2 overflow-auto bg-white p-4':'min-w-0 rounded-xl border border-slateux-200 p-3'}>
    <div className="flex flex-wrap items-center justify-between gap-2"><h3 className="text-sm font-semibold text-ink-800">Plano general</h3><div className="flex flex-wrap gap-1">
     <button type="button" aria-label="Alejar" onClick={()=>zoom(1.3)} className="rounded-lg border border-slateux-200 p-2"><MinusIcon className="h-4 w-4"/></button>
     <button type="button" aria-label="Acercar" onClick={()=>zoom(1/1.3)} className="rounded-lg border border-slateux-200 p-2"><PlusIcon className="h-4 w-4"/></button>
     <button type="button" onClick={()=>setCaja(cerca)} className="inline-flex items-center gap-1 rounded-lg bg-ink-800 px-3 py-2 text-xs font-semibold text-white"><LocateFixedIcon className="h-4 w-4"/>Mi lote</button>
     <button type="button" onClick={()=>setCaja(null)} className="rounded-lg border border-slateux-200 px-2 text-xs">General</button>
     <button type="button" aria-label={ampliado?'Cerrar pantalla completa':'Pantalla completa'} onClick={()=>setAmpliado(v=>!v)} className="rounded-lg border border-slateux-200 p-2">{ampliado?<MinimizeIcon className="h-4 w-4"/>:<MaximizeIcon className="h-4 w-4"/>}</button>
    </div></div>
    <svg ref={svg} viewBox={vista.join(' ')} role="img" aria-label={'Plano del proyecto con '+lote.codigo+' resaltado'} onPointerDown={iniciar} onPointerMove={mover} onPointerUp={fin} onPointerCancel={fin} onLostPointerCapture={fin} className={'mt-3 w-full touch-none cursor-grab rounded-lg bg-slateux-50 active:cursor-grabbing '+(ampliado?'min-h-[60vh] flex-1':'h-[440px] max-h-[60vh]')}>
     {elementos.map((e,i)=>e===seleccionado?null:<Figura key={i} e={e}/>)}<Figura e={seleccionado} seleccionado/>
    </svg>
    <p className="mt-2 flex items-center gap-2 text-xs text-slateux-600"><span className="h-3 w-3 rounded-sm bg-brass-400"/>Mi lote · arrastra para explorar</p>
    <p className="mt-2 text-xs text-slateux-500">Vista referencial, no reemplaza el plano oficial firmado. Consulta los PDF publicados en Documentos.</p>
   </div>
  </div>}
 </Card>;
}
